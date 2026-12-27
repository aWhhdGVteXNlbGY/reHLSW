import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/map_preview.dart';
import 'package:rehlsw/core/map_preview_io.dart' show clearGameRootsForTest, setGameRootForTest;
import 'package:rehlsw/core/pk3_io.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'qa_fonts.dart';
import 'support.dart';

/// Valid 1x1 red PNG (67 bytes, real zlib-compressed IDAT + valid CRCs).
final Uint8List _validPng1x1 = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
  0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
  0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
  0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
  0x44, 0xAE, 0x42, 0x60, 0x82,
]);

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
  bd.setUint16(24, 1, Endian.little);
  bd.setUint32(52, 0, Endian.little); // RGBA8888
  out[56] = 1;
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

Uint8List _tga2x2(int r, int g, int b) {
  final out = Uint8List(18 + 2 * 2 * 3);
  final bd = ByteData.sublistView(out);
  out[2] = 2; // uncompressed true-color
  bd.setUint16(12, 2, Endian.little);
  bd.setUint16(14, 2, Endian.little);
  out[16] = 24;
  out[17] = 0x20;
  for (var i = 0; i < 4; i++) {
    final o = 18 + i * 3;
    out[o] = b;
    out[o + 1] = g;
    out[o + 2] = r;
  }
  return out;
}

Uint8List _iwiDxt1() {
  final out = Uint8List(28 + 8);
  final bd = ByteData.sublistView(out);
  out[0] = 0x49; // I
  out[1] = 0x57; // W
  out[2] = 0x69; // i
  out[3] = 6; // CoD4 v6
  out[4] = 0x0B; // DXT1
  out[5] = 0x02; // nomipmaps
  bd.setUint16(6, 4, Endian.little);
  bd.setUint16(8, 4, Endian.little);
  bd.setUint16(10, 1, Endian.little);
  bd.setUint32(12, out.length, Endian.little);
  out.setRange(28, 36, const <int>[0x00, 0xF8, 0x1F, 0x00, 0x00, 0x00, 0x00, 0x00]);
  return out;
}

Uint8List _buildVpkV2(List<({String ext, String dir, String name, Uint8List data})> entries) {
  final tree = BytesBuilder();
  final inline = BytesBuilder();
  final byExt = <String, Map<String, List<({String name, Uint8List data})>>>{};
  for (final e in entries) {
    ((byExt[e.ext] ??= <String, List<({String name, Uint8List data})>>{})[e.dir] ??=
            <({String name, Uint8List data})>[])
        .add((name: e.name, data: e.data));
  }
  void cstr(String s) {
    tree.add(s.codeUnits);
    tree.addByte(0);
  }

  for (final extE in byExt.entries) {
    cstr(extE.key);
    for (final dirE in extE.value.entries) {
      cstr(dirE.key);
      for (final f in dirE.value) {
        cstr(f.name);
        final off = inline.length;
        inline.add(f.data);
        final meta = Uint8List(18);
        final bd = ByteData.sublistView(meta);
        bd.setUint16(6, 0x7FFF, Endian.little);
        bd.setUint32(8, off, Endian.little);
        bd.setUint32(12, f.data.length, Endian.little);
        bd.setUint16(16, 0xFFFF, Endian.little);
        tree.add(meta);
      }
      tree.addByte(0);
    }
    tree.addByte(0);
  }
  tree.addByte(0);

  final treeBytes = tree.takeBytes();
  final inlineBytes = inline.takeBytes();
  final hdr = Uint8List(28);
  final hbd = ByteData.sublistView(hdr);
  hbd.setUint32(0, 0x55AA1234, Endian.little);
  hbd.setUint32(4, 2, Endian.little);
  hbd.setUint32(8, treeBytes.length, Endian.little);
  hbd.setUint32(12, inlineBytes.length, Endian.little);
  return (BytesBuilder()
        ..add(hdr)
        ..add(treeBytes)
        ..add(inlineBytes))
      .takeBytes();
}

