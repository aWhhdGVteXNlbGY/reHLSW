/// Regression tests for TimedUdpLink rxAt ping accuracy, MasterGate cancellation, bulkProbe caps,
/// utf8Of truncated multi-byte salvage, and stripSwat4Tags.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;
import 'uncovered_paths_test.dart' show a2sInfo, infoReq;

/// Fake UDP link whose packet arrived at [rxAtMs] even if the caller polls receiveTimed much later.
class _DelayedReadUdp implements UdpLink, TimedUdpLink, ReusableUdpLink {
  _DelayedReadUdp(this._clock, this._reply, this._rttMs);
  final FakeClock _clock;
  final Uint8List _reply;
  final int _rttMs;
  int _rxAt = 0;
  bool _delivered = false;
  bool _closed = false;

  @override
  bool get isAlive => !_closed;

  @override
  void drain() {}

  @override
  Future<void> send(List<int> b) async {
    _rxAt = _clock.nowMs() + _rttMs;
    _delivered = false;
  }

  @override
  Future<(Uint8List, int)?> receiveTimed(int timeoutMs) async {
    if (_delivered) {
      await _clock.delay(timeoutMs);
      return null;
    }
    // Simulate caller scheduling lag of 180 ms after the packet already arrived at _rxAt.
    await _clock.delay(_rttMs + 180);
    _delivered = true;
    return (_reply, _rxAt);
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async => (await receiveTimed(timeoutMs))?.$1;

  @override
  void close() {
    _closed = true;
  }
}

void main() {
  test('TimedUdpLink rxAt computes ping from socket arrival time unaffected by receive queue lag', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
    final cs16 = Rig.catalog.byKey('counterstrike16')!;
    final reply = Uint8List.fromList(a2sInfo('Low Ping', 'de_dust2', 4, 16, proto: 48));
    final udp = _DelayedReadUdp(clock, reply, 23);

    final live = await clock.run(() => Queries(env).track(cs16, '198.51.100.80', 27015, rules: false, udp: udp));
    expect(live.info?.name, 'Low Ping');
    expect(live.info?.pingMs, 23, reason: 'ping uses rxAt (23 ms), not 203 ms receive lag');
    udp.close();
  });

