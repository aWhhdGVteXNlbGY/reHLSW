import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/bands.dart';
import 'package:rehlsw/core/map_preview.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'qa_fonts.dart';
import 'support.dart';

const String _l4d2 = 'Left 4 Dead 2';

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

FakeNet _l4d2Net() {
  const official = ServerRecord(
    name: 'Valve Left4Dead 2 Falkenstein Server (srcds1005-fsn-hetz.421.10',
    game: _l4d2,
    players: 3,
    max: 4,
    map: 'c2m1_highway',
    pingMs: 28,
    host: '138.199.142.210',
    port: 27015,
    folder: 'left4dead2',
    mode: 'Coop',
    appId: 550,
  );
  const spoof = ServerRecord(
    name: 'Valve Left4Dead 2 EU West Server (srcds402-fra2.274.325)',
    game: _l4d2,
    players: 2,
    max: 4,
    map: 'c8m2_subway',
    pingMs: 41,
    host: '31.56.117.223',
    port: 27015,
    folder: 'left4dead2',
    mode: 'Versus',
    appId: 550,
  );
  const community = ServerRecord(
    name: 'Community 10v10 Chaos',
    game: _l4d2,
    players: 14,
    max: 20,
    map: 'c14m1_junkyard',
    pingMs: 55,
    host: '198.51.100.77',
    port: 27015,
    folder: 'left4dead2',
    mode: 'Mutation',
    appId: 550,
  );
  return FakeNet(
    internet: <String, List<ServerRecord>>{
      _l4d2: <ServerRecord>[official, spoof, community],
      'Quake 3 Arena': <ServerRecord>[
        rec('Quake Arena', '198.51.100.2', 27960, map: 'q3dm17'),
      ],
    },
  );
}

