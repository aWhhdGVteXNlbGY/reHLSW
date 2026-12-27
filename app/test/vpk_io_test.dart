import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/map_preview.dart';
import 'package:rehlsw/core/map_preview_io.dart' show setL4d2RootForTest;
import 'package:rehlsw/core/vpk_io.dart';

Uint8List _rgbaVtf(int r, int g, int b) {
  const w = 2;
  const h = 2;
  const headerSize = 80;
  final out = Uint8List(headerSize + w * h * 4);
  final bd = ByteData.sublistView(out);
  out[0] = 0x56;
  out[1] = 0x54;
  out[2] = 0x46;
  out[3] = 0x00;
  bd.setUint32(4, 7, Endian.little);
  bd.setUint32(8, 2, Endian.little);
  bd.setUint32(12, headerSize, Endian.little);
  bd.setUint16(16, w, Endian.little);
  bd.setUint16(18, h, Endian.little);
  bd.setUint16(24, 1, Endian.little); // frames
  bd.setUint32(52, 0, Endian.little); // RGBA8888
  out[56] = 1; // mipmaps
  bd.setUint32(57, 0xFFFFFFFF, Endian.little);
  bd.setUint16(63, 1, Endian.little);
  for (var i = 0; i < w * h; i++) {
    final o = headerSize + i * 4;
    out[o] = r;
    out[o + 1] = g;
    out[o + 2] = b;
    out[o + 3] = 255;
  }
  return out;
}

class _VpkEntrySpec {
  const _VpkEntrySpec({
    required this.ext,
    required this.dir,
    required this.name,
    required this.data,
    this.archiveIndex = 0x7FFF,
    this.preloadLen = 0,
  });

  final String ext;
  final String dir;
  final String name;
  final Uint8List data;
  final int archiveIndex;
  final int preloadLen;
}

