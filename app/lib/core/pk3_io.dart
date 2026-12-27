/// Fast, memory-safe `.pk3` and `.iwd` ZIP central-directory scanner and Battlefield 2 loose mapshot index.
/// Reads only the ZIP Central Directory and inflates individual requested entries under a hard 8 MB byte cap.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const int _zipCdSig = 0x02014B50;
const int _zipLocalSig = 0x04034B50;

/// Strict compressed and uncompressed entry size cap (8 MB) to guard against zip bombs.
const int pk3MaxEntryBytes = 8 * 1024 * 1024;
const int _maxCdBytes = 16 * 1024 * 1024;
const int _maxCdEntries = 100000;
const int _maxArchivesPerGame = 512;
const int _maxIndexedEntries = 8192;
const int _maxSourcesPerKey = 8;
const int _maxAutoModSubdirs = 16;

/// Supported file formats inside `.pk3`, `.iwd`, and loose preview directories.
enum Pk3AssetFormat { jpg, png, tga, dds, iwi }

/// One indexed preview asset source (either loose on disk or an entry inside a ZIP `.pk3`/`.iwd`).
abstract final class Pk3AssetSource {
  Pk3AssetFormat get format;
  String get sourceKind;
  String get entryDesc;
  Uint8List? read({int maxBytes = pk3MaxEntryBytes});
}

String _pk3BaseName(String path) {
  final norm = path.replaceAll(r'\', '/');
  final idx = norm.lastIndexOf('/');
  return idx >= 0 ? norm.substring(idx + 1) : norm;
}

final class _LoosePk3Source implements Pk3AssetSource {
  const _LoosePk3Source(this.path, this.format);

  final String path;
  @override
  final Pk3AssetFormat format;

  @override
  String get sourceKind => 'loose';

  @override
  String get entryDesc => _pk3BaseName(path);

  @override
  Uint8List? read({int maxBytes = pk3MaxEntryBytes}) {
    RandomAccessFile? raf;
    try {
      raf = File(path).openSync();
      final len = raf.lengthSync();
      if (len <= 0 || len > maxBytes) return null;
      final bytes = raf.readSync(len);
      return bytes.length == len ? bytes : null;
    } on FileSystemException {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } on FileSystemException {
        // ignore close failure
      }
    }
  }
}

final class _ZipEntrySource implements Pk3AssetSource {
  const _ZipEntrySource({
    required this.archivePath,
    required this.localHeaderOffset,
    required this.compressionMethod,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.format,
  });

  final String archivePath;
  final int localHeaderOffset;
  final int compressionMethod;
  final int compressedSize;
  final int uncompressedSize;
  @override
  final Pk3AssetFormat format;

  @override
  String get sourceKind => archivePath.toLowerCase().endsWith('.iwd') ? 'iwd' : 'pk3';

  @override
  String get entryDesc => _pk3BaseName(archivePath);

  @override
  Uint8List? read({int maxBytes = pk3MaxEntryBytes}) {
    if (compressedSize <= 0 ||
        compressedSize > maxBytes ||
        uncompressedSize <= 0 ||
        uncompressedSize > maxBytes) {
      return null;
    }
    RandomAccessFile? raf;
    try {
      raf = File(archivePath).openSync();
      final fileLen = raf.lengthSync();
      if (localHeaderOffset < 0 || localHeaderOffset + 30 > fileLen) return null;
      raf.setPositionSync(localHeaderOffset);
      final lfh = raf.readSync(30);
      if (lfh.length < 30 || _u32le(lfh, 0) != _zipLocalSig) return null;
      final nameLen = _u16le(lfh, 26);
      final extraLen = _u16le(lfh, 28);
      final dataOff = localHeaderOffset + 30 + nameLen + extraLen;
      if (dataOff < 0 || dataOff + compressedSize > fileLen) return null;
      raf.setPositionSync(dataOff);
      final raw = raf.readSync(compressedSize);
      if (raw.length != compressedSize) return null;

      if (compressionMethod == 0) {
        if (raw.length != uncompressedSize) return null;
        return raw;
      }
      if (compressionMethod == 8) {
        return _inflateRawBounded(raw, maxBytes);
      }
      return null;
    } on FileSystemException {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } on FileSystemException {
        // ignore close failure
      }
    }
  }
}

class _OverflowException implements Exception {
  const _OverflowException();
}

