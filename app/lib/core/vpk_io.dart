/// Desktop VPK v1/v2 reader and lazy Source / Source 2 map preview asset indexes.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show DecodedVtf, decodeVtf, l4d2VtfCandidates;

const int _vpkSignature = 0x55AA1234;
const int _vpkInlineArchive = 0x7FFF;
const int _vpkTerminator = 0xFFFF;
const int _maxVpkAssetBytes = 8 * 1024 * 1024;
const int _maxTreeBytes = 32 * 1024 * 1024;
const int _maxAddonVpks = 200;
const int _maxIndexedEntries = 8192;
const int _maxSourcesPerKey = 8;

/// Mount priority order matching Left 4 Dead 2's `gameinfo.txt` (highest priority first).
const List<String> l4d2VpkSubdirs = <String>[
  'update',
  'left4dead2_dlc3',
  'left4dead2_dlc2',
  'left4dead2_dlc1',
  'left4dead2',
];

final RegExp _vpkChunkSuffixRx = RegExp(r'_\d{3}\.vpk$', caseSensitive: false);

/// One readable map preview asset source (either loose on disk or inside a VPK v1/v2 archive).
abstract final class VpkAssetSource {
  String get ext;
  String get sourceKind;
  String get entryDesc;
  Uint8List? read();
}

final class _LooseVpkAssetSource implements VpkAssetSource {
  const _LooseVpkAssetSource(this.path, this.ext);

  final String path;
  @override
  final String ext;

  @override
  String get sourceKind => 'loose';

  @override
  String get entryDesc => _baseNameOf(path);

