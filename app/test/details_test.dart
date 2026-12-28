import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/country_flag.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show showFakeReport;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show CapacityBar, StatusDot;
import 'package:rehlsw/ui/widgets/scroll_lane.dart' show LaneBar;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'rcon_band_test.dart' show FakeRcon;
import 'skins_support.dart' show pumpSkin, settle;
import 'support.dart';

class _ManualTracker extends ServerTracker {
  _ManualTracker(super.q, super.d, super.host, super.port, {super.queryPort, super.onPartial});

  bool started = false;
  bool stopped = false;

  @override
  Future<void> start() async {
    started = true;
  }

  @override
  void stop() {
    stopped = true;
  }

  void emitPartial(LiveResult res) => onPartial?.call(res);
  void emitAnswer(LiveResult res, bool ok) => onAnswer?.call(res, ok);
}

class _TrackedFakeNet extends FakeNet {
  _TrackedFakeNet({super.internet});

  final List<_ManualTracker> trackers = <_ManualTracker>[];
  late final Queries _queries = Queries(QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock()));

  @override
  ServerTracker? tracker(GameDef d, String host, int port, int qport, {void Function(LiveResult partial)? onPartial}) {
    final t = _ManualTracker(_queries, d, host, port, queryPort: qport, onPartial: onPartial);
    trackers.add(t);
    return t;
  }
}

