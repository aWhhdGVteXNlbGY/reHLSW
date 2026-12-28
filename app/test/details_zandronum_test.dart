// 06 S13a: Zandronum answers one query per address in 10 s, so a detail right after a list
// refresh shows the list answer instead of nothing.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/queries_adapter.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _ManualDoomTracker extends ServerTracker {
  _ManualDoomTracker(super.q, super.d, super.host, super.port, {super.queryPort, super.onPartial});

  @override
  Future<void> start() async {}

  @override
  void stop() {}

  void emitAnswer(LiveResult res, bool ok) {
    ticks++;
    onAnswer?.call(res, ok);
  }
}

class _TrackedDoomNet extends FakeNet {
  final List<_ManualDoomTracker> trackers = <_ManualDoomTracker>[];
  late final Queries _queries = Queries(QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock()));

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) {
    final t = _ManualDoomTracker(_queries, d, host, port, queryPort: qport, onPartial: onPartial);
    trackers.add(t);
    return t;
  }
}

Uint8List _zanUncompressedReply({required String name, required String map, required String iwad, int players = 4, int max = 16}) {
  const flags = 0x1 | 0x8 | 0x10 | 0x20 | 0x200 | 0x80000;
  final b = BytesBuilder()
    ..addByte(0xFF)
    ..add(le32(5660023))
    ..add(le32(0))
    ..add(latin1.encode('3.2.1'))
    ..addByte(0)
    ..add(le32(flags))
    ..add(latin1.encode(name))
    ..addByte(0)
    ..add(latin1.encode(map))
    ..addByte(0)
    ..addByte(max)
    ..addByte(max)
    ..add(latin1.encode(iwad))
    ..addByte(0)
    ..addByte(players);
  return b.takeBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var t = DateTime.utc(2026, 12, 2, 6);

  Future<(DetailsController, ListRow)> open(String game, {String gameKey = ''}) async {
    final m = model(net: FakeNet(), now: () => t);
    final f = rec('Doom QA', '203.0.113.30', 10666, game: game, map: 'MAP01', mode: 'Deathmatch', version: '3.2.1').copyWith(gameKey: gameKey);
    final r = ListRow(f, query: const Endpoint('203.0.113.30', 10666))..answer(f, at: t, mono: m.mono());
    final c = DetailsController(m)..pin(r);
    await Future<void>.delayed(Duration.zero);
    await c.refresh();
    return (c, r);
  }

  test('Zandronum: a silent detail within 10 s shows the list answer, the row stays online', () async {
    for (final game in ['Zandronum', 'Doom II']) {
      t = DateTime.utc(2026, 12, 2, 6);
      final (c, r) = await open(game);
      expect(c.answered, isTrue, reason: game);
      expect(c.live?.info?.name, 'Doom QA', reason: game);
      expect(c.live?.playersReceived, isFalse, reason: game);
      expect(r.online, isTrue, reason: game);
      // 10 s later the silence counts
      t = t.add(const Duration(seconds: 10));
      await c.refresh();
      expect(r.online, isFalse, reason: game);
      c.dispose();
    }
  });

  test('another game: a silent detail is silent at once', () async {
    t = DateTime.utc(2026, 12, 2, 6);
    final (c, r) = await open('Quake 3 Arena');
    expect(c.answered, isFalse);
    expect(r.online, isFalse);
    c.dispose();
  });

  test('Doom cached rows route by gameKey to zandronum or odamex and gate _reuse on active tracker family', () async {
    t = DateTime.utc(2026, 12, 2, 6);
    final net = _TrackedDoomNet();
    final m = model(net: net, now: () => t);

    // Zandronum cached row routes directly to zandronum tracker and reuses within 10 s without premature players hint.
    final zanRec = rec('Zan Doom', '148.72.141.8', 10671, game: 'Doom', map: 'E1M1', players: 4, max: 16, ping: 40).copyWith(gameKey: 'zandronum');
    final zanRow = ListRow(zanRec, query: const Endpoint('148.72.141.8', 10671))..answer(zanRec, at: t, mono: m.mono());
    final zanCtl = DetailsController(m, tick: const Duration(hours: 1))..pin(zanRow);
    addTearDown(zanCtl.dispose);
    expect(net.trackers.length, 1);
    expect(net.trackers.last.d.key, 'zandronum');
    expect(net.trackers.last.d.family, 'zandronum');

    t = t.add(const Duration(seconds: 3));
    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(zanCtl.answered, isTrue);
    expect(zanCtl.live?.playersReceived, isFalse);
    expect(zanCtl.playersHint(4), isNull);
    expect(zanRow.online, isTrue);

    // Odamex cached row routes to odamex tracker and must NOT trigger Zandronum cooldown reuse on miss.
    final odaRec = rec('Oda Doom', '198.51.100.44', 10666, game: 'Doom', map: 'E1M1', players: 4, max: 16, ping: 30).copyWith(gameKey: 'odamex');
    final odaRow = ListRow(odaRec, query: const Endpoint('198.51.100.44', 10666))..answer(odaRec, at: t, mono: m.mono());
    // Set answeredMono older than 60s? No, keep within 3s so only _reuse would fire if ungated, and simulate 2 misses
    // (tick 1 hits recentlyOnline transient guard, tick 2 must go No answer instead of _reuse keeping green Live).
    final odaCtl = DetailsController(m, tick: const Duration(hours: 1))..pin(odaRow);
    addTearDown(odaCtl.dispose);
    expect(net.trackers.length, 2);
    expect(net.trackers.last.d.key, 'odamex');
    expect(net.trackers.last.d.family, 'odamex');

    t = t.add(const Duration(seconds: 3));
    net.trackers.last.emitAnswer(LiveResult(), false);
    // Tick 1 miss is held by recentlyOnline guard (not _reuse, so answered stays false).
    expect(odaCtl.answered, isFalse);
    expect(odaCtl.tried, isFalse);

    net.trackers.last.emitAnswer(LiveResult(), false);
    expect(odaCtl.answered, isFalse);
    expect(odaCtl.tried, isTrue);
    expect(odaRow.online, isFalse);
  });

  test('DetailsController resolves unknown Doom carrier asynchronously via CoreNet.probe before starting tracker', () async {
    final clock = FakeClock();
    final fakeNet = FakeNetwork(clock);
    final reply = _zanUncompressedReply(name: 'Legacy Cached Zan', map: 'E1M1', iwad: 'doom.wad');
    fakeNet.udpServer('148.72.141.9', 10671).onPrefix(const <int>[0xFF, 0xC7, 0x00, 0x00, 0x00], [reply]);
    final env = QueryEnv(net: fakeNet, clock: clock, catalog: catalog);
    final coreNet = CoreNet(env);
    final wrapped = ChallengeReusingServerNet(coreNet);
    final m = ServersModel(
      catalog: catalog,
      net: wrapped,
      settings: plat.Settings(),
      fs: plat.MemFs(),
      userDir: '/user',
    );
    addTearDown(m.dispose);

    // Row loaded from old cache without gameKey and before any scan ran.
    final cached = rec('Legacy Cached Zan', '148.72.141.9', 10671, game: 'Doom', map: 'E1M1', players: 4, max: 16, ping: 0);
    final row = ListRow(cached, query: const Endpoint('148.72.141.9', 10671));
    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    var disposed = false;
    addTearDown(() {
      if (!disposed) {
        disposed = true;
        ctl.dispose();
      }
    });

    await clock.run(() async {
      ctl.pin(row);
      await clock.delay(500);
      expect(coreNet.carrierOf('148.72.141.9', 10671), 'zandronum');
      expect(row.rec.gameKey, 'zandronum');
      disposed = true;
      ctl.dispose();
    });
  });
}
