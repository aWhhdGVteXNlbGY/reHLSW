import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

const List<int> _ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
final List<int> _a2sInfoReq = [..._ff4, 0x54, ...latin1.encode('Source Engine Query'), 0];
List<int> _a2sInfoResp(String name, String map) =>
    [..._ff4, 0x49, 48, ...utf8.encode('$name\x00$map\x00cstrike\x00Counter-Strike\x00'), 10, 0, 2, 16, 0, 0x64, 0x6C, 0, 0];

class _RecordingFanOutUdp implements BulkUdp {
  _RecordingFanOutUdp(this.inner, this.sentTo, {required this.broadcastHosts});
  final BulkUdp inner;
  final List<Endpoint> sentTo;
  final List<String> Function() broadcastHosts;

  @override
  Future<void> send(List<int> data, Endpoint to) async {
    sentTo.add(to);
    if (to.host.endsWith('.255')) {
      for (final h in broadcastHosts()) {
        await inner.send(data, Endpoint(h, to.port));
      }
    } else {
      await inner.send(data, to);
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) => inner.receive(timeoutMs);

  @override
  void close() => inner.close();
}

class _ConfigurableLanNet implements LanSearchNet, LanPingBatchSized {
  _ConfigurableLanNet(
    this.net, {
    required this.currentNetworks,
    this.pingBatchSize = pingParallel,
    this.onPing,
  });

  final FakeNetwork net;
  List<(String, String)> currentNetworks;
  @override
  final int pingBatchSize;
  final Future<bool> Function(String ip, int timeoutMs)? onPing;

  final Set<String> pingResponders = <String>{};
  final List<String> pingedIps = <String>[];
  final List<Endpoint> sentTo = <Endpoint>[];
  List<String> broadcastReachable = const <String>[];
  int activePings = 0;
  int maxConcurrentPings = 0;

  @override
  List<(String, String)> networks() => currentNetworks;

  @override
  Future<bool> ping(String ip, int timeoutMs) async {
    pingedIps.add(ip);
    activePings++;
    if (activePings > maxConcurrentPings) {
      maxConcurrentPings = activePings;
    }
    try {
      if (onPing != null) {
        return await onPing!(ip, timeoutMs);
      }
      return pingResponders.contains(ip);
    } finally {
      activePings--;
    }
  }

  @override
  Future<BulkUdp?> broadcastUdp() async => _RecordingFanOutUdp(
        (await net.bulkUdp())!,
        sentTo,
        broadcastHosts: () => broadcastReachable,
      );
}

void main() {
  test('includePingSweep: false skips ICMP pings while still probing cached _pinged, own, known, and 127.0.0.1 hosts', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final lanNet = _ConfigurableLanNet(
      net,
      currentNetworks: const [('192.168.1.50', '255.255.255.0')],
    )..pingResponders.add('192.168.1.77');

    final known = LanKnown(hosts: '192.168.1.60');
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final search = LanSearch(env, lanNet, known: known, listenMs: 50);
    final q3 = cat.byKey('quake3')!;

    // First full search populates _pinged with 192.168.1.77 (no server running yet, so not in known.hosts).
    final first = await clock.run(() => search.search([q3], includePingSweep: true));
    expect(first, isEmpty);
    expect(lanNet.pingedIps, isNotEmpty);
    expect(known.hosts, isNot(contains('192.168.1.77')));

    // Start a server on 192.168.1.77 that is only reachable via unicast (not broadcastReachable).
    net.udpServer('192.168.1.77', 27960)
      ..onPrefix([..._ff4, ...latin1.encode('getstatus')], [
        [..._ff4, ...latin1.encode('statusResponse\n\\sv_hostname\\Cached Host Q3\\mapname\\q3dm17\\sv_maxclients\\8\\protocol\\68\n')],
      ]);
    lanNet.pingedIps.clear();
    lanNet.sentTo.clear();

    // Lightweight pass: zero new pings, yet discovers server on previously cached _pinged host 192.168.1.77.
    final second = await clock.run(() => search.search([q3], includePingSweep: false));
    expect(lanNet.pingedIps, isEmpty, reason: 'lightweight pass must not issue any ICMP pings');
    final sentHosts = {for (final ep in lanNet.sentTo) ep.host};
    expect(sentHosts, containsAll(<String>['255.255.255.255', '192.168.1.255', '192.168.1.50', '192.168.1.60', '127.0.0.1', '192.168.1.77']));
    expect(second.map((r) => '${r.host}:${r.port}'), ['192.168.1.77:27960']);
  });

