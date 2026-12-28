// 02 rule 9a: the second round of a list pass also asks a server whose answer to our challenge reply was lost (MV15).
import 'dart:async';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;
import 'uncovered_paths_test.dart' show a2sInfo, ff4, infoReq;

class _TrackingUdp implements UdpLink, TimedUdpLink, ReusableUdpLink {
  _TrackingUdp(this._inner, this._onClose);
  final UdpLink _inner;
  final void Function() _onClose;
  bool _closed = false;

  @override
  bool get isAlive => !_closed && (_inner is ReusableUdpLink ? (_inner as ReusableUdpLink).isAlive : true);

  @override
  void drain() {
    if (_inner is ReusableUdpLink) (_inner as ReusableUdpLink).drain();
  }

  @override
  Future<void> send(List<int> b) => _inner.send(b);

  @override
  Future<Uint8List?> receive(int timeoutMs) => _inner.receive(timeoutMs);

  @override
  Future<(Uint8List, int)?> receiveTimed(int timeoutMs) async {
    final inner = _inner;
    if (inner is TimedUdpLink) return (inner as TimedUdpLink).receiveTimed(timeoutMs);
    final b = await inner.receive(timeoutMs);
    return b == null ? null : (b, 0);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _inner.close();
    _onClose();
  }
}

class _TrackingNet implements Network {
  _TrackingNet(this.inner);
  final Network inner;
  int openUdp = 0;
  int peakOpenUdp = 0;

  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);

  @override
  Future<UdpLink?> udp(String host, int port) async {
    final l = await inner.udp(host, port);
    if (l == null) return null;
    openUdp++;
    if (openUdp > peakOpenUdp) peakOpenUdp = openUdp;
    return _TrackingUdp(l, () => openUdp--);
  }

  @override
  Future<BulkUdp?> bulkUdp() => inner.bulkUdp();
  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) => inner.tcp(host, port, timeoutMs);
  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) =>
      inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);
}

class _CapturingBulkNet implements Network {
  _CapturingBulkNet(this.inner);
  final Network inner;
  BulkUdp? lastBulk;

  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);
  @override
  Future<UdpLink?> udp(String host, int port) => inner.udp(host, port);
  @override
  Future<BulkUdp?> bulkUdp() async => lastBulk = await inner.bulkUdp();
  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) => inner.tcp(host, port, timeoutMs);
  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);
  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) =>
      inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);
}

