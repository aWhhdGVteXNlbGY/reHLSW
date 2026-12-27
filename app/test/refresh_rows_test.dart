// 05 L31: scoped Quick refresh, live single-row refresh, and multi-select row-menu Refresh.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/widgets/menus.dart' show MenuShots;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart' show pumpSkin, settle;
import 'support.dart';

class _HeldRequeryNet extends FakeNet {
  Completer<List<ServerRecord>>? requeryHold;
  bool Function()? lastCancelled;
  bool throwOnRequery = false;
  List<Endpoint> lastEndpoints = const <Endpoint>[];
  List<String> statuses = <String>[];

  _HeldRequeryNet({super.internet, super.answers});

  @override
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
  }) async {
    requeries++;
    lastEndpoints = List<Endpoint>.of(eps);
    lastCancelled = cancelled;
    if (throwOnRequery) {
      throw StateError('network down');
    }
    final h = requeryHold;
    if (h != null) {
      return h.future;
    }
    final out = <ServerRecord>[];
    for (final e in eps) {
      final f = answers['${e.host}:${e.port}'];
      if (f != null) {
        out.add(f);
        found?.call(f);
      }
    }
    return out;
  }
}

void main() {
  test('05 L31: Refresh of selected rows asks them once per game, keeps answers, marks the silent one', () async {
    final net = q3Net();
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    final rows = m.view.take(3).toList();
    expect(rows.map((r) => r.rec.name), everyElement(isNot(endsWith(' new'))));
    // the third server stops answering
    net.answers.remove('${rows[2].rec.host}:${rows[2].rec.port}');
    final before = net.requeries;
    await m.refreshRows(rows);
    expect(net.requeries - before, 1, reason: 'one list pass for the one game');
    expect(rows[0].rec.name, endsWith(' new'));
    expect(rows[1].rec.name, endsWith(' new'));
    expect(rows[0].rec.players, 7);
    expect(rows[2].online, isFalse, reason: 'no answer: the row goes silent');
    m.dispose();
  });

  test('refreshRows cancels cleanly on stopAllRefreshes and catches net.requery errors', () async {
    final net = _HeldRequeryNet()..requeryHold = Completer<List<ServerRecord>>();
    final m = model(net: net);
    addTearDown(m.dispose);
    final row = ListRow(rec('Alpha', '198.51.100.1', 27960, players: 2), query: const Endpoint('198.51.100.1', 27960));
    final rows = <ListRow>[row];

    final inflight = m.refreshRows(rows);
    expect(net.lastCancelled, isNotNull);
    expect(net.lastCancelled!(), isFalse);

    m.stopAllRefreshes();
    expect(net.lastCancelled!(), isTrue);

    net.requeryHold!.complete([rec('Alpha updated', '198.51.100.1', 27960, players: 9)]);
    await inflight;
    expect(row.rec.name, 'Alpha', reason: 'cancelled refresh must not mutate rows');

    net
      ..requeryHold = null
      ..throwOnRequery = true;
    await expectLater(m.refreshRows(rows), completes);
    expect(row.rec.name, 'Alpha');
  });

  test('scoped quickRefresh pings only filtered view rows and sets exact Asking count', () async {
    final initial = <ServerRecord>[
      rec('Alpha DM', '198.51.100.1', 27960, map: 'q3dm6', players: 4, ping: 30),
      rec('Alpha CTF', '198.51.100.2', 27960, map: 'q3ctf1', players: 8, ping: 45, mode: 'CTF'),
      rec('Beta Rail', '198.51.100.3', 27960, map: 'q3dm17', players: 2, ping: 80),
      rec('Gamma Duel', '198.51.100.4', 27960, map: 'q3tourney2', players: 1, ping: 120),
    ];
    final answers = <String, ServerRecord>{
      for (final r in initial) '${r.host}:${r.port}': r.copyWith(players: r.players + 1, pingMs: r.pingMs - 5),
    };
    final net = _HeldRequeryNet(internet: <String, List<ServerRecord>>{q3: initial}, answers: answers);
    final m = model(net: net);
    addTearDown(m.dispose);
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.internetList!.rows, hasLength(4));

    // Narrow to 2 rows with Name filter.
    m.setFilters(name: 'alpha');
    expect(m.view, hasLength(2));

    String? seenStatus;
    void watchStatus() {
      final s = m.internetList?.status ?? '';
      if (s.isNotEmpty) seenStatus = s;
    }

    m.addListener(watchStatus);
    net.requeryHold = Completer<List<ServerRecord>>();
    final run = m.quickRefresh();
    expect(seenStatus, 'Asking 2 servers');
    expect(net.lastEndpoints, const <Endpoint>[Endpoint('198.51.100.1', 27960), Endpoint('198.51.100.2', 27960)]);
    net.requeryHold!.complete(<ServerRecord>[answers['198.51.100.1:27960']!, answers['198.51.100.2:27960']!]);
    await run;
    m.removeListener(watchStatus);

    // Filtered rows updated; off-filter rows stayed untouched.
    final byHost = <String, ListRow>{for (final r in m.internetList!.rows) r.rec.host: r};
    expect(byHost['198.51.100.1']!.rec.players, 5);
    expect(byHost['198.51.100.2']!.rec.players, 9);
    expect(byHost['198.51.100.3']!.rec.players, 2);
    expect(byHost['198.51.100.4']!.rec.players, 1);

    // Auto quickRefresh still refreshes the full list even while filters are active.
    net.requeryHold = null;
    await m.quickRefresh(auto: true);
    expect(net.lastEndpoints, hasLength(4));

    // Unfiltered manual quickRefresh refreshes all rows.
    m.resetFilters();
    expect(m.filtersAtReset, isTrue);
    await m.quickRefresh();
    expect(net.lastEndpoints, hasLength(4));
  });

  test('refreshRow updates live fields, invalidates modes, enforces cooldown and in-flight dedup', () async {
    var clock = DateTime(2026, 12, 27, 12, 0, 0);
    final initial = <ServerRecord>[
      rec('Alpha', '198.51.100.1', 27960, map: 'q3dm6', players: 4, ping: 40, mode: 'FFA'),
      rec('Beta', '198.51.100.2', 27960, map: 'q3dm17', players: 2, ping: 60, mode: 'Duel'),
    ];
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{q3: initial},
      answers: <String, ServerRecord>{
        '198.51.100.1:27960': rec('Alpha', '198.51.100.1', 27960, map: 'q3dm17', players: 11, ping: 19, mode: 'Instagib'),
      },
    );
    final m = model(net: net, now: () => clock);
    addTearDown(m.dispose);
    m.chooseGame(q3);
    await pumpEventQueue();
    final row = m.view.firstWhere((r) => r.rec.host == '198.51.100.1');
    expect(m.modes, contains('FFA'));
    expect(m.modes, isNot(contains('Instagib')));

    // Immediately after scan (< 5 s cooldown), non-forced refreshRow is skipped.
    await m.refreshRow(row);
    expect(net.probed, isEmpty);

    // Advance past cooldown: auto refreshRow queries live and updates fields + modes.
    clock = clock.add(const Duration(seconds: 6));
    net.probeHold = Completer<void>();
    final first = m.refreshRow(row);
    final dup = m.refreshRow(row);
    expect(net.probed, const <String>['198.51.100.1:27960'], reason: 'concurrent in-flight ping deduplicated');
    net.probeHold!.complete();
    await Future.wait(<Future<void>>[first, dup]);
    net.probeHold = null;

    expect(row.rec.map, 'q3dm17');
    expect(row.rec.players, 11);
    expect(row.rec.pingMs, 19);
    expect(row.rec.mode, 'Instagib');
    expect(m.modes, contains('Instagib'));

    // Within 5 s cooldown after answer: auto refreshRow skips, force: true queries immediately.
    clock = clock.add(const Duration(seconds: 2));
    await m.refreshRow(row);
    expect(net.probed, hasLength(1));

    net.answers.remove('198.51.100.1:27960');
    await m.refreshRow(row, force: true);
    expect(net.probed, hasLength(2));
    expect(row.online, isFalse);

    // Invite-only rows without queryable host/port are skipped cleanly.
    final inviteRow = ListRow(
      const ServerRecord(name: 'Wardogs', game: 'WARDOGS', players: 10, max: 64, map: 'Alps', pingMs: 0, host: '', port: 0, invite: 'https://join.wardogs.example/abc'),
      query: const Endpoint('', 0),
    );
    await m.refreshRow(inviteRow, force: true);
    expect(net.probed, hasLength(2));
  });

  testWidgets('clicking a row refreshes live when Preview is closed and avoids double-query when Preview is open', (t) async {
    var clock = DateTime(2026, 12, 27, 12, 0, 0);
    final net = q3Net();
    final m = model(net: net, now: () => clock);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));

    // Preview closed: clicking a row past cooldown calls refreshRow and updates it live.
    final ui = UiSettings(m.settings)..setInfo(false);
    await pumpApp(t, m, ui: ui);
    await t.pump();
    clock = clock.add(const Duration(seconds: 6));

    final target = m.view[1];
    expect(target.rec.players, isNot(7));
    await t.tap(find.byKey(ValueKey<String>('row:${target.key}')));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    expect(net.probed, contains('${target.rec.host}:${target.rec.port}'));
    expect(target.rec.players, 7);

    // Preview open: DetailsController handles live query, no extra refreshRow probe.
    ui.setInfo(true);
    await t.pump();
    clock = clock.add(const Duration(seconds: 6));
    net.probed.clear();
    net.lives.clear();
    final nextRow = m.view[2];
    await t.tap(find.byKey(ValueKey<String>('row:${nextRow.key}')));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    expect(net.probed, isEmpty, reason: 'no duplicate probe when Preview is open');
    expect(net.lives, contains('${nextRow.rec.host}:${nextRow.rec.port}'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('multi-select Ctrl+Click / Shift+Click and right-click Refresh / Refresh N servers', (t) async {
    MenuShots.on = true;
    addTearDown(() => MenuShots.on = false);
    final (m, _, net) = await pumpSkin(t, '2003');
    final r0 = m.view[0];
    final r1 = m.view[1];
    final r2 = m.view[2];
    final r3 = m.view[3];

    // Single row right-click shows Refresh and refreshes only that row.
    final gSingle = await t.startGesture(
      t.getCenter(find.byKey(ValueKey<String>('row:${r0.key}'))),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gSingle.up();
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('row-menu:refresh')), findsOneWidget);
    expect(MenuShots.text, contains(' | Refresh | '));
    net.probed.clear();
    await t.tap(find.byKey(const ValueKey<String>('row-menu:refresh')));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    expect(net.probed, <String>['${r0.rec.host}:${r0.rec.port}']);
    expect(r0.rec.name, endsWith(' new'));

    // Select r1, Shift+Click r2 (contiguous range), Ctrl+Click r3 (toggle in) -> 3 rows selected.
    await t.tapAt(t.getCenter(find.byKey(ValueKey<String>('row:${r1.key}'))));
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.tapAt(t.getCenter(find.byKey(ValueKey<String>('row:${r2.key}'))));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.tapAt(t.getCenter(find.byKey(ValueKey<String>('row:${r3.key}'))));
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(m.selection.map((r) => r.key).toList(), <String>[r1.key, r2.key, r3.key]);

    // Right-click inside multi-selection keeps all 3 selected and offers Refresh 3 servers.
    final gMulti = await t.startGesture(
      t.getCenter(find.byKey(ValueKey<String>('row:${r2.key}'))),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gMulti.up();
    await t.pump();
    await t.pump();
    expect(m.selection, hasLength(3));
    expect(MenuShots.text, contains(' | Refresh 3 servers | '));

    final reqBefore = net.requeries;
    await t.tap(find.byKey(const ValueKey<String>('row-menu:refresh')));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
    expect(net.requeries, reqBefore + 1);
    expect(r1.rec.name, endsWith(' new'));
    expect(r2.rec.name, endsWith(' new'));
    expect(r3.rec.name, endsWith(' new'));
    expect(m.view[4].rec.name, isNot(endsWith(' new')), reason: 'unselected rows untouched');

    // Filtering prunes multi-selected keys that leave view.
    m.setFilters(name: r1.rec.name);
    await t.pump();
    expect(m.selection.map((r) => r.key).toList(), <String>[r1.key]);
    m.resetFilters();
    await t.pump();
    expect(m.selection.map((r) => r.key).toList(), <String>[r1.key]);
    await settle(t);
  });
}
