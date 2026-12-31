import 'dart:async';

// The Lan tab searches every game; "All games" on the left shows them all, a game only filters the rows,
// the pills count LAN servers (not the Internet list).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('All games only on Lan, with the LAN count; a click clears the game', (t) async {
    final net = FakeNet(
      lan: [rec('LAN party q3', '192.168.1.20', 27960), rec('LAN q3 two', '192.168.1.21', 27960)],
      answers: {
        '192.168.1.20:27960': rec('LAN party q3', '192.168.1.20', 27960, ping: 2),
        '192.168.1.21:27960': rec('LAN q3 two', '192.168.1.21', 27960, ping: 3),
      },
    );
    final m = model(net: net);
    await pumpApp(t, m);
    expect(key('game:all'), findsNothing, reason: 'not on Internet');

    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(key('game:all'), findsOneWidget);
    expect(find.descendant(of: key('game:all'), matching: find.text('2')), findsWidgets);

    m.chooseGame('Unreal Tournament');
    await t.pump();
    expect(m.view, isEmpty);
    await t.tap(key('game:all'));
    await t.pump();
    expect(m.game, '');
    expect(m.view.length, 2);
  });

  test('rows come through found as they answer, even when the end result is empty', () async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)])..lanEndEmpty = true;
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.view.map((r) => r.rec.name), ['LAN party q3']);
  });

  testWidgets('a start on Lan searches at once on All games; "..." stands under the last row while it searches', (t) async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)]);
    final m = model(net: net);
    m.settings
      ..set('srv.tab', '${ServersTab.lan.id}')
      ..set('srv.game.${ServersTab.lan.id}', 'Quake 3 Arena');
    final m2 = model(net: net, settings: m.settings);
    await pumpApp(t, m2);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m2.tab, ServersTab.lan);
    expect(net.lanSearches, 1, reason: 'searched at the start');
    expect(m2.game, '', reason: 'All games');
    expect(find.byKey(const ValueKey<String>('rows:busy')), findsNothing);
    m2.lan.scanning = true;
    m2.touched();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('rows:busy')), findsOneWidget);
  });

  testWidgets('the busy dots start where the server names of the rows start', (t) async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960, password: true)]);
    final m = model(net: net);
    await pumpApp(t, m);
    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    m.lan.scanning = true;
    m.touched();
    await t.pump();
    final busy = find.descendant(of: key('rows:busy'), matching: find.byType(BusyText));
    final name = find.descendant(of: key('row:${m.lan.rows.first.key}'), matching: find.byType(ServerName));
    expect(busy, findsOneWidget);
    expect(name, findsOneWidget);
    expect(t.getTopLeft(busy).dx, t.getTopLeft(name).dx);
  });

  testWidgets('on Lan the sidebar lists All games and only the games found, with their LAN counts', (t) async {
    final net = FakeNet(
      lan: [
        rec('LAN party q3', '192.168.1.20', 27960),
        rec('LAN q3 two', '192.168.1.21', 27960),
        rec('LAN ut', '192.168.1.22', 7778, game: 'Unreal Tournament'),
      ],
    );
    final m = model(net: net);
    m.settings
      ..set('games.pinned', catalog.byName('Unreal Tournament 2004')!.key)
      ..set('games.recent', catalog.byName('Half-Life (Steam)')!.key);
    await pumpApp(t, m);
    expect(key('game:Unreal Tournament 2004'), findsOneWidget, reason: 'Internet keeps the pinned games');
    expect(find.byType(GamePicker), findsOneWidget);

    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(key('game:Unreal Tournament 2004'), findsNothing, reason: 'no pinned game on Lan');
    expect(key('game:Half-Life (Steam)'), findsNothing, reason: 'no recent game on Lan');
    expect(find.byType(GamePicker), findsNothing);
    expect(find.descendant(of: key('game:all'), matching: find.text('3')), findsWidgets);
    expect(find.descendant(of: key('game:Quake 3 Arena'), matching: find.text('2')), findsWidgets);
    expect(find.descendant(of: key('game:Unreal Tournament'), matching: find.text('1')), findsWidgets);
    expect(m.lanGames, ['Quake 3 Arena', 'Unreal Tournament']);

    // ignored servers do not count
    m.ignore([m.lan.rows.firstWhere((r) => r.rec.name == 'LAN ut')]);
    await t.pump();
    expect(m.lanGames, ['Quake 3 Arena']);
    expect(find.descendant(of: key('game:all'), matching: find.text('2')), findsWidgets);

    m.setTab(ServersTab.internet);
    await t.pump();
    expect(key('game:Unreal Tournament 2004'), findsOneWidget, reason: 'other tabs unchanged');
  });

  test('every search step reads "Scanning LAN network"', () async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)]);
    final m = model(net: net);
    final seen = <String>{};
    m.addListener(() {
      if (m.lan.scanning) seen.add(m.lan.status);
    });
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(seen, {'Scanning LAN network'});
  });

  test('Refresh all purges old LAN rows immediately, removes gone servers, and falls back to All games when chosen game has none', () async {
    final net = FakeNet(
      lan: [
        rec('LAN party q3', '192.168.1.20', 27960),
        rec('LAN ut', '192.168.1.22', 7778, game: 'Unreal Tournament'),
      ],
    );
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.rows.length, 2);
    m.chooseGame('Unreal Tournament');
    net.lan = [rec('LAN party q3', '192.168.1.20', 27960)];
    net.lanHold = Completer<void>();
    net.probed.clear();
    final run = m.refreshAll();
    expect(m.lan.scanning, isTrue);
    expect(m.lan.rows, isEmpty, reason: 'Refresh all purges previous LAN rows immediately');
    net.lanHold!.complete();
    await run;
    expect(net.probed, isNot(contains('192.168.1.22:7778')), reason: 'purged old rows are not re-probed after refreshAll');
    expect(m.lan.rows.map((r) => r.rec.name), ['LAN party q3']);
    expect(m.lanGames, ['Quake 3 Arena']);
    expect(m.game, '');
  });

  // 05 L24: a UT99 server stays in the LAN list after one lost answer during a non-purge tab-switch search.
  test('a server the background tab-switch search missed stays when a direct query right after it answers', () async {
    final net = FakeNet(
      lan: [
        rec('LAN party q3', '192.168.1.20', 27960),
        rec('LAN Arena Instagib UT99', '192.168.0.100', 7777, game: 'Unreal Tournament'),
      ],
      answers: {
        '192.168.1.20:27960': rec('LAN party q3', '192.168.1.20', 27960, ping: 2),
        '192.168.0.100:7777': rec('LAN Arena Instagib UT99', '192.168.0.100', 7777, game: 'Unreal Tournament', ping: 90),
      },
    );
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.rows.length, 2);
    net.lan = [rec('LAN party q3', '192.168.1.20', 27960)];
    await m.searchLan(purge: false);
    expect(m.lan.rows.map((r) => r.rec.name).toSet(), {'LAN party q3', 'LAN Arena Instagib UT99'});
    expect(m.lanGames, contains('Unreal Tournament'));
  });

  testWidgets('a Half-Life mod server is listed under its game entry (Counter-Strike 1.6), with its count and filter', (t) async {
    ServerRecord hl(String name, String host, String game, String folder) =>
        rec(name, host, 27015, game: game, map: 'de_dust2', mode: '', version: '').copyWith(folder: folder);
    final net = FakeNet(
      lan: [
        hl('LAN cs one', '192.168.1.30', 'Counter-Strike 1.6', 'cstrike'),
        hl('LAN cs two', '192.168.1.31', 'Counter-Strike 1.6', 'cstrike'),
        hl('LAN dod', '192.168.1.32', 'Half-Life (Steam)', 'dod'),
        hl('LAN cs old', '192.168.1.33', 'Half-Life (WON)', 'cstrike'),
      ],
    );
    final m = model(net: net);
    await pumpApp(t, m);
    m.setTab(ServersTab.lan);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(m.lanGames, ['Counter-Strike 1.5', 'Counter-Strike 1.6', 'Half-Life (Steam)']);
    expect(find.descendant(of: key('game:Counter-Strike 1.6'), matching: find.text('2')), findsWidgets);
    expect(find.descendant(of: key('game:Counter-Strike 1.5'), matching: find.text('1')), findsWidgets);
    expect(key('game:Half-Life (WON)'), findsNothing, reason: 'every WON row is taken by Counter-Strike 1.5');
    await t.tap(key('game:Counter-Strike 1.6'));
    await t.pump();
    expect(m.game, 'Counter-Strike 1.6');
    expect(m.view.map((r) => r.rec.name).toSet(), {'LAN cs one', 'LAN cs two'});
  });
  test('05 L24h a failed LAN search says it stopped, never the exception text; rows found stay', () async {
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)])..lanError = const FormatException('SocketException: OS Error 10013, port 0x1F4');
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.note, 'The LAN search stopped. Search again.');
    expect(m.lan.note, isNot(contains('Exception')));
    expect(m.lan.scanning, isFalse);
    expect(m.lan.rows.map((r) => r.rec.name), ['LAN party q3']);
  });

  test('05 L24i no usable network reads "No network here.", a network without servers "No servers found on the LAN."', () async {
    final net = FakeNet()..lanDown = true;
    final m = model(net: net);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.note, 'No network here.');
    expect(m.lan.scanning, isFalse);
    net.lanDown = false;
    await m.refreshAll();
    expect(m.lan.note, 'No servers found on the LAN.');
    // rows found win over the note
    final withRows = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960)])..lanDown = true;
    final m2 = model(net: withRows);
    m2.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m2.lan.note, '');
  });

  test('05 L24j Quick refresh on Lan shows it asks, ignores a second click and sets the time it ended', () async {
    var clock = DateTime(2026, 12, 9, 10, 0, 0);
    final net = FakeNet(lan: [rec('LAN party q3', '192.168.1.20', 27960), rec('LAN q3 two', '192.168.1.21', 27960)], answers: {'192.168.1.20:27960': rec('LAN party q3', '192.168.1.20', 27960, ping: 2)});
    final m = model(net: net, now: () => clock);
    m.setTab(ServersTab.lan);
    await pumpEventQueue();
    expect(m.lan.at, clock);
    expect(m.scanning, isFalse);
    clock = DateTime(2026, 12, 9, 10, 5, 0);
    net.probeHold = Completer<void>();
    final probesBefore = net.probed.length;
    final first = m.quickRefresh();
    await pumpEventQueue();
    expect(m.scanning, isTrue, reason: 'busy while it asks');
    expect(m.lan.status, 'Asking 2 servers');
    unawaited(m.quickRefresh());
    unawaited(m.refreshAll());
    await pumpEventQueue();
    expect(net.lanSearches, 1, reason: 'Refresh all waits too');
    net.probeHold!.complete();
    await first;
    expect(m.scanning, isFalse);
    expect(net.probed.length - probesBefore, lessThanOrEqualTo(2 + 2), reason: 'no second pass');
    expect(m.lan.at, clock);
  });

  group('LAN automatic rediscovery and lifecycle recovery', () {
    testWidgets('empty LAN auto-rediscovers at 15 s without flicker, clears note, runs GoldSrc follow-up, then slows to 60 s', (t) async {
      final start = t.binding.clock.now();
      final csServer = rec(
        'LAN CS 1.6',
        '192.168.1.40',
        27015,
        game: 'Counter-Strike 1.6',
        map: 'de_dust2',
        ping: 3,
      ).copyWith(folder: 'cstrike', proto: 48);
      const rwMeta = RehldsWonInfo(engineVersion: '1.1', protocols: [48, 46], baseVersion: 'Counter-Strike 1.5');
      final net = FakeNet(
        lan: const [],
        rehldsWon: {'192.168.1.40:27015': rwMeta},
      );
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);
      expect(m.lan.rows, isEmpty);
      expect(m.lan.note, 'No servers found on the LAN.');
      expect(m.canQuickRefresh, isFalse, reason: 'F6 stays disabled when LAN list is empty');

      // Clicking already-active LAN tab stays a no-op.
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);

      var sawForegroundFlicker = false;
      m.addListener(() {
        if (m.scanning || m.lan.scanning) {
          sawForegroundFlicker = true;
        }
      });

      // 14 s: no rediscovery yet.
      await t.pump(const Duration(seconds: 14));
      expect(net.lanSearches, 1);

      // Server starts on LAN; at 15 s lightweight rediscovery finds it silently.
      net.lan = [csServer];
      await t.pump(const Duration(seconds: 1));
      expect(net.lanSearches, 2);
      expect(net.lanSearchCalls.last, (includePingSweep: false, forcePingSweep: false));
      expect(sawForegroundFlicker, isFalse, reason: 'background rediscovery must never flip foreground lan.scanning');
      expect(m.lan.rows.length, 1);
      expect(m.lan.note, '', reason: 'lan.note clears as soon as a server is found');
      expect(m.canQuickRefresh, isTrue);
      expect(m.lan.rows.single.rec.rehldsWon, rwMeta, reason: 'newly added GoldSrc row gets reHLDSWON follow-up');

      // Now populated: cadence switches to 60 s (no scan at +45 s, scan fires at +60 s).
      await t.pump(const Duration(seconds: 45));
      expect(net.lanSearches, 2);
      await t.pump(const Duration(seconds: 15));
      expect(net.lanSearches, 3);
      expect(sawForegroundFlicker, isFalse);
    });

    testWidgets('populated LAN auto-rediscovers at 60 s in-place without purging or toolbar flicker', (t) async {
      final start = t.binding.clock.now();
      final s1 = rec('LAN Q3 One', '192.168.1.20', 27960, players: 2, ping: 4);
      final s2 = rec('LAN Q3 Two', '192.168.1.21', 27960, players: 5, ping: 6);
      final net = FakeNet(lan: [s1]);
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);
      expect(m.lan.rows.length, 1);
      final originalRow = m.lan.rows.single;

      var sawScanning = false;
      m.addListener(() {
        if (m.scanning || m.lan.scanning) {
          sawScanning = true;
        }
      });

      await t.pump(const Duration(seconds: 59));
      expect(net.lanSearches, 1);

      // Update s1 players and start s2; 60 s tick merges in place without purging.
      net.lan = [s1.copyWith(players: 7), s2];
      await t.pump(const Duration(seconds: 1));
      expect(net.lanSearches, 2);
      expect(net.lanSearchCalls.last, (includePingSweep: false, forcePingSweep: false));
      expect(sawScanning, isFalse);
      expect(m.lan.rows.length, 2);
      expect(m.lan.rows.first, same(originalRow), reason: 'existing row updated in-place without purge');
      expect(m.lan.rows.first.rec.players, 7);
      expect(m.lan.rows[1].rec.name, 'LAN Q3 Two');
    });

    testWidgets('background ICMP pingSweep is throttled to at most once every 120 s', (t) async {
      final start = t.binding.clock.now();
      final net = FakeNet(lan: const []);
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearchCalls, [(includePingSweep: true, forcePingSweep: false)]);

      // 15, 30, 45, 60, 75, 90, 105 s: all lightweight (includePingSweep: false).
      for (var i = 0; i < 7; i++) {
        await t.pump(const Duration(seconds: 15));
        expect(net.lanSearchCalls.last.includePingSweep, isFalse, reason: 'tick ${(i + 1) * 15}s must be lightweight');
      }

      // 120 s: background full pingSweep allowed once.
      await t.pump(const Duration(seconds: 15));
      expect(net.lanSearchCalls.last, (includePingSweep: true, forcePingSweep: false));

      // 135 s: back to lightweight.
      await t.pump(const Duration(seconds: 15));
      expect(net.lanSearchCalls.last, (includePingSweep: false, forcePingSweep: false));
    });

    testWidgets('hidden -> inactive -> resumed recovers cancelled LAN scan immediately', (t) async {
      final start = t.binding.clock.now();
      final lateServer = rec('Late LAN Q3', '192.168.1.33', 27960, ping: 2);
      final net = FakeNet(lan: const [])..lanHold = Completer<void>();
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(m.lan.scanning, isTrue);
      expect(net.lanSearches, 1);

      // Minimize while initial LAN scan is in flight: cancels scan and marks discovery pending.
      m.setAppLifecycle(hidden: true, inactive: false, stateName: 'hidden');
      expect(m.lan.scanning, isFalse);
      expect(net.lastLanCancelled?.call(), isTrue);
      net.lanHold!.complete();
      net.lanHold = null;
      await t.pump();

      // Server starts while minimized; Flutter desktop restores via inactive -> resumed.
      net.lan = [lateServer];
      m.setAppLifecycle(hidden: false, inactive: true, stateName: 'inactive');
      await t.pump();
      expect(net.lanSearches, 1, reason: 'inactive transition must not start LAN discovery');

      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await t.pump();
      expect(net.lanSearches, 2, reason: 'resumed after hidden -> inactive recovers cancelled LAN scan');
      expect(m.lan.rows.map((r) => r.rec.name), ['Late LAN Q3']);
      expect(m.lan.note, '');
    });

    testWidgets('duplicate restore callbacks within 3 s cooldown do not trigger duplicate LAN rediscovery', (t) async {
      final start = t.binding.clock.now();
      final net = FakeNet(lan: const []);
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);

      // Hide for 20 s (stale for empty LAN >= 15 s).
      m.setAppLifecycle(hidden: true, inactive: false, stateName: 'hidden');
      await t.pump(const Duration(seconds: 20));
      expect(net.lanSearches, 1);

      // First restore triggers recovery.
      m.setAppLifecycle(hidden: false, inactive: true, stateName: 'inactive');
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await t.pump();
      expect(net.lanSearches, 2);

      // Duplicate restore callback 500 ms later (even after a quick hidden blip) is ignored by 3 s cooldown.
      await t.pump(const Duration(milliseconds: 500));
      m.setAppLifecycle(hidden: true, inactive: false, stateName: 'hidden');
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'window_restored');
      await t.pump();
      expect(net.lanSearches, 2, reason: 'duplicate restore within 3 s cooldown must be ignored');
    });

    testWidgets('paused, minimized, unfocused, tab switch away, and stopAutoRefresh stop LAN timer cleanly', (t) async {
      final start = t.binding.clock.now();
      final net = FakeNet(lan: const []);
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);

      // Minimized (no traffic) stops timer.
      m.setMinimizedNoTraffic(true);
      await t.pump(const Duration(seconds: 40));
      expect(net.lanSearches, 1);

      // Restoring from minimized triggers stale recovery immediately.
      m.setMinimizedNoTraffic(false);
      await t.pump();
      expect(net.lanSearches, 2);

      // Unfocused timeout (15 s inactive) pauses viewport/LAN timer.
      m.setAppLifecycle(hidden: false, inactive: true, stateName: 'inactive');
      await t.pump(const Duration(seconds: 45));
      expect(m.isViewportRefreshPaused, isTrue);
      // At most 1 tick could fire at the 15 s boundary before or as unfocus pauses; after 15 s no further ticks run.
      final afterPause = net.lanSearches;
      await t.pump(const Duration(seconds: 45));
      expect(net.lanSearches, afterPause, reason: 'no LAN rediscovery while unfocused-paused');

      // Resume then switch away from LAN tab: timer cancelled.
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await t.pump();
      final beforeTabAway = net.lanSearches;
      m.setTab(ServersTab.internet);
      await t.pump(const Duration(seconds: 45));
      expect(net.lanSearches, beforeTabAway);

      // Switch back to LAN then stopAutoRefresh(): timer cancelled.
      m.setTab(ServersTab.lan);
      await t.pump();
      final beforeStopAuto = net.lanSearches;
      m.stopAutoRefresh();
      await t.pump(const Duration(seconds: 45));
      expect(net.lanSearches, beforeStopAuto);
    });

    testWidgets('manual Refresh all cancels in-flight background scan and strictly serializes net.lanSearch', (t) async {
      final start = t.binding.clock.now();
      final freshServer = rec('Fresh Manual Q3', '192.168.1.90', 27960, ping: 1);
      final net = FakeNet(lan: const [], answers: <String, ServerRecord>{});
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);

      // Hold the 15 s background rediscovery inside net.lanSearch.
      final bgHold = Completer<void>();
      net.lanHold = bgHold;
      await t.pump(const Duration(seconds: 15));
      expect(m.lanBackgroundScanning, isTrue);
      expect(m.scanning, isFalse);
      expect(net.lanSearches, 2);
      final bgCancelled = net.lastLanCancelled!;

      // Manual Refresh all cancels the background scan and waits for _lanSearchInFlight before calling net.lanSearch.
      net.lan = [freshServer];
      final manualRun = m.refreshAll();
      await t.pump();
      expect(m.scanning, isTrue);
      expect(bgCancelled(), isTrue, reason: 'manual Refresh all must cancel in-flight background scan');
      expect(net.lanSearches, 2, reason: 'manual Refresh all must await in-flight lanSearch before starting');

      // Release the cancelled background scan: manual scan proceeds sequentially with forcePingSweep: true.
      net.lanHold = null;
      bgHold.complete();
      await manualRun;
      await t.pump();
      expect(net.lanSearches, 3);
      expect(net.maxConcurrentLanSearches, 1, reason: 'net.lanSearch calls must never overlap');
      expect(net.lanSearchCalls.last, (includePingSweep: true, forcePingSweep: true));
      expect(m.scanning, isFalse);
      expect(m.lan.rows.map((r) => r.rec.name), ['Fresh Manual Q3']);

      // Manual Quick refresh also cancels an in-flight background scan and waits for _lanSearchInFlight before probing.
      net.answers['192.168.1.90:27960'] = freshServer.copyWith(players: 9);
      final bgHold2 = Completer<void>();
      net.lanHold = bgHold2;
      await t.pump(const Duration(seconds: 60));
      expect(m.lanBackgroundScanning, isTrue);
      expect(m.scanning, isFalse);
      final bgCancelled2 = net.lastLanCancelled!;
      net.probed.clear();

      final quickRun = m.quickRefresh();
      await t.pump();
      expect(m.scanning, isTrue);
      expect(bgCancelled2(), isTrue, reason: 'Quick refresh must cancel in-flight background scan');
      expect(net.probed, isEmpty, reason: 'Quick refresh must await _lanSearchInFlight before probing rows');

      net.lanHold = null;
      bgHold2.complete();
      await quickRun;
      await t.pump();
      expect(net.probed, contains('192.168.1.90:27960'));
      expect(m.lan.rows.single.rec.players, 9);
      expect(m.scanning, isFalse);
    });

    testWidgets('manual Stop refresh rearms LAN rediscovery, while stopAutoRefresh suppresses resume discovery', (t) async {
      final start = t.binding.clock.now();
      final net = FakeNet(lan: const []);
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);

      // Start Refresh all, then manually press Stop refresh.
      final hold = Completer<void>();
      net.lanHold = hold;
      final run = m.refreshAll();
      await t.pump();
      expect(m.scanning, isTrue);
      m.stopRefresh();
      expect(m.scanning, isFalse);
      net.lanHold = null;
      hold.complete();
      await run;

      // Automatic rediscovery must still fire at 15 s after manual Stop refresh.
      await t.pump(const Duration(seconds: 15));
      expect(net.lanSearches, 3, reason: 'manual Stop refresh must rearm LAN rediscovery timer');

      // After stopAutoRefresh(), minimize + stale restore must NOT trigger background discovery.
      m.stopAutoRefresh();
      m.setAppLifecycle(hidden: true, inactive: false, stateName: 'hidden');
      await t.pump(const Duration(seconds: 30));
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await t.pump();
      expect(net.lanSearches, 3, reason: 'stopAutoRefresh must suppress resume background discovery');
    });

    testWidgets('interrupted recovery inside 3 s cooldown retries when cooldown ends, and network recovery gets a full sweep', (t) async {
      final start = t.binding.clock.now();
      final net = FakeNet(lan: const [])..lanDown = true;
      final m = model(
        net: net,
        now: () => t.binding.clock.now(),
        mono: () => t.binding.clock.now().difference(start),
      );
      addTearDown(m.dispose);
      m.startAutoRefresh();
      m.setTab(ServersTab.lan);
      await t.pump();
      expect(net.lanSearches, 1);
      expect(m.lan.note, 'No network here.');

      // Network comes up before 120 s: next rediscovery pass must run a full pingSweep because the offline pass did not sweep.
      net.lanDown = false;
      await t.pump(const Duration(seconds: 15));
      expect(net.lanSearches, 2);
      expect(net.lanSearchCalls.last, (includePingSweep: true, forcePingSweep: false));

      // Hide for 20 s (stale), restore with held background scan, then blip hidden -> resumed within 1 s.
      m.setAppLifecycle(hidden: true, inactive: false, stateName: 'hidden');
      await t.pump(const Duration(seconds: 20));
      final hold = Completer<void>();
      net.lanHold = hold;
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await t.pump();
      expect(net.lanSearches, 3);
      expect(m.lanBackgroundScanning, isTrue);

      // Blip at +1 s cancels the in-flight recovery scan (marks pending) inside the 3 s cooldown.
      await t.pump(const Duration(seconds: 1));
      m.setAppLifecycle(hidden: true, inactive: false, stateName: 'hidden');
      net.lanHold = null;
      hold.complete();
      await t.pump();
      m.setAppLifecycle(hidden: false, inactive: false, stateName: 'resumed');
      await t.pump();
      expect(net.lanSearches, 3, reason: 'still inside 3 s cooldown');

      // After remaining 2 s of cooldown (NOT 15 s), pending recovery runs automatically.
      await t.pump(const Duration(seconds: 2));
      expect(net.lanSearches, 4, reason: 'pending recovery retries when 3 s cooldown expires');
    });
  });

}