  test('forcePingSweep: true bypasses the 30 s _pinged cache to discover newly powered-on hosts', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final lanNet = _ConfigurableLanNet(
      net,
      currentNetworks: const [('192.168.1.50', '255.255.255.0')],
    )..pingResponders.add('192.168.1.51');

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final search = LanSearch(env, lanNet, listenMs: 50);
    final hl = cat.byKey('halflife_steam')!;

    await clock.run(() => search.search([hl], includePingSweep: true));
    expect(lanNet.pingedIps, isNotEmpty);

    // 5 seconds later (< 30 s pingKeptMs), a new host boots with a server reachable only via unicast.
    await clock.run(() => clock.delay(5000));
    lanNet.pingResponders.add('192.168.1.52');
    net.udpServer('192.168.1.52', 27015).onPrefix(_a2sInfoReq, [_a2sInfoResp('New Box CS', 'de_dust2')]);

    // Non-forced sweep uses the 30 s cache (zero new pings, does not find 192.168.1.52 yet).
    lanNet.pingedIps.clear();
    final cached = await clock.run(() => search.search([hl], includePingSweep: true, forcePingSweep: false));
    expect(lanNet.pingedIps, isEmpty);
    expect(cached, isEmpty);

    // Forced sweep (manual Refresh all) bypasses the 30 s cache and discovers 192.168.1.52 immediately.
    final forced = await clock.run(() => search.search([hl], includePingSweep: true, forcePingSweep: true));
    expect(lanNet.pingedIps, isNotEmpty);
    expect(forced.map((r) => '${r.host}:${r.port}'), ['192.168.1.52:27015']);
  });

  test('changing lan.networks() immediately invalidates cached broadcasts and _pinged hosts', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final lanNet = _ConfigurableLanNet(
      net,
      currentNetworks: const [('192.168.1.50', '255.255.255.0')],
    )..pingResponders.add('192.168.1.51');

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final search = LanSearch(env, lanNet, listenMs: 50);
    final q3 = cat.byKey('quake3')!;

    await clock.run(() => search.search([q3], includePingSweep: true));
    expect(search.broadcasts(), ['255.255.255.255', '192.168.1.255']);

    // Switch network immediately (well within 10 s broadcast and 30 s ping cache windows).
    lanNet
      ..currentNetworks = const [('10.20.0.50', '255.255.255.0')]
      ..pingResponders.clear()
      ..pingResponders.add('10.20.0.99')
      ..pingedIps.clear()
      ..sentTo.clear();

    expect(search.broadcasts(), ['255.255.255.255', '10.20.0.255']);

    // Lightweight search after network change must not unicast stale 192.168.1.51 from the old subnet.
    await clock.run(() => search.search([q3], includePingSweep: false));
    final sentHosts = {for (final ep in lanNet.sentTo) ep.host};
    expect(sentHosts, contains('10.20.0.255'));
    expect(sentHosts, isNot(contains('192.168.1.255')));
    expect(sentHosts, isNot(contains('192.168.1.51')));

    // Next pingSweep sweeps the new subnet immediately instead of returning stale _pinged cache.
    final hits = await clock.run(() => search.pingSweep());
    expect(hits, ['10.20.0.99']);
  });

  test('non-Windows pingSweep chunks batches at 32 and aborts promptly without committing _pinged on cancel', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var cancel = false;
    final batchGate = Completer<void>();
    var firstBatchSeen = 0;

    final lanNet = _ConfigurableLanNet(
      net,
      currentNetworks: const [('192.168.1.50', '255.255.255.0')],
      pingBatchSize: pingParallelSubprocess,
      onPing: (ip, timeoutMs) async {
        firstBatchSeen++;
        if (firstBatchSeen == pingParallelSubprocess) {
          cancel = true;
          if (!batchGate.isCompleted) batchGate.complete();
        }
        await batchGate.future;
        return ip == '192.168.1.1';
      },
    );

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final search = LanSearch(env, lanNet, listenMs: 50);

    // Cancelled while batch 1 of 32 is running: must stop after batch 1 and NOT cache partial results.
    final abortedHits = await search.pingSweep(cancelled: () => cancel);
    expect(lanNet.maxConcurrentPings, pingParallelSubprocess);
    expect(lanNet.pingedIps.length, pingParallelSubprocess, reason: 'must stop after first 32-host chunk when cancelled');
    expect(abortedHits, isEmpty, reason: 'hits from a cancelled chunk must not be collected');

    // Subsequent uncancelled sweep must actually run (not hit a poisoned _pinged cache).
    cancel = false;
    lanNet.pingedIps.clear();
    final fresh = _ConfigurableLanNet(
      net,
      currentNetworks: const [('192.168.1.50', '255.255.255.224')],
      pingBatchSize: pingParallelSubprocess,
      onPing: (ip, timeoutMs) async {
        if (ip == '192.168.1.60') {
          cancel = true;
        }
        return ip == '192.168.1.33';
      },
    );
    final singleBatchSearch = LanSearch(env, fresh, listenMs: 50);
    // Cancel mid-way through a single-batch /27 subnet (29 hosts < 32): must NOT commit _pinged!
    await singleBatchSearch.pingSweep(cancelled: () => cancel);
    expect(fresh.pingedIps.length, 29);

    cancel = false;
    fresh.pingedIps.clear();
    final afterCancel = await singleBatchSearch.pingSweep(cancelled: () => false);
    expect(fresh.pingedIps.length, 29, reason: 'cancelled single-batch sweep must not commit _pinged cache');
    expect(afterCancel, ['192.168.1.33']);
  });
}
