/// Desktop implementation of [MapPreviewLoader]: locates local L4D2 via [SteamLibrary], indexes VPKs and decodes VTFs
/// in a single reusable background worker isolate, and LRU-caches [ui.Image] by resolved VTF source key.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:rehlsw_core/io.dart' show IoLibFs, WinRegistry;
import 'package:rehlsw_core/rehlsw_core.dart' show NoRegistry, SteamLibrary, isL4d2GameName, normL4d2MapName;

import 'vpk_io.dart';

const int _maxCachedImages = 24;
const int _maxCachedMisses = 64;
const int _maxReqKeyMap = 128;
const int _maxQueuedJobs = 4;
const Duration _rootRetryTtl = Duration(seconds: 30);

Future<ui.Image?> Function(String game, String map)? _testLoader;
String? _l4d2RootOverride;
bool _hasLocalL4d2Assets = false;
int _cacheGen = 0;
int _nextReqId = 1;

final LinkedHashMap<String, ui.Image> _imageCache = LinkedHashMap<String, ui.Image>();
final LinkedHashMap<String, String> _reqToResolved = LinkedHashMap<String, String>();
final LinkedHashSet<String> _missCache = LinkedHashSet<String>();
final Map<String, List<Completer<ui.Image?>>> _waiters = <String, List<Completer<ui.Image?>>>{};
final Queue<_DecodeJob> _queue = Queue<_DecodeJob>();
_DecodeJob? _activeJob;

Isolate? _workerIsolate;
ReceivePort? _workerReplyPort;
SendPort? _workerSendPort;
Future<SendPort?>? _workerSpawnFuture;

final class _DecodeJob {
  _DecodeJob({required this.reqId, required this.reqKey, required this.map, required this.gen});

  final int reqId;
  final String reqKey;
  final String map;
  final int gen;
}

bool supportsMapPreviewGame(String game) => _testLoader != null || isL4d2GameName(game);

bool hasLocalMapPreviewAssets(String game) => isL4d2GameName(game) && _hasLocalL4d2Assets;

String _requestKey(String game, String map) {
  if (isL4d2GameName(game)) {
    final norm = normL4d2MapName(map);
    if (norm.isNotEmpty) return 'l4d2:$norm';
  }
  return '${game.trim().toLowerCase()}:${map.trim().toLowerCase()}';
}

ui.Image? _lookupCachedClone(String reqKey) {
  final resolved = _reqToResolved[reqKey] ?? reqKey;
  final img = _imageCache.remove(resolved);
  if (img == null) return null;
  _imageCache[resolved] = img;
  return img.clone();
}

ui.Image? cachedMapPreview(String game, String map) {
  if (_testLoader != null) return null;
  if (!isL4d2GameName(game) || map.trim().isEmpty) return null;
  final reqKey = _requestKey(game, map);
  return _lookupCachedClone(reqKey);
}

Future<ui.Image?> loadMapPreview(String game, String map) {
  final test = _testLoader;
  if (test != null) {
    return test(game, map);
  }
  if (!isL4d2GameName(game) || map.trim().isEmpty) {
    return Future<ui.Image?>.value(null);
  }

  final reqKey = _requestKey(game, map);
  final cached = _lookupCachedClone(reqKey);
  if (cached != null) {
    return Future<ui.Image?>.value(cached);
  }
  if (_missCache.contains(reqKey)) {
    return Future<ui.Image?>.value(null);
  }

  final completer = Completer<ui.Image?>();
  final existing = _waiters[reqKey];
  if (existing != null) {
    existing.add(completer);
    return completer.future;
  }

  _waiters[reqKey] = <Completer<ui.Image?>>[completer];
  final job = _DecodeJob(reqId: _nextReqId++, reqKey: reqKey, map: map, gen: _cacheGen);
  while (_queue.length >= _maxQueuedJobs) {
    final dropped = _queue.removeFirst();
    _completeWaiters(dropped.reqKey, null);
  }
  _queue.addLast(job);
  unawaited(_pumpWorker());
  return completer.future;
}

void _completeWaiters(String reqKey, ui.Image? cacheOwned) {
  final list = _waiters.remove(reqKey);
  if (list == null) return;
  for (final c in list) {
    if (!c.isCompleted) {
      c.complete(cacheOwned?.clone());
    }
  }
}

Future<SendPort?> _ensureWorker() {
  final port = _workerSendPort;
  if (port != null) return Future<SendPort?>.value(port);
  return _workerSpawnFuture ??= _spawnWorker();
}