  @override
  Uint8List? read() {
    RandomAccessFile? raf;
    try {
      raf = File(path).openSync();
      final len = raf.lengthSync();
      if (len <= 0 || len > _maxVpkAssetBytes) return null;
      final out = raf.readSync(len);
      return out.isEmpty ? null : out;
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

final class _ArchiveVpkAssetSource implements VpkAssetSource {
  const _ArchiveVpkAssetSource({
    required this.ext,
    required this.dirPath,
    required this.dirVpkPath,
    required this.archivePrefix,
    required this.archiveIndex,
    required this.entryOffset,
    required this.entryLength,
    required this.dataStart,
    required this.dataEnd,
    required this.preloadOffset,
    required this.preloadLength,
  });

  @override
  final String ext;
  final String dirPath;
  final String dirVpkPath;

  @override
  String get sourceKind => 'vpk';

  @override
  String get entryDesc => _baseNameOf(dirVpkPath);
  final String archivePrefix;
  final int archiveIndex;
  final int entryOffset;
  final int entryLength;
  final int dataStart;
  final int dataEnd;
  final int preloadOffset;
  final int preloadLength;

  @override
  Uint8List? read() {
    final total = preloadLength + entryLength;
    if (total <= 0 || total > _maxVpkAssetBytes) return null;

    Uint8List? preload;
    RandomAccessFile? dirRaf;
    RandomAccessFile? extRaf;
    try {
      if (preloadLength > 0) {
        dirRaf = File(dirVpkPath).openSync();
        final dirLen = dirRaf.lengthSync();
        if (preloadOffset < 0 || preloadOffset + preloadLength > dirLen) return null;
        dirRaf.setPositionSync(preloadOffset);
        preload = dirRaf.readSync(preloadLength);
        if (preload.length != preloadLength) return null;
      }
      if (entryLength == 0) {
        return preload;
      }

      Uint8List body;
      if (archiveIndex == _vpkInlineArchive) {
        dirRaf ??= File(dirVpkPath).openSync();
        final dirLen = dirRaf.lengthSync();
        final bound = math.min(dirLen, dataEnd);
        final offset = dataStart + entryOffset;
        if (offset < dataStart || offset + entryLength > bound) return null;
        dirRaf.setPositionSync(offset);
        body = dirRaf.readSync(entryLength);
      } else {
        if (archivePrefix.isEmpty) return null;
        final suffix = archiveIndex.toString().padLeft(3, '0');
        final fileName = '${archivePrefix}_$suffix.vpk';
        final archivePath = _findChildFile(dirPath, fileName);
        if (archivePath == null) return null;
        extRaf = File(archivePath).openSync();
        final fileLen = extRaf.lengthSync();
        if (entryOffset < 0 || entryOffset + entryLength > fileLen) return null;
        extRaf.setPositionSync(entryOffset);
        body = extRaf.readSync(entryLength);
      }
      if (body.length != entryLength) return null;
      if (preload == null || preload.isEmpty) return body;
      final out = Uint8List(total);
      out.setRange(0, preload.length, preload);
      out.setRange(preload.length, total, body);
      return out;
    } on FileSystemException {
      return null;
    } finally {
      try {
        dirRaf?.closeSync();
      } on FileSystemException {
        // ignore close failure
      }
      try {
        extRaf?.closeSync();
      } on FileSystemException {
        // ignore close failure
      }
    }
  }
}

/// Directory + extension target for [VpkAssetIndex].
class VpkAssetTarget {
  const VpkAssetTarget({
    required this.dir,
    required this.ext,
    this.keyPrefix = '',
  });

  /// Normalized forward-slash directory path inside the VPK or loose tree (e.g. `materials/overviews`).
  final String dir;

  /// Lowercase extension without leading dot (e.g. `vtf`, `vtex_c`, `png`).
  final String ext;

  /// Optional prefix prepended to the indexed stem key (e.g. `360p/` or `overviews/`).
  final String keyPrefix;
}

/// General lightweight index of map preview assets across loose directories and VPK v1/v2 archives.
class VpkAssetIndex {
  VpkAssetIndex._(this._entries);

  final Map<String, List<VpkAssetSource>> _entries;

  bool get isEmpty => _entries.isEmpty;
  int get length => _entries.length;

  /// Returns all indexed sources for [key] in mount priority order.
  List<VpkAssetSource> sourcesFor(String key) => _entries[key] ?? const <VpkAssetSource>[];

  /// Scans [roots] and builds an index for all [targets] without loading archive payloads into memory.
  static VpkAssetIndex build(
    List<String> roots, {
    required List<String> subdirs,
    required List<VpkAssetTarget> targets,
    List<String> vpkFiles = const <String>[],
    bool scanAddons = false,
    bool scanCustom = false,
    bool scanDownload = false,
    String addonsSubdir = '',
  }) {
    final entries = <String, List<VpkAssetSource>>{};
    final compiled = <_CompiledTarget>[
      for (final t in targets) _CompiledTarget.from(t),
    ];
    if (compiled.isEmpty) return VpkAssetIndex._(entries);

    var totalSources = 0;
    final seenContentDirs = <String>{};

    bool addSource(String key, VpkAssetSource src) {
      if (totalSources >= _maxIndexedEntries) return false;
      final list = entries[key];
      if (list != null) {
        if (list.length >= _maxSourcesPerKey) return true;
        list.add(src);
      } else {
        entries[key] = <VpkAssetSource>[src];
      }
      totalSources++;
      return true;
    }

    void indexLooseForBase(String baseDir) {
      for (final ct in compiled) {
        if (totalSources >= _maxIndexedEntries) return;
        final dirPath = _findNestedDir(baseDir, ct.dirSegments);
        if (dirPath == null) continue;
        _indexLooseDirForTarget(dirPath, ct, addSource);
      }
    }

    void scanContentDir(String contentDir, {required bool allowAddons}) {
      final norm = contentDir.replaceAll(r'\', '/').toLowerCase();
      if (!seenContentDirs.add(norm)) return;
      if (!Directory(contentDir).existsSync()) return;

      // Custom mods and downloaded server assets take priority over base VPKs.
      if (scanCustom) {
        final customDir = _findChildDir(contentDir, 'custom');
        if (customDir != null) {
          var customVpks = 0;
          try {
            final children = Directory(customDir).listSync(followLinks: false);
            children.sort((a, b) => _baseNameOf(a.path).toLowerCase().compareTo(_baseNameOf(b.path).toLowerCase()));
            for (final entity in children) {
              if (totalSources >= _maxIndexedEntries) break;
              if (entity is Directory) {
                indexLooseForBase(entity.path);
              } else if (entity is File && customVpks < _maxAddonVpks) {
                final name = _baseNameOf(entity.path).toLowerCase();
                if (name.endsWith('.vpk') && !_vpkChunkSuffixRx.hasMatch(name)) {
                  customVpks++;
                  _indexVpkTargets(customDir, entity.path, compiled, addSource);
                }
              }
            }
          } on FileSystemException {
            // ignore unreadable custom dir
          }
        }
      }

      if (scanDownload) {
        final dlDir = _findChildDir(contentDir, 'download');
        if (dlDir != null) {
          indexLooseForBase(dlDir);
        }
      }

      indexLooseForBase(contentDir);

      for (final vpkName in vpkFiles) {
        if (totalSources >= _maxIndexedEntries) break;
        final vpkPath = _findChildFile(contentDir, vpkName);
        if (vpkPath != null) {
          _indexVpkTargets(contentDir, vpkPath, compiled, addSource);
        }
      }

      if (allowAddons && scanAddons && totalSources < _maxIndexedEntries) {
        final addonsDir = _findChildDir(contentDir, 'addons');
        if (addonsDir != null) {
          var addonCount = 0;
          addonCount = _indexAddonVpkDirTargets(addonsDir, compiled, addSource, addonCount);
          final workshopDir = _findChildDir(addonsDir, 'workshop');
          if (workshopDir != null && addonCount < _maxAddonVpks) {
            _indexAddonVpkDirTargets(workshopDir, compiled, addSource, addonCount);
          }
        }
      }
    }

    for (final root in roots) {
      if (root.isEmpty || !Directory(root).existsSync()) continue;
      for (final sub in subdirs) {
        final segs = sub.split('/').where((s) => s.isNotEmpty).toList();
        final subDir = segs.isEmpty ? root : _findNestedDir(root, segs);
        if (subDir == null) continue;
        final allowAddons = addonsSubdir.isEmpty || sub.toLowerCase() == addonsSubdir.toLowerCase();
        scanContentDir(subDir, allowAddons: allowAddons);
      }
      // Also allow a root that already points directly to the game's content subdir (e.g. `dod/` or `game/csgo/`).
      scanContentDir(root, allowAddons: true);
    }

    return VpkAssetIndex._(entries);
  }
}

/// Lightweight index of `materials/vgui/maps/*.vtf` across loose files, `pak01_dir.vpk`, and addon VPKs for L4D2.
class L4d2VtfIndex {
  L4d2VtfIndex._(this._inner);

  final VpkAssetIndex _inner;

  bool get isEmpty => _inner.isEmpty;
  int get length => _inner.length;

  /// Scans [l4d2Root] once and builds an index of all map preview VTFs without loading archive bodies or preload bytes.
  static L4d2VtfIndex build(String l4d2Root) {
    if (l4d2Root.isEmpty || !Directory(l4d2Root).existsSync()) {
      return L4d2VtfIndex._(VpkAssetIndex._(const <String, List<VpkAssetSource>>{}));
    }
    final inner = VpkAssetIndex.build(
      <String>[l4d2Root],
      subdirs: l4d2VpkSubdirs,
      targets: const <VpkAssetTarget>[
        VpkAssetTarget(dir: 'materials/vgui/maps', ext: 'vtf'),
      ],
      vpkFiles: const <String>['pak01_dir.vpk'],
      scanAddons: true,
      addonsSubdir: 'left4dead2',
    );
    return L4d2VtfIndex._(inner);
  }

  /// Reads raw VTF bytes for [mapName] using [l4d2VtfCandidates] fallback order.
  Uint8List? readVtfBytes(String mapName) {
    for (final candidate in l4d2VtfCandidates(mapName)) {
      for (final src in _inner.sourcesFor(candidate)) {
        final bytes = src.read();
        if (bytes != null && bytes.isNotEmpty) return bytes;
      }
    }
    return null;
  }

  /// Reads and decodes the map preview VTF for [mapName] into RGBA8888, returning both the resolved VTF key and image.
  /// Falls through lower-priority sources if a higher-priority file or archive is corrupt or unreadable.
  ({String resolvedKey, DecodedVtf vtf})? decodeMapWithKey(String mapName) {
    for (final candidate in l4d2VtfCandidates(mapName)) {
      for (final src in _inner.sourcesFor(candidate)) {
        final bytes = src.read();
        if (bytes == null || bytes.isEmpty) continue;
        final decoded = decodeVtf(bytes);
        if (decoded != null) {
          return (resolvedKey: candidate, vtf: decoded);
        }
      }
    }
    return null;
  }

  /// Reads and decodes the map preview VTF for [mapName] into RGBA8888.
  DecodedVtf? decodeMap(String mapName) => decodeMapWithKey(mapName)?.vtf;
}

final class _CompiledTarget {
  _CompiledTarget({
    required this.dirBytes,
    required this.dirSegments,
    required this.extBytes,
    required this.ext,
    required this.dotExt,
    required this.keyPrefix,
  });

  factory _CompiledTarget.from(VpkAssetTarget t) {
    var d = t.dir.trim().replaceAll(r'\', '/').toLowerCase();
    while (d.startsWith('/')) {
      d = d.substring(1);
    }
    while (d.endsWith('/')) {
      d = d.substring(0, d.length - 1);
    }
    final e = t.ext.trim().toLowerCase();
    return _CompiledTarget(
      dirBytes: Uint8List.fromList(d.codeUnits),
      dirSegments: d.split('/').where((s) => s.isNotEmpty).toList(),
      extBytes: Uint8List.fromList(e.codeUnits),
      ext: e,
      dotExt: '.$e',
      keyPrefix: t.keyPrefix.toLowerCase(),
    );
  }

  final Uint8List dirBytes;
  final List<String> dirSegments;
  final Uint8List extBytes;
  final String ext;
  final String dotExt;
  final String keyPrefix;

  bool matchesExt(Uint8List buf, int start, int end) {
    if (end - start != extBytes.length) return false;
    for (var i = 0; i < extBytes.length; i++) {
      if (_asciiLower(buf[start + i]) != extBytes[i]) return false;
    }
    return true;
  }

  bool matchesDir(Uint8List buf, int start, int end) {
    var s = start;
    var e = end;
    while (s < e && (buf[s] == 0x2F || buf[s] == 0x5C)) {
      s++;
    }
    while (e > s && (buf[e - 1] == 0x2F || buf[e - 1] == 0x5C)) {
      e--;
    }
    if (e - s != dirBytes.length) return false;
    for (var i = 0; i < dirBytes.length; i++) {
      var ch = _asciiLower(buf[s + i]);
      if (ch == 0x5C) ch = 0x2F;
      if (ch != dirBytes[i]) return false;
    }
    return true;
  }
}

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

String? _findChildFile(String parent, String targetName) {
  final direct = '$parent${Platform.pathSeparator}$targetName';
  if (File(direct).existsSync()) return direct;
  final want = targetName.toLowerCase();
  try {
    for (final entity in Directory(parent).listSync(followLinks: false)) {
      if (entity is File && _baseNameOf(entity.path).toLowerCase() == want) {
        return entity.path;
      }
    }
  } on FileSystemException {
    // ignore unreadable directory
  }
  return null;
}

int _indexAddonVpkDirTargets(
  String dirPath,
  List<_CompiledTarget> targets,
  bool Function(String key, VpkAssetSource src) addSource,
  int countSoFar,
) {
  if (countSoFar >= _maxAddonVpks) return countSoFar;
  final vpks = <String>[];
  try {
    for (final entity in Directory(dirPath).listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = _baseNameOf(entity.path).toLowerCase();
      if (!name.endsWith('.vpk') || _vpkChunkSuffixRx.hasMatch(name)) continue;
      vpks.add(entity.path);
    }
  } on FileSystemException {
    return countSoFar;
  }
  vpks.sort((a, b) => _baseNameOf(a).toLowerCase().compareTo(_baseNameOf(b).toLowerCase()));
  var count = countSoFar;
  for (final vpk in vpks) {
    if (count >= _maxAddonVpks) break;
    count++;
    _indexVpkTargets(dirPath, vpk, targets, addSource);
  }
  return count;
}

void _indexLooseDirForTarget(
  String dirPath,
  _CompiledTarget target,
  bool Function(String key, VpkAssetSource src) addSource,
) {
  final dir = Directory(dirPath);
  if (!dir.existsSync()) return;
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = _baseNameOf(entity.path).toLowerCase();
      if (!name.endsWith(target.dotExt) || name.length <= target.dotExt.length) continue;
      final stem = name.substring(0, name.length - target.dotExt.length);
      if (!addSource('${target.keyPrefix}$stem', _LooseVpkAssetSource(entity.path, target.ext))) {
        return;
      }
    }
  } on FileSystemException {
    // ignore unreadable loose directory
  }
}

int _u16le(Uint8List b, int o) => b[o] | (b[o + 1] << 8);

int _u32le(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

int _asciiLower(int c) => (c >= 0x41 && c <= 0x5A) ? (c | 0x20) : c;

String _archivePrefixOf(String vpkPath) {
  final base = _baseNameOf(vpkPath);
  if (base.length > 8 && base.toLowerCase().endsWith('_dir.vpk')) {
    return base.substring(0, base.length - 8);
  }
  return '';
}

void _indexVpkTargets(
  String subDir,
  String vpkPath,
  List<_CompiledTarget> targets,
  bool Function(String key, VpkAssetSource src) addSource,
) {
  RandomAccessFile? raf;
  try {
    raf = File(vpkPath).openSync();
    final fileLen = raf.lengthSync();
    if (fileLen < 12) return;
    final hdr = raf.readSync(12);
    if (hdr.length < 12) return;
    final sig = _u32le(hdr, 0);
    final ver = _u32le(hdr, 4);
    final treeSize = _u32le(hdr, 8);
    if (sig != _vpkSignature || (ver != 1 && ver != 2)) return;
    final headerLen = ver == 1 ? 12 : 28;
    if (fileLen < headerLen || treeSize <= 0 || treeSize > _maxTreeBytes || headerLen + treeSize > fileLen) {
      return;
    }
    final dataStart = headerLen + treeSize;
    var dataEnd = fileLen;
    if (ver == 2) {
      final hdr2 = raf.readSync(16);
      if (hdr2.length < 16) return;
      final fileDataSectionSize = _u32le(hdr2, 0);
      if (fileDataSectionSize < 0 || dataStart + fileDataSectionSize > fileLen) {
        return;
      }
      dataEnd = dataStart + fileDataSectionSize;
    }
    final tree = raf.readSync(treeSize);
    if (tree.length != treeSize) return;
    final archivePrefix = _archivePrefixOf(vpkPath);

    var pos = 0;
    (int, int)? skipCStr() {
      if (pos >= tree.length) return null;
      final start = pos;
      while (pos < tree.length && tree[pos] != 0) {
        pos++;
      }
      if (pos >= tree.length) return null;
      final end = pos;
      pos++;
      return (start, end);
    }

    final extMatches = <_CompiledTarget>[];
    final dirMatches = <_CompiledTarget>[];

    while (true) {
      final extSpan = skipCStr();
      if (extSpan == null || extSpan.$1 == extSpan.$2) break;
      extMatches.clear();
      for (final t in targets) {
        if (t.matchesExt(tree, extSpan.$1, extSpan.$2)) {
          extMatches.add(t);
        }
      }
      while (true) {
        final dirSpan = skipCStr();
        if (dirSpan == null || dirSpan.$1 == dirSpan.$2) break;
        dirMatches.clear();
        if (extMatches.isNotEmpty) {
          for (final t in extMatches) {
            if (t.matchesDir(tree, dirSpan.$1, dirSpan.$2)) {
              dirMatches.add(t);
            }
          }
        }
        while (true) {
          final nameSpan = skipCStr();
          if (nameSpan == null || nameSpan.$1 == nameSpan.$2) break;
          if (pos + 18 > tree.length) return;
          final preloadBytes = _u16le(tree, pos + 4);
          final archiveIndex = _u16le(tree, pos + 6);
          final entryOffset = _u32le(tree, pos + 8);
          final entryLength = _u32le(tree, pos + 12);
          final terminator = _u16le(tree, pos + 16);
          pos += 18;
          if (terminator != _vpkTerminator || pos + preloadBytes > tree.length) return;
          if (dirMatches.isNotEmpty) {
            final stem = String.fromCharCodes(tree, nameSpan.$1, nameSpan.$2).toLowerCase();
            for (final t in dirMatches) {
              final ok = addSource(
                '${t.keyPrefix}$stem',
                _ArchiveVpkAssetSource(
                  ext: t.ext,
                  dirPath: subDir,
                  dirVpkPath: vpkPath,
                  archivePrefix: archivePrefix,
                  archiveIndex: archiveIndex,
                  entryOffset: entryOffset,
                  entryLength: entryLength,
                  dataStart: dataStart,
                  dataEnd: dataEnd,
                  preloadOffset: headerLen + pos,
                  preloadLength: preloadBytes,
                ),
              );
              if (!ok) return;
            }
          }
          pos += preloadBytes;
        }
      }
    }
  } on FileSystemException {
    // ignore unreadable VPK directory
  } finally {
    try {
      raf?.closeSync();
    } on FileSystemException {
      // ignore close failure
    }
  }
}