void main() {
  test('a challenged server whose info answer was lost is asked again in the same pass; the challenge cap holds', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 2');
    const ch = [1, 2, 3, 4];
    final eps = [for (var i = 1; i <= 70; i++) Endpoint('9.9.9.$i', 27015)];
    for (final e in eps) {
      r.fake.udpServer(e.host, e.port)
        ..on(infoReq, [
          [...ff4, 0x41, ...ch]
        ])
        // the first answer to the challenge reply is lost on the way
        ..onFrom(2, [...infoReq, ...ch], [a2sInfo('Lost once ${e.host}', 'de_dust2', 3, 16, proto: 17)]);
    }
    final got = await r.clock.run(() => probeList(r.q, d.copyWith(folders: null, strict: false, onlineSource: ''), eps));
    expect(got.length, eps.length);
    for (final e in eps.take(3)) {
      final sent = r.fake.udpServer(e.host, e.port).got.where((b) => b.length == infoReq.length + 4).length;
      expect(sent, lessThanOrEqualTo(2), reason: 'at most 2 challenge replies per server');
    }
  });

  test('massive list (> 1000 endpoints) skips round-1 retry for empty servers on multi-port IPs (> 6 ports)', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 2').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    final emptyEps = <Endpoint>{};
    // 1000 distinct 1-port servers that answer immediately in round 0.
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${1 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 16, proto: 17)]);
      eps.add(ep);
    }
    // One 8-port IP (> 6 ports): 4 silent empty servers + 4 silent populated servers.
    const bigIp = '9.99.0.1';
    for (var i = 0; i < 4; i++) {
      final ep = Endpoint(bigIp, 27100 + i);
      eps.add(ep);
      emptyEps.add(ep);
    }
    for (var i = 0; i < 4; i++) {
      eps.add(Endpoint(bigIp, 27200 + i));
    }
    // One 2-port IP (<= 6 ports): silent empty server must still be retried in round 1.
    const smallEmpty = Endpoint('9.99.0.2', 27015);
    eps.add(smallEmpty);
    emptyEps.add(smallEmpty);

    final fam = r.q.families.of(d)!;
    await r.clock.run(() => bulkProbe(r.env, fam, d, eps, emptyEps: emptyEps), limitMs: 60000);

    // Empty servers on 8-port IP got sent 1 packet (round 0 only).
    for (var i = 0; i < 4; i++) {
      expect(r.wire.to(Endpoint(bigIp, 27100 + i)).length, 1, reason: 'empty on perIp > 6 skipped in round 1');
    }
    // Populated servers on 8-port IP were retried in round 1 (2 packets).
    for (var i = 0; i < 4; i++) {
      expect(r.wire.to(Endpoint(bigIp, 27200 + i)).length, 2, reason: 'populated on perIp > 6 still retried');
    }
    // Empty server on small IP (perIp == 1) was retried in round 1 (2 packets).
    expect(r.wire.to(smallEmpty).length, 2, reason: 'empty on small IP still retried');
  });

  test('massive list (> 1000 endpoints) early-aborts silent >= 20-port IP in round 0 while keeping live >= 20-port IP', () async {
    final r = Rig(replyDelayMs: 25);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    // 1000 distinct 1-port servers that answer immediately in round 0.
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${1 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 32, proto: 48)]);
      eps.add(ep);
    }
    // Silent 100-port dead mega-IP: must abort after the initial 12-port burst + wait.
    const deadMegaIp = '9.88.0.1';
    for (var i = 0; i < 100; i++) {
      eps.add(Endpoint(deadMegaIp, 27100 + i));
    }
    // Live 25-port multi-port IP: all 25 ports must be probed and answered.
    const liveMultiIp = '9.88.0.2';
    for (var i = 0; i < 25; i++) {
      final ep = Endpoint(liveMultiIp, 27100 + i);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Multi $i', 'de_nuke', 8, 32, proto: 48)]);
      eps.add(ep);
    }

    final fam = r.q.families.of(d)!;
    final t0 = r.clock.nowMs();
    final res = await r.clock.run(() => bulkProbe(r.env, fam, d, eps), limitMs: 60000);
    final elapsed = r.clock.nowMs() - t0;

    final deadPortsProbed = {
      for (final p in r.wire.to(const Endpoint(deadMegaIp, 0), anyPort: true)) p.to.port,
    };
    expect(deadPortsProbed.length, bulkFirstAtOnce, reason: 'only initial 12 burst ports probed on silent mega-IP');
    expect(r.wire.to(const Endpoint(deadMegaIp, 0), anyPort: true).length, bulkFirstAtOnce,
        reason: 'no round 1/2 retries on early-aborted silent mega-IP');
    expect(res.found.where((f) => f.host == liveMultiIp).length, 25, reason: 'live 25-port IP must not be aborted');
    expect(res.found.length, 1025);
    expect(elapsed, lessThan(4000), reason: 'early-abort completes in seconds instead of pacing 100 dead ports');
  });

  test('mega-port IP (>= 60 ports) with 1 decoy port aborts after 25 probed ports while genuine hosters stay untouched', () async {
    final r = Rig(replyDelayMs: 25);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];

    // 1) 120-port fake farm IP with 1 decoy port answering: must abort after 25 probed ports.
    const decoyFarmIp = '9.77.0.1';
    for (var i = 0; i < 120; i++) {
      final ep = Endpoint(decoyFarmIp, 27100 + i);
      if (i == 0) {
        r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Decoy 0', 'de_dust2', 12, 32, proto: 48)]);
      }
      eps.add(ep);
    }

    // 2) 26-port hoster (Nitrado-like, < 60 ports) with only 2 live ports: must NEVER trigger low-answer cutoff.
    const nitradoIp = '9.77.0.2';
    for (var i = 0; i < 26; i++) {
      final ep = Endpoint(nitradoIp, 27100 + i);
      if (i < 2) {
        r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Nitrado $i', 'de_nuke', 6, 32, proto: 48)]);
      }
      eps.add(ep);
    }

    // 3) Genuine 65-port multi-port hoster where 40 ports answer: must probe all 65 ports and find all 40.
    const genuineBigIp = '9.77.0.3';
    for (var i = 0; i < 65; i++) {
      final ep = Endpoint(genuineBigIp, 27100 + i);
      if (i < 40) {
        r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Host $i', 'de_inferno', 10, 32, proto: 48)]);
      }
      eps.add(ep);
    }

    final fam = r.q.families.of(d)!;
    final res = await r.clock.run(() => bulkProbe(r.env, fam, d, eps), limitMs: 60000);

    final farmProbed = {for (final p in r.wire.to(const Endpoint(decoyFarmIp, 0), anyPort: true)) p.to.port};
    expect(farmProbed.length, bulkMassiveLowAnswerSamplePorts,
        reason: 'decoy mega-farm aborts at 25 probed ports instead of pacing all 120');
    expect(res.found.where((f) => f.host == decoyFarmIp).length, 1);

    final nitradoProbed = {for (final p in r.wire.to(const Endpoint(nitradoIp, 0), anyPort: true)) p.to.port};
    expect(nitradoProbed.length, 26, reason: '26-port hoster (< 60 ports) is never aborted');

    final genuineProbed = {for (final p in r.wire.to(const Endpoint(genuineBigIp, 0), anyPort: true)) p.to.port};
    expect(genuineProbed.length, 65, reason: 'genuine 65-port hoster with > 2 answers is never aborted');
    expect(res.found.where((f) => f.host == genuineBigIp).length, 40);
  });

  // One address with [ports] ports from 27100 on, those with answers(i) answer (from the n-th request on).
  void addHost(Rig r, List<Endpoint> eps, String ip, int ports, bool Function(int i) answers, {int from = 1}) {
    for (var i = 0; i < ports; i++) {
      final ep = Endpoint(ip, 27100 + i);
      if (answers(i)) r.fake.udpServer(ep.host, ep.port).onFrom(from, infoReq, [a2sInfo('$ip $i', 'de_dust2', 4, 32)]);
      eps.add(ep);
    }
  }

  int portsAsked(Rig r, String ip) => {for (final p in r.wire.to(Endpoint(ip, 0), anyPort: true)) p.to.port}.length;
  int portsAskedTwice(Rig r, String ip, int ports) =>
      [for (var i = 0; i < ports; i++) r.wire.to(Endpoint(ip, 27100 + i)).length].where((n) => n == 2).length;

  test('3 decoys in the first 25 ports do not carry a 300-port address past 60 ports; real hosters keep all ports', () async {
    final r = Rig(replyDelayMs: 25);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    addHost(r, eps, '9.66.0.1', 300, (i) => i < 3);
    addHost(r, eps, '9.66.0.2', 60, (i) => true);
    addHost(r, eps, '9.66.0.3', 60, (i) => i % 10 < 3);
    addHost(r, eps, '9.66.0.4', 300, (i) => i % 10 == 0);

    final res = await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps), limitMs: 120000);
    int found(String ip) => res.found.where((f) => f.host == ip).length;

    expect(portsAsked(r, '9.66.0.1'), bulkMassiveLowAnswerMinPorts, reason: 'stops when 60 ports are out and 3 answered');
    expect(r.wire.to(const Endpoint('9.66.0.1', 0), anyPort: true).length, bulkMassiveLowAnswerMinPorts, reason: 'no later round');
    expect(found('9.66.0.1'), 3);
    expect((portsAsked(r, '9.66.0.2'), found('9.66.0.2')), (60, 60), reason: '60 ports, all answer');
    expect((portsAsked(r, '9.66.0.3'), found('9.66.0.3')), (60, 18), reason: '60 ports, 30% answer');
    expect((portsAsked(r, '9.66.0.4'), found('9.66.0.4')), (300, 30), reason: '300 ports, 10% answer: on the edge, kept');
  });

  test('a later round asks 12 silent ports of an address where under a quarter answered', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    for (var i = 0; i < 100; i++) {
      addHost(r, eps, '9.55.1.${i + 1}', 1, (_) => true);
    }
    addHost(r, eps, '9.55.0.1', 30, (i) => i < 2);
    addHost(r, eps, '9.55.0.2', 30, (i) => i < 8);
    addHost(r, eps, '9.55.0.3', 19, (i) => i < 1);

    await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps, maxRounds: 2), limitMs: 60000);

    expect(portsAsked(r, '9.55.0.1'), 30);
    expect(portsAskedTwice(r, '9.55.0.1', 30), bulkDeadHostRetryCap, reason: '2 of 30 answered: 12 of the 28 silent ports');
    expect(portsAskedTwice(r, '9.55.0.2', 30), 22, reason: '8 of 30 answered: every silent port');
    expect(portsAskedTwice(r, '9.55.0.3', 19), 18, reason: 'under 20 ports: every silent port');
  });

  test('a first round without any answer leaves the second round whole', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    // every server answers its second request only
    for (var i = 0; i < 100; i++) {
      addHost(r, eps, '9.55.1.${i + 1}', 1, (_) => true, from: 2);
    }
    addHost(r, eps, '9.55.0.1', 30, (_) => true, from: 2);

    final res = await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps, maxRounds: 2), limitMs: 60000);

    expect(portsAskedTwice(r, '9.55.0.1', 30), 30);
    expect(res.found.where((f) => f.host == '9.55.0.1').length, 30);
    expect(res.found.length, 130);
  });

  test('on a slow line the silent check waits twice the median reply time: a live 25-port address keeps all ports', () async {
    final r = Rig(replyDelayMs: 600);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    for (var i = 0; i < 1000; i++) {
      addHost(r, eps, '9.${1 + i ~/ 250}.${1 + i % 250}.1', 1, (_) => true);
    }
    addHost(r, eps, '9.44.0.1', 100, (_) => false);
    addHost(r, eps, '9.44.0.2', 25, (_) => true);

    final res = await r.clock.run(() => bulkProbe(r.env, r.q.families.of(d)!, d, eps), limitMs: 60000);

    expect(portsAsked(r, '9.44.0.2'), 25);
    expect(res.found.where((f) => f.host == '9.44.0.2').length, 25, reason: 'answers after 600 ms, past the fixed 500 ms');
    expect(r.wire.to(const Endpoint('9.44.0.1', 0), anyPort: true).length, bulkFirstAtOnce, reason: 'a silent address still stops');
    expect(res.found.length, 1025);
  });

  test('challenge-exhausted server whose info replies were lost enters rest and recovers in probeList', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 2').copyWith(folders: null, strict: false, onlineSource: '');
    const ch = [1, 2, 3, 4];
    final eps = <Endpoint>[];
    for (var i = 1; i <= 69; i++) {
      final ep = Endpoint('9.9.10.$i', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 16, proto: 17)]);
      eps.add(ep);
    }
    // 70th server responds with a challenge, drops the first 2 challenge info answers (exhausting bulkMaxChallenges),
    // and answers on the 3rd challenge reply during _single rest pass.
    const flaky = Endpoint('9.9.10.70', 27015);
    r.fake.udpServer(flaky.host, flaky.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...ch]
      ])
      ..onFrom(3, [...infoReq, ...ch], [a2sInfo('Recovered Flaky', 'de_mirage', 6, 16, proto: 17)]);
    eps.add(flaky);

    final fam = r.q.families.of(d)!;
    final bulk = await r.clock.run(() => bulkProbe(r.env, fam, d, eps));
    expect(bulk.found.length, 69);
    expect(bulk.rest, contains(flaky));

    // Full probeList recovers it via _single.
    final r2 = Rig();
    for (var i = 1; i <= 69; i++) {
      r2.fake.udpServer('9.9.10.$i', 27015).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 16, proto: 17)]);
    }
    r2.fake.udpServer(flaky.host, flaky.port)
      ..on(infoReq, [
        [...ff4, 0x41, ...ch]
      ])
      ..onFrom(3, [...infoReq, ...ch], [a2sInfo('Recovered Flaky', 'de_mirage', 6, 16, proto: 17)]);
    final got = await r2.clock.run(() => probeList(r2.q, d, eps));
    expect(got.length, 70);
    expect(got.any((s) => s.name == 'Recovered Flaky'), isTrue);
  });

  test('non-blocking massive-list abort does not stall live multi-port hosts during round 0', () async {
    final r = Rig(replyDelayMs: 20);
    final d = r.game('Counter-Strike 1.6').copyWith(folders: null, strict: false, onlineSource: '');
    final eps = <Endpoint>[];
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${20 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Fast $i', 'de_dust2', 4, 32, proto: 48)]);
      eps.add(ep);
    }
    // 5 silent 30-port mega-IPs listed BEFORE a live 15-port IP: without non-blocking defer, 5 * 500 ms = 2.5 s stall.
    for (var m = 1; m <= 5; m++) {
      for (var p = 0; p < 30; p++) {
        eps.add(Endpoint('9.88.$m.1', 27100 + p));
      }
    }
    const liveIp = '9.88.99.1';
    for (var p = 0; p < 15; p++) {
      final ep = Endpoint(liveIp, 27100 + p);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('LiveMulti $p', 'de_nuke', 6, 32, proto: 48)]);
      eps.add(ep);
    }

    final fam = r.q.families.of(d)!;
    final res = await r.clock.run(() => bulkProbe(r.env, fam, d, eps), limitMs: 60000);
    expect(res.found.where((f) => f.host == liveIp).length, 15);
    // Live multi-port IP's 13th port (index 12) must not be stalled behind 5 * 500 ms = 2500 ms of silent-IP waits.
    final liveTimes = [
      for (final p in r.wire.to(const Endpoint(liveIp, 0), anyPort: true)) p.at,
    ]..sort();
    expect(liveTimes.last, lessThan(3000), reason: 'live multi-port host finished without waiting for silent mega-IPs');
  });

  test('_single O(N) per-host queue scheduler probes many ports per host fairly and honors singlePerAddress', () async {
    final r = Rig(replyDelayMs: 5);
    final d = r.game('Unreal Tournament').copyWith(folders: null, strict: false, onlineSource: '');
    final info = '\\hostname\\SingleTest\\hostport\\7777\\mapname\\DM-Deck16][\\numplayers\\1\\maxplayers\\16\\gametype\\DeathMatchPlus\\gamever\\469\\final\\\\queryid\\1.1'.codeUnits;
    final status = '\\password\\False\\final\\\\queryid\\1.2'.codeUnits;
    // 60 endpoints across 3 hosts (20 ports/host) -> gs1 is non-quick and below bulkMinList (64), runs through _single.
    final eps = <Endpoint>[];
    for (var h = 1; h <= 3; h++) {
      for (var p = 0; p < 20; p++) {
        final ep = Endpoint('9.33.0.$h', 7778 + p * 10);
        r.fake.udpServer(ep.host, ep.port)
          ..onPrefix(r'\info\'.codeUnits, [info])
          ..onPrefix(r'\status\'.codeUnits, [status]);
        eps.add(ep);
      }
    }
    final got = await r.clock.run(() => probeList(r.q, d, eps), limitMs: 60000);
    expect(got.length, 60);
    // Verify per-host first-probe starts were spaced by at least singleStepMs (200 ms).
    for (var h = 1; h <= 3; h++) {
      final firstPerPort = <int, int>{};
      for (final p in r.wire.to(Endpoint('9.33.0.$h', 0), anyPort: true)) {
        firstPerPort.putIfAbsent(p.to.port, () => p.at);
      }
      final times = firstPerPort.values.toList()..sort();
      expect(times.length, 20);
      for (var i = 1; i < times.length; i++) {
        expect(times[i] - times[i - 1], greaterThanOrEqualTo(singleStepMs));
      }
    }
  });

  test('closing BulkUdp externally while bulkProbe or viewportProbe is active exits promptly without spinning', () async {
    final r = Rig();
    final d = r.game('Counter-Strike 2').copyWith(folders: null, strict: false, onlineSource: '');
    final capNet = _CapturingBulkNet(r.fake);
    final env = QueryEnv(catalog: r.env.catalog, net: capNet, clock: r.clock);
    final q = Queries(env);
    final fam = q.families.of(d)!;
    final eps = [for (var i = 1; i <= 80; i++) Endpoint('9.44.0.$i', 27015)];

    final bulkRes = await r.clock.run(() async {
      unawaited(r.clock.delay(25).then((_) => capNet.lastBulk?.close()));
      return bulkProbe(env, fam, d, eps, roundWaitMs: 5000, gapAfterMs: 2000);
    }, limitMs: 2000);
    expect(bulkRes.found, isEmpty);
    expect(capNet.lastBulk, isNotNull);
    expect(isBulkClosed(capNet.lastBulk!), isTrue);
    expect(r.clock.nowMs(), lessThan(500));

    final vpStart = r.clock.nowMs();
    final vpRes = await r.clock.run(() async {
      unawaited(r.clock.delay(25).then((_) => capNet.lastBulk?.close()));
      return viewportProbe(q, d, eps, tailWaitMs: 5000);
    }, limitMs: 2000);
    expect(vpRes, isEmpty);
    expect(isBulkClosed(capNet.lastBulk!), isTrue);
    expect(r.clock.nowMs() - vpStart, lessThan(500));
  });

  test('_single closes all in-flight UDP sockets immediately on cancel and emits no post-finish ticks', () async {
    final logs = <String>[];
    final prevSink = DebugLog.sink;
    DebugLog.sink = (tag, msg) {
      if (tag == 'probe') logs.add(msg);
    };
    addTearDown(() => DebugLog.sink = prevSink);

    final r = Rig();
    final trackNet = _TrackingNet(r.fake);
    final env = QueryEnv(catalog: r.env.catalog, net: trackNet, clock: r.clock);
    final q = Queries(env);
    final d = r.game('Unreal Tournament').copyWith(folders: null, strict: false, onlineSource: '');
    // 40 silent UT99 endpoints (< bulkMinList 64 -> runs directly through _single with up to 32 parallel UDP sockets).
    final eps = [for (var i = 1; i <= 40; i++) Endpoint('9.50.0.$i', 7778)];

    var cancelled = false;
    final t0 = r.clock.nowMs();
    final res = await r.clock.run(() async {
      unawaited(r.clock.delay(100).then((_) => cancelled = true));
      final rows = await probeList(q, d, eps, cancelled: () => cancelled);
      expect(trackNet.openUdp, 0, reason: 'every in-flight _single UDP socket must close on cancel');
      final logsAtFinish = logs.length;
      await r.clock.delay(5000);
      final lateTicks = logs.sublist(logsAtFinish).where((l) => l.startsWith('tick mode=single')).toList();
      expect(lateTicks, isEmpty, reason: 'no post-finish _single ticks may fire after cancel');
      return rows;
    }, limitMs: 20000);

    expect(res, isEmpty);
    expect(trackNet.peakOpenUdp, greaterThanOrEqualTo(16));
    expect(trackNet.openUdp, 0);
    expect(r.clock.nowMs() - t0, lessThan(6000));
  });

  test('_single cancels dead probes cleanly on budget expiry without overrunning into 5-6s tails', () async {
    final r = Rig(replyDelayMs: 10);
    final trackNet = _TrackingNet(r.fake);
    final env = QueryEnv(catalog: r.env.catalog, net: trackNet, clock: r.clock);
    final q = Queries(env);
    final d = r.game('Counter-Strike 2').copyWith(folders: null, strict: false, onlineSource: '');

    final eps = <Endpoint>[];
    // > 1000 endpoints so probeList uses massive quick rest cap (restMassiveQuickBudgetMaxMs = 2500 ms).
    for (var i = 0; i < 1000; i++) {
      final ep = Endpoint('9.${60 + i ~/ 250}.${1 + i % 250}.1', 27015);
      r.fake.udpServer(ep.host, ep.port).on(infoReq, [a2sInfo('Live $i', 'de_dust2', 4, 16, proto: 17)]);
      eps.add(ep);
    }
    // 10 live IPs that each also have 4 completely silent ports (<= restSilentIpCap), sending 40 dead ports into _single.
    for (var i = 0; i < 10; i++) {
      final host = '9.60.1.${i + 1}';
      for (var p = 1; p <= 4; p++) {
        eps.add(Endpoint(host, 27015 + p));
      }
    }

    final t0 = r.clock.nowMs();
    final rows = await r.clock.run(() => probeList(q, d, eps), limitMs: 60000);
    final totalMs = r.clock.nowMs() - t0;
    expect(rows.length, 1000);
    expect(trackNet.openUdp, 0, reason: 'all _single sockets closed on budget expiry');
    // Without budget cancellation, dead _single probes wait 3000-3600 ms past the 2500 ms cap.
    expect(totalMs, lessThan(9000));
  });

  test('bulkProbe notes game key for WireGate wait logs and logs alive= for alive-only families', () async {
    final gateLogs = <String>[];
    final probeLogs = <String>[];
    final prevSink = DebugLog.sink;
    DebugLog.sink = (tag, msg) {
      if (tag == 'gate') gateLogs.add(msg);
      if (tag == 'probe') probeLogs.add(msg);
    };
    addTearDown(() => DebugLog.sink = prevSink);

    final r = Rig();
    // 1) Alive-only family (openttd) logs alive= alongside answered=.
    final ottd = r.game('OpenTTD').copyWith(onlineSource: '');
    final ottdFam = r.q.families.of(ottd)!;
    final ottdEps = [for (var i = 1; i <= 65; i++) Endpoint('9.70.0.$i', 3979)];
    r.fake.udpServer('9.70.0.1', 3979).on(ottdFam.probes(ottd).first, [
      [0x03, 0x00, 0x01],
    ]);
    final ottdRes = await r.clock.run(() => bulkProbe(r.env, ottdFam, ottd, ottdEps));
    expect(ottdRes.rest, [const Endpoint('9.70.0.1', 3979)]);
    expect(probeLogs.any((l) => l.contains('mode=bulk game=${ottd.key}') && l.contains('alive=1/65')), isTrue);

    // 2) Multi-port bulk scan triggering WireGate waits includes game= in [gate] wait log.
    final cs2 = r.game('Counter-Strike 2').copyWith(folders: null, strict: false, onlineSource: '');
    final cs2Fam = r.q.families.of(cs2)!;
    final burstEps = [for (var i = 0; i < 30; i++) Endpoint('9.71.0.1', 27015 + i)];
    // Pre-consume host bucket so WireGate delays by >= 50 ms on bulkProbe sends.
    for (var i = 0; i < 24; i++) {
      await r.env.wire.take('9.71.0.1', 26000 + i);
    }
    await r.clock.run(() => bulkProbe(r.env, cs2Fam, cs2, burstEps, maxRounds: 1, roundWaitMs: 50, gapAfterMs: 0));
    expect(gateLogs.any((l) => l.contains('wait 9.71.0.1:') && l.contains('game=${cs2.key}')), isTrue);
  });
}