void main() {
  setUpAll(loadRealFonts);

  tearDown(() {
    MapPreviewLoader.setTestLoader(null);
    MapPreviewLoader.clearCache();
  });

  test('bandColumns wide-with-preview slims Cvars and auto-hides preview on narrow widths', () {
    // Wide desktop width: all 4 columns fit cleanly without squishing.
    final wide = bandColumns(990, players: true, cvars: true, mapPreview: true);
    expect(wide.mapPreview, greaterThanOrEqualTo(200));
    expect(wide.info, greaterThanOrEqualTo(240));
    expect(wide.players, greaterThanOrEqualTo(200));
    expect(wide.cvars, greaterThanOrEqualTo(180));
    expect(wide.cvars, lessThan(bandColumns(990, players: true, cvars: true).cvars));
    expect(wide.info + wide.players + wide.cvars + wide.mapPreview + 54, closeTo(990, 0.5));

    // Narrow width: preview auto-hides to zero and falls back to 3-column layout.
    final narrow = bandColumns(780, players: true, cvars: true, mapPreview: true);
    final baseline = bandColumns(780, players: true, cvars: true, mapPreview: false);
    expect(narrow.mapPreview, 0);
    expect((narrow.info, narrow.players, narrow.cvars), (baseline.info, baseline.players, baseline.cvars));
  });

  testWidgets('L4D2 Map column displays campaign+chapter, tooltip shows raw BSP, search matches both', (t) async {
    final m = model(net: _l4d2Net());
    m.chooseGame(_l4d2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final uiSettings = UiSettings(m.settings)..setInfo(true);
    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 800));
    await t.pump();

    expect(find.text('Dark Carnival 1/5'), findsOneWidget);
    expect(find.text('No Mercy 2/5'), findsOneWidget);
    expect(find.text('The Last Stand 1/2'), findsOneWidget);

    // HoverTip on Map cell reveals raw BSP name.
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.text('Dark Carnival 1/5')));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('c2m1_highway'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await t.pump();

    // Selecting row shows "Dark Carnival 1/5 (c2m1_highway)" in DetailsBand.
    m.select(m.view.firstWhere((r) => r.rec.map == 'c2m1_highway'));
    await t.pump();
    expect(find.text('Dark Carnival 1/5 (c2m1_highway)'), findsOneWidget);

    // Map filter matches raw BSP, campaign name, and chapter ratio.
    for (final q in const ['c2m1', 'highway', 'dark carnival', '1/5']) {
      m.setFilters(map: q);
      expect(m.view.length, 1, reason: q);
      expect(m.view.first.rec.map, 'c2m1_highway', reason: q);
    }
    m.resetFilters();
    expect(m.view.length, 3);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Official Valve servers filter appears only for L4D2, filters strictly, persists, and keeps FilterBand height', (t) async {
    final fs = plat.MemFs();
    final store = plat.SettingsStore(fs: fs, dir: '/user');
    final s = store.load();
    final m = ServersModel(
      catalog: catalog,
      net: _l4d2Net(),
      settings: s,
      fs: fs,
      userDir: '/user',
      save: store.saveNow,
    );
    addTearDown(m.dispose);

    m.chooseGame('Quake 3 Arena');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final uiSettings = UiSettings(s)..setFilters(true)..setInfo(false);
    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 800));
    await t.pump();

    final baseHeight = t.getSize(find.byKey(const ValueKey<String>('filter-band'))).height;
    expect(find.byKey(const ValueKey<String>('check:Official Valve servers')), findsNothing);

    // Switch to L4D2: checkbox appears with identical FilterBand height.
    m.chooseGame(_l4d2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    final l4d2Height = t.getSize(find.byKey(const ValueKey<String>('filter-band'))).height;
    expect(l4d2Height, baseHeight);
    final officialCheck = find.byKey(const ValueKey<String>('check:Official Valve servers'));
    expect(officialCheck, findsOneWidget);
    expect(m.view.length, 3);

    // Toggle Official Valve servers: keeps only official Valve server, rejects spoof and community.
    await t.tap(officialCheck);
    await t.pump();
    expect(m.fL4d2Official, isTrue);
    expect(m.view.length, 1);
    expect(m.view.first.rec.host, '138.199.142.210');
    expect(s.getBool('srv.f.l4d2Official', false), isTrue);

    // Persists across reload.
    final reloaded = ServersModel(
      catalog: catalog,
      net: _l4d2Net(),
      settings: plat.SettingsStore(fs: fs, dir: '/user').load(),
      fs: fs,
      userDir: '/user',
    );
    addTearDown(reloaded.dispose);
    expect(reloaded.fL4d2Official, isTrue);
    expect(reloaded.isL4d2Game, isTrue);

    // Reset clears Official Valve servers filter.
    await t.tap(find.byKey(const ValueKey<String>('filter:reset')));
    await t.pump();
    expect(m.fL4d2Official, isFalse);
    expect(m.view.length, 3);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand renders desktop Map preview on wide window and auto-hides on narrow window', (t) async {
    final sample = await t.runAsync(() => _solidImage(256, 128));
    addTearDown(() => sample?.dispose());
    MapPreviewLoader.setTestLoader((game, map) async {
      if (isL4d2GameName(game) && map == 'c2m1_highway') {
        return sample!.clone();
      }
      return null;
    });

    final m = model(net: _l4d2Net());
    m.chooseGame(_l4d2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.firstWhere((r) => r.rec.map == 'c2m1_highway'));
    final uiSettings = UiSettings(m.settings)..setInfo(true)..setFilters(false);

    // Wide desktop window: Map preview panel renders with campaign title and image.
    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 760));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('details:map-preview-image')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('details:map-preview')),
        matching: find.byKey(const ValueKey<String>('details:map-preview-title')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('details:map-preview-title')),
        matching: find.text('Dark Carnival 1/5'),
      ),
      findsWidgets,
    );

    // Narrow window: Map preview auto-hides cleanly without overflow.
    t.view.physicalSize = const Size(920, 760);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsNothing);
    expect(find.byType(DetailsBand), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
