/// Unit tests for protocol bot accounting, Space Engineers/Plutonium/Steam Web API normalization, and count clamping.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show ff4, parseSourceInfo;
import 'package:rehlsw_core/src/query/moh.dart' show buildMoh;
import 'package:rehlsw_core/src/query/q3.dart' show Quake3Family, q3GetStatus;
import 'package:rehlsw_core/src/query/qw.dart' show QuakeWorldFamily, qwStatus;
import 'package:rehlsw_core/src/query/teeworlds.dart' show parseTeeworldsFull, teeToken;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _a2sPacket({
  required String name,
  required String map,
  required String folder,
  required String desc,
  required int appId,
  required int players,
  required int max,
  required int bots,
  String version = '1.0.0.0',
  String keywords = '',
}) {
  final b = BytesBuilder()
    ..add(ff4)
    ..addByte(0x49)
    ..addByte(17)
    ..add(utf8.encode('$name\x00$map\x00$folder\x00$desc\x00'))
    ..add([0, 0])
    ..add([players, max, bots])
    ..add([0x64, 0x77, 0, 1])
    ..add(utf8.encode('$version\x00'));
  var edf = 0x01;
  if (keywords.isNotEmpty) edf |= 0x20;
  b.addByte(edf);
  if (keywords.isNotEmpty) {
    b.add(utf8.encode('$keywords\x00'));
  }
  b.add([
    appId & 0xFF,
    (appId >> 8) & 0xFF,
    (appId >> 16) & 0xFF,
    0,
    0,
    0,
    0,
    0,
  ]);
  return b.takeBytes();
}

Uint8List _teeInf3({
  required int clients,
  required int maxClients,
  required List<(String name, String clan, String country, int score, String isPlayer)> roster,
}) {
  final fields = <String>[
    '$teeToken',
    '0.6.4',
    'Teeworlds Bots',
    'dm1',
    'DM',
    '0',
    '$clients',
    '$maxClients',
    '$clients',
    '$maxClients',
    for (final c in roster) ...[c.$1, c.$2, c.$3, '${c.$4}', c.$5],
  ];
  final b = BytesBuilder()
    ..add(List.filled(10, 0xFF))
    ..add(ascii.encode('inf3'));
  for (final f in fields) {
    b.add(utf8.encode(f));
    b.addByte(0);
  }
  return b.takeBytes();
}