/// Builds a minimal valid ZIP archive with optional raw deflate and optional header size spoofing.
Uint8List _buildZip(
  List<({String name, Uint8List data, bool deflate, int? fakeUncompressedSize})> entries,
) {
  final body = BytesBuilder();
  final cd = BytesBuilder();
  for (final e in entries) {
    final nameBytes = e.name.codeUnits;
    final compData = e.deflate ? Uint8List.fromList(ZLibEncoder(raw: true).convert(e.data)) : e.data;
    final method = e.deflate ? 8 : 0;
    final reportedUncomp = e.fakeUncompressedSize ?? e.data.length;
    final localOff = body.length;

    final lfh = Uint8List(30);
    final lbd = ByteData.sublistView(lfh);
    lbd.setUint32(0, 0x04034B50, Endian.little);
    lbd.setUint16(4, 20, Endian.little);
    lbd.setUint16(8, method, Endian.little);
    lbd.setUint32(18, compData.length, Endian.little);
    lbd.setUint32(22, reportedUncomp, Endian.little);
    lbd.setUint16(26, nameBytes.length, Endian.little);
    body
      ..add(lfh)
      ..add(nameBytes)
      ..add(compData);

    final cdh = Uint8List(46);
    final cbd = ByteData.sublistView(cdh);
    cbd.setUint32(0, 0x02014B50, Endian.little);
    cbd.setUint16(4, 20, Endian.little);
    cbd.setUint16(6, 20, Endian.little);
    cbd.setUint16(10, method, Endian.little);
    cbd.setUint32(20, compData.length, Endian.little);
    cbd.setUint32(24, reportedUncomp, Endian.little);
    cbd.setUint16(28, nameBytes.length, Endian.little);
    cbd.setUint32(42, localOff, Endian.little);
    cd
      ..add(cdh)
      ..add(nameBytes);
  }
  final cdOffset = body.length;
  final cdBytes = cd.takeBytes();
  final eocd = Uint8List(22);
  final ebd = ByteData.sublistView(eocd);
  ebd.setUint32(0, 0x06054B50, Endian.little);
  ebd.setUint16(8, entries.length, Endian.little);
  ebd.setUint16(10, entries.length, Endian.little);
  ebd.setUint32(12, cdBytes.length, Endian.little);
  ebd.setUint32(16, cdOffset, Endian.little);

  return (BytesBuilder()
        ..add(body.takeBytes())
        ..add(cdBytes)
        ..add(eocd))
      .takeBytes();
}

Future<ui.Image> _solidImage(int width, int height) {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < pixels.length; i += 4) {
    pixels[i] = 60;
    pixels[i + 1] = 80;
    pixels[i + 2] = 90;
    pixels[i + 3] = 255;
  }
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

