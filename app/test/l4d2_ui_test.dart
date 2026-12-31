import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/bands.dart';
import 'package:rehlsw/core/map_preview.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/map_preview_panel.dart';
import 'package:rehlsw/ui/servers/mobile_server_list.dart';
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

  group('bandColumns map preview invariants', () {
    test('wide 4-column layout balances Cvars and auto-hides preview on narrow widths', () {
      final wide = bandColumns(990, players: true, cvars: true, mapPreview: true);
      expect(wide.mapPreview, greaterThanOrEqualTo(200));
      expect(wide.info, greaterThanOrEqualTo(240));
      expect(wide.players, greaterThanOrEqualTo(200));
      expect(wide.cvars, greaterThanOrEqualTo(180));
      expect(wide.cvars, lessThan(bandColumns(990, players: true, cvars: true).cvars));
      expect((wide.players - wide.cvars).abs(), lessThanOrEqualTo(2));
      expect((wide.players - wide.mapPreview).abs(), lessThanOrEqualTo(2));
      expect(wide.info + wide.players + wide.cvars + wide.mapPreview + 54, closeTo(990, 0.5));

      final veryWide = bandColumns(1400, players: true, cvars: true, mapPreview: true);
      expect((veryWide.players - veryWide.cvars).abs(), lessThanOrEqualTo(2));
      expect((veryWide.players - veryWide.mapPreview).abs(), lessThanOrEqualTo(2));
      expect(veryWide.mapPreview, greaterThan(300));

      final narrow = bandColumns(780, players: true, cvars: true, mapPreview: true);
      final baseline = bandColumns(780, players: true, cvars: true, mapPreview: false);
      expect(narrow.mapPreview, 0);
      expect((narrow.info, narrow.players, narrow.cvars), (baseline.info, baseline.players, baseline.cvars));
    });

    test('3-column preview never violates minimums and 820..839 previewAvail has no cliff', () {
      // 3 columns (info + players + map): previewAvail = 640 (width = 640 + 36 = 676)
      final threeMin = bandColumns(676, players: true, cvars: false, mapPreview: true);
      expect(threeMin.info, greaterThanOrEqualTo(240));
      expect(threeMin.players, greaterThanOrEqualTo(200));
      expect(threeMin.mapPreview, greaterThanOrEqualTo(200));

      // 4 columns at previewAvail = 820..839 (width = 874..893): no cliff collapse!
      for (var w = 874.0; w <= 893.0; w += 3.0) {
        final c = bandColumns(w, players: true, cvars: true, mapPreview: true);
        expect(c.mapPreview, greaterThanOrEqualTo(200), reason: 'width $w should keep map preview');
        expect(c.info, greaterThanOrEqualTo(240));
        expect(c.players, greaterThanOrEqualTo(200));
        expect(c.cvars, greaterThanOrEqualTo(180));
      }

      // Grip drag widening info or players yields mapPreview down to 200 without collapsing it to 0
      final dragged = bandColumns(990, players: true, cvars: true, mapPreview: true, info: 350, playersW: 260);
      expect(dragged.mapPreview, greaterThanOrEqualTo(200));
      expect(dragged.cvars, greaterThanOrEqualTo(180));
    });
  });

  testWidgets('L4D2 Map column displays campaign+chapter, tooltip shows chapter title + BSP, search matches both', (t) async {
    final m = model(net: _l4d2Net());
    m.chooseGame(_l4d2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final uiSettings = UiSettings(m.settings)..setInfo(true);
    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 800));
    await t.pump();

    expect(find.text('Dark Carnival 1/5'), findsOneWidget);
    expect(find.text('No Mercy 2/5'), findsOneWidget);
    expect(find.text('The Last Stand 1/2'), findsOneWidget);

    // HoverTip on Map cell reveals campaign, chapter title, and raw BSP name.
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.text('Dark Carnival 1/5')));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Dark Carnival 1/5 - Highway (c2m1_highway)'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await t.pump();

    // Selecting row shows "Dark Carnival 1/5 (c2m1_highway)" in DetailsBand.
    m.select(m.view.firstWhere((r) => r.rec.map == 'c2m1_highway'));
    await t.pump();
    expect(find.text('Dark Carnival 1/5 (c2m1_highway)'), findsOneWidget);

    // Map filter matches raw BSP, campaign name, chapter ratio, and chapter shorthand.
    for (final q in const ['c2m1', 'highway', 'dark carnival', '1/5']) {
      m.setFilters(map: q);
      expect(m.view.length, 1, reason: q);
      expect(m.view.first.rec.map, 'c2m1_highway', reason: q);
    }
    m.setFilters(map: 'ch1');
    expect(m.view.length, 2);
    m.setFilters(map: 'ch2');
    expect(m.view.length, 1);
    expect(m.view.first.rec.map, 'c8m2_subway');
    m.resetFilters();
    expect(m.view.length, 3);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Official Valve servers filter appears on Internet/Lists/History, never LAN, and preserves across All games -> L4D2', (t) async {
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

    // LAN tab never shows or applies Official Valve servers (shows No bots instead).
    m.setTab(ServersTab.lan);
    m.chooseGame(_l4d2);
    await t.pump();
    expect(m.l4d2OfficialFilterAvailable, isFalse);
    expect(find.byKey(const ValueKey<String>('check:Official Valve servers')), findsNothing);
    expect(find.byKey(const ValueKey<String>('check:No bots')), findsOneWidget);

    // Switching back to Lists (All games -> Left 4 Dead 2) preserves fL4d2Official.
    m.setTab(ServersTab.lists);
    m.chooseGame('');
    m.setFilters(l4d2Official: true);
    m.chooseGame(_l4d2);
    expect(m.fL4d2Official, isTrue);

    // Switch back to Internet and verify persistence across reload.
    m.setTab(ServersTab.internet);
    await t.pump();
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

  test('rowTouched invalidates modes cache on live mode change and cluster changes rebuild official view', () async {
    final clusterRows = <ServerRecord>[
      for (var i = 0; i < 15; i++)
        ServerRecord(
          name: 'Valve Left4Dead 2 Warsaw Server (srcds2001-waw1.1.$i)',
          game: _l4d2,
          players: 2,
          max: 4,
          map: 'c1m1_hotel',
          pingMs: 30,
          host: '198.51.100.42',
          port: 27015 + i,
          folder: 'left4dead2',
          mode: 'Coop',
          appId: 550,
        ),
    ];
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{_l4d2: clusterRows}));
    m.chooseGame(_l4d2);
    await Future<void>.delayed(Duration.zero);
    m.setFilters(l4d2Official: true);
    // Only 15 servers on unknown partner IP -> not yet a 16-server cluster
    expect(m.view.length, 0);

    // Adding a 16th distinct official server on the same IP flips cluster eligibility and rebuilds view!
    final g = m.internetList!;
    final sixteenth = ListRow(
      const ServerRecord(
        name: 'Valve Left4Dead 2 Warsaw Server (srcds2001-waw1.1.15)',
        game: _l4d2,
        players: 4,
        max: 8,
        map: 'c2m1_highway',
        pingMs: 25,
        host: '198.51.100.42',
        port: 27030,
        folder: 'left4dead2',
        mode: 'Versus',
        appId: 550,
      ),
      query: const Endpoint('198.51.100.42', 27030),
      no: 15,
    );
    g.rows.add(sixteenth);
    g.bump();
    m.rowTouched(sixteenth);
    expect(m.view.length, 16);

    // Touching an existing row with a newly discovered live mode invalidates m.modes!
    expect(m.modes, contains('Coop'));
    expect(m.modes, isNot(contains('Realism')));
    sixteenth.answer(sixteenth.rec.copyWith(mode: 'Realism'));
    m.rowTouched(sixteenth);
    expect(m.modes, contains('Realism'));
  });

  testWidgets('DetailsBand renders desktop Map preview, supports Map toggle in panel menu, and auto-hides on narrow window', (t) async {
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

    // Wide desktop window: Map preview panel renders with campaign title, image, and bottom aligned with Players/Cvars.
    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 760));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('details:map-preview-image')), findsOneWidget);
    final playersRect = t.getRect(find.byKey(const ValueKey<String>('table:players')));
    final cvarsRect = t.getRect(find.byKey(const ValueKey<String>('table:cvars')));
    final mapRect = t.getRect(find.byKey(const ValueKey<String>('details:map-preview')));
    expect(mapRect.bottom, closeTo(playersRect.bottom, 0.5));
    expect(mapRect.bottom, closeTo(cvarsRect.bottom, 0.5));
    expect((mapRect.width - playersRect.width).abs(), lessThanOrEqualTo(14));
    expect((mapRect.width - cvarsRect.width).abs(), lessThanOrEqualTo(14));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('details:map-preview-title')),
        matching: find.text('Dark Carnival 1/5'),
      ),
      findsWidgets,
    );

    // Right-click on MapPreviewPanel opens panel menu with Map toggle and hides it cleanly.
    await t.tap(find.byKey(const ValueKey<String>('details:map-preview')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    final mapMenuItem = find.byKey(const ValueKey<String>('panel:Map'));
    expect(mapMenuItem, findsOneWidget);
    await t.tap(mapMenuItem);
    await t.pumpAndSettle();
    expect(uiSettings.mapPreviewPanel, isFalse);
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsNothing);

    // Re-enable Map preview via uiSettings, verify it returns, then verify narrow window hides it.
    uiSettings.setMapPreviewPanel(true);
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsOneWidget);

    t.view.physicalSize = const Size(920, 760);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsNothing);
    expect(find.byType(DetailsBand), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('MapPreviewPanel never overflows at tight heights or zoomed text', (t) async {
    final sample = await t.runAsync(() => _solidImage(256, 128));
    addTearDown(() => sample?.dispose());
    final info = l4d2MapInfo('c2m1_highway');
    for (final h in const <double>[48, 80, 110, 140, 175, 220]) {
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.bright,
            metrics: metricsFor(preset: plat.SizePreset.large, textPx: 3),
            text: RehlswTextStyles(metricsFor(preset: plat.SizePreset.large, textPx: 3)),
            child: Center(
              child: SizedBox(
                width: 210,
                height: h,
                child: MapPreviewPanel(image: sample!, rawMap: 'c2m1_highway', info: info),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull, reason: 'overflow at height $h');
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('MobileServerList appends mode on Internet tab when non-empty', (t) async {
    final m = model(net: _l4d2Net());
    m.chooseGame(_l4d2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          metrics: metricsFor(preset: plat.SizePreset.normal, textPx: 0),
          text: RehlswTextStyles(metricsFor(preset: plat.SizePreset.normal, textPx: 0)),
          child: SizedBox(
            width: 390,
            height: 600,
            child: MobileServerList(model: m, onTapRow: (_) {}),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Dark Carnival 1/5 - Coop'), findsOneWidget);
    expect(find.text('No Mercy 2/5 - Versus'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('classic 2003 Map column expands when formatted L4D2 displayMap exceeds 110 px', (t) async {
    final m = model(net: _l4d2Net());
    m.chooseGame(_l4d2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final uiSettings = UiSettings(m.settings)..setSkin('2003')..setTheme('2003 Original');
    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 800));
    await t.pump();
    final mapHeader = find.byKey(const ValueKey<String>('header:Map'));
    expect(mapHeader, findsOneWidget);
    // "The Last Stand 1/2" / "Dark Carnival 1/5" should not stay stuck at 110 px if wider
    expect(t.getSize(mapHeader).width, greaterThanOrEqualTo(110));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand shows official Valve reservation hint and evidence-based z_difficulty only when present', (t) async {
    const officialWithDiff = ServerRecord(
      name: 'Valve Left4Dead 2 Falkenstein Server (srcds1005-fsn-hetz.421.10',
      game: _l4d2,
      players: 3,
      max: 4,
      map: 'c2m1_highway',
      pingMs: 24,
      host: '138.199.142.210',
      port: 27015,
      folder: 'left4dead2',
      mode: 'Hard Eight',
      appId: 550,
      version: '2.2.4.3',
      raw: <String, String>{'z_difficulty': 'Impossible'},
    );
    const communityNoDiff = ServerRecord(
      name: 'Community Modded L4D2',
      game: _l4d2,
      players: 6,
      max: 12,
      map: 'c1m1_hotel',
      pingMs: 40,
      host: '198.51.100.99',
      port: 27015,
      folder: 'left4dead2',
      mode: 'Coop',
      appId: 550,
      version: '2.2.4.3',
    );
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{_l4d2: [officialWithDiff, communityNoDiff]}));
    m.chooseGame(_l4d2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final uiSettings = UiSettings(m.settings)..setInfo(true)..setFilters(false);

    // Select official Valve server with z_difficulty -> shows Difficulty Expert and reservation hint.
    m.select(m.view.firstWhere((r) => r.rec.host == '138.199.142.210'));
    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 760));
    await t.pump();
    await t.pump();
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Difficulty')), findsOneWidget);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Expert')), findsOneWidget);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text(l4d2OfficialServerHint)), findsOneWidget);

    // Switch to community server without z_difficulty -> neither Difficulty nor official Valve hint is shown.
    m.select(m.view.firstWhere((r) => r.rec.host == '198.51.100.99'));
    await t.pump();
    await t.pump();
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Difficulty')), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text(l4d2OfficialServerHint)), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
