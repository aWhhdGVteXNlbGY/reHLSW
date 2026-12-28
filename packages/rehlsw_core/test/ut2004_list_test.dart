// UT2004 engine games in the list (live: 714 listed servers, 2 shown): the masters list the native query port,
// where only the engine's own query answers. The list probe asks it and reads its answer.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/gs1.dart';
import 'package:rehlsw_core/src/query/ut2004.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

List<int> utStr(String s) => [s.length + 1, ...s.codeUnits, 0];

Uint8List nativeInfo({int players = 5, int max = 16}) {
  final b = BytesBuilder()
    ..add([0x80, 0, 0, 0, 0]) // answer, number 0
    ..add(List<int>.filled(13, 0)) // server id, address, ports
    ..add(utStr('Berlin Onslaught'))
    ..add(utStr('ONS-Torlan'))
    ..add(utStr('ONSOnslaughtGame'));
  final n = ByteData(8)
    ..setInt32(0, players, Endian.little)
    ..setInt32(4, max, Endian.little);
  b
    ..add(n.buffer.asUint8List())
    ..add(List<int>.filled(12, 0));
  return b.takeBytes();
}

void main() {
  final ut = GameDef(key: 'ut2004', name: 'Unreal Tournament 2004', family: 'gs1', onlineSource: 'ut2k4');
  final ut99 = GameDef(key: 'ut99', name: 'Unreal Tournament', family: 'gs1', onlineSource: 'gs1:ut');
  final f = Gamespy1Family();

  test('the probes of a UT2004 engine game start with the native request; other GameSpy games keep theirs', () {
    expect(f.probes(ut).first, utInfoRequest);
    expect(f.probes(ut).length, 3);
    expect(f.probes(ut99), isNot(contains(utInfoRequest)));
  });

  test('the native players answer (recorded 2026-11-28): name, score, ping; a cut packet keeps the whole players', () {
    final p = Uint8List.fromList([
      0x80, 0, 0, 0, 2,
      0x1a, 0, 0, 0, 0x0c, ..."Rick O'Shea".codeUnits, 0, 0x37, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0,
      0x19, 0, 0, 0, 0x0b, ...'Pat Mycock'.codeUnits, 0, 0x37, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0,
    ]);
    expect(parseUtPlayers(p), [("Rick O'Shea", 3, 55), ('Pat Mycock', 2, 55)]);
    expect(parseUtPlayers(p.sublist(0, p.length - 6)), [("Rick O'Shea", 3, 55)]);
    expect(parseUtPlayers(Uint8List.fromList([0x80, 0, 0, 0, 1, 9, 9])), isEmpty);
    // Team score entries have pid == 0 and must not appear as players
    final teams = Uint8List.fromList([
      0x80, 0, 0, 0, 2,
      0, 0, 0, 0, 0x09, ...'Red Team'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      0, 0, 0, 0, 0x0a, ...'Blue Team'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ]);
    expect(parseUtPlayers(teams), isEmpty);
  });

  test('UT2004 live query reads all rules packets, cleans map colour bytes, and merges mutators into AddOns + GoalScore into Limits', () async {
    Uint8List rulesPkt(List<(String, String)> pairs) {
      final b = BytesBuilder()..add([0x80, 0, 0, 0, 1]);
      for (final (k, v) in pairs) {
        b..add(utStr(k))..add(utStr(v));
      }
      return b.takeBytes();
    }

    final mapWithColor = String.fromCharCodes([0x1B, 0x40, 0xF8, 0x40, ...'DM-FST-Sacrifice]['.codeUnits]);
    final infoPkt = () {
      final b = BytesBuilder()
        ..add([0x80, 0, 0, 0, 0])
        ..add(List<int>.filled(13, 0))
        ..add(utStr('HoC Community Freon'))
        ..add(utStr(mapWithColor))
        ..add(utStr('Freon'));
      final n = ByteData(8)..setInt32(0, 0, Endian.little)..setInt32(4, 20, Endian.little);
      b..add(n.buffer.asUint8List())..add(List<int>.filled(12, 0));
      return b.takeBytes();
    }();

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('74.91.115.167', 7778)
      ..on(utInfoRequest, [infoPkt])
      ..on(utRulesRequest, [
        rulesPkt([('ServerVersion', '3369'), ('ServerMode', 'dedicated'), ('GameSpeed', '1.08'), ('Mutator', 'MutWeaponConfigV5'), ('Mutator', 'MutSoLToolz')]),
        rulesPkt([('Mutator', 'MutVendetta'), ('TimeLimit', '45'), ('GoalScore', '10')]),
      ])
      ..on(utPlayersRequest, [
        Uint8List.fromList([0x80, 0, 0, 0, 2, 0, 0, 0, 0, 0x09, ...'Red Team'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
      ]);

    final cat = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - _addons.yml\n',
      'games/_addons.yml': 'addons:\n  UT2:\n    - Type: Plugin\n      Name: GameSpeed\n      LongName: GameSpeed\n      ParamRule: GameSpeed\n      Mutator: MutGameSpeed\n',
    }));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final res = await clock.run(() => Queries(env).live(ut, '74.91.115.167', 7777, queryPort: 7778));
    expect(res.info?.map, 'DM-FST-Sacrifice][');
    expect(res.info?.mode, 'Freon');
    expect(res.players, isEmpty);
    final lines = {for (final (k, v) in detailLines(cat, ut, res)) k: v};
    expect(lines['Limits'], '45 min, 10 frags');
    expect(lines['Mode'], 'Freon');
    expect(lines['AddOns'], 'GameSpeed v1.08, MutWeaponConfigV5, MutSoLToolz, MutVendetta');
  });

  test('a native answer on the listed query port becomes a row with the game port', () {
    final r = f.parse(ut, nativeInfo(), const Endpoint('203.0.113.9', 7778), 41)!;
    expect((r.name, r.map, r.mode, r.players, r.max, r.port, r.queryPort, r.pingMs),
        ('Berlin Onslaught', 'ONS-Torlan', 'ONSOnslaughtGame', 5, 16, 7777, 7778, 41));
    // only for these games, and never from a cut or wild packet
    expect(f.parse(ut99, nativeInfo(), const Endpoint('203.0.113.9', 7778), 41), isNull);
    expect(f.parse(ut, nativeInfo().sublist(0, 25), const Endpoint('203.0.113.9', 7778), 41), isNull);
    expect(f.parse(ut, nativeInfo(players: -3), const Endpoint('203.0.113.9', 7778), 41), isNull);
    expect(f.parse(ut, Uint8List.fromList([0x80, ...List<int>.filled(60, 0xFF)]), const Endpoint('203.0.113.9', 7778), 41), isNull);
  });

  test('UT2004 list probe fetches native rules for ServerVersion and GamePassword', () async {
    final rules = BytesBuilder()
      ..add([0x80, 0, 0, 0, 1])
      ..add(utStr('ServerVersion'))..add(utStr('3369'))
      ..add(utStr('GamePassword'))..add(utStr('True'));
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('203.0.113.9', 7778)
      ..on(utInfoRequest, [nativeInfo()])
      ..on(utRulesRequest, [rules.takeBytes()]);
    final cat = Catalog.build(MapCatalogFiles({'games/index.yml': 'files: []\n'}));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final rec = await clock.run(() => f.probe(env, ut, const Endpoint('203.0.113.9', 7778)));
    expect(rec, isNotNull);
    expect(rec!.version, '3369');
    expect(rec.password, isTrue);
    expect(rec.port, 7777);
  });

  test('bulkProbe parses UT99 gs1 info + basic replies directly (answered > 0) and restricts rest to basic-only endpoints', () async {
    final cat = shippedCatalog();
    final ut99Def = cat.byKey('ut99')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10, gapMs: 5);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final q = Queries(env);
    final fam = q.families.of(ut99Def)!;

    final eps = <Endpoint>[];
    // 64 UT99 servers answering both \info\ and \basic\ (half \info\ first, half \basic\ first).
    for (var i = 0; i < 64; i++) {
      final ep = Endpoint('203.0.113.${1 + i ~/ 4}', 7778 + (i % 4) * 10);
      final info = latin1Bytes('\\hostname\\UT99 Srv $i\\hostport\\${ep.port - 1}\\mapname\\DM-Deck16][\\numplayers\\2\\maxplayers\\16\\gametype\\DeathMatchPlus\\final\\\\queryid\\1.1');
      final basic = latin1Bytes('\\gamename\\ut\\gamever\\469\\location\\0\\final\\\\queryid\\1.2');
      final srv = net.udpServer(ep.host, ep.port);
      if (i.isEven) {
        srv
          ..on(gs1Info, [info])
          ..on(gs1Basic, [basic]);
      } else {
        srv
          ..on(gs1Info, [basic, info]);
      }
      eps.add(ep);
    }
    // 2 servers answering only \basic\ (no \info\): must go into rest for _single fallback.
    const basicOnly1 = Endpoint('203.0.113.50', 7778);
    const basicOnly2 = Endpoint('203.0.113.51', 7778);
    for (final ep in [basicOnly1, basicOnly2]) {
      net.udpServer(ep.host, ep.port).on(gs1Basic, [latin1Bytes('\\gamename\\ut\\gamever\\469\\final\\\\queryid\\1.1')]);
      eps.add(ep);
    }
    // 2 silent ports on live IP 203.0.113.1: must NOT be added to rest.
    const silentOnLiveIp1 = Endpoint('203.0.113.1', 9001);
    const silentOnLiveIp2 = Endpoint('203.0.113.1', 9002);
    eps.addAll([silentOnLiveIp1, silentOnLiveIp2]);
    // 2 foreign Unreal servers on the UT99 list: rejected by gameSpyNameOk after \basic\ merge.
    for (var j = 0; j < 2; j++) {
      final ep = Endpoint('203.0.113.${60 + j}', 7778);
      net.udpServer(ep.host, ep.port)
        ..on(gs1Info, [latin1Bytes('\\hostname\\Foreign Unreal\\hostport\\7777\\mapname\\DmAriza\\numplayers\\1\\maxplayers\\16\\final\\\\queryid\\1.1')])
        ..on(gs1Basic, [latin1Bytes('\\gamename\\unreal\\gamever\\227\\final\\\\queryid\\1.2')]);
      eps.add(ep);
    }

    final streamed = <ServerRecord>[];
    final res = await clock.run(() => bulkProbe(env, fam, ut99Def, eps, onRow: streamed.add));
    expect(res.found.length, 64, reason: 'all 64 UT99 servers parsed directly in bulk without dumping to _single');
    expect(streamed.length, greaterThanOrEqualTo(64));
    expect(res.found.every((r) => r.version == '469' && r.gameKey == 'ut'), isTrue,
        reason: 'gs1 \\basic\\ gamever and gamename merged into every UT99 row');
    expect(res.rest, unorderedEquals([basicOnly1, basicOnly2]),
        reason: 'only basic-only endpoints go to rest; silent ports on live IPs are excluded');
  });

  test('bulkProbe parses UT2004 native 0x80 info + pipelined rules directly (answered > 0, empty rest)', () async {
    final cat = shippedCatalog();
    final ut2k4 = cat.byKey('ut2004')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final q = Queries(env);
    final fam = q.families.of(ut2k4)!;

    final rulesBytes = (BytesBuilder()
          ..add([0x80, 0, 0, 0, 1])
          ..add(utStr('ServerVersion'))
          ..add(utStr('3369'))
          ..add(utStr('GamePassword'))
          ..add(utStr('True')))
        .takeBytes();

    final eps = <Endpoint>[];
    for (var i = 0; i < 64; i++) {
      final ep = Endpoint('203.0.114.${1 + i ~/ 4}', 7778 + (i % 4) * 10);
      net.udpServer(ep.host, ep.port)
        ..on(utInfoRequest, [nativeInfo(players: i % 8, max: 16)])
        ..on(utRulesRequest, [rulesBytes]);
      eps.add(ep);
    }
    // Silent ports on live IPs must not trigger _single fallback.
    eps.addAll([
      const Endpoint('203.0.114.1', 9010),
      const Endpoint('203.0.114.2', 9010),
    ]);

    final streamed = <ServerRecord>[];
    final res = await clock.run(() => bulkProbe(env, fam, ut2k4, eps, onRow: streamed.add));
    expect(res.found.length, 64);
    expect(res.rest, isEmpty);
    expect(streamed, isNotEmpty);
    expect(res.found.every((r) => r.version == '3369' && r.password), isTrue);
  });

  test('UT2004 live query emits onPartial immediately, skips utPlayersRequest on 0 players, gates rules, and fetches players when > 0', () async {
    Uint8List rulesPkt(List<(String, String)> pairs) {
      final b = BytesBuilder()..add([0x80, 0, 0, 0, 1]);
      for (final (k, v) in pairs) {
        b..add(utStr(k))..add(utStr(v));
      }
      return b.takeBytes();
    }

    final cat = shippedCatalog();
    final ut2k4 = cat.byKey('ut2004')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 35);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final q = Queries(env);

    // 1) Empty UT2004 server (0 players, 35 ms RTT): skips utPlayersRequest, emits onPartial at 35 ms.
    const emptyHost = '74.91.115.200';
    final emptySrv = net.udpServer(emptyHost, 7778)
      ..on(utInfoRequest, [nativeInfo(players: 0, max: 32)])
      ..on(utRulesRequest, [
        rulesPkt([('ServerVersion', '3369'), ('TimeLimit', '20')]),
      ]);
    final partials = <(int ms, String? name, bool playersReceived)>[];
    final t0 = clock.nowMs();
    final resEmpty = await clock.run(
      () => q.live(
        ut2k4,
        emptyHost,
        7777,
        queryPort: 7778,
        onPartial: (p) => partials.add((clock.nowMs() - t0, p.info?.name, p.playersReceived)),
      ),
    );
    final emptyMs = clock.nowMs() - t0;
    expect(partials.length, 1);
    expect(partials.single.$1, lessThan(60), reason: 'onPartial fires right after utInfoRequest');
    expect(partials.single.$2, 'Berlin Onslaught');
    expect(partials.single.$3, isTrue);
    expect(resEmpty.playersReceived, isTrue);
    expect(resEmpty.players, isEmpty);
    expect(resEmpty.rule('ServerVersion'), '3369');
    expect(emptyMs, lessThan(350), reason: 'empty UT2004 server must not stall 1800ms on utPlayersRequest');
    expect(emptySrv.got.any((p) => bytesEqual(p, utPlayersRequest)), isFalse);

    // 2) Tracking tick (rules: false) on empty server skips both utRulesRequest and utPlayersRequest.
    final beforeTrack = emptySrv.got.length;
    final t1 = clock.nowMs();
    final resTrack = await clock.run(() => q.track(ut2k4, emptyHost, 7777, queryPort: 7778, rules: false));
    final trackMs = clock.nowMs() - t1;
    final trackPkts = emptySrv.got.sublist(beforeTrack);
    expect(trackPkts.length, 1);
    expect(bytesEqual(trackPkts.single, utInfoRequest), isTrue);
    expect(resTrack.playersReceived, isTrue);
    expect(resTrack.rules, isEmpty, reason: 'rules: false must leave res.rules empty so ServerTracker preserves tick-1 rules');
    expect(trackMs, lessThan(80));

    // 3) Populated UT2004 server (players > 0): still fetches player list and rules.
    const busyHost = '74.91.115.201';
    final playersPkt = Uint8List.fromList([
      0x80, 0, 0, 0, 2,
      0x1a, 0, 0, 0, 0x06, ...'Alice'.codeUnits, 0, 0x20, 0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0,
      0x1b, 0, 0, 0, 0x04, ...'Bob'.codeUnits, 0, 0x28, 0, 0, 0, 9, 0, 0, 0, 0, 0, 0, 0,
    ]);
    final busySrv = net.udpServer(busyHost, 7778)
      ..on(utInfoRequest, [nativeInfo(players: 2, max: 16)])
      ..on(utRulesRequest, [rulesPkt([('ServerVersion', '3369')])])
      ..on(utPlayersRequest, [playersPkt]);

    final t2 = clock.nowMs();
    final resBusy = await clock.run(() => q.live(ut2k4, busyHost, 7777, queryPort: 7778));
    final busyMs = clock.nowMs() - t2;
    expect(resBusy.playersReceived, isTrue);
    expect(resBusy.players.map((p) => p.name), ['Alice', 'Bob']);
    expect(resBusy.rule('ServerVersion'), '3369');
    expect(busySrv.got.any((p) => bytesEqual(p, utPlayersRequest)), isTrue);
    expect(busyMs, lessThan(650));

    // 4) ServerTracker tick 2 (rules: false) preserves tick 1 cvars and limits on UT2004 native servers.
    const trackHost = '74.91.115.202';
    net.udpServer(trackHost, 7778)
      ..on(utInfoRequest, [nativeInfo(players: 2, max: 16)])
      ..on(utRulesRequest, [
        rulesPkt([
          ('ServerVersion', '3369'),
          ('TimeLimit', '4'),
          ('GoalScore', '2'),
          ('FriendlyFire', '0'),
        ]),
      ])
      ..on(utPlayersRequest, [playersPkt]);
    final answers = <LiveResult>[];
    final tickPartials = <LiveResult>[];
    final tracker = ServerTracker(
      q,
      ut2k4,
      trackHost,
      7777,
      queryPort: 7778,
      onPartial: tickPartials.add,
      onAnswer: (res, ok) {
        if (ok) answers.add(res);
      },
    );
    await clock.run(() async {
      await tracker.start();
      await clock.delay(2500);
      tracker.stop();
    });
    expect(answers.length, greaterThanOrEqualTo(2));
    String? lineOf(LiveResult r, String label) {
      for (final (k, v) in detailLines(cat, ut2k4, r)) {
        if (k == label) return v;
      }
      return null;
    }

    expect(answers[0].rules.length, greaterThanOrEqualTo(5));
    expect(lineOf(answers[0], 'Limits'), '4 min, 2 frags');
    expect(lineOf(answers[0], 'Version'), 'v3369');
    expect(answers[1].rules.length, answers[0].rules.length);
    expect(lineOf(answers[1], 'Limits'), '4 min, 2 frags');
    expect(lineOf(answers[1], 'Version'), 'v3369');
    expect(tickPartials.last.rules.length, answers[0].rules.length);
  });
}