void main() {
  final catalog = shippedCatalog();

  group('Space Engineers bots=0 normalization', () {
    final se = catalog.byKey('spaceengineers')!;

    test('parseSourceInfo zeroes bogus A2S bots byte on Space Engineers', () {
      final pkt = _a2sPacket(
        name: 'SE Cluster Hub',
        map: 'Star System',
        folder: 'Space Engineers',
        desc: 'Survival',
        appId: 244850,
        players: 33,
        max: 200,
        bots: 33,
      );
      final rec = parseSourceInfo(se, pkt, const Endpoint('108.46.12.157', 29000), 28);
      expect(rec, isNotNull);
      expect(rec!.players, 33);
      expect(rec.max, 200);
      expect(rec.bots, 0);
      expect(serverOccupancy(rec).humans, 33);
    });

    test('steamRow and decodeFeedRow zero bots on Space Engineers without overwriting players', () {
      final api = steamRow(se, {
        'addr': '108.46.12.157:29000',
        'gameport': 27016,
        'name': 'SE Nexus',
        'map': 'Star System',
        'gamedir': 'Space Engineers',
        'appid': 244850,
        'players': 13,
        'max_players': 0,
        'bots': 34,
      }, '');
      expect(api, isNotNull);
      expect(api!.players, 13);
      expect(api.max, 0);
      expect(api.bots, 0);
      expect(api.playersExcludeBots, isFalse);

      final feed = decodeFeedRow(se, {
        'a': '108.46.12.157:27016',
        'q': 29000,
        'n': 'SE Nexus',
        'm': 'Star System',
        'g': 'Space Engineers',
        'i': 244850,
        'p': 13,
        'x': 0,
        'b': 34,
      });
      expect(feed, isNotNull);
      expect(feed!.players, 13);
      expect(feed.max, 0);
      expect(feed.bots, 0);
      expect(feed.playersExcludeBots, isFalse);
    });
  });

  group('Plutonium humans + bots normalization', () {
    final bo1 = catalog.byKey('callofduty_bo')!;

    test('parsePlutoniumEntry sums humans + bots and sets botsByServer', () {
      final allBots = parsePlutoniumEntry({
        'game': 't5mp',
        'ip': '15.204.223.3',
        'port': 28990,
        'hostname': 'BO1 Bots Only',
        'map': 'mp_nuked',
        'gametype': 'tdm',
        'players': const <Object?>[],
        'maxplayers': 18,
        'bots': 12,
      }, 't5mp', bo1);
      expect(allBots, isNotNull);
      expect(allBots!.players, 12);
      expect(allBots.bots, 12);
      expect(allBots.botsByServer, isTrue);
      expect(serverOccupancy(allBots).humans, 0);
      expect(playersText(allBots), '0 (12) / 18');

      final mixed = parsePlutoniumEntry({
        'game': 't5mp',
        'ip': '15.204.223.4',
        'port': 28991,
        'hostname': 'BO1 Mixed',
        'map': 'mp_firingrange',
        'gametype': 'dom',
        'players': [
          {'username': 'Alice', 'ping': 30},
          {'username': 'Bob', 'ping': 45},
          {'username': 'Cara', 'ping': 50},
          {'username': 'Dan', 'ping': 60},
          {'username': 'Eve', 'ping': 70},
        ],
        'maxplayers': 18,
        'bots': 6,
      }, 't5mp', bo1);
      expect(mixed, isNotNull);
      expect(mixed!.players, 11);
      expect(mixed.bots, 6);
      expect(mixed.botsByServer, isTrue);
      expect(serverOccupancy(mixed).humans, 5);
      expect(playersText(mixed), '5 (11) / 18');
    });
  });

  group('Steam Web API and static feed playersExcludeBots normalization', () {
    final cs16 = catalog.byKey('counterstrike16')!;
    final q3 = catalog.byKey('quake3')!;

    test('steamRow and decodeFeedRow mark Steam human-only rows with playersExcludeBots', () {
      final api = steamRow(cs16, {
        'addr': '8.8.4.10:27015',
        'gameport': 27015,
        'name': 'CS Pub',
        'map': 'de_dust2',
        'gamedir': 'cstrike',
        'appid': 10,
        'players': 10,
        'max_players': 32,
        'bots': 4,
      }, '')!;
      expect(api.players, 10);
      expect(api.bots, 4);
      expect(api.playersExcludeBots, isTrue);
      expect(api.toJson()['playersExcludeBots'], isTrue);
      expect(api.toCacheJson()['playersExcludeBots'], isTrue);

      final apiNoBots = steamRow(cs16, {
        'addr': '8.8.4.11:27015',
        'gameport': 27015,
        'name': 'CS No Bots',
        'map': 'de_dust2',
        'gamedir': 'cstrike',
        'appid': 10,
        'players': 10,
        'max_players': 32,
        'bots': 0,
      }, '')!;
      expect(apiNoBots.playersExcludeBots, isTrue);
      expect(apiNoBots.toJson().containsKey('playersExcludeBots'), isFalse);
      expect(apiNoBots.toCacheJson().containsKey('playersExcludeBots'), isFalse);

      final feed = decodeFeedRow(cs16, {
        'a': '8.8.4.12:27015',
        'n': 'CS Feed',
        'm': 'de_dust2',
        'g': 'cstrike',
        'i': 10,
        'p': 10,
        'x': 32,
        'b': 4,
      })!;
      expect(feed.players, 10);
      expect(feed.bots, 4);
      expect(feed.playersExcludeBots, isTrue);

      final nonSteamFeed = decodeFeedRow(q3, {
        'a': '8.8.4.13:27960',
        'n': 'Q3 Feed',
        'm': 'q3dm17',
        'p': 8,
        'x': 16,
        'b': 2,
      })!;
      expect(nonSteamFeed.playersExcludeBots, isFalse);

      // DayZ feed row with equal human and bot counts (players=5, bots=5, playersExcludeBots=true)
      // must keep humanPlayers == 5 and never be flagged as a DayZ bot farm.
      final dayz = catalog.byKey('dayz')!;
      final dayzFeed = decodeFeedRow(dayz, {
        'a': '8.8.4.14:2302',
        'q': 27016,
        'n': 'DayZ Survival EU',
        'm': 'chernarusplus',
        'g': 'dayz',
        'i': 221100,
        'p': 5,
        'x': 60,
        'b': 5,
      })!;
      expect(dayzFeed.playersExcludeBots, isTrue);
      expect(serverOccupancy(dayzFeed).humans, 5);
      expect(serverOccupancy(dayzFeed).total, 10);
      expect(playersText(dayzFeed), '5 (10) / 60');
      final dayzItem = fakeItemOf(dayzFeed, family: dayz.family);
      expect(dayzItem.playersExcludeBots, isTrue);
      expect(dayzItem.humanPlayers, 5);
      expect(judgeFakes([dayzItem], gameKey: dayz.key), [isNull]);
    });
  });

  group('ServerRecord.cleaned() count clamping', () {
    test('clamps negative moh_allied max=-32 and out-of-range counts to 0..100000', () {
      final moh = catalog.byKey('moh_allied')!;
      final raw = Uint8List.fromList([
        ...ff4,
        0x01,
        ...latin1.encode('statusResponse\n\\sv_hostname\\MOH Negative Max\\mapname\\dm/mohdm1\\sv_maxclients\\-32\\g_gametype\\1\n'),
      ]);
      final built = buildMoh(moh, [raw, null], const Endpoint('198.51.100.20', 12203), 25);
      expect(built, isNotNull);
      expect(built!.info!.max, -32);
      final cleaned = built.info!.cleaned();
      expect(cleaned.max, 0);

      const extreme = ServerRecord(
        name: 'Extreme',
        game: 'Test',
        players: -5,
        max: 250000,
        bots: -9,
        map: 'dm1',
        pingMs: 10,
        host: '198.51.100.21',
        port: 27015,
      );
      final clamped = extreme.cleaned();
      expect((clamped.players, clamped.max, clamped.bots), (0, 100000, 0));
    });
  });

  group('CoD, QuakeWorld, and Teeworlds bot accounting', () {
    test(r'CoD counts ping=999 + ^bot\d+$ in parse() and live() without flagging lagging humans or non-CoD', () async {
      final codUo = catalog.byKey('callofduty_uo')!;
      final q3 = catalog.byKey('quake3')!;
      final fam = Quake3Family();

      final allBotReply = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD UO Bots\\mapname\\mp_carentan\\sv_maxclients\\30\\g_gametype\\tdm\n'
          '0 999 "bot645"\n'
          '166 999 "^1bot18183"\n'
          '10 999 "BOT7"\n',
        ),
      ]);
      final parsedAll = fam.parse(codUo, allBotReply, const Endpoint('89.163.161.190', 28970), 32)!;
      expect(parsedAll.players, 3);
      expect(parsedAll.bots, 3);
      expect(parsedAll.botsByServer, isTrue);
      expect(playersText(parsedAll), '0 (3) / 30');

      // Live query produces identical bot accounting.
      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 20);
      net.udpServer('89.163.161.190', 28970).on(q3GetStatus, [allBotReply]);
      final live = await clock.run(() => Queries(QueryEnv(catalog: catalog, net: net, clock: clock)).live(codUo, '89.163.161.190', 28970));
      expect(live.info?.players, 3);
      expect(live.info?.bots, 3);
      expect(live.info?.botsByServer, isTrue);

      // Lagging human (ping=999, non-bot name) and human named bot123 (ping=45) are NOT counted as bots.
      final mixedReply = Uint8List.fromList([
        ...ff4,
        ...latin1.encode(
          'statusResponse\n'
          '\\sv_hostname\\CoD Mixed\\mapname\\mp_carentan\\sv_maxclients\\30\\g_gametype\\tdm\n'
          '12 999 "bot42"\n'
          '5 999 "LaggingHuman"\n'
          '8 45 "bot99"\n',
        ),
      ]);
      final parsedMixed = fam.parse(codUo, mixedReply, const Endpoint('89.163.161.191', 28970), 32)!;
      expect(parsedMixed.players, 3);
      expect(parsedMixed.bots, 1);
      expect(parsedMixed.botsByServer, isFalse);
      expect(playersText(parsedMixed), '2 (3) / 30');

      // Non-CoD Q3 does not count ping=999 + bot1.
      final parsedQ3 = fam.parse(q3, allBotReply, const Endpoint('89.163.161.192', 27960), 32)!;
      expect(parsedQ3.players, 3);
      expect(parsedQ3.bots, 0);
      expect(parsedQ3.botsByServer, isFalse);
    });

    test('QuakeWorld shares player parsing between parse() and live() and counts ping=0 / BOT: bots', () async {
      final qw = catalog.byKey('quakeworld')!;
      final fam = QuakeWorldFamily();

      final botReply = Uint8List.fromList([
        ...ff4,
        0x6E,
        ...latin1.encode(
          '\\maxclients\\32\\map\\2fort5r\\hostname\\QW Bots\\*gamedir\\fortress\n'
          '398 -1 15 0 "BOT:Shub" "tf_scout" 13 13 "blue"\n'
          '399 4 12 0 "[BOT]Ranger" "tf_soldier" 4 4 "red"\n',
        ),
      ]);
      final parsed = fam.parse(qw, botReply, const Endpoint('68.185.73.126', 27962), 40)!;
      expect(parsed.players, 2);
      expect(parsed.bots, 2);
      expect(parsed.botsByServer, isTrue);
      expect(playersText(parsed), '0 (2) / 32');

      final clock = FakeClock();
      final net = FakeNetwork(clock, replyDelayMs: 25);
      net.udpServer('68.185.73.126', 27962).on(qwStatus, [botReply]);
      final live = await clock.run(() => Queries(QueryEnv(catalog: catalog, net: net, clock: clock)).live(qw, '68.185.73.126', 27962));
      expect(live.info?.players, 2);
      expect(live.info?.bots, 2);
      expect(live.info?.botsByServer, isTrue);
      expect(live.playersReceived, isTrue);

      // Unnamed ping=0 bots on a remote host set botsByServer=true, while localhost ping=0 human does not.
      final pingZeroReply = Uint8List.fromList([
        ...ff4,
        0x6E,
        ...latin1.encode(
          '\\maxclients\\16\\map\\dm4\\hostname\\QW Zero\\*gamedir\\qw\n'
          '1 10 5 0 "Alpha" "" 0 0\n'
          '2 8 5 0 "Bravo" "" 0 0\n',
        ),
      ]);
      final remoteZero = fam.parse(qw, pingZeroReply, const Endpoint('203.0.113.55', 27500), 30)!;
      expect(remoteZero.bots, 2);
      expect(remoteZero.botsByServer, isTrue);

      final localZero = fam.parse(qw, pingZeroReply, const Endpoint('127.0.0.1', 27500), 1)!;
      expect(localZero.bots, 2);
      expect(localZero.botsByServer, isFalse);
      expect(serverOccupancy(localZero).humans, 2);
    });

    test(r'Teeworlds counts >= 2 non-spectator ^Bot_\d+$ clients with empty clan and country 0', () {
      final tw = catalog.byKey('teeworlds')!;

      final allBots = _teeInf3(
        clients: 3,
        maxClients: 16,
        roster: const [
          ('Bot_0', '', '0', 1, '1'),
          ('Bot_1', '', '0', 2, '1'),
          ('Bot_2', '', '0', 0, '1'),
        ],
      );
      final parsedAll = parseTeeworldsFull(tw, allBots, const Endpoint('155.212.130.186', 8303), 30)!;
      expect(parsedAll.$1.players, 3);
      expect(parsedAll.$1.bots, 3);
      expect(parsedAll.$1.botsByServer, isTrue);
      expect(playersText(parsedAll.$1), '0 (3) / 16');

      // Single Bot_0 is not counted.
      final singleBot = _teeInf3(
        clients: 2,
        maxClients: 16,
        roster: const [
          ('Bot_0', '', '0', 1, '1'),
          ('Alice', 'Clan', '276', 5, '1'),
        ],
      );
      final parsedSingle = parseTeeworldsFull(tw, singleBot, const Endpoint('155.212.130.187', 8303), 30)!;
      expect(parsedSingle.$1.bots, 0);
      expect(parsedSingle.$1.botsByServer, isFalse);

      // Non-empty clan, non-zero country, or spectator flag prevents bot match.
      final filteredOut = _teeInf3(
        clients: 3,
        maxClients: 16,
        roster: const [
          ('Bot_0', 'MyClan', '0', 1, '1'),
          ('Bot_1', '', '276', 1, '1'),
          ('Bot_2', '', '0', 1, '0'),
        ],
      );
      final parsedFiltered = parseTeeworldsFull(tw, filteredOut, const Endpoint('155.212.130.188', 8303), 30)!;
      expect(parsedFiltered.$1.bots, 0);
      expect(parsedFiltered.$1.botsByServer, isFalse);

      // Truncated client list (clients=5, only 2 parsed) counts bots without setting botsByServer.
      final truncated = _teeInf3(
        clients: 5,
        maxClients: 16,
        roster: const [
          ('Bot_0', '', '0', 1, '1'),
          ('Bot_1', '', '0', 1, '1'),
        ],
      );
      final parsedTrunc = parseTeeworldsFull(tw, truncated, const Endpoint('155.212.130.189', 8303), 30)!;
      expect(parsedTrunc.$1.players, 5);
      expect(parsedTrunc.$1.bots, 2);
      expect(parsedTrunc.$1.botsByServer, isFalse);
    });
  });
}