final class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink(this.maxBytes);

  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int _total = 0;

  @override
  void add(List<int> data) {
    if (data.isEmpty) return;
    _total += data.length;
    if (_total > maxBytes) {
      throw const _OverflowException();
    }
    _builder.add(data);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _builder.takeBytes();
}

/// Inflates raw deflate bytes in 16 KB chunks, aborting immediately if output exceeds [maxBytes].
Uint8List? _inflateRawBounded(Uint8List compressed, int maxBytes) {
  final sink = _BoundedBytesSink(maxBytes);
  final conv = ZLibDecoder(raw: true).startChunkedConversion(sink);
  try {
    for (var pos = 0; pos < compressed.length; pos += 16384) {
      final end = math.min(pos + 16384, compressed.length);
      conv.addSlice(compressed, pos, end, false);
    }
    conv.close();
    final out = sink.takeBytes();
    return out.isEmpty ? null : out;
  } on _OverflowException {
    return null;
  } on Object {
    return null;
  }
}

int _u16le(Uint8List b, int o) => b[o] | (b[o + 1] << 8);

int _u32le(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

String _baseNameOf(String path) {
  final slash = path.lastIndexOf('/');
  final bslash = path.lastIndexOf(r'\');
  final cut = slash > bslash ? slash : bslash;
  return cut >= 0 ? path.substring(cut + 1) : path;
}

String? _findChildDir(String parent, String targetName) {
  final direct = '$parent${Platform.pathSeparator}$targetName';
  if (Directory(direct).existsSync()) return direct;
  final want = targetName.toLowerCase();
  try {
    for (final entity in Directory(parent).listSync(followLinks: false)) {
      if (entity is Directory && _baseNameOf(entity.path).toLowerCase() == want) {
        return entity.path;
      }
    }
  } on FileSystemException {
    // ignore unreadable directory
  }
  return null;
}

String? _findNestedDir(String base, List<String> segments) {
  var cur = base;
  for (final seg in segments) {
    final next = _findChildDir(cur, seg);
    if (next == null) return null;
    cur = next;
  }
  return cur;
}

Pk3AssetFormat? _formatForExt(String ext, {required bool iwdMode}) {
  if (iwdMode) {
    return switch (ext) {
      'iwi' => Pk3AssetFormat.iwi,
      'jpg' || 'jpeg' => Pk3AssetFormat.jpg,
      'tga' => Pk3AssetFormat.tga,
      'dds' => Pk3AssetFormat.dds,
      'png' => Pk3AssetFormat.png,
      _ => null,
    };
  }
  return switch (ext) {
    'jpg' || 'jpeg' => Pk3AssetFormat.jpg,
    'tga' => Pk3AssetFormat.tga,
    'png' => Pk3AssetFormat.png,
    'dds' => Pk3AssetFormat.dds,
    _ => null,
  };
}

/// Lightweight index of map levelshots inside `.pk3` / `.iwd` ZIP archives and loose directories.
class Pk3LevelshotIndex {
  Pk3LevelshotIndex._(this._entries, this._prefixes, this._iwdMode, this._tryCcSuffix);

  final Map<String, List<Pk3AssetSource>> _entries;
  final List<String> _prefixes;
  final bool _iwdMode;
  final bool _tryCcSuffix;

  bool get isEmpty => _entries.isEmpty;
  int get length => _entries.length;

  /// Scans [roots] for `.pk3` or `.iwd` archives and loose files matching [prefixes].
  static Pk3LevelshotIndex build(
    List<String> roots, {
    required List<String> subdirs,
    List<String> prefixes = const <String>['levelshots'],
    bool iwdMode = false,
    bool tryCcSuffix = false,
    int maxEntryBytes = pk3MaxEntryBytes,
  }) {
    final entries = <String, List<Pk3AssetSource>>{};
    final archiveExt = iwdMode ? '.iwd' : '.pk3';
    final normPrefixes = iwdMode
        ? const <String>['images', 'levelshots']
        : <String>[for (final p in prefixes) p.toLowerCase()];

    var totalSources = 0;
    var scannedArchives = 0;
    final seenDirs = <String>{};

    bool addSource(String key, Pk3AssetSource src) {
      if (totalSources >= _maxIndexedEntries) return false;
      final list = entries[key];
      if (list != null) {
        if (list.length >= _maxSourcesPerKey) return true;
        list.add(src);
      } else {
        entries[key] = <Pk3AssetSource>[src];
      }
      totalSources++;
      return true;
    }

    void scanContentDir(String contentDir) {
      final normDir = contentDir.replaceAll(r'\', '/').toLowerCase();
      if (!seenDirs.add(normDir)) return;
      if (!Directory(contentDir).existsSync()) return;

      // Loose files take highest priority over archives.
      for (final prefix in normPrefixes) {
        final looseDir = _findChildDir(contentDir, prefix);
        if (looseDir != null) {
          _indexLoosePrefixDir(looseDir, prefix, iwdMode: iwdMode, addSource: addSource);
        }
      }

      if (totalSources >= _maxIndexedEntries || scannedArchives >= _maxArchivesPerGame) {
        return;
      }

      // Collect archives in this directory; id Tech 3 loads higher-sorted archive names over lower ones.
      final archives = <String>[];
      try {
        for (final entity in Directory(contentDir).listSync(followLinks: false)) {
          if (entity is! File) continue;
          final name = _baseNameOf(entity.path).toLowerCase();
          if (name.endsWith(archiveExt)) {
            archives.add(entity.path);
          }
        }
      } on FileSystemException {
        return;
      }
      archives.sort((a, b) => _baseNameOf(b).toLowerCase().compareTo(_baseNameOf(a).toLowerCase()));
      for (final archivePath in archives) {
        if (scannedArchives >= _maxArchivesPerGame || totalSources >= _maxIndexedEntries) {
          break;
        }
        scannedArchives++;
        _indexZipCentralDir(
          archivePath,
          prefixes: normPrefixes,
          iwdMode: iwdMode,
          maxEntryBytes: maxEntryBytes,
          addSource: addSource,
        );
      }
    }

    for (final root in roots) {
      if (root.isEmpty || !Directory(root).existsSync()) continue;
      for (final sub in subdirs) {
        final segs = sub.split('/').where((s) => s.isNotEmpty).toList();
        final resolved = segs.isEmpty ? root : _findNestedDir(root, segs);
        if (resolved != null) {
          scanContentDir(resolved);
        }
      }
      // Also support roots pointing directly at a mod folder (e.g. `baseq3` or `main`).
      scanContentDir(root);

      // Scan additional immediate mod subdirectories (e.g. `etpro`, `mods/*`) up to cap.
      var extraMods = 0;
      try {
        for (final entity in Directory(root).listSync(followLinks: false)) {
          if (extraMods >= _maxAutoModSubdirs || totalSources >= _maxIndexedEntries) break;
          if (entity is! Directory) continue;
          final name = _baseNameOf(entity.path).toLowerCase();
          if (name == 'mods') {
            for (final mod in entity.listSync(followLinks: false)) {
              if (extraMods >= _maxAutoModSubdirs) break;
              if (mod is Directory) {
                extraMods++;
                scanContentDir(mod.path);
              }
            }
          } else {
            extraMods++;
            scanContentDir(entity.path);
          }
        }
      } on FileSystemException {
        // ignore unreadable root
      }
    }

    return Pk3LevelshotIndex._(entries, normPrefixes, iwdMode, tryCcSuffix);
  }

  /// Returns matching candidate sources for normalized [mapName] in priority order.
  List<(String key, Pk3AssetSource source)> candidatesFor(String mapName) {
    final norm = mapName.trim().toLowerCase();
    if (norm.isEmpty) return const <(String, Pk3AssetSource)>[];

    final keys = <String>[];
    if (_iwdMode) {
      keys.add('images/loadscreen_$norm');
      keys.add('levelshots/$norm');
    } else {
      for (final p in _prefixes) {
        keys.add('$p/$norm');
        if (_tryCcSuffix) {
          keys.add('$p/${norm}_cc');
        }
      }
    }

    final out = <(String, Pk3AssetSource)>[];
    for (final k in keys) {
      final list = _entries[k];
      if (list == null) continue;
      for (final src in list) {
        out.add((k, src));
      }
    }
    return out;
  }
}

void _indexLoosePrefixDir(
  String dirPath,
  String prefix, {
  required bool iwdMode,
  required bool Function(String key, Pk3AssetSource src) addSource,
}) {
  try {
    for (final entity in Directory(dirPath).listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = _baseNameOf(entity.path).toLowerCase();
      final dot = name.lastIndexOf('.');
      if (dot <= 0 || dot >= name.length - 1) continue;
      final stem = name.substring(0, dot);
      final ext = name.substring(dot + 1);
      if (iwdMode && prefix == 'images' && !stem.startsWith('loadscreen_')) continue;
      final fmt = _formatForExt(ext, iwdMode: iwdMode);
      if (fmt == null) continue;
      if (!addSource('$prefix/$stem', _LoosePk3Source(entity.path, fmt))) return;
    }
  } on FileSystemException {
    // ignore unreadable directory
  }
}

/// Scans ONLY the Central Directory of a ZIP (`.pk3` / `.iwd`) file and indexes matching entries.
void _indexZipCentralDir(
  String archivePath, {
  required List<String> prefixes,
  required bool iwdMode,
  required int maxEntryBytes,
  required bool Function(String key, Pk3AssetSource src) addSource,
}) {
  RandomAccessFile? raf;
  try {
    raf = File(archivePath).openSync();
    final fileLen = raf.lengthSync();
    if (fileLen < 22) return;

    // Fast path: check last 4 KB first, then full 65557-byte max EOCD+comment window.
    Uint8List? tail;
    int eocdInTail = -1;
    for (final probeLen in <int>[math.min(fileLen, 4096), math.min(fileLen, 65557)]) {
      raf.setPositionSync(fileLen - probeLen);
      final buf = raf.readSync(probeLen);
      final idx = _findEocdOffset(buf);
      if (idx >= 0) {
        tail = buf;
        eocdInTail = idx;
        break;
      }
      if (probeLen >= fileLen) break;
    }
    if (tail == null || eocdInTail < 0) return;

    final diskNum = _u16le(tail, eocdInTail + 4);
    final cdDisk = _u16le(tail, eocdInTail + 6);
    if (diskNum != 0 || cdDisk != 0) return;

    final cdEntries = _u16le(tail, eocdInTail + 10);
    final cdSize = _u32le(tail, eocdInTail + 12);
    final cdOffset = _u32le(tail, eocdInTail + 16);
    if (cdEntries <= 0 ||
        cdEntries > _maxCdEntries ||
        cdSize <= 0 ||
        cdSize > _maxCdBytes ||
        cdOffset < 0 ||
        cdOffset + cdSize > fileLen) {
      return;
    }

    raf.setPositionSync(cdOffset);
    final cd = raf.readSync(cdSize);
    if (cd.length != cdSize) return;

    var pos = 0;
    for (var i = 0; i < cdEntries && pos + 46 <= cd.length; i++) {
      if (_u32le(cd, pos) != _zipCdSig) break;
      final method = _u16le(cd, pos + 10);
      final compSize = _u32le(cd, pos + 20);
      final uncompSize = _u32le(cd, pos + 24);
      final nameLen = _u16le(cd, pos + 28);
      final extraLen = _u16le(cd, pos + 30);
      final commentLen = _u16le(cd, pos + 32);
      final localOff = _u32le(cd, pos + 42);
      final nextPos = pos + 46 + nameLen + extraLen + commentLen;
      if (nextPos > cd.length) break;

      if ((method == 0 || method == 8) &&
          nameLen > 0 &&
          compSize > 0 &&
          compSize <= maxEntryBytes &&
          uncompSize > 0 &&
          uncompSize <= maxEntryBytes) {
        final rawName = utf8.decode(Uint8List.sublistView(cd, pos + 46, pos + 46 + nameLen), allowMalformed: true);
        final parsed = _matchArchiveEntryName(rawName, prefixes: prefixes, iwdMode: iwdMode);
        if (parsed != null) {
          final ok = addSource(
            parsed.$1,
            _ZipEntrySource(
              archivePath: archivePath,
              localHeaderOffset: localOff,
              compressionMethod: method,
              compressedSize: compSize,
              uncompressedSize: uncompSize,
              format: parsed.$2,
            ),
          );
          if (!ok) return;
        }
      }
      pos = nextPos;
    }
  } on FileSystemException {
    // ignore unreadable archive
  } finally {
    try {
      raf?.closeSync();
    } on FileSystemException {
      // ignore close failure
    }
  }
}

int _findEocdOffset(Uint8List tail) {
  for (var i = tail.length - 22; i >= 0; i--) {
    if (tail[i] == 0x50 &&
        tail[i + 1] == 0x4B &&
        tail[i + 2] == 0x05 &&
        tail[i + 3] == 0x06) {
      final commentLen = _u16le(tail, i + 20);
      if (i + 22 + commentLen == tail.length) {
        return i;
      }
    }
  }
  return -1;
}

(String key, Pk3AssetFormat fmt)? _matchArchiveEntryName(
  String rawName, {
  required List<String> prefixes,
  required bool iwdMode,
}) {
  var name = rawName.replaceAll(r'\', '/').toLowerCase();
  while (name.startsWith('/')) {
    name = name.substring(1);
  }
  final slash = name.indexOf('/');
  if (slash <= 0 || slash >= name.length - 1) return null;
  final dir = name.substring(0, slash);
  if (!prefixes.contains(dir)) return null;
  final rest = name.substring(slash + 1);
  // Ignore nested subdirectories under levelshots/ or images/.
  if (rest.contains('/')) return null;
  final dot = rest.lastIndexOf('.');
  if (dot <= 0 || dot >= rest.length - 1) return null;
  final stem = rest.substring(0, dot);
  final ext = rest.substring(dot + 1);
  if (iwdMode && dir == 'images' && !stem.startsWith('loadscreen_')) return null;
  final fmt = _formatForExt(ext, iwdMode: iwdMode);
  if (fmt == null) return null;
  return ('$dir/$stem', fmt);
}

/// Loose mapshot index for Battlefield 2 / 2142 (`mods/<mod>/Levels/<map>/info/loadmap.png`).
class Bf2LevelshotIndex {
  Bf2LevelshotIndex._(this._entries);

  final Map<String, List<String>> _entries;

  bool get isEmpty => _entries.isEmpty;
  int get length => _entries.length;

  static Bf2LevelshotIndex build(List<String> roots, {required List<String> preferredModSubdirs}) {
    final entries = <String, List<String>>{};
    final seenModDirs = <String>{};

    void add(String mapKey, String filePath) {
      final list = entries[mapKey];
      if (list != null) {
        if (list.length < _maxSourcesPerKey) list.add(filePath);
      } else {
        entries[mapKey] = <String>[filePath];
      }
    }

    void scanModDir(String modDir) {
      final norm = modDir.replaceAll(r'\', '/').toLowerCase();
      if (!seenModDirs.add(norm)) return;
      final levelsDir = _findChildDir(modDir, 'Levels');
      if (levelsDir == null) return;
      try {
        for (final level in Directory(levelsDir).listSync(followLinks: false)) {
          if (level is! Directory) continue;
          final mapKey = _baseNameOf(level.path).toLowerCase();
          if (mapKey.isEmpty) continue;
          final infoDir = _findChildDir(level.path, 'info');
          if (infoDir == null) continue;
          for (final file in Directory(infoDir).listSync(followLinks: false)) {
            if (file is! File) continue;
            final fn = _baseNameOf(file.path).toLowerCase();
            if (fn == 'loadmap.png') {
              add(mapKey, file.path);
              break;
            }
          }
        }
      } on FileSystemException {
        // ignore unreadable levels folder
      }
    }

    for (final root in roots) {
      if (root.isEmpty || !Directory(root).existsSync()) continue;
      for (final sub in preferredModSubdirs) {
        final segs = sub.split('/').where((s) => s.isNotEmpty).toList();
        final resolved = segs.isEmpty ? root : _findNestedDir(root, segs);
        if (resolved != null) scanModDir(resolved);
      }
      final modsDir = _findChildDir(root, 'mods');
      if (modsDir != null) {
        try {
          for (final mod in Directory(modsDir).listSync(followLinks: false)) {
            if (mod is Directory) scanModDir(mod.path);
          }
        } on FileSystemException {
          // ignore
        }
      }
      scanModDir(root);
    }

    return Bf2LevelshotIndex._(entries);
  }

  /// Reads raw PNG bytes for [mapName], or null when unavailable or oversized.
  Uint8List? readPng(String mapName) {
    final paths = _entries[mapName.trim().toLowerCase()];
    if (paths == null) return null;
    for (final p in paths) {
      final bytes = _LoosePk3Source(p, Pk3AssetFormat.png).read();
      if (bytes != null && bytes.isNotEmpty) return bytes;
    }
    return null;
  }
}
