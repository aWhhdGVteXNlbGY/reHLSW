/// Desktop VPK v1/v2 reader and lazy L4D2 `materials/vgui/maps/*.vtf` index.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show DecodedVtf, decodeVtf, l4d2VtfCandidates;

const int _vpkSignature = 0x55AA1234;
const int _vpkInlineArchive = 0x7FFF;
const int _vpkTerminator = 0xFFFF;
const int _maxVtfBytes = 4 * 1024 * 1024;
const int _maxTreeBytes = 32 * 1024 * 1024;

/// Mount priority order matching Left 4 Dead 2's `gameinfo.txt` (highest priority first).
const List<String> l4d2VpkSubdirs = <String>[
  'update',
  'left4dead2_dlc3',
  'left4dead2_dlc2',
  'left4dead2_dlc1',
  'left4dead2',
];

abstract final class _VtfSource {
  Uint8List? read();
}

final class _LooseVtfSource implements _VtfSource {
  const _LooseVtfSource(this.path);
  final String path;

  @override
  Uint8List? read() {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final len = f.lengthSync();
      if (len <= 0 || len > _maxVtfBytes) return null;
      return f.readAsBytesSync();
    } on FileSystemException {
      return null;
    }
  }
}

final class _VpkVtfSource implements _VtfSource {
  const _VpkVtfSource({
    required this.dirPath,
    required this.dirVpkPath,
    required this.archiveIndex,
    required this.entryOffset,
    required this.entryLength,
    required this.dataStart,
    required this.preload,
  });

  final String dirPath;
  final String dirVpkPath;
  final int archiveIndex;
  final int entryOffset;
  final int entryLength;
  final int dataStart;
  final Uint8List preload;

  @override
  Uint8List? read() {
    final total = preload.length + entryLength;
    if (total <= 0 || total > _maxVtfBytes) return null;
    if (entryLength == 0) return Uint8List.fromList(preload);
    final String archivePath;
    final int offset;
    if (archiveIndex == _vpkInlineArchive) {
      archivePath = dirVpkPath;
      offset = dataStart + entryOffset;
    } else {
      final suffix = archiveIndex.toString().padLeft(3, '0');
      archivePath = '$dirPath${Platform.pathSeparator}pak01_$suffix.vpk';
      offset = entryOffset;
    }
    RandomAccessFile? raf;
    try {
      final f = File(archivePath);
      if (!f.existsSync()) return null;
      raf = f.openSync();
      final fileLen = raf.lengthSync();
      if (offset < 0 || offset + entryLength > fileLen) return null;
      raf.setPositionSync(offset);
      final body = raf.readSync(entryLength);
      if (body.length != entryLength) return null;
      if (preload.isEmpty) return body;
      final out = Uint8List(total);
      out.setRange(0, preload.length, preload);
      out.setRange(preload.length, total, body);
      return out;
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

/// Lightweight index of `materials/vgui/maps/*.vtf` across loose files and `pak01_dir.vpk` archives.
class L4d2VtfIndex {
  L4d2VtfIndex._(this._entries);

  final Map<String, _VtfSource> _entries;

  bool get isEmpty => _entries.isEmpty;
  int get length => _entries.length;

  /// Scans [l4d2Root] once and builds an index of all map preview VTFs without loading archive bodies.
  static L4d2VtfIndex build(String l4d2Root) {
    final entries = <String, _VtfSource>{};
    if (l4d2Root.isEmpty) return L4d2VtfIndex._(entries);
    final sep = Platform.pathSeparator;
    for (final sub in l4d2VpkSubdirs) {
      final subDir = '$l4d2Root$sep$sub';
      if (!Directory(subDir).existsSync()) continue;
      _indexLooseDir('$subDir${sep}materials${sep}vgui${sep}maps', entries);
      final vpk = '$subDir${sep}pak01_dir.vpk';
      if (File(vpk).existsSync()) {
        _indexVpkDir(subDir, vpk, entries);
      }
    }
    return L4d2VtfIndex._(entries);
  }

  /// Reads raw VTF bytes for [mapName] using [l4d2VtfCandidates] fallback order.
  Uint8List? readVtfBytes(String mapName) {
    for (final candidate in l4d2VtfCandidates(mapName)) {
      final src = _entries[candidate];
      if (src == null) continue;
      final bytes = src.read();
      if (bytes != null && bytes.isNotEmpty) return bytes;
    }
    return null;
  }

  /// Reads and decodes the map preview VTF for [mapName] into RGBA8888.
  DecodedVtf? decodeMap(String mapName) {
    final bytes = readVtfBytes(mapName);
    if (bytes == null) return null;
    return decodeVtf(bytes);
  }
}

void _indexLooseDir(String mapsDir, Map<String, _VtfSource> entries) {
  final dir = Directory(mapsDir);
  if (!dir.existsSync()) return;
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last.toLowerCase();
      if (!name.endsWith('.vtf') || name.length <= 4) continue;
      final base = name.substring(0, name.length - 4);
      entries.putIfAbsent(base, () => _LooseVtfSource(entity.path));
    }
  } on FileSystemException {
    // ignore unreadable loose directory
  }
}

int _u16le(Uint8List b, int o) => b[o] | (b[o + 1] << 8);

int _u32le(Uint8List b, int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

void _indexVpkDir(String subDir, String vpkPath, Map<String, _VtfSource> entries) {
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
    if (treeSize <= 0 || treeSize > _maxTreeBytes || headerLen + treeSize > fileLen) return;
    if (ver == 2) {
      raf.setPositionSync(headerLen);
    }
    final tree = raf.readSync(treeSize);
    if (tree.length != treeSize) return;
    final dataStart = headerLen + treeSize;

    var pos = 0;
    String? readCStr() {
      if (pos >= tree.length) return null;
      final start = pos;
      while (pos < tree.length && tree[pos] != 0) {
        pos++;
      }
      if (pos >= tree.length) return null;
      final s = String.fromCharCodes(tree, start, pos);
      pos++; // skip null terminator
      return s;
    }

    while (true) {
      final ext = readCStr();
      if (ext == null || ext.isEmpty) break;
      final isVtf = ext.toLowerCase() == 'vtf';
      while (true) {
        final dir = readCStr();
        if (dir == null || dir.isEmpty) break;
        final isMapDir = isVtf && dir.toLowerCase() == 'materials/vgui/maps';
        while (true) {
          final name = readCStr();
          if (name == null || name.isEmpty) break;
          if (pos + 18 > tree.length) return;
          final preloadBytes = _u16le(tree, pos + 4);
          final archiveIndex = _u16le(tree, pos + 6);
          final entryOffset = _u32le(tree, pos + 8);
          final entryLength = _u32le(tree, pos + 12);
          final terminator = _u16le(tree, pos + 16);
          pos += 18;
          if (terminator != _vpkTerminator || pos + preloadBytes > tree.length) return;
          if (isMapDir) {
            final key = name.toLowerCase();
            if (!entries.containsKey(key)) {
              final preload = preloadBytes == 0
                  ? Uint8List(0)
                  : Uint8List.fromList(tree.sublist(pos, pos + preloadBytes));
              entries[key] = _VpkVtfSource(
                dirPath: subDir,
                dirVpkPath: vpkPath,
                archiveIndex: archiveIndex,
                entryOffset: entryOffset,
                entryLength: entryLength,
                dataStart: dataStart,
                preload: preload,
              );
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
