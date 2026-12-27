/// Desktop implementation of [MapPreviewLoader]: locates local L4D2 via [SteamLibrary], reads VPK/VTF, LRU-caches [ui.Image].
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:rehlsw_core/io.dart' show IoLibFs, WinRegistry;
import 'package:rehlsw_core/rehlsw_core.dart' show DecodedVtf, NoRegistry, SteamLibrary, isL4d2GameName, l4d2VtfCandidates;

import 'vpk_io.dart';

const int _maxCachedImages = 24;
const int _maxCachedMisses = 64;

Future<ui.Image?> Function(String game, String map)? _testLoader;
String? _l4d2RootOverride;
bool _rootSearched = false;
String? _l4d2Root;
Future<L4d2VtfIndex?>? _indexFuture;
L4d2VtfIndex? _index;
int _cacheGen = 0;

final LinkedHashMap<String, ui.Image> _imageCache = LinkedHashMap<String, ui.Image>();
final LinkedHashSet<String> _missCache = LinkedHashSet<String>();
final Map<String, Future<ui.Image?>> _inFlight = <String, Future<ui.Image?>>{};

bool supportsMapPreviewGame(String game) => _testLoader != null || isL4d2GameName(game);

String _cacheKey(String game, String map) {
  final cands = l4d2VtfCandidates(map);
  if (cands.isNotEmpty) return 'l4d2:${cands.first}';
  return '${game.trim().toLowerCase()}:${map.trim().toLowerCase()}';
}

ui.Image? cachedMapPreview(String game, String map) {
  if (_testLoader != null) return null;
  if (!isL4d2GameName(game) || map.trim().isEmpty) return null;
  final key = _cacheKey(game, map);
  final img = _imageCache.remove(key);
  if (img == null) return null;
  _imageCache[key] = img;
  return img.clone();
}

Future<ui.Image?> loadMapPreview(String game, String map) async {
  final test = _testLoader;
  if (test != null) {
    final img = await test(game, map);
    return img;
  }
  if (!isL4d2GameName(game) || map.trim().isEmpty) return null;

  final key = _cacheKey(game, map);
  final cached = _imageCache.remove(key);
  if (cached != null) {
    _imageCache[key] = cached;
    return cached.clone();
  }
  if (_missCache.contains(key)) return null;

  final pending = _inFlight[key];
  if (pending != null) {
    final img = await pending;
    return img?.clone();
  }

  final gen = _cacheGen;
  late final Future<ui.Image?> fut;
  try {
    final img = await (fut = _inFlight[key] = _loadUncached(key, map, gen));
    return img?.clone();
  } finally {
    if (identical(_inFlight[key], fut)) {
      unawaited(_inFlight.remove(key));
    }
  }
}

Future<ui.Image?> _loadUncached(String key, String map, int gen) async {
  final idx = await _ensureIndex(gen);
  if (gen != _cacheGen || idx == null || idx.isEmpty) {
    return null;
  }
  final decoded = await Isolate.run<DecodedVtf?>(() => idx.decodeMap(map));
  if (gen != _cacheGen) return null;
  if (decoded == null) {
    _recordMiss(key);
    return null;
  }
  final img = await _rgbaToImage(decoded);
  if (gen != _cacheGen) {
    img.dispose();
    return null;
  }
  _putImage(key, img);
  return img;
}

Future<L4d2VtfIndex?> _ensureIndex(int gen) {
  final ready = _index;
  if (ready != null) return Future<L4d2VtfIndex?>.value(ready);
  return _indexFuture ??= _buildIndex(gen);
}

Future<L4d2VtfIndex?> _buildIndex(int gen) async {
  final root = _resolveL4d2Root();
  if (root == null || root.isEmpty) return null;
  final built = await Isolate.run<L4d2VtfIndex>(() => L4d2VtfIndex.build(root));
  if (gen != _cacheGen) return null;
  _index = built;
  return built;
}

String? _resolveL4d2Root() {
  if (_l4d2RootOverride != null) return _l4d2RootOverride;
  if (_rootSearched) return _l4d2Root;
  _rootSearched = true;
  try {
    final steam = SteamLibrary(
      const IoLibFs(),
      registry: Platform.isWindows ? WinRegistry() : const NoRegistry(),
      windows: Platform.isWindows,
      home: Platform.environment['HOME'] ?? '',
    );
    _l4d2Root = steam.appInstallDir(550);
  } on Object {
    _l4d2Root = null;
  }
  return _l4d2Root;
}

Future<ui.Image> _rgbaToImage(DecodedVtf vtf) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    vtf.rgba,
    vtf.width,
    vtf.height,
    ui.PixelFormat.rgba8888,
    c.complete,
  );
  return c.future;
}

void _putImage(String key, ui.Image img) {
  _missCache.remove(key);
  final prev = _imageCache.remove(key);
  prev?.dispose();
  while (_imageCache.length >= _maxCachedImages) {
    final oldestKey = _imageCache.keys.first;
    final evicted = _imageCache.remove(oldestKey);
    evicted?.dispose();
  }
  _imageCache[key] = img;
}

void _recordMiss(String key) {
  _missCache.remove(key);
  while (_missCache.length >= _maxCachedMisses) {
    _missCache.remove(_missCache.first);
  }
  _missCache.add(key);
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
  for (final img in _imageCache.values) {
    img.dispose();
  }
  _imageCache.clear();
  _missCache.clear();
  _inFlight.clear();
  _index = null;
  _indexFuture = null;
  _rootSearched = false;
  _l4d2Root = null;
}