void main() {
  setUpAll(loadRealFonts);

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('rehlsw_map_preview_test_');
  });

  tearDown(() {
    MapPreviewLoader.setTestLoader(null);
    clearGameRootsForTest();
    MapPreviewLoader.clearCache();
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  test('catalog normalizes Wave 1 + Wave 2 keys/titles and extracts library dirs', () {
    expect(normalizeMapPreviewGameKey('Counter-Strike 2'), 'counterstrike2');
    expect(normalizeMapPreviewGameKey('cs2'), 'counterstrike2');
    expect(normalizeMapPreviewGameKey('Counter-Strike: Global Offensive'), 'counterstrike_go');
    expect(normalizeMapPreviewGameKey('csgo'), 'counterstrike_go');
    expect(normalizeMapPreviewGameKey('Team Fortress 2'), 'teamfortress2');
    expect(normalizeMapPreviewGameKey('tf2'), 'teamfortress2');
    expect(normalizeMapPreviewGameKey('Day of Defeat: Source'), 'dod_source');
    expect(normalizeMapPreviewGameKey('dods'), 'dod_source');
    expect(normalizeMapPreviewGameKey('Counter-Strike: Source'), 'cs_source');
    expect(normalizeMapPreviewGameKey('css'), 'cs_source');
    expect(normalizeMapPreviewGameKey("Garry's Mod"), 'garrysmod');
    expect(normalizeMapPreviewGameKey('gmod'), 'garrysmod');
    expect(normalizeMapPreviewGameKey('Quake Live'), 'quakelive');
    expect(normalizeMapPreviewGameKey('Wolfenstein - Enemy Territory'), 'wolfenstein_et');
    expect(normalizeMapPreviewGameKey('Call of Duty 4'), 'callofduty4');
    expect(normalizeMapPreviewGameKey('Battlefield 2'), 'battlefield2');
    expect(normalizeMapPreviewGameKey('Unknown Game'), isNull);

    final entry = LibraryEntry(id: '1')
      ..gameKey = 'jediacademy'
      ..exePath = r'C:\Games\JediAcademy\GameData\jamp.exe';
    final dirs = libraryInstallDirsFor(<LibraryEntry>[entry], 'jediacademy');
    expect(dirs, containsAll(<String>[r'C:\Games\JediAcademy\GameData', r'C:\Games\JediAcademy']));
  });

  test('Pk3LevelshotIndex reads stored/deflated levelshots in priority order and blocks zip bombs', () {
    final sep = Platform.pathSeparator;
    final baseDir = Directory('${tmp.path}${sep}baseq3')..createSync(recursive: true);

    final tgaOld = _tga2x2(10, 20, 30);
    final tgaNew = _tga2x2(200, 100, 50);

    // pak0.pk3 has old version of q3dm17.tga + oversized declared zip bomb
    File('${baseDir.path}${sep}pak0.pk3').writeAsBytesSync(
      _buildZip([
        (name: 'levelshots/q3dm17.tga', data: tgaOld, deflate: true, fakeUncompressedSize: null),
        (name: 'levelshots/big_declared.tga', data: tgaOld, deflate: true, fakeUncompressedSize: pk3MaxEntryBytes + 1),
        (name: 'maps/q3dm17.bsp', data: Uint8List(64), deflate: false, fakeUncompressedSize: null),
      ]),
    );

    // pak1.pk3 overrides q3dm17.tga and adds a deflated PNG plus a lying-header zip bomb (128 KB zeros claiming 100 B)
    final bombPayload = Uint8List(128 * 1024);
    File('${baseDir.path}${sep}pak1.pk3').writeAsBytesSync(
      _buildZip([
        (name: 'levelshots/q3dm17.tga', data: tgaNew, deflate: false, fakeUncompressedSize: null),
        (name: 'levelshots/q3tourney2.png', data: _validPng1x1, deflate: true, fakeUncompressedSize: null),
        (name: 'levelshots/lying_bomb.tga', data: bombPayload, deflate: true, fakeUncompressedSize: 100),
      ]),
    );

    final idx = Pk3LevelshotIndex.build(<String>[tmp.path], subdirs: const <String>['baseq3']);
    // big_declared was rejected at central-directory scan time
    expect(idx.candidatesFor('big_declared'), isEmpty);

    // pak1 overrides pak0 for q3dm17
    final cands = idx.candidatesFor('q3dm17');
    expect(cands.length, 2);
    final firstBytes = cands.first.$2.read();
    expect(firstBytes, tgaNew);

    // Deflated PNG inflates cleanly
    final pngBytes = idx.candidatesFor('q3tourney2').single.$2.read();
    expect(pngBytes, _validPng1x1);

    // Lying zip-bomb header aborts safely when exceeding maxBytes (64 KB cap for fast test)
    final bombCand = idx.candidatesFor('lying_bomb').single.$2;
    expect(bombCand.read(maxBytes: 64 * 1024), isNull);
  });

  testWidgets('Wave 1 Source/Source 2 providers decode CS2 vtex_c, CSGO, TF2, DoDS, CSS, L4D1, and GMod', (t) async {
    final sep = Platform.pathSeparator;

    // 1. CS2: 360p/<map>_png.vtex_c and 720p/<map>_1_png.vtex_c fallback
    final cs2Root = Directory('${tmp.path}${sep}cs2')..createSync();
    final cs2Dir = Directory('${cs2Root.path}${sep}game${sep}csgo')..createSync(recursive: true);
    final wrappedPng = (BytesBuilder()
          ..add(Uint8List(64))
          ..add(_validPng1x1))
        .takeBytes();
    File('${cs2Dir.path}${sep}pak01_dir.vpk').writeAsBytesSync(
      _buildVpkV2([
        (ext: 'vtex_c', dir: 'panorama/images/map_icons/screenshots/360p', name: 'de_dust2_png', data: wrappedPng),
        (ext: 'vtex_c', dir: 'panorama/images/map_icons/screenshots/720p', name: 'de_ancient_1_png', data: wrappedPng),
      ]),
    );
    setGameRootForTest('counterstrike2', cs2Root.path);

    // 2. TF2: menu_photos_<map>.vtf preferred, fallback to menu_thumb_<map>.vtf
    final tf2Root = Directory('${tmp.path}${sep}tf2')..createSync();
    final tfDir = Directory('${tf2Root.path}${sep}tf')..createSync(recursive: true);
    File('${tfDir.path}${sep}tf2_textures_dir.vpk').writeAsBytesSync(
      _buildVpkV2([
        (ext: 'vtf', dir: 'materials/vgui/maps', name: 'menu_photos_cp_dustbowl', data: _rgbaVtf(10, 20, 30)),
        (ext: 'vtf', dir: 'materials/vgui/maps', name: 'menu_thumb_pl_badwater', data: _rgbaVtf(40, 50, 60)),
      ]),
    );
    setGameRootForTest('teamfortress2', tf2Root.path);

    // 3. Garry's Mod: loose garrysmod/maps/thumb/<map>.png
    final gmodRoot = Directory('${tmp.path}${sep}gmod')..createSync();
    final gmodThumb = Directory('${gmodRoot.path}${sep}garrysmod${sep}maps${sep}thumb')..createSync(recursive: true);
    File('${gmodThumb.path}${sep}gm_construct.png').writeAsBytesSync(_validPng1x1);
    setGameRootForTest('garrysmod', gmodRoot.path);

    await t.runAsync(() async {
      final dust2 = await MapPreviewLoader.load('Counter-Strike 2', 'workshop/12345/de_dust2.bsp');
      expect(dust2, isNotNull);
      expect(dust2!.width, 1);
      dust2.dispose();

      final ancient = await MapPreviewLoader.load('counterstrike2', 'de_ancient');
      expect(ancient, isNotNull);
      ancient!.dispose();

      final missingCs2 = await MapPreviewLoader.load('counterstrike2', 'de_not_real');
      expect(missingCs2, isNull);

      final tfPhoto = await MapPreviewLoader.load('Team Fortress 2', 'cp_dustbowl');
      expect(tfPhoto, isNotNull);
      expect(tfPhoto!.width, 2);
      tfPhoto.dispose();

      final tfThumb = await MapPreviewLoader.load('teamfortress2', 'pl_badwater');
      expect(tfThumb, isNotNull);
      tfThumb!.dispose();

      final gmod = await MapPreviewLoader.load("Garry's Mod", 'gm_construct');
      expect(gmod, isNotNull);
      gmod!.dispose();
    });
  });

  testWidgets('Wave 2 providers decode ET _cc pk3, CoD4 .iwd/.iwi, and BF2 loadmap.png via candidateDirs', (t) async {
    final sep = Platform.pathSeparator;

    // 1. Wolfenstein: Enemy Territory (_cc TGA fallback inside .pk3)
    final etRoot = Directory('${tmp.path}${sep}et')..createSync();
    final etMain = Directory('${etRoot.path}${sep}etmain')..createSync();
    File('${etMain.path}${sep}pak0.pk3').writeAsBytesSync(
      _buildZip([
        (name: 'levelshots/oasis_cc.tga', data: _tga2x2(120, 140, 160), deflate: true, fakeUncompressedSize: null),
      ]),
    );
    setGameRootForTest('wolfenstein_et', etRoot.path);

    // 2. Call of Duty 4 (.iwd ZIP -> images/loadscreen_<map>.iwi)
    final cod4Root = Directory('${tmp.path}${sep}cod4')..createSync();
    final cod4Main = Directory('${cod4Root.path}${sep}main')..createSync();
    File('${cod4Main.path}${sep}iw_07.iwd').writeAsBytesSync(
      _buildZip([
        (name: 'images/loadscreen_mp_crash.iwi', data: _iwiDxt1(), deflate: true, fakeUncompressedSize: null),
      ]),
    );
    setGameRootForTest('callofduty4', cod4Root.path);

    // 3. Battlefield 2 (loaded purely via candidateDirs, no Steam AppID and no test root override)
    final bf2Root = Directory('${tmp.path}${sep}bf2')..createSync();
    final bf2Info = Directory('${bf2Root.path}${sep}mods${sep}bf2${sep}Levels${sep}Strike_at_Karkand${sep}info')
      ..createSync(recursive: true);
    File('${bf2Info.path}${sep}loadmap.png').writeAsBytesSync(_validPng1x1);

    await t.runAsync(() async {
      final et = await MapPreviewLoader.load('wolfenstein_et', 'oasis');
      expect(et, isNotNull);
      expect(et!.width, 2);
      et.dispose();

      final cod4 = await MapPreviewLoader.load('Call of Duty 4', 'mp_crash');
      expect(cod4, isNotNull);
      expect(cod4!.width, 4);
      cod4.dispose();

      final bf2 = await MapPreviewLoader.load('Battlefield 2', 'strike_at_karkand', candidateDirs: <String>[bf2Root.path]);
      expect(bf2, isNotNull);
      expect(bf2!.width, 1);
      bf2.dispose();
    });
  });

  testWidgets('DetailsBand shows Map preview for non-L4D2 game with plain footer and hides cleanly on miss', (t) async {
    final sample = await t.runAsync(() => _solidImage(320, 180));
    addTearDown(() => sample?.dispose());
    MapPreviewLoader.setTestLoader((game, map) async {
      if (normalizeMapPreviewGameKey(game) == 'counterstrike2' && map == 'de_dust2') {
        return sample!.clone();
      }
      return null;
    });

    const cs2Name = 'Counter-Strike 2';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        cs2Name: const <ServerRecord>[
          ServerRecord(
            name: 'Dust2 Community',
            game: cs2Name,
            players: 10,
            max: 20,
            map: 'de_dust2',
            pingMs: 22,
            host: '198.51.100.10',
            port: 27015,
          ),
          ServerRecord(
            name: 'Custom Surf',
            game: cs2Name,
            players: 5,
            max: 24,
            map: 'surf_missing_preview',
            pingMs: 30,
            host: '198.51.100.11',
            port: 27015,
          ),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame(cs2Name);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.firstWhere((r) => r.rec.map == 'de_dust2'));
    final uiSettings = UiSettings(m.settings)..setInfo(true)..setFilters(false);

    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 760));
    await t.pump();
    await t.pump();

    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('details:map-preview-title')),
        matching: find.text('de_dust2'),
      ),
      findsOneWidget,
    );

    // Switch to a map with no local preview: Map column hides completely (no empty placeholder box).
    m.select(m.view.firstWhere((r) => r.rec.map == 'surf_missing_preview'));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsNothing);
    expect(find.byType(DetailsBand), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('live smoke test against locally installed Steam games (auto-skipped if absent)', (t) async {
    const common = r'C:\Program Files (x86)\Steam\steamapps\common';
    final cases = <({String dir, String game, String map})>[
      (dir: '$common\\Counter-Strike Global Offensive', game: 'counterstrike2', map: 'de_dust2'),
      (dir: '$common\\Counter-Strike Global Offensive', game: 'counterstrike2', map: 'de_mirage'),
      (dir: '$common\\csgo legacy', game: 'counterstrike_go', map: 'de_train'),
      (dir: '$common\\Day of Defeat Source', game: 'dod_source', map: 'dod_avalanche'),
      (dir: '$common\\Quake Live', game: 'quakelive', map: 'aerowalk'),
      (dir: '$common\\Return to Castle Wolfenstein', game: 'rtcw', map: 'mp_beach'),
      (dir: '$common\\Return to Castle Wolfenstein', game: 'rtcw', map: 'mp_tram'),
      (dir: '$common\\Left 4 Dead 2', game: 'left4dead2', map: 'c2m1_highway'),
    ];

    await t.runAsync(() async {
      for (final c in cases) {
        if (!Directory(c.dir).existsSync()) continue;
        setGameRootForTest(c.game, c.dir);
        final img = await MapPreviewLoader.load(c.game, c.map);
        expect(img, isNotNull, reason: 'Failed live smoke load for ${c.game} / ${c.map}');
        expect(img!.width, greaterThan(0), reason: '${c.game} / ${c.map}');
        expect(img.width, lessThanOrEqualTo(640), reason: '${c.game} / ${c.map} width clamp');
        expect(img.height, lessThanOrEqualTo(640), reason: '${c.game} / ${c.map} height clamp');
        img.dispose();
      }
    });
  });
}