  test('MasterGate.open cancels promptly during wait without advancing _next[key]', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['m.example.test'] = '198.51.100.81';
    final gate = MasterGate(clock, WireGate(clock));

    await clock.run(() async {
      // First open succeeds immediately and sets next window to now + 5000 ms.
      final first = await gate.open(net, 'm.example.test', 27010);
      expect(first, '198.51.100.81');

      // Second open is cancelled after 200 ms: must return null promptly and NOT advance _next[key].
      var cancel = false;
      unawaited(clock.delay(200).then((_) => cancel = true));
      final tCancel0 = clock.nowMs();
      final cancelledOpen = await gate.open(net, 'm.example.test', 27010, cancelled: () => cancel);
      final cancelDur = clock.nowMs() - tCancel0;
      expect(cancelledOpen, isNull);
      expect(cancelDur, lessThan(500));

      // After waiting remaining ~4800 ms (total 5000 ms since first open), next open succeeds immediately.
      await clock.delay(4850);
      final t3 = clock.nowMs();
      final third = await gate.open(net, 'm.example.test', 27010);
      expect(third, '198.51.100.81');
      expect(clock.nowMs() - t3, lessThan(50), reason: 'cancelled call did not push the 5s window forward');
    });
  });

  test('bulkProbe aborts silent 16+ port host even on non-massive lists and caps Round-0 empty ports at 64 (preserving 63)', () async {
    // 1) Non-massive list (< 1000) with a 20-port silent host and 1 alive host aborts silent host after 16 ports.
    final r1 = Rig();
    final cs16a = Rig.catalog.byKey('counterstrike16')!;
    final fam = r1.q.families.of(cs16a)!;
    final eps1 = <Endpoint>[
      const Endpoint('198.51.100.10', 27015),
      for (var i = 0; i < 20; i++) Endpoint('198.51.100.11', 27015 + i),
    ];
    r1.fake.udpServer('198.51.100.10', 27015).on(infoReq, [a2sInfo('Alive', 'de_dust2', 2, 16, proto: 48)]);
    final res1 = await r1.clock.run(() => bulkProbe(r1.env, fam, cs16a, eps1));
    expect(res1.found.length, 1);
    final silentSent = r1.wire.sent.where((p) => p.to.host == '198.51.100.11').length;
    expect(silentSent, lessThan(20), reason: 'silent 20-port host aborted early at 16 ports on non-massive list');

    // 2) Round-0 empty-server cap at 64 when hostTotal > 64, while 63-port host probes all 63.
    final r2 = Rig();
    final cs16 = Rig.catalog.byKey('counterstrike16')!;
    final csFam = r2.q.families.of(cs16)!;
    final bigEmptyHost = [for (var i = 0; i < 80; i++) Endpoint('198.51.100.12', 27000 + i)];
    final host63 = [for (var i = 0; i < 63; i++) Endpoint('198.51.100.13', 27000 + i)];
    for (final e in [...bigEmptyHost, ...host63]) {
      r2.fake.udpServer(e.host, e.port).on(infoReq, [a2sInfo('Empty', 'de_dust2', 0, 16, proto: 48)]);
    }
    final allEmpty = {...bigEmptyHost, ...host63};
    final res2 = await r2.clock.run(() => bulkProbe(r2.env, csFam, cs16, [...bigEmptyHost, ...host63], emptyEps: allEmpty));
    final countBig = res2.found.where((f) => f.host == '198.51.100.12').length;
    final count63 = res2.found.where((f) => f.host == '198.51.100.13').length;
    expect(countBig, 64, reason: 'empty host with >64 ports capped at 64 in Round 0');
    expect(count63, 63, reason: '63-port host preserved intact');
  });

  test('utf8Of salvages truncated multi-byte UTF-8 tails while keeping Latin-1 fallback for Cafe', () {
    // Truncated 3-byte UTF-8 sequence (E2 9C 93 check mark cut to E2 9C) after ASCII.
    final truncArrow = Uint8List.fromList([...utf8.encode('EU Server '), 0xE2, 0x9C]);
    expect(utf8Of(truncArrow), 'EU Server ');

    // Truncated 2-byte UTF-8 Cyrillic char after already-valid UTF-8 Cyrillic prefix.
    final cyrillicFull = utf8.encode('\u041F\u0440\u0438\u0432\u0435\u0442');
    final truncCyrillic = Uint8List.fromList(cyrillicFull.sublist(0, cyrillicFull.length - 1));
    expect(utf8Of(truncCyrillic), '\u041F\u0440\u0438\u0432\u0435');

    // Pure Latin-1 word "Caf\xE9" (single trailing 0xE9 after ASCII) MUST NOT drop the e-acute.
    final latin1Cafe = Uint8List.fromList([0x43, 0x61, 0x66, 0xE9]);
    expect(utf8Of(latin1Cafe), 'Caf\u00E9');

    // Non-symbol 0xE2 0xA0 tail after ASCII must not be salvaged as UTF-8.
    final cp1252Tail = Uint8List.fromList([...utf8.encode('Test '), 0xE2, 0xA0]);
    expect(utf8Of(cp1252Tail), isNot('Test '));
  });

  test('MasterGate.open concurrent waiter cancellation does not delay other waiters', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['m2.example.test'] = '198.51.100.82';
    final gate = MasterGate(clock, WireGate(clock));

    await clock.run(() async {
      expect(await gate.open(net, 'm2.example.test', 27010), '198.51.100.82');
      var cancelA = false;
      unawaited(clock.delay(150).then((_) => cancelA = true));
      final fa = gate.open(net, 'm2.example.test', 27010, cancelled: () => cancelA);
      final fb = gate.open(net, 'm2.example.test', 27010);
      expect(await fa, isNull);
      final t0 = clock.nowMs();
      expect(await fb, '198.51.100.82');
      expect(clock.nowMs() - t0, lessThan(5000), reason: 'second waiter takes the 5 s slot directly');
    });
  });

  test('serverOccupancy, JoinRow.full, and AutoRetry.tick agree across bot and overflow cases', () {
    const cases = <(String, ServerRecord, int, int, int, bool)>[
      (
        '(8,8,16) mixed full',
        ServerRecord(name: 'a', game: 'g', players: 16, bots: 8, max: 16, map: 'm', pingMs: 20, host: '1.1.1.1', port: 27015, botsByServer: true),
        8,
        8,
        16,
        true,
      ),
      (
        '(0,8,16) bots only not full',
        ServerRecord(name: 'b', game: 'g', players: 8, bots: 8, max: 16, map: 'm', pingMs: 20, host: '1.1.1.2', port: 27015, botsByServer: true),
        0,
        8,
        8,
        false,
      ),
      (
        '(0,39,30) Space Engineers bots only',
        ServerRecord(name: 'c', game: 'Space Engineers', players: 0, bots: 39, max: 30, map: 'm', pingMs: 20, host: '1.1.1.3', port: 27016, appId: 244850),
        0,
        39,
        39,
        false,
      ),
      (
        '(12,51,30) Space Engineers mixed',
        ServerRecord(name: 'd', game: 'Space Engineers', players: 12, bots: 39, max: 30, map: 'm', pingMs: 20, host: '1.1.1.4', port: 27016, appId: 244850),
        12,
        39,
        51,
        false,
      ),
      (
        '(0,16,16) all-bot capacity not full',
        ServerRecord(name: 'e', game: 'g', players: 16, bots: 16, max: 16, map: 'm', pingMs: 20, host: '1.1.1.5', port: 27015, botsByServer: true),
        0,
        16,
        16,
        false,
      ),
    ];

    for (final (label, f, wantH, wantB, wantT, wantFull) in cases) {
      final occ = serverOccupancy(f);
      expect((occ.humans, occ.bots, occ.total, occ.full), (wantH, wantB, wantT, wantFull), reason: label);
      final jr = JoinRow(
        host: f.host,
        port: f.port,
        players: occ.total,
        max: f.max,
        humans: occ.humans,
        bots: occ.bots,
        botsByServer: botsCertain(f) || f.bots > f.players,
      );
      expect(jr.full, wantFull, reason: '$label JoinRow.full');
      final ar = AutoRetry();
      expect(ar.tick(playersText(f)), !wantFull, reason: '$label AutoRetry.tick(${playersText(f)})');
    }
  });

  test('stripSwat4Tags strips color and style tags cleanly with fast path', () {
    expect(stripSwat4Tags('Plain Server'), 'Plain Server');
    expect(stripSwat4Tags(r'[c=ff0000]Red[\c] [C=00ff00]Green[/c] [b]Bold[/b] [u]U[/u] [i]I[/i]'), 'Red Green Bold U I');
    expect(stripSwat4Tags(r'[c=tthhbb]PlayerName[\c]'), 'PlayerName');
    expect(stripSwat4Tags('[EU] Normal Clan Tag'), '[EU] Normal Clan Tag');
  });
}