Future<SendPort?> _spawnWorker() async {
  final gen = _cacheGen;
  final replyPort = ReceivePort();
  final handshake = Completer<SendPort?>();
  Isolate? iso;
  try {
    iso = await Isolate.spawn<SendPort>(_previewWorkerMain, replyPort.sendPort);
  } on Object {
    replyPort.close();
    _workerSpawnFuture = null;
    return null;
  }

  if (gen != _cacheGen) {
    iso.kill(priority: Isolate.immediate);
    replyPort.close();
    _workerSpawnFuture = null;
    return null;
  }

  _workerIsolate = iso;
  _workerReplyPort = replyPort;

  replyPort.listen(
    (Object? msg) {
      if (msg is SendPort) {
        if (!handshake.isCompleted) {
          _workerSendPort = msg;
          handshake.complete(msg);
        }
        return;
      }
      _onWorkerReply(msg);
    },
    onDone: () {
      if (!handshake.isCompleted) handshake.complete(null);
      if (identical(_workerReplyPort, replyPort)) {
        _resetWorkerRefs();
      }
    },
    onError: (Object _) {
      if (!handshake.isCompleted) handshake.complete(null);
    },
  );

  final sendPort = await handshake.future;
  if (sendPort == null || gen != _cacheGen) {
    if (identical(_workerIsolate, iso)) {
      _disposeWorker();
    }
    return null;
  }
  return sendPort;
}

Future<void> _pumpWorker() async {
  if (_activeJob != null || _queue.isEmpty) return;
  final job = _queue.removeFirst();
  if (job.gen != _cacheGen) {
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }
  _activeJob = job;
  final sendPort = await _ensureWorker();
  if (!identical(_activeJob, job)) {
    return;
  }
  if (sendPort == null || job.gen != _cacheGen) {
    _activeJob = null;
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }
  sendPort.send(('decode', job.reqId, job.map, _l4d2RootOverride));
}

void _onWorkerReply(Object? msg) {
  if (msg is! (int, bool, String?, int, int, TransferableTypedData?)) return;
  final (reqId, hasAssets, resolvedVtfName, width, height, ttd) = msg;
  final job = _activeJob;
  if (job == null || job.reqId != reqId) {
    return;
  }
  _activeJob = null;

  if (job.gen != _cacheGen) {
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }

  _hasLocalL4d2Assets = hasAssets;

  if (resolvedVtfName == null || ttd == null || width <= 0 || height <= 0) {
    if (hasAssets) {
      _recordMiss(job.reqKey);
    }
    _completeWaiters(job.reqKey, null);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }

  final resolvedKey = 'l4d2:$resolvedVtfName';
  final existing = _imageCache.remove(resolvedKey);
  if (existing != null) {
    _imageCache[resolvedKey] = existing;
    _rememberResolved(job.reqKey, resolvedKey);
    _missCache.remove(job.reqKey);
    _completeWaiters(job.reqKey, existing);
    if (_queue.isNotEmpty) unawaited(_pumpWorker());
    return;
  }

  final rgba = ttd.materialize().asUint8List();
  unawaited(
    _finishImageDecode(job, resolvedKey, width, height, rgba),
  );
  if (_queue.isNotEmpty) {
    unawaited(_pumpWorker());
  }
}

Future<void> _finishImageDecode(
  _DecodeJob job,
  String resolvedKey,
  int width,
  int height,
  Uint8List rgba,
) async {
  ui.Image? img;
  try {
    img = await _rgbaToImage(width, height, rgba);
  } on Object {
    if (job.gen == _cacheGen) {
      _completeWaiters(job.reqKey, null);
    }
    return;
  }
  if (job.gen != _cacheGen) {
    img.dispose();
    _completeWaiters(job.reqKey, null);
    return;
  }
  final cached = _putImage(job.reqKey, resolvedKey, img);
  _completeWaiters(job.reqKey, cached);
}

Future<ui.Image> _rgbaToImage(int width, int height, Uint8List rgba) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    c.complete,
  );
  return c.future;
}

void _rememberResolved(String reqKey, String resolvedKey) {
  _reqToResolved.remove(reqKey);
  while (_reqToResolved.length >= _maxReqKeyMap) {
    _reqToResolved.remove(_reqToResolved.keys.first);
  }
  _reqToResolved[reqKey] = resolvedKey;
}

ui.Image _putImage(String reqKey, String resolvedKey, ui.Image img) {
  _missCache.remove(reqKey);
  _rememberResolved(reqKey, resolvedKey);
  final prev = _imageCache.remove(resolvedKey);
  if (prev != null) {
    prev.dispose();
  }
  while (_imageCache.length >= _maxCachedImages) {
    final oldestKey = _imageCache.keys.first;
    final evicted = _imageCache.remove(oldestKey);
    evicted?.dispose();
  }
  _imageCache[resolvedKey] = img;
  return img;
}