Uint8List _buildVpk({
  required int version,
  required List<_VpkEntrySpec> entries,
  int? overrideFileDataSectionSize,
}) {
  final tree = BytesBuilder();
  final inlineData = BytesBuilder();
  final byExt = <String, Map<String, List<_VpkEntrySpec>>>{};
  for (final e in entries) {
    ((byExt[e.ext] ??= <String, List<_VpkEntrySpec>>{})[e.dir] ??= <_VpkEntrySpec>[]).add(e);
  }
  void addCStr(String s) {
    tree.add(s.codeUnits);
    tree.addByte(0);
  }

  for (final extEntry in byExt.entries) {
    addCStr(extEntry.key);
    for (final dirEntry in extEntry.value.entries) {
      addCStr(dirEntry.key);
      for (final e in dirEntry.value) {
        addCStr(e.name);
        final preload = e.preloadLen.clamp(0, e.data.length);
        final body = Uint8List.sublistView(e.data, preload);
        final int offset;
        final int len;
        if (e.archiveIndex == 0x7FFF) {
          offset = inlineData.length;
          len = body.length;
          inlineData.add(body);
        } else {
          offset = 0;
          len = body.length;
        }
        final meta = Uint8List(18);
        final bd = ByteData.sublistView(meta);
        bd.setUint32(0, 0, Endian.little); // crc
        bd.setUint16(4, preload, Endian.little);
        bd.setUint16(6, e.archiveIndex, Endian.little);
        bd.setUint32(8, offset, Endian.little);
        bd.setUint32(12, len, Endian.little);
        bd.setUint16(16, 0xFFFF, Endian.little);
        tree.add(meta);
        if (preload > 0) {
          tree.add(Uint8List.sublistView(e.data, 0, preload));
        }
      }
      tree.addByte(0); // end of files
    }
    tree.addByte(0); // end of dirs
  }
  tree.addByte(0); // end of exts

  final treeBytes = tree.takeBytes();
  final inlineBytes = inlineData.takeBytes();
  final headerLen = version == 1 ? 12 : 28;
  final hdr = Uint8List(headerLen);
  final hbd = ByteData.sublistView(hdr);
  hbd.setUint32(0, 0x55AA1234, Endian.little);
  hbd.setUint32(4, version, Endian.little);
  hbd.setUint32(8, treeBytes.length, Endian.little);
  if (version == 2) {
    hbd.setUint32(12, overrideFileDataSectionSize ?? inlineBytes.length, Endian.little);
  }
  final out = BytesBuilder()
    ..add(hdr)
    ..add(treeBytes)
    ..add(inlineBytes);
  return out.takeBytes();
}

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('rehlsw_vpk_test_');
  });

  tearDown(() {
    setL4d2RootForTest(null);
    MapPreviewLoader.clearCache();
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  test('indexes VPK v1/v2 with preload, backslash dirs, external archives, and skips non-VTF entries', () {
    final l4d2Dir = Directory('${tmp.path}${Platform.pathSeparator}left4dead2')..createSync(recursive: true);
    final vtfInline = _rgbaVtf(10, 20, 30);
    final vtfExternal = _rgbaVtf(40, 50, 60);

    // External chunk pak01_000.vpk holds the body of c2m1_highway after 16 preload bytes.
    File('${l4d2Dir.path}${Platform.pathSeparator}pak01_000.vpk')
        .writeAsBytesSync(Uint8List.sublistView(vtfExternal, 16));

    final dirVpk = _buildVpk(
      version: 2,
      entries: <_VpkEntrySpec>[
        _VpkEntrySpec(ext: 'wav', dir: 'sound/ambient', name: 'wind', data: Uint8List(32)),
        _VpkEntrySpec(ext: 'vtf', dir: 'materials/models', name: 'chair', data: Uint8List(32)),
        _VpkEntrySpec(
          ext: 'vtf',
          dir: r'materials\vgui\maps',
          name: 'c1m1_hotel',
          data: vtfInline,
          preloadLen: 12,
        ),
        _VpkEntrySpec(
          ext: 'vtf',
          dir: 'materials/vgui/maps',
          name: 'c2m1_highway',
          data: vtfExternal,
          archiveIndex: 0,
          preloadLen: 16,
        ),
      ],
    );
    File('${l4d2Dir.path}${Platform.pathSeparator}pak01_dir.vpk').writeAsBytesSync(dirVpk);

    final idx = L4d2VtfIndex.build(tmp.path);
    expect(idx.length, 2);

    final dec1 = idx.decodeMapWithKey('c1m1_hotel');
    expect(dec1, isNotNull);
    expect(dec1!.resolvedKey, 'c1m1_hotel');
    expect(dec1.vtf.rgba.sublist(0, 4), [10, 20, 30, 255]);

    final dec2 = idx.decodeMapWithKey('c2m1_highway');
    expect(dec2, isNotNull);
    expect(dec2!.resolvedKey, 'c2m1_highway');
    expect(dec2.vtf.rgba.sublist(0, 4), [40, 50, 60, 255]);
  });

  test('falls through corrupt higher-priority loose VTF to lower-priority valid VPK archive', () {
    final sep = Platform.pathSeparator;
    final looseDir = Directory('${tmp.path}${sep}update${sep}materials${sep}vgui${sep}maps')..createSync(recursive: true);
    // Write corrupt higher-priority loose VTF
    File('${looseDir.path}${sep}c1m1_hotel.vtf').writeAsBytesSync(Uint8List.fromList([1, 2, 3, 4, 5]));

    final baseDir = Directory('${tmp.path}${sep}left4dead2')..createSync(recursive: true);
    final goodVtf = _rgbaVtf(99, 88, 77);
    File('${baseDir.path}${sep}pak01_dir.vpk').writeAsBytesSync(
      _buildVpk(
        version: 1,
        entries: <_VpkEntrySpec>[
          _VpkEntrySpec(ext: 'vtf', dir: 'materials/vgui/maps', name: 'c1m1_hotel', data: goodVtf),
        ],
      ),
    );

    final idx = L4d2VtfIndex.build(tmp.path);
    final dec = idx.decodeMap('c1m1_hotel');
    expect(dec, isNotNull);
    expect(dec!.rgba.sublist(0, 4), [99, 88, 77, 255]);
  });

  test('enforces VPK v2 fileDataSectionSize bound on inline reads', () {
    final sep = Platform.pathSeparator;
    final baseDir = Directory('${tmp.path}${sep}left4dead2')..createSync(recursive: true);
    final vtf = _rgbaVtf(1, 2, 3);
    File('${baseDir.path}${sep}pak01_dir.vpk').writeAsBytesSync(
      _buildVpk(
        version: 2,
        entries: <_VpkEntrySpec>[
          _VpkEntrySpec(ext: 'vtf', dir: 'materials/vgui/maps', name: 'c1m1_hotel', data: vtf),
        ],
        overrideFileDataSectionSize: 8, // smaller than entry length -> rejected
      ),
    );

    final idx = L4d2VtfIndex.build(tmp.path);
    expect(idx.decodeMap('c1m1_hotel'), isNull);
  });

  test('indexes addons and workshop VPKs and falls back to addon.vtf for unowned custom maps', () {
    final sep = Platform.pathSeparator;
    final baseDir = Directory('${tmp.path}${sep}left4dead2')..createSync(recursive: true);
    final workshopDir = Directory('${baseDir.path}${sep}addons${sep}workshop')..createSync(recursive: true);

    // Base VPK contains addon.vtf fallback
    File('${baseDir.path}${sep}pak01_dir.vpk').writeAsBytesSync(
      _buildVpk(
        version: 2,
        entries: <_VpkEntrySpec>[
          _VpkEntrySpec(ext: 'vtf', dir: 'materials/vgui/maps', name: 'addon', data: _rgbaVtf(70, 70, 70)),
        ],
      ),
    );
    // Workshop VPK contains a custom campaign map poster
    File('${workshopDir.path}${sep}123456.vpk').writeAsBytesSync(
      _buildVpk(
        version: 1,
        entries: <_VpkEntrySpec>[
          _VpkEntrySpec(ext: 'vtf', dir: 'materials/vgui/maps', name: 'darkwood_01', data: _rgbaVtf(12, 34, 56)),
        ],
      ),
    );

    final idx = L4d2VtfIndex.build(tmp.path);
    final customHit = idx.decodeMapWithKey('darkwood_01');
    expect(customHit, isNotNull);
    expect(customHit!.resolvedKey, 'darkwood_01');
    expect(customHit.vtf.rgba.sublist(0, 4), [12, 34, 56, 255]);

    final unownedHit = idx.decodeMapWithKey('c1m1_customarena');
    expect(unownedHit, isNotNull);
    expect(unownedHit!.resolvedKey, 'addon');
    expect(unownedHit.vtf.rgba.sublist(0, 4), [70, 70, 70, 255]);
  });

  testWidgets('MapPreviewLoader runs in worker isolate, reports hasLocalAssets, and handles concurrent loads safely', (t) async {
    final sep = Platform.pathSeparator;
    final baseDir = Directory('${tmp.path}${sep}left4dead2')..createSync(recursive: true);
    File('${baseDir.path}${sep}pak01_dir.vpk').writeAsBytesSync(
      _buildVpk(
        version: 2,
        entries: <_VpkEntrySpec>[
          _VpkEntrySpec(ext: 'vtf', dir: 'materials/vgui/maps', name: 'c2m1_highway', data: _rgbaVtf(50, 100, 150)),
          _VpkEntrySpec(ext: 'vtf', dir: 'materials/vgui/maps', name: 'addon', data: _rgbaVtf(80, 80, 80)),
        ],
      ),
    );
    setL4d2RootForTest(tmp.path);
    expect(MapPreviewLoader.hasLocalAssets('Left 4 Dead 2'), isFalse);

    final results = await t.runAsync(() async {
      final f1 = MapPreviewLoader.load('Left 4 Dead 2', 'c2m1_highway');
      final f2 = MapPreviewLoader.load('Left 4 Dead 2', 'c2m1_highway');
      final f3 = MapPreviewLoader.load('Left 4 Dead 2', 'unknown_custom_1');
      final f4 = MapPreviewLoader.load('Left 4 Dead 2', 'unknown_custom_2');
      return Future.wait([f1, f2, f3, f4]);
    });

    expect(results, isNotNull);
    expect(MapPreviewLoader.hasLocalAssets('Left 4 Dead 2'), isTrue);
    for (final img in results!) {
      expect(img, isNotNull);
      expect(img!.width, 2);
      expect(img.height, 2);
      img.dispose();
    }

    // Subsequent cache hit returns a fresh clone
    final cached = MapPreviewLoader.cached('Left 4 Dead 2', 'unknown_custom_1');
    expect(cached, isNotNull);
    cached!.dispose();

    // Clearing cache while a request is in flight does not throw
    await t.runAsync(() async {
      MapPreviewLoader.clearCache();
      setL4d2RootForTest(tmp.path);
      final inflight = MapPreviewLoader.load('Left 4 Dead 2', 'c2m1_highway');
      MapPreviewLoader.clearCache();
      final res = await inflight;
      res?.dispose();
    });
  });
}