void main() {
  testWidgets('fresh defaults have Preview and Filters open, saved overrides are kept across reload', (tester) async {
    final fs = plat.MemFs();
    final store = plat.SettingsStore(fs: fs, dir: '/user');
    final fresh = UiSettings(store.load(), save: store.saveNow);
    expect(fresh.info, isTrue);
    expect(fresh.filters, isTrue);

    // Fresh reHLSW and reHLSW Retro windows open with both Preview and Filters visible.
    for (final look in const <String>['reHLSW', 'Retro Dark', 'Windows 2000']) {
      final (_, ui, _) = await pumpSkin(tester, look);
      expect(ui.info, isTrue, reason: look);
      expect(ui.filters, isTrue, reason: look);
      expect(find.byKey(const ValueKey<String>('details-band')), findsOneWidget, reason: look);
      expect(find.byKey(const ValueKey<String>('filter-band')), findsOneWidget, reason: look);
      expect(find.byKey(const ValueKey<String>('info-tab')), findsNothing, reason: look);
      expect(find.byKey(const ValueKey<String>('info:opener')), findsNothing, reason: look);
      expect(find.byKey(const ValueKey<String>('filters:opener')), findsNothing, reason: look);
      await settle(tester);
    }

    // Saved settings.json overrides (both closed) persist across reload.
    fresh
      ..setInfo(false)
      ..setFilters(false);
    final reloaded = UiSettings(plat.SettingsStore(fs: fs, dir: '/user').load());
    expect(reloaded.info, isFalse);
    expect(reloaded.filters, isFalse);
  });

  testWidgets('Info shows the details band of the selection: fields, detail lines, players, cvars (06 S0, S1, S8, S9)', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings);
    await pumpApp(tester, m, ui: ui);
    expect(ui.info, isTrue);
    expect(ui.filters, isTrue);
    expect(find.byType(DetailsBand), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('info-tab')), findsNothing);
    await tester.tap(find.text('Server 4'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Limits'), findsOneWidget);
    expect(find.text('15 min, 30 frags'), findsOneWidget);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Ben')), findsOneWidget);
    expect(find.text('timelimit'), findsOneWidget);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('4')), findsWidgets);
    expect(find.text('4 cvars'), findsNothing);
    // the filter band stays below; the toggle collapses to the Preview tab, and the button opens it again
    expect(ui.filters, isTrue);
    await tester.tap(find.byKey(const ValueKey<String>('details:toggle')));
    await tester.pump();
    expect(ui.info, isFalse);
    expect(find.byKey(const ValueKey<String>('info-tab')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('button:info')));
    await tester.pump();
    expect(ui.info, isTrue);
    expect(find.byType(DetailsBand), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // 06 S0: the game's own folder is no mod ("QuakeWorld - qw", "Quake 2 - baseq2")
  test('band Game row: a mod is named, the own folder is not', () {
    String g(String key, String mod, {String mode = '', String row = ''}) {
      final d = catalog.byKey(key)!;
      return bandGameText(catalog, d, d.name, mod, mode, row);
    }

    expect(g('quake2', 'baseq2', row: 'baseq2'), 'Quake 2');
    expect(g('quakeworld', 'qw', mode: 'Deathmatch 3', row: '2on2'), 'QuakeWorld');
    expect(g('quake3', 'baseq3'), 'Quake 3 Arena');
    expect(g('rtcw', 'main', row: 'Objective'), 'Return to Castle Wolfenstein');
    expect(g('quake2', 'lithium'), 'Quake 2 - Lithium II');
    expect(g('bfvietnam', '', mode: 'Conquest'), 'Battlefield Vietnam - Conquest');
    expect(g('wardogs', '', mode: 'EU Central', row: 'EU Central'), 'WARDOGS');
  });

  testWidgets('latency graph tooltip: min, avg, max of the answers, lost ones not counted (S11)', (tester) async {
    tester.view.physicalSize = const Size(400, 200);
    addTearDown(tester.view.reset);
    final m = model();
    await pumpApp(tester, m);
    await tester.pumpWidget(
      const RehlswHost(child: BandGraph(pings: [41, 0, 46, 61, 0, 36], width: 316, height: 40)),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(BandGraph)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Last 4 queries: min 36, avg 46, max 61 ms'), findsOneWidget);
  });

  testWidgets('a long server name stays one line with an ellipsis, the full name in a tooltip, no underline (06 S0)', (tester) async {
    const long = 'Red Rail Arena | CTF 24/7 | Clan Base Europe ladder server with a very long name';
    final net = q3Net();
    net.internet[q3]!.insert(0, rec(long, '198.51.100.99', 27960));
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.firstWhere((r) => r.rec.name == long));
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    final name = find.byKey(const ValueKey<String>('details:name'));
    expect(tester.widget<ServerName>(name).wrap, isFalse);
    expect(tester.widget<ServerName>(name).ellipsis, isTrue);
    expect(tester.widget<ServerName>(name).style.decoration, isNot(TextDecoration.underline));
    expect(tester.getSize(name).height, lessThanOrEqualTo(20));
    final before = find.text(long).evaluate().length;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(name));
    await tester.pump(const Duration(milliseconds: 600));
    // the tooltip with the full name
    expect(find.text(long).evaluate().length, before + 1);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('band splitter: anchored at the bottom, kept, never below its minimum or over the list (L25 design)', (tester) async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    final band = find.byType(DetailsBand);
    expect(tester.getSize(band).height, 300);
    final bottom = tester.getBottomLeft(band).dy;
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, -6));
    await tester.pump();
    expect(tester.getSize(band).height, 306);
    expect(tester.getBottomLeft(band).dy, bottom);
    expect(m.settings.get('srv.detailsH'), '306');
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, 400));
    await tester.pump();
    expect(tester.getSize(band).height, 150);
    await tester.dragFrom(tester.getTopLeft(band) + const Offset(300, 2), const Offset(0, -900));
    await tester.pump();
    // the list keeps its header and five rows
    expect(tester.getSize(find.byType(ServerList)).height, greaterThanOrEqualTo(18 + 5 * 17));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a network without tracking: a status query every 5 s, the full details every 4th tick (S13; tracking: budget_test)', (tester) async {
    final net = q3Net();
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final r = m.view.first;
    m.select(r);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    final before = r.pings.length;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(net.probed.length, 3);
    await tester.pump(const Duration(seconds: 5));
    expect(net.probed.length, 3);
    expect(r.pings.length, before + 4);
    await tester.pumpWidget(const SizedBox());
  });

  test('DetailsController: progressive onPartial records single ping sample per tick and keeps pending hints until tick finishes', () async {
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        'Half-Life (WON)': <ServerRecord>[
          rec('WON Arena', '198.51.100.70', 27015, game: 'Half-Life (WON)', players: 1, max: 16, ping: 42),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame('Half-Life (WON)');
    await Future<void>.delayed(Duration.zero);
    final r = m.view.first;
    final pingsBefore = r.pings.length;
    m.select(r);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    expect(net.trackers.length, 1);
    final t = net.trackers.single;

    // Before first partial: not answered, not tried, pending hints are null (06 S9b).
    expect(ctl.answered, isFalse);
    expect(ctl.tried, isFalse);
    expect(ctl.playersHint(0), isNull);
    expect(ctl.cvarsHint(), isNull);

    // Partial #1 (details only): live dot turns green, 1 ping sample added, tried stays false so "Nobody is playing." is not shown prematurely.
    final p1 = LiveResult()
      ..info = rec('WON Arena', '198.51.100.70', 27015, game: 'Half-Life (WON)', players: 1, max: 16, ping: 28)
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 46;
    t.emitPartial(p1);
    expect(ctl.answered, isTrue);
    expect(ctl.tried, isFalse);
    expect(ctl.playersHint(0), isNull);
    expect(ctl.cvarsHint(), isNull);
    expect(r.pings.length, pingsBefore + 1);
    expect(r.pings.last, 28);

    // Partial #2 (details + players): players populate immediately, NO duplicate ping sample.
    final p2 = LiveResult()
      ..info = p1.info
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 46
      ..players = const <PlayerInfo>[PlayerInfo('Alice', 10, '5:00')];
    t.emitPartial(p2);
    expect(ctl.live?.players.length, 1);
    expect(ctl.tried, isFalse);
    expect(r.pings.length, pingsBefore + 1);

    // Final tick answer (details + players + rules): tried becomes true, still NO duplicate ping sample for this tick.
    final fin = LiveResult()
      ..info = p1.info
      ..os = 'Linux'
      ..type = 'Dedicated'
      ..protocol = 46
      ..players = p2.players
      ..rules = const <(String, String)>[('mp_timelimit', '20')];
    t.emitAnswer(fin, true);
    expect(ctl.tried, isTrue);
    expect(ctl.answered, isTrue);
    expect(ctl.live?.rules.length, 1);
    expect(r.pings.length, pingsBefore + 1);

    // Next tick pushes exactly one new ping sample.
    t.emitAnswer(
      LiveResult()
        ..info = rec('WON Arena', '198.51.100.70', 27015, game: 'Half-Life (WON)', players: 1, max: 16, ping: 31)
        ..players = p2.players
        ..rules = fin.rules,
      true,
    );
    expect(r.pings.length, pingsBefore + 2);
    expect(r.pings.last, 31);
  });

  test('DetailsController: 0 ms LRU cache hit on revisit, TTL expiry after 60 s, and 64-entry cap', () async {
    var now = DateTime.utc(2026, 12, 18, 12);
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          for (var i = 0; i < 66; i++) rec('Srv $i', '198.51.100.${i + 1}', 27960, game: q3, players: 1, max: 16),
        ],
      },
    );
    final m = model(net: net, now: () => now);
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);

    final r0 = m.view[0];
    final r1 = m.view[1];
    m.select(r0);
    ctl.follow(true);
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = r0.rec
        ..players = const <PlayerInfo>[PlayerInfo('CachedPlayer', 9, '25')]
        ..rules = const <(String, String)>[('timelimit', '15')],
      true,
    );
    expect(ctl.live?.players.single.name, 'CachedPlayer');

    // Switch to r1 (uncached), then back to r0 within 60 s: cached data appears synchronously at 0 ms.
    m.select(r1);
    ctl.follow(true);
    expect(ctl.live, isNull);
    expect(net.trackers.first.stopped, isTrue);

    now = now.add(const Duration(seconds: 30));
    m.select(r0);
    ctl.follow(true);
    expect(ctl.live, isNotNull);
    expect(ctl.answered, isTrue);
    expect(ctl.tried, isTrue);
    expect(ctl.live!.players.single.name, 'CachedPlayer');
    expect(ctl.live!.rules.single.$1, 'timelimit');

    // After 61 s past last write, TTL expires and r0 starts fresh.
    m.select(r1);
    ctl.follow(true);
    now = now.add(const Duration(seconds: 35));
    m.select(r0);
    ctl.follow(true);
    expect(ctl.live, isNull);
    expect(ctl.tried, isFalse);

    // Fill 65 distinct servers to verify 64-entry LRU eviction evicts the oldest entry.
    for (var i = 0; i < 65; i++) {
      final ri = m.view[i];
      m.select(ri);
      ctl.follow(true);
      net.trackers.last.emitAnswer(
        LiveResult()
          ..info = ri.rec
          ..players = <PlayerInfo>[PlayerInfo('P$i', i, '20')],
        true,
      );
    }
    // Entry 0 should have been evicted (65 > 64), while entry 1 is still cached.
    m.select(m.view[0]);
    ctl.follow(true);
    expect(ctl.live, isNull);
    m.select(m.view[1]);
    ctl.follow(true);
    expect(ctl.live?.players.single.name, 'P1');
  });

  testWidgets('DetailsBand renders baseline Version, Clients, and Anticheat at 0 ms before live answer while keeping tried false', (tester) async {
    const rw = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: <int>[48, 46],
      clients: <String>['cs16', 'cs15'],
      baseVersion: 'Counter-Strike 1.5',
    );
    const csRec = ServerRecord(
      name: 'Berlin CS 1.5',
      game: 'Counter-Strike 1.6',
      players: 0,
      max: 16,
      map: 'de_dust2',
      pingMs: 24,
      host: '198.51.100.80',
      port: 27015,
      proto: 48,
      version: '1.1.2.7/Stdio (reHLDSWON) (P48)',
      raw: <String, String>{'vac': '1', 'version': '1.1.2.7/Stdio'},
      rehldsWon: rw,
    );
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        'Counter-Strike 1.6': <ServerRecord>[csRec],
      },
    );
    final m = model(net: net);
    m.chooseGame('Counter-Strike 1.6');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first;
    expect(row.asked, isTrue);
    expect(row.online, isTrue);

    final baseLines = baselineDetailLines(catalog, catalog.byName('Counter-Strike 1.6'), row.rec);
    expect(baseLines.where((e) => e.$1 == 'Version').single.$2, contains('reHLDSWON 1.0'));
    expect(baseLines.where((e) => e.$1 == 'Clients').single.$2, 'CS 1.5-1.6');
    expect(baseLines.where((e) => e.$1 == 'Anticheat').single.$2, 'Valve Anti-Cheat');

    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Baseline fields appear immediately at 0 ms before tracker emits any reply.
    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('Version')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Clients')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('CS 1.5-1.6')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Anticheat')), findsOneWidget);
    expect(find.descendant(of: band, matching: find.text('Valve Anti-Cheat')), findsOneWidget);
    // Spec 06 S9b: "Nobody is playing." and cvar hints must NOT appear before the first query ends.
    expect(find.descendant(of: band, matching: find.text('Nobody is playing.')), findsNothing);
    expect(find.descendant(of: band, matching: find.text('The server gives out no variables (rules query unanswered).')), findsNothing);

    // Emit live answer with 1 real cvar + server meta rows (gamedir/game_id) -> Cvars header counts all shown rows.
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = csRec.copyWith(folder: 'cstrike', appId: 10)
        ..rules = const <(String, String)>[('mp_timelimit', '25')],
      true,
    );
    await tester.pump();
    expect(find.descendant(of: band, matching: find.text('3')), findsWidgets);
    expect(find.descendant(of: band, matching: find.text('3 cvars')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand shows 0 and bandNoCvars when wire cvars are empty instead of synthetic metadata', (tester) async {
    const csRec = ServerRecord(
      name: 'No-Rules CS2',
      game: 'Counter-Strike 2',
      players: 12,
      max: 24,
      map: 'de_mirage',
      pingMs: 18,
      host: '198.51.100.81',
      port: 27015,
      folder: 'csgo',
      appId: 730,
      raw: <String, String>{'steamid': '85568392920000001', 'gamedir': 'csgo'},
    );
    final net = _TrackedFakeNet(
      internet: <String, List<ServerRecord>>{
        'Counter-Strike 2': <ServerRecord>[csRec],
      },
    );
    final m = model(net: net);
    m.chooseGame('Counter-Strike 2');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Server replies with live A2S_INFO (including folder/appId/steamid) but 0 wire cvars (A2S_RULES disabled).
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = csRec
        ..rules = const <(String, String)>[],
      true,
    );
    await tester.pump();

    final band = find.byType(DetailsBand);
    expect(find.descendant(of: band, matching: find.text('0')), findsWidgets);
    expect(find.descendant(of: band, matching: find.text('0 cvars')), findsNothing);
    expect(find.descendant(of: band, matching: find.text(bandNoCvars)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('gamedir')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('game_id')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('steamid')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  test('Preview draws no latency samples without queries of its own and for WARDOGS: no bar of a timeout', () async {
    const join = 'https://wardogserverlist.com/join?key=id%7C1111';
    final wd = catalog.byKey('wardogs')!.name;
    final net = q3Net();
    final m = model(
      net: FakeNet(
        internet: <String, List<ServerRecord>>{
          q3: net.internet[q3]!,
          wd: <ServerRecord>[
            ServerRecord(name: 'Community', game: wd, gameKey: 'wardogs', players: 5, max: 100, map: 'Ozeti', pingMs: 0, host: '', port: 0, invite: join),
          ],
        },
      ),
    );
    m.chooseGame(q3);
    await pumpEventQueue();
    final r = m.view.first;
    r.pings.addAll(<int>[41, 0, 46]);
    expect(shownPings(m, r, 316), isNotEmpty);
    expect(shownPings(m, r, 316, queries: false), isEmpty);
    m.chooseGame(wd);
    await pumpEventQueue();
    final w = m.view.single;
    w.pings.add(0);
    expect(shownPings(m, w, 316), isEmpty);
    m.dispose();
  });

  testWidgets('Preview: Refresh stands over the server fields, never over the player table', (tester) async {
    for (final width in const <double>[1000, 1280]) {
      await pumpSkin(tester, 'reHLSW', size: Size(width, 744), setUp: (ui) => ui.setInfo(true));
      await tester.tap(find.byType(ServerName).first);
      await tester.pump();
      await tester.pump();
      final refresh = tester.getRect(find.byKey(const ValueKey<String>('details:refresh')));
      final players = tester.getRect(find.byKey(const ValueKey<String>('table:players')));
      expect(refresh.right, lessThanOrEqualTo(players.left), reason: '$width');
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a band table by the keyboard: Ctrl+A takes every row, Up and Down go along, Shift stretches', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    Future<void> withKey(LogicalKeyboardKey held, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(held);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(held);
      await tester.pump();
    }

    Future<String?> rows() async {
      copied = null;
      await withKey(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyC);
      return copied;
    }

    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(tester, m, ui: UiSettings(m.settings)..setInfo(true));
    await tester.tap(find.text('Server 4'));
    await tester.pump();
    await tester.pump();
    final table = find.byKey(const ValueKey<String>('table:players'));
    await tester.tap(find.descendant(of: table, matching: find.text('Ben')));
    await tester.pump();
    expect(await rows(), allOf(contains('Ben'), isNot(contains('Dana'))));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(await rows(), allOf(contains('Dana'), isNot(contains('Ben'))));
    await withKey(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.arrowUp);
    expect(await rows(), allOf(contains('Ben'), contains('Dana')));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(await rows(), isNot(contains('Dana')));
    await withKey(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyA);
    expect(await rows(), allOf(contains('Ben'), contains('Dana')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand _editCvar Save reads value before dialog closes and does not throw use-after-dispose', (tester) async {
    tester.view.physicalSize = const Size(1100, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final m = model(net: q3Net());
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.firstWhere((r) => r.rec.name == 'Server 2');
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    final details = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(details.dispose);
    details.follow(true);

    late FakeRcon link;
    final rcon = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (_, _, pw, set, {user = ''}) => link = FakeRcon(pw, set.protocol),
    );
    addTearDown(rcon.dispose);
    rcon
      ..follow(row)
      ..password = 'secret';
    await rcon.connect();

    await tester.pumpWidget(
      RehlswHost(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: DetailsBand(
            controller: details,
            ui: ui,
            rcon: rcon,
            height: 300,
            onResize: (_) {},
            onCollapse: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cvarCell = find.descendant(of: find.byKey(const ValueKey<String>('table:cvars')), matching: find.text('timelimit'));
    await tester.tap(cvarCell, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('band-menu:cvars:Change value...')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey<String>('cvar-edit:value')), '25');
    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Save')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey<String>('cvar-edit:value')), findsNothing);
    expect(link.sent, contains('timelimit "25"'));
    await tester.pumpWidget(const SizedBox());
  });

  test('bandGameText strips Q3 color codes before deduplicating mod names', () {
    final d = catalog.byKey('quake3')!;
    expect(
      bandGameText(catalog, d, '^1Quake 3 Arena - Challenge Pro Mode Arena', '^2cpma', '', ''),
      '^1Quake 3 Arena - Challenge Pro Mode Arena',
    );
    expect(bandGameText(catalog, d, 'Quake 3 Arena', '^1baseq3', '', ''), 'Quake 3 Arena');
  });

  testWidgets('DetailsController 2-miss guard, offline status dot, shared cache seeding, and deliverExternal fan-out', (tester) async {
    const rec = ServerRecord(
      name: 'Live Q3',
      game: q3,
      players: 2,
      max: 16,
      map: 'q3dm17',
      pingMs: 32,
      host: '198.51.100.91',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first;
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Slow first query shows Querying... after 350ms while keeping table hints null.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey<String>('details:querying')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('hint:players')), findsNothing);
    expect(find.byKey(const ValueKey<String>('hint:cvars')), findsNothing);

    final liveRes = LiveResult()
      ..info = rec
      ..players = const <PlayerInfo>[PlayerInfo('Alpha', 10, '20'), PlayerInfo('', 0, '30')]
      ..rules = const <(String, String)>[('timelimit', '20')];
    net.trackers.last.emitAnswer(liveRes, true);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('details:querying')), findsNothing);
    expect(row.online, isTrue);

    // Second DetailsController (e.g. ServerInfoWindow) inherits cache from frame 1 even while paused.
    final infoCtl = DetailsController(m, paused: (_) => true)..pin(row);
    addTearDown(infoCtl.dispose);
    expect(infoCtl.answered, isTrue);
    expect(infoCtl.tried, isTrue);
    expect(infoCtl.live?.players.length, 2);
    expect(infoCtl.live?.rules.length, 1);

    // deliverExternal updates both Preview and ServerInfoWindow controllers.
    final retryRes = LiveResult()
      ..info = rec.copyWith(players: 3)
      ..players = const <PlayerInfo>[PlayerInfo('Beta', 15, '25')]
      ..rules = const <(String, String)>[('timelimit', '30')];
    DetailsController.deliverExternal(m, row, retryRes);
    await tester.pump();
    expect(infoCtl.live?.players.single.name, 'Beta');
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Beta')), findsOneWidget);

    // 1st miss: transient guard keeps row online and ping line intact.
    net.trackers.last.emitAnswer(LiveResult(), false);
    await tester.pump();
    expect(row.online, isTrue);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsNothing);

    // 2nd consecutive miss: marks offline, sets answered=false, StatusDot turns pingBad, ping shows dim no answer.
    net.trackers.last.emitAnswer(LiveResult(), false);
    await tester.pump();
    expect(row.online, isFalse);
    final c = RehlswTheme.of(tester.element(find.byType(DetailsBand)));
    expect(tester.widget<StatusDot>(find.byKey(const ValueKey<String>('details:live'))).color, c.pingBad);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DetailsBand renders BF2 team flags beside team summary', (tester) async {
    final bf2 = catalog.byKey('battlefield2')!.name;
    final rec = ServerRecord(
      name: 'BF2 Strike',
      game: bf2,
      players: 2,
      max: 64,
      map: 'strike_at_karkand',
      pingMs: 25,
      host: '198.51.100.92',
      port: 16567,
      queryPort: 29900,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{bf2: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(bf2);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = rec
        ..players = const <PlayerInfo>[
          PlayerInfo('P1', 10, '20', team: 'USMC'),
          PlayerInfo('P2', 8, '22', team: 'PLA'),
        ],
      true,
    );
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('team-flag:US')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('team-flag:CN')), findsOneWidget);
    expect(find.byType(CountryFlag), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  test('ServerListController.reanchor resets scroll on scrollResetGen and keeps row 0 on background inserts', () {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    final ui = UiSettings(m.settings);
    final ctl = ServerListController(m, ui);
    addTearDown(ctl.dispose);
    ctl.reanchor();
    ctl.firstRow = 2;
    ctl.rememberAnchor();
    m.scrollResetGen++;
    ctl.reanchor();
    expect(ctl.firstRow, 0);

    // At row 0 with top row anchored (_anchorOffset == 0), keep firstRow == 0.
    ctl.rememberAnchor();
    m.rowsTouched();
    ctl.reanchor();
    expect(ctl.firstRow, 0);
  });

  testWidgets('details:ping stays blank while querying an offline row before first result arrives', (tester) async {
    const rec = ServerRecord(
      name: 'Silent Row',
      game: q3,
      players: 0,
      max: 16,
      map: 'q3dm6',
      pingMs: 0,
      host: '198.51.100.99',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first..silent();
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // While Live Querying... is active before tried == true, details:ping must NOT say "no answer".
    expect(find.byKey(const ValueKey<String>('details:querying')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsNothing);

    // Once the first query fails (tried == true, answered == false), details:ping shows "no answer".
    net.trackers.last.emitAnswer(LiveResult(), false);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('no answer')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('details:querying')), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('No answer')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('hint:players')), matching: find.text('The server did not answer.')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey<String>('hint:cvars')), matching: find.text('The server did not answer.')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('partial live answer clears Querying... so green Live dot never pairs with Querying...', (tester) async {
    const rec = ServerRecord(
      name: 'Black Mesa Slow Rules',
      game: 'Black Mesa',
      players: 4,
      max: 16,
      map: 'dm_crossfire',
      pingMs: 35,
      host: '38.199.7.221',
      port: 27015,
      raw: <String, String>{'vac': '1'},
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{'Black Mesa': <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame('Black Mesa');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    net.trackers.last.emitPartial(LiveResult()..info = rec.copyWith(pingMs: 28));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey<String>('details:querying')), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Anticheat')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('SS14 hub URI row starts no UDP polling, shows Snapshot, copies hub URI, and omits Quake-3 player columns', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final ss14 = catalog.byKey('ss14')!.name;
    const hubUri = 'ss14://fallout14.example.org:1212';
    final rec = ServerRecord(
      name: 'Fallout 14 Frontier',
      game: ss14,
      gameKey: 'ss14',
      players: 42,
      max: 80,
      map: 'Wasteland',
      mode: 'Fallout14',
      region: 'North America',
      queue: 3,
      pingMs: 0,
      host: '',
      port: 0,
      invite: hubUri,
      raw: const <String, String>{
        'source': 'SS14 Hub (HTTPS)',
        'address': hubUri,
        'preset': 'Fallout14',
        'run_level': '1',
        'round_id': '1234',
        'soft_max_players': '80',
        'tags': 'lang:en, region:na',
        'empty_ignored': '',
      },
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{ss14: <ServerRecord>[rec]});
    final m = model(net: net);
    m.chooseGame(ss14);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // No UDP tracker started, no false Live dot or Refresh button, no Ping graph.
    expect(net.trackers, isEmpty);
    expect(find.byKey(const ValueKey<String>('details:live')), findsNothing);
    expect(find.byKey(const ValueKey<String>('details:refresh')), findsNothing);
    expect(find.byKey(const ValueKey<String>('details:snapshot')), findsOneWidget);
    expect(find.byType(BandGraph), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('Ping:')), findsNothing);

    // Game line uses plain ASCII hyphen, never en-dash.
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('$ss14 - Fallout14')), findsOneWidget);

    // Copy button says Copy address (not Copy IP address) and copies the ss14:// URI.
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:copy')), matching: find.text('Copy address')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('details:copy')));
    await tester.pump();
    expect(copied, hubUri);

    // Players panel omits Quake-3 Score/Ping columns and shows clean hint.
    final players = find.byKey(const ValueKey<String>('table:players'));
    expect(find.descendant(of: players, matching: find.text('Score')), findsNothing);
    expect(find.descendant(of: players, matching: find.text('Ping')), findsNothing);
    expect(find.descendant(of: players, matching: find.text('The server does not list its players.')), findsOneWidget);

    // Cvars panel populates hub metadata from rec.raw (filtering empty values, adding region/queue).
    final cvars = find.byKey(const ValueKey<String>('table:cvars'));
    expect(find.descendant(of: cvars, matching: find.text('preset')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('round_id')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('soft_max_players')), findsOneWidget);
    expect(find.descendant(of: cvars, matching: find.text('empty_ignored')), findsNothing);
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('9')), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  test('DetailsController surfaces synthetic A2S_PLAYER rosters on live detail queries', () async {
    const cs = 'Counter-Strike 1.6';
    const srv = ServerRecord(
      name: 'Synthetic Roster Test',
      game: cs,
      players: 12,
      max: 32,
      map: 'de_dust2',
      pingMs: 25,
      host: '198.51.100.98',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(cs);
    await Future<void>.delayed(Duration.zero);
    final row = m.view.single;
    m.select(row);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    expect(row.fake, isNull);
    final fakesBefore = m.counts.$2;

    // Live detail tick returns synthetic Player1..Player12 with identical 1:05:00 duration.
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srv
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 1; i <= 12; i++) PlayerInfo('Player$i', 0, '1:05:00'),
        ],
      true,
    );
    expect(row.liveRosterFake, syntheticRosterReason);
    expect(row.fake, syntheticRosterReason);
    expect(m.counts.$2, fakesBefore + 1);
    expect(m.fakeReport().$2, contains(syntheticRosterReason));

    // Subsequent legitimate roster clears the live roster fake flag.
    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srv
        ..playersReceived = true
        ..players = <PlayerInfo>[
          for (var i = 1; i <= 12; i++) PlayerInfo('RealUser_$i', i, '${i * 3}:10'),
        ],
      true,
    );
    expect(row.liveRosterFake, isNull);
    expect(row.fake, isNull);
    expect(m.counts.$2, fakesBefore);
  });

  testWidgets('Preview ping average uses live-measured pings once live ticks arrive, ignoring inflated bulk-scan ping', (tester) async {
    const srv = ServerRecord(
      name: 'Congested Bulk Scan Server',
      game: q3,
      players: 4,
      max: 16,
      map: 'q3dm17',
      pingMs: 185,
      host: '198.51.100.95',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final row = m.view.first;
    expect(row.pings, <int>[185]);
    m.select(row);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    // Live ticks arrive at 24 ms and 26 ms: average must be 25.0, not inflated by the 185 ms bulk-scan ping.
    net.trackers.last.emitAnswer(LiveResult()..info = srv.copyWith(pingMs: 24), true);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('24, \u00d8 24.0')), findsOneWidget);

    net.trackers.last.emitAnswer(LiveResult()..info = srv.copyWith(pingMs: 26), true);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey<String>('details:ping')), matching: find.text('24, \u00d8 25.0')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('overflowing Cvars BandTable renders an always-visible scrollbar cue', (tester) async {
    const srv = ServerRecord(
      name: 'Many Cvars Server',
      game: q3,
      players: 1,
      max: 16,
      map: 'q3dm17',
      pingMs: 25,
      host: '198.51.100.96',
      port: 27960,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings)..setInfo(true);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    net.trackers.last.emitAnswer(
      LiveResult()
        ..info = srv
        ..rules = <(String, String)>[
          for (var i = 0; i < 40; i++) ('bm_lagcompensation_setting_$i', '$i'),
        ],
      true,
    );
    await tester.pump();

    final bar = tester.widget<LaneBar>(find.byKey(const ValueKey<String>('scroll:cvars')));
    expect(bar.alwaysVisible, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ServerList row with max == 0 omits CapacityBar and uses full Players cell width', (tester) async {
    const seRec = ServerRecord(
      name: 'Space Engineers Torch Cluster',
      game: q3,
      players: 14,
      bots: 34,
      max: 0,
      map: 'Star System',
      pingMs: 32,
      host: '198.51.100.97',
      port: 27016,
    );
    final net = _TrackedFakeNet(internet: <String, List<ServerRecord>>{q3: <ServerRecord>[seRec]});
    final m = model(net: net);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(false)..setFilters(false);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    expect(find.byType(CapacityBar), findsNothing);
    final playersHeader = tester.getRect(find.byKey(const ValueKey<String>('header:Players')));
    final playersText = tester.getRect(find.text(m.view.first.row.playersWithQueue));
    // Text right edge sits flush near the right edge of the Players column, not recessed by 50 px.
    expect(playersHeader.right - playersText.right, lessThan(16));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Hidden servers modal renders summary, hairline separator, and whole-row non-wrapping list', (tester) async {
    final fakeNet = FakeNet(
      internet: <String, List<ServerRecord>>{
        q3: <ServerRecord>[
          rec('Good Server', '198.51.100.1', 27960, players: 6, max: 16),
          for (var i = 0; i < 20; i++)
            rec('Clone Farm Server With Long Title', '203.0.113.50', 27015 + i, players: 40, max: 32),
        ],
      },
    );
    final m = model(net: fakeNet);
    m.chooseGame(q3);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final ui = UiSettings(m.settings)..setInfo(false)..setFilters(false);
    await pumpApp(tester, m, ui: ui);
    await tester.pump();

    final ctx = tester.element(find.byType(ServerList));
    showFakeReport(ctx, m);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('dialog:Hidden servers')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('fake-report:separator')), findsOneWidget);
    final listRect = tester.getRect(find.byKey(const ValueKey<String>('fake-report:list')));
    // Exact integer multiple of row height (14 rows * 20 px = 280 px) so the last visible row is never sliced.
    expect(listRect.height % 20.0, closeTo(0.0, 0.01));
    expect(find.byKey(const ValueKey<String>('scroll:fake-report')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dialog-button:Copy')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dialog-button:OK')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:OK')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('dialog:Hidden servers')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
