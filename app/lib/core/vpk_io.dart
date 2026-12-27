/// Desktop VPK v1/v2 reader and lazy L4D2 `materials/vgui/maps/*.vtf` index.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show DecodedVtf, decodeVtf, l4d2VtfCandidates;

const int _vpkSignature = 0x55AA1234;
const int _vpkInlineArchive = 0x7FFF;
const int _vpkTerminator = 0xFFFF;
const int _maxVtfBytes = 6 * 1024 * 1024;
const int _maxTreeBytes = 32 * 1024 * 1024;
const int _maxAddonVpks = 200;
const int _maxIndexedEntries = 4096;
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

abstract final class _VtfSource {
  Uint8List? read();
}

final class _LooseVtfSource implements _VtfSource {
  const _LooseVtfSource(this.path);
  final String path;

  @override
  Uint8List? read() {
    RandomAccessFile? raf;
    try {
      raf = File(path).openSync();
      final len = raf.lengthSync();
      if (len <= 0 || len > _maxVtfBytes) return null;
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

final class _VpkVtfSource implements _VtfSource {
  const _VpkVtfSource({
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

  final String dirPath;
  final String dirVpkPath;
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
    if (total <= 0 || total > _maxVtfBytes) return null;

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

/// Lightweight index of `materials/vgui/maps/*.vtf` across loose files, `pak01_dir.vpk`, and addon VPKs.
class L4d2VtfIndex {
  L4d2VtfIndex._(this._entries);

  final Map<String, List<_VtfSource>> _entries;

  bool get isEmpty => _entries.isEmpty;
  int get length => _entries.length;

  /// Scans [l4d2Root] once and builds an index of all map preview VTFs without loading archive bodies or preload bytes.
  static L4d2VtfIndex build(String l4d2Root) {
    final entries = <String, List<_VtfSource>>{};
    if (l4d2Root.isEmpty || !Directory(l4d2Root).existsSync()) {
      return L4d2VtfIndex._(entries);
    }
    var totalSources = 0;
    bool addSource(String key, _VtfSource src) {
      if (totalSources >= _maxIndexedEntries) return false;
      final list = entries[key];
      if (list != null) {
        if (list.length >= _maxSourcesPerKey) return true;
        list.add(src);
      } else {
        entries[key] = <_VtfSource>[src];
      }
      totalSources++;
      return true;
    }

    String? baseL4d2Dir;
    for (final sub in l4d2VpkSubdirs) {
      final subDir = _findChildDir(l4d2Root, sub);
      if (subDir == null) continue;
      if (sub == 'left4dead2') baseL4d2Dir = subDir;
      final mapsDir = _findNestedDir(subDir, const <String>['materials', 'vgui', 'maps']);
      if (mapsDir != null) {
        _indexLooseDir(mapsDir, addSource);
      }
      final vpk = _findChildFile(subDir, 'pak01_dir.vpk');
      if (vpk != null) {
        _indexVpkDir(subDir, vpk, addSource);
      }
    }

    if (baseL4d2Dir != null && totalSources < _maxIndexedEntries) {
      final addonsDir = _findChildDir(baseL4d2Dir, 'addons');
      if (addonsDir != null) {
        var addonCount = 0;
        addonCount = _indexAddonVpkDir(addonsDir, addSource, addonCount);
        final workshopDir = _findChildDir(addonsDir, 'workshop');
        if (workshopDir != null && addonCount < _maxAddonVpks) {
          _indexAddonVpkDir(workshopDir, addSource, addonCount);
        }
      }
    }

    return L4d2VtfIndex._(entries);
  }

  /// Reads raw VTF bytes for [mapName] using [l4d2VtfCandidates] fallback order.
  Uint8List? readVtfBytes(String mapName) {
    for (final candidate in l4d2VtfCandidates(mapName)) {
      final sources = _entries[candidate];
      if (sources == null) continue;
      for (final src in sources) {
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
      final sources = _entries[candidate];
      if (sources == null) continue;
      for (final src in sources) {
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

String _baseNameOf(String path) {
  final slash = path.lastIndexOf('/');
  final bslash = path.lastIndexOf('\\');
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

int _indexAddonVpkDir(
  String dirPath,
  bool Function(String key, _VtfSource src) addSource,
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
    _indexVpkDir(dirPath, vpk, addSource);
  }
  return count;
}

void _indexLooseDir(String mapsDir, bool Function(String key, _VtfSource src) addSource) {
  final dir = Directory(mapsDir);
  if (!dir.existsSync()) return;
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = _baseNameOf(entity.path).toLowerCase();
      if (!name.endsWith('.vtf') || name.length <= 4) continue;
      final base = name.substring(0, name.length - 4);
      if (!addSource(base, _LooseVtfSource(entity.path))) return;
    }
  } on FileSystemException {
    // ignore unreadable loose directory
  }
}

int _u16le(Uint8List b, int o) => b[o] | (b[o + 1] << 8);

int _u32le(Uint8List b, int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

int _asciiLower(int c) => (c >= 0x41 && c <= 0x5A) ? (c | 0x20) : c;

// "materials/vgui/maps" ASCII code units
const List<int> _vguiMapsPath = <int>[
  0x6D, 0x61, 0x74, 0x65, 0x72, 0x69, 0x61, 0x6C, 0x73, 0x2F,
  0x76, 0x67, 0x75, 0x69, 0x2F,
  0x6D, 0x61, 0x70, 0x73,
];

// "vtf" ASCII code units
const List<int> _vtfExt = <int>[0x76, 0x74, 0x66];

bool _matchesVtfExt(Uint8List buf, int start, int end) {
  if (end - start != 3) return false;
  return _asciiLower(buf[start]) == _vtfExt[0] &&
      _asciiLower(buf[start + 1]) == _vtfExt[1] &&
      _asciiLower(buf[start + 2]) == _vtfExt[2];
}

/// Zero-alloc comparison of a VPK directory path against `materials/vgui/maps`, normalizing `\` and `/`
/// and ignoring optional leading/trailing slashes.
bool _matchesVguiMapsDir(Uint8List buf, int start, int end) {
  var s = start;
  var e = end;
  while (s < e && (buf[s] == 0x2F || buf[s] == 0x5C)) {
    s++;
  }
  while (e > s && (buf[e - 1] == 0x2F || buf[e - 1] == 0x5C)) {
    e--;
  }
  if (e - s != _vguiMapsPath.length) return false;
  for (var i = 0; i < _vguiMapsPath.length; i++) {
    var ch = _asciiLower(buf[s + i]);
    if (ch == 0x5C) ch = 0x2F;
    if (ch != _vguiMapsPath[i]) return false;
  }
  return true;
}

String _archivePrefixOf(String vpkPath) {
  final base = _baseNameOf(vpkPath);
  if (base.length > 8 && base.toLowerCase().endsWith('_dir.vpk')) {
    return base.substring(0, base.length - 8);
  }
  return '';
}

void _indexVpkDir(
  String subDir,
  String vpkPath,
  bool Function(String key, _VtfSource src) addSource,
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
    int dataEnd = fileLen;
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
    // Returns (start, end) of next null-terminated C-string without allocating a Dart String, or null on EOF/error.
    (int, int)? skipCStr() {
      if (pos >= tree.length) return null;
      final start = pos;
      while (pos < tree.length && tree[pos] != 0) {
        pos++;
      }
      if (pos >= tree.length) return null;
      final end = pos;
      pos++; // skip null terminator
      return (start, end);
    }

    while (true) {
      final ext = skipCStr();
      if (ext == null || ext.$1 == ext.$2) break;
      final isVtf = _matchesVtfExt(tree, ext.$1, ext.$2);
      while (true) {
        final dir = skipCStr();
        if (dir == null || dir.$1 == dir.$2) break;
        final isMapDir = isVtf && _matchesVguiMapsDir(tree, dir.$1, dir.$2);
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
          if (isMapDir) {
            final key = String.fromCharCodes(tree, nameSpan.$1, nameSpan.$2).toLowerCase();
            final ok = addSource(
              key,
              _VpkVtfSource(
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
