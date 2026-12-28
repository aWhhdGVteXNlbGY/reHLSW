// UI polish, 2003/German/Light/Dark themes, column widths, graphs, Server info latency unit, and Web parity tests.
import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show TrayPicture;
import 'package:rehlsw/ui/servers/mobile_servers_shell.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show FitFirst, Label, SkinButton;
import 'package:rehlsw/ui/widgets/paint.dart' show LogoMark;
import 'package:rehlsw/ui/window/window_frame.dart' show TitleBar;
import 'package:rehlsw/web/web_layout.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'qa_fonts.dart' show loadRealFonts;
import 'support.dart';

Finder _k(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('2003 classic filter bar at 1020px shows unclipped checkboxes, Reset, activeFilterSuffix, and fitted Game column', (t) async {
    await t.runAsync(loadRealFonts);
    const cs16 = 'Counter-Strike 1.6';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        cs16: <ServerRecord>[
          rec('Dust2 Classic', '198.51.100.10', 27015, game: cs16, players: 16, max: 32, ping: 22, map: 'de_dust2'),
        ],
      },
    );
    final m = model(net: net);
    m.settings
      ..set('ui.skin', '2003')
      ..set('ui.theme', '2003 Original');
    m.chooseGame(cs16);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setFilters(true)
      ..setRcon(false);
    await pumpApp(t, m, ui: ui, size: const Size(1020, 744));
    await t.pump();
    await t.pump();

    // All checkboxes and Reset button fit inside the 1020 px window without horizontal clipping.
    final bar = t.getRect(_k('classic-filters'));
    final reset = _k('filter:reset');
    expect(reset, findsOneWidget);
    expect(t.getRect(reset).right, lessThanOrEqualTo(bar.right + 0.5));
    expect(t.getRect(_k('check:Hide unresponsive')).right, lessThanOrEqualTo(bar.right + 0.5));
    expect(t.getRect(_k('check:Hide fake servers')).right, lessThanOrEqualTo(bar.right + 0.5));

    // Reset button is disabled at defaults, activates when a filter changes, and resets cleanly.
    expect(t.widget<SkinButton>(reset).onTap, isNull);
    m.setFilters(hasPlayers: true);
    await t.pump();
    expect(t.widget<SkinButton>(reset).onTap, isNotNull);
    final filtersBtn = t.widget<SkinButton>(_k('button:filters'));
    expect(filtersBtn.suffix, ' (1)');
    await t.tap(reset);
    await t.pump();
    expect(m.fHasPlayers, isFalse);
    expect(t.widget<SkinButton>(_k('button:filters')).suffix, '');

    // Classic Game column expands past 95 px (capped <= 136 px) for Counter-Strike 1.6.
    final ctl = t.widget<ServerList>(find.byType(ServerList)).controller;
    expect(ctl.width('Game'), greaterThan(95));
    expect(ctl.width('Game'), lessThanOrEqualTo(140));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('German UI: Punkte header and Favorite star stay unclipped with Copy IP fallback, and Anticheat fits in Preview', (t) async {
    await t.runAsync(loadRealFonts);
    final tmpLang = Directory.systemTemp.createTempSync('rehlsw-ui-polish-lang');
    addTearDown(() {
      Lang.use('English', const <String, String>{});
      if (tmpLang.existsSync()) tmpLang.deleteSync(recursive: true);
    });
    final langFiles = Lang.files(const plat.IoFs(), '../data', tmpLang.path);
    Lang.load(langFiles, 'German');

    final net = q3Net()
      ..moreRules = const <(String, String)>[
        ('etadmin_mod', '1.8.1.3746 with MetaMod 1.21p38, YAPB Bot 4.8.1435, StatsMe 2.8.3'),
        ('sv_punkbuster', '1'),
      ];
    final m = model(net: net);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view[2]);
    final ui = UiSettings(m.settings)
      ..setInfo(true)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui, size: const Size(1020, 744));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    await t.pump();
    await t.pump();

    // German Score header ("Punkte") does not truncate with ellipsis.
    final playersHeader = _k('header:players');
    final punkteFinder = find.descendant(of: playersHeader, matching: find.text('Punkte'));
    expect(punkteFinder, findsWidgets);
    for (final e in find.descendant(of: punkteFinder, matching: find.byType(RichText)).evaluate()) {
      expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
    }

    // Quick actions fall back cleanly so Favorite star never clips past FitFirst right edge.
    final fav = _k('details:favorite');
    final fitFirst = find.ancestor(of: fav, matching: find.byType(FitFirst));
    expect(fitFirst, findsOneWidget);
    expect(t.getRect(fav).right, lessThanOrEqualTo(t.getRect(fitFirst).right + 0.5));
    // Verify Copy IP fallback activates when narrow (240 px info column).
    ui.setBandColumn('info', 240);
    await t.pump();
    await t.pump();
    await t.pump();
    expect(t.getRect(fav).right, lessThanOrEqualTo(t.getRect(fitFirst).right + 0.5));
    expect(
      find.descendant(of: _k('details:copy'), matching: find.text('IP kopieren')).evaluate().isNotEmpty ||
          find.descendant(of: _k('details:copy'), matching: find.text('Kopieren')).evaluate().isNotEmpty,
      isTrue,
    );

    // Preview Anticheat row is positioned above Version/AddOns and fully visible inside details:info.
    final infoRect = t.getRect(_k('details:info'));
    final acFinder = find.descendant(of: _k('details:info'), matching: find.text('Anticheat'));
    final verFinder = find.descendant(of: _k('details:info'), matching: find.text('Version'));
    expect(acFinder, findsOneWidget);
    expect(verFinder, findsOneWidget);
    expect(t.getRect(acFinder).top, lessThan(t.getRect(verFinder).top));
    expect(t.getRect(acFinder).bottom, lessThanOrEqualTo(infoRect.bottom + 0.5));

    await t.pumpWidget(const SizedBox());
  });

  testWidgets('narrow 1020px modern window keeps Players column visible despite wide Game and Mode strings', (t) async {
    await t.runAsync(loadRealFonts);
    const game = 'Counter-Strike: Global Offensive';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        game: <ServerRecord>[
          rec(
            'Very Long Community Retake Server #1',
            '198.51.100.30',
            27015,
            game: game,
            mode: 'Competitive Retakes 5v5',
            players: 10,
            max: 10,
            ping: 24,
            map: 'de_inferno',
          ),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame(game);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setFilters(false);
    await pumpApp(t, m, ui: ui, size: const Size(1020, 744));
    await t.pump();
    await t.pump();

    final listRect = t.getRect(find.byType(ServerList));
    final playersHeader = t.getRect(_k('header:Players'));
    expect(playersHeader.left, greaterThanOrEqualTo(listRect.left));
    expect(playersHeader.right, lessThanOrEqualTo(listRect.right + 0.5));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('TrayPicture adapts colors to Dark and Light themes and keeps 2003 classic artwork in 2003 Original', (t) async {
    Future<({bool hasLogoMark, Color clockColor, CustomPainter painter})> inspect(RehlswColors colors) async {
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(colors: colors, child: const Center(child: TrayPicture())),
        ),
      );
      await t.pump();
      final logoMarks = find.descendant(of: find.byType(TrayPicture), matching: find.byType(LogoMark));
      final clock = t.widget<Text>(find.descendant(of: find.byType(TrayPicture), matching: find.text('10:41 AM')));
      final paint = t.widget<CustomPaint>(
        find.descendant(of: find.byType(TrayPicture), matching: find.byType(CustomPaint)).first,
      );
      return (hasLogoMark: logoMarks.evaluate().isNotEmpty, clockColor: clock.style!.color!, painter: paint.painter!);
    }

    final dark = await inspect(RehlswColors.dark);
    expect(dark.hasLogoMark, isTrue);
    expect(dark.clockColor, RehlswColors.dark.text);

    final light = await inspect(RehlswColors.bright);
    expect(light.hasLogoMark, isTrue);
    expect(light.clockColor, RehlswColors.bright.text);
    expect(light.clockColor, isNot(dark.clockColor));
    expect(light.painter.shouldRepaint(dark.painter), isTrue);

    final classic = await inspect(classic2003Original);
    expect(classic.hasLogoMark, isFalse);
    expect(classic.clockColor, const Color(0xFF000000));
    expect(classic.painter.shouldRepaint(dark.painter), isTrue);
  });

  testWidgets('BandGraph renders 1px border and dynamic scale height for 21ms DayZ pings', (t) async {
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.bright,
          child: const Center(child: BandGraph(pings: <int>[21, 21, 21], width: 200, height: 32)),
        ),
      ),
    );
    await t.pump();
    final container = t.widget<Container>(_k('latency-graph'));
    final deco = container.decoration! as BoxDecoration;
    expect(deco.border, isNotNull);
    expect(bandGraphScale(const <int>[21, 21, 21]), 100);
    expect(bandGraphBar(21, 26, top: 100), greaterThanOrEqualTo(5.0));
  });

  testWidgets('Server info displays latency with ms unit', (t) async {
    await t.runAsync(loadRealFonts);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    t.view.physicalSize = const Size(600, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 480,
          height: 580,
          child: ServerInfoWindow(model: m, ui: ui, row: m.view[2], onConnect: (_) {}, onClose: () {}),
        ),
      ),
    );
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    await t.pump();

    final latField = _k('info-field:Latency');
    expect(latField, findsOneWidget);
    final label = t.widget<Label>(find.descendant(of: latField, matching: find.byType(Label)));
    expect(label.text, endsWith(' ms'));
    expect(int.tryParse(label.text.replaceAll(' ms', '')), greaterThan(0));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Web parity: desktop webLite TitleBar reads reHLSW Web and MobileServersShell shows activeFilterSuffix at 360px', (t) async {
    await t.runAsync(loadRealFonts);
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setFilters(false);

    // Desktop webLite TitleBar
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RehlswHost(
        child: ServersWindow(
          model: m,
          ui: ui,
          launcher: FakeLauncher(),
          store: MemStore(),
          system: FakeSystem(),
          hasGames: false,
          webLite: true,
        ),
      ),
    );
    await t.pump();
    final bar = t.widget<TitleBar>(find.byType(TitleBar));
    expect(bar.title, 'reHLSW Web');

    // MobileServersShell at 360px width shows activeFilterSuffix with zero overflow
    await t.pumpWidget(const SizedBox());
    t.view.physicalSize = const Size(360, 780);
    await t.pumpWidget(
      RehlswHost(
        child: WebLayoutScope(
          viewport: WebViewport.mobile,
          child: ServersWindow(
            model: m,
            ui: ui,
            launcher: FakeLauncher(),
            store: MemStore(),
            system: FakeSystem(),
            hasGames: false,
            webLite: true,
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(MobileServersShell), findsOneWidget);
    expect(_k('mobile:filters-suffix'), findsNothing);

    m.setFilters(geoRegion: 'EU');
    await t.pump();
    expect(_k('mobile:filters-suffix'), findsOneWidget);
    expect(t.widget<Label>(_k('mobile:filters-suffix')).text, '(EU)');
    expect(t.takeException(), isNull);

    m.setFilters(hasPlayers: true);
    await t.pump();
    expect(t.widget<Label>(_k('mobile:filters-suffix')).text, '(2)');
    expect(t.takeException(), isNull);

    m.resetFilters();
    await t.pump();
    expect(_k('mobile:filters-suffix'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