void _recordMiss(String reqKey) {
  _missCache.remove(reqKey);
  while (_missCache.length >= _maxCachedMisses) {
    _missCache.remove(_missCache.first);
  }
  _missCache.add(reqKey);
}

void _resetWorkerRefs() {
  _workerIsolate = null;
  _workerReplyPort = null;
  _workerSendPort = null;
  _workerSpawnFuture = null;
}

void _disposeWorker() {
  final iso = _workerIsolate;
  final port = _workerReplyPort;
  _resetWorkerRefs();
  port?.close();
  iso?.kill(priority: Isolate.immediate);
}

void setTestMapPreviewLoader(Future<ui.Image?> Function(String game, String map)? loader) {
  _testLoader = loader;
  clearMapPreviewCache();
}

/// Optional test hook to point the VPK loader at a custom L4D2 directory.
void setL4d2RootForTest(String? dir) {
  _l4d2RootOverride = dir;
  clearMapPreviewCache();
}

void clearMapPreviewCache() {
  _cacheGen++;
  _activeJob = null;
  _queue.clear();
  final pendingKeys = _waiters.keys.toList();
  for (final key in pendingKeys) {
    _completeWaiters(key, null);
  }
  _waiters.clear();
  for (final img in _imageCache.values) {
    img.dispose();
  }
  _imageCache.clear();
  _reqToResolved.clear();
  _missCache.clear();
  _hasLocalL4d2Assets = false;
  _disposeWorker();
}

/// Entrypoint for the persistent background worker isolate: resolves Steam root, builds [L4d2VtfIndex] once,
/// and decodes requested maps with zero cross-isolate index copying.
void _previewWorkerMain(SendPort replyPort) {
  final cmdPort = ReceivePort();
  replyPort.send(cmdPort.sendPort);

  String? activeOverride;
  bool overrideSet = false;
  String? l4d2Root;
  DateTime? lastRootMissAt;
  L4d2VtfIndex? index;
  bool hasAssets = false;

  void resetIndex() {
    l4d2Root = null;
    lastRootMissAt = null;
    index = null;
    hasAssets = false;
  }

  cmdPort.listen((Object? msg) {
    if (msg is! (String, int, String, String?)) return;
    final (op, reqId, map, rootOverride) = msg;
    if (op != 'decode') return;

    if (!overrideSet || rootOverride != activeOverride) {
      overrideSet = true;
      activeOverride = rootOverride;
      resetIndex();
    }

    if (index == null) {
      if (activeOverride != null) {
        l4d2Root = activeOverride!.isEmpty ? null : activeOverride;
      } else {
        final missAt = lastRootMissAt;
        if (missAt != null && DateTime.now().difference(missAt) < _rootRetryTtl) {
          replyPort.send((reqId, false, null, 0, 0, null));
          return;
        }
        l4d2Root = _discoverL4d2RootInWorker();
      }

      if (l4d2Root == null || l4d2Root!.isEmpty) {
        lastRootMissAt = DateTime.now();
        hasAssets = false;
        replyPort.send((reqId, false, null, 0, 0, null));
        return;
      }

      try {
        final built = L4d2VtfIndex.build(l4d2Root!);
        if (built.isEmpty) {
          lastRootMissAt = DateTime.now();
          l4d2Root = null;
          hasAssets = false;
          replyPort.send((reqId, false, null, 0, 0, null));
          return;
        }
        index = built;
        hasAssets = true;
        lastRootMissAt = null;
      } on Object {
        index = null;
        l4d2Root = null;
        hasAssets = false;
        lastRootMissAt = DateTime.now();
        replyPort.send((reqId, false, null, 0, 0, null));
        return;
      }
    }

    final decoded = index!.decodeMapWithKey(map);
    if (decoded == null) {
      replyPort.send((reqId, hasAssets, null, 0, 0, null));
      return;
    }
    final ttd = TransferableTypedData.fromList(<TypedData>[decoded.vtf.rgba]);
    replyPort.send((reqId, hasAssets, decoded.resolvedKey, decoded.vtf.width, decoded.vtf.height, ttd));
  });
}

String? _discoverL4d2RootInWorker() {
  try {
    final steam = SteamLibrary(
      const IoLibFs(),
      registry: Platform.isWindows ? WinRegistry() : const NoRegistry(),
      windows: Platform.isWindows,
      home: Platform.environment['HOME'] ?? '',
    );
    return steam.appInstallDir(550, verifyDir: true);
  } on Object {
    return null;
  }
}
