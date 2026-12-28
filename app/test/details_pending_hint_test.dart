// 06 S9b: the hints of the empty Players and Cvars tables wait for the first query.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock, FakeNetwork;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

class _TickTracker extends ServerTracker {
  _TickTracker(super.q, super.d, super.host, super.port, {super.queryPort, super.onPartial});

  @override
  Future<void> start() async {}

  @override
  void stop() {}

  void emitAnswer(LiveResult res, bool ok) {
    ticks++;
    onAnswer?.call(res, ok);
  }
}

class _TickFakeNet extends FakeNet {
  _TickFakeNet({super.internet});
  final List<_TickTracker> trackers = <_TickTracker>[];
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
    final t = _TickTracker(_queries, d, host, port, queryPort: qport, onPartial: onPartial);
    trackers.add(t);
    return t;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('06 S9b: no hint while the first query of the shown row is out, answered after it ends', () async {
    final net = q3Net();
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    m.select(m.view.first);
    final d = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(d.dispose);
    d.follow(true);
    expect(d.tried, isFalse);
    expect(d.playersHint(0), isNull);
    expect(d.cvarsHint(), isNull);
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(d.tried, isTrue);
    expect(d.answered, isTrue);
  });

  test('CS 1.6 tick-1 playersHint stays null while playersReceived is false and shows hint on tick 2+', () async {
    const cs = 'Counter-Strike 1.6';
    const srv = ServerRecord(
      name: 'CS 1.6 Pub',
      game: cs,
      players: 32,
      max: 32,
      map: 'de_dust2',
      pingMs: 22,
      host: '198.51.100.16',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final net = _TickFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(cs);
    await pumpEventQueue();
    m.select(m.view.single);

    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    final t = net.trackers.single;

    // Tick 1: A2S_INFO succeeded (players=32), A2S_PLAYER missed (playersReceived=false) -> null hint.
    t.emitAnswer(LiveResult()..info = srv..playersReceived = false, true);
    expect(ctl.tried, isTrue);
    expect(ctl.answered, isTrue);
    expect(ctl.playersHint(32), isNull);
    // Empty server (players == 0) still reports Nobody is playing immediately.
    expect(ctl.playersHint(0), 'Nobody is playing.');

    // Tick 2: still no player list reply -> shows hint from tick 2 onward.
    t.emitAnswer(LiveResult()..info = srv..playersReceived = false, true);
    expect(ctl.playersHint(32), 'The server does not list its players.');
  });

  test('gs1 and q3 suppress empty-players hint on tick 1 when playersReceived is false, and show immediately when true', () async {
    for (final gameName in const <String>['Unreal Tournament', 'Quake 3 Arena']) {
      final srv = rec('Pub', '198.51.100.20', 7777, game: gameName, players: 8, max: 16, ping: 35);
      final net = _TickFakeNet(internet: <String, List<ServerRecord>>{gameName: <ServerRecord>[srv]});
      final m = model(net: net);
      m.chooseGame(gameName);
      await pumpEventQueue();
      m.select(m.view.single);

      final ctl = DetailsController(m, tick: const Duration(hours: 1));
      ctl.follow(true);
      final t = net.trackers.single;

      t.emitAnswer(LiveResult()..info = srv..playersReceived = false, true);
      expect(ctl.playersHint(8), isNull, reason: '$gameName tick 1 without playersReceived');

      t.emitAnswer(LiveResult()..info = srv..playersReceived = false, true);
      expect(ctl.playersHint(8), 'The server does not list its players.', reason: '$gameName tick 2 without playersReceived');
      ctl.dispose();
    }

    // When playersReceived is true on tick 1, hint shows immediately without waiting for tick 2.
    const cs = 'Counter-Strike 1.6';
    const srv = ServerRecord(
      name: 'CS 1.6 Empty Roster',
      game: cs,
      players: 6,
      max: 16,
      map: 'de_inferno',
      pingMs: 25,
      host: '198.51.100.21',
      port: 27015,
      proto: 48,
      appId: 10,
    );
    final net = _TickFakeNet(internet: <String, List<ServerRecord>>{cs: <ServerRecord>[srv]});
    final m = model(net: net);
    m.chooseGame(cs);
    await pumpEventQueue();
    m.select(m.view.single);
    final ctl = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(ctl.dispose);
    ctl.follow(true);
    net.trackers.single.emitAnswer(LiveResult()..info = srv..playersReceived = true, true);
    expect(ctl.playersHint(6), 'The server does not list its players.');
  });
}
