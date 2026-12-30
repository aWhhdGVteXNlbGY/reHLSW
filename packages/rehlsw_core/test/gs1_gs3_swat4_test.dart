/// Regression tests for GameSpy 1, GameSpy 3, SWAT 4 GS1/AdminMod/HTTPS, and Luanti HTTPS live lookup.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/gs1.dart' show gs1Mod;
import 'package:rehlsw_core/src/query/gs3.dart' show gs3NameTeams;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final cat = shippedCatalog();

  test('GS1 primary NUL-free \\status\\, !rules lightweight, character_N excluded, ping trimmed, Halo mod empty, integer queryid', () async {
    final ut = cat.byKey('ut99')!;
    final halo = cat.byKey('halo')!;
    final haloce = cat.byKey('haloce')!;

    expect(gs1Mod({'gametype': 'CTF', 'gamever': '1.0'}, gameKey: halo.key), '');
    expect(gs1Mod({'gametype': 'Slayer'}, gameKey: haloce.key), '');

    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 20);
    const host = '198.51.100.70';
    final srv = net.udpServer(host, 7778)
      ..on(latin1Bytes(r'\status\'), [
        latin1Bytes(r'\hostname\UT Classic\mapname\DM-Deck16][\numplayers\1\maxplayers\16\gametype\DeathMatchPlus\queryid\1'),
        latin1Bytes(r'\player_0\Alice\frags_0\12\ping_0\  42 \character_0\Male1\final\\queryid\2'),
      ]);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final live = await clock.run(() => Queries(env).live(ut, host, 7777, queryPort: 7778));
    expect(srv.got.length, 1);
    expect(srv.got.single, latin1Bytes(r'\status\'), reason: 'NUL-free \\status\\ primary request');
    expect(live.info?.name, 'UT Classic');
    expect(live.playersReceived, isTrue);
    expect(live.players.length, 1);
    expect(live.players.single.name, 'Alice');
    expect(live.players.single.ping, '42');
    expect(live.rule('character_0'), isNull);

    // track(..., rules: false) keeps rules lightweight (empty).
    final light = await clock.run(() => Queries(env).track(ut, host, 7777, queryPort: 7778, rules: false));
    expect(light.players.length, 1);
    expect(light.rules, isEmpty);
  });

  test('GS1 handles double-backslash empty keys, empty values, non-contiguous player indices, and player-like values', () async {
    final ut = cat.byKey('ut99')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);
    const host = '198.51.100.75';
    net.udpServer(host, 7778)
      ..on(latin1Bytes(r'\status\'), [
        latin1Bytes(
          r'\gamename\ut\queryid\1.1\\hostname\Double Slash UT\hostport\7777\mapname\DM-Deck16'
          r'\password\\adminname\player_0\numplayers\3\maxplayers\16\mutator\InstaGib'
          r'\player_1\Alpha\frags_1\10\ping_1\25\player_2\Beta\frags_2\7\ping_2\30'
          r'\player_4\Delta\frags_4\3\ping_4\55\final\',
        ),
      ]);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final live = await clock.run(() => Queries(env).live(ut, host, 7777, queryPort: 7778));
    expect(live.info?.name, 'Double Slash UT');
    expect(live.info?.port, 7777);
    expect(live.info?.map, 'DM-Deck16');
    expect(live.info?.password, isFalse);
    expect(live.rule('mutator'), 'InstaGib');
    expect(live.rule('adminname'), 'player_0');
    expect(live.players.map((p) => p.name).toList(), ['Alpha', 'Beta', 'Delta']);
    expect(live.players.map((p) => p.score).toList(), [10, 7, 3]);

    // Embedded backslash in hostname and continuation fragment without leading backslash still recover players.
    const host2 = '198.51.100.76';
    net.udpServer(host2, 7778)
      ..on(latin1Bytes(r'\status\'), [
        latin1Bytes(r'\hostname\Clan\Tag\mapname\DM-Face\numplayers\2\maxplayers\16\player_0\A\B\frags_0\5\ping_0\20\player_1\Al'),
        latin1Bytes(r'pha\frags_1\9\ping_1\35\final\'),
      ]);
    final live2 = await clock.run(() => Queries(env).live(ut, host2, 7777, queryPort: 7778));
    expect(live2.players.map((p) => p.name).toList(), ['A', 'Alpha']);
    expect(live2.players.map((p) => p.score).toList(), [5, 9]);
  });

  test('GS3 split tracker exits immediately without silence wait and normalizes Pac -> PAC', () async {
    final named = gs3NameTeams([const PlayerInfo('A', 10, '20', team: '1'), const PlayerInfo('B', 5, '25', team: '2')], ['Pac', 'EU']);
    expect([for (final p in named) p.team], ['PAC', 'EU']);

    final bf2 = cat.byKey('battlefield2')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 15);
    const host = '198.51.100.71';
    const tok = [0x11, 0x22, 0x33, 0x44];
    // Single-packet GS3 split response (numpkt = 0x80 at byte 14, pad = 0x00 at byte 15, payload at byte 16).
    final gs3Reply = <int>[
      0x00, ...tok,
      ...latin1.encode('splitnum'), 0x00, 0x80, 0x00,
      ...latin1.encode('hostname\x00BF2 Fast\x00mapname\x00Strike at Karkand\x00numplayers\x001\x00maxplayers\x0064\x00'),
      0x00,
      0x01,
      ...latin1.encode('player_\x00\x00Alpha\x00\x00score_\x00\x0025\x00\x00ping_\x00\x0033\x00\x00'),
      0x00,
    ];
    net.udpServer(host, 29900)
      ..onPrefix([0xFE, 0xFD, 0x00], [gs3Reply]);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final t0 = clock.nowMs();
    final live = await clock.run(() => Queries(env).live(bf2, host, 16567, queryPort: 29900));
    final elapsed = clock.nowMs() - t0;

    expect(elapsed, lessThan(150), reason: 'GS3 split tracker exits immediately instead of waiting 600ms silence');
    expect(live.info?.name, 'BF2 Fast');
    expect(live.playersReceived, isTrue);
    expect(live.players.map((p) => p.name), ['Alpha']);
  });

  test('SWAT 4 strips tags, falls back to GS1/AdminMod \\status\\, caches SWAT-4-GS1 hint, and cleans HTTPS versions', () async {
    final swat4 = cat.byKey('swat4')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);
    const host = '198.51.100.72';

    // SWAT 4 AdminMod multi-fragment \statusresponse\0..\1 ... \queryid\AMv1\final\\eof\ with color tags.
    final srv = net.udpServer(host, 10481)
      ..on(latin1Bytes(r'\status\'), [
        latin1Bytes(
          r'\statusresponse\0\hostname\[c=ff0000]Red [b]SWAT[/c] Server\mapname\[c=00ff00]Fairfax[/c]'
          r'\numplayers\1\maxplayers\16\gametype\CO-OP\queryid\AMv1',
        ),
        latin1Bytes(
          r'\statusresponse\1\player_0\[c=tthhbb]Officer[/c]\score_0\15\ping_0\ 28 \final\\eof\',
        ),
      ]);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    expect(env.gate.isSwat4Gs1(host, 10481), isFalse);

    // Cold live: tries GS3 (900ms), then falls back to GS1 \status\ and caches hint.
    final live1 = await clock.run(() => Queries(env).live(swat4, host, 10480, queryPort: 10481));
    expect(env.gate.isSwat4Gs1(host, 10481), isTrue);
    expect(live1.info?.name, 'Red SWAT Server');
    expect(live1.info?.map, 'Fairfax');
    expect(live1.players.map((p) => p.name), ['Officer']);
    expect(live1.players.single.ping, '28');
    expect(live1.rule('statusresponse'), isNull);
    expect(live1.rule('eof'), isNull);

    // Warm track (no QueryGate 2500ms live-slot gap): skips GS3 completely and finishes in < 100ms.
    final countBefore = srv.got.length;
    final t1 = clock.nowMs();
    final live2 = await clock.run(() => Queries(env).track(swat4, host, 10480, queryPort: 10481, rules: true));
    expect(clock.nowMs() - t1, lessThan(100));
    expect(live2.info?.name, 'Red SWAT Server');
    expect(srv.got.sublist(countBefore), [latin1Bytes(r'\status\')]);

    // SWAT 4 HTTPS version normalization: "SWAT 4" -> "1.1", "SWAT 4X" -> "SWAT 4X 1.0".
    final swatJson = jsonEncode([
      {
        'ip': '93.184.216.72',
        'port': 10480,
        'status': {
          'hostname_clean': 'Vanilla',
          'mapname': 'ABomb',
          'player_num': 2,
          'player_max': 16,
          'gamename': 'SWAT 4',
          'gamever': '1.1',
        },
      },
      {
        'ip': '93.184.216.73',
        'port': 10480,
        'status': {
          'hostname_clean': 'Stetchkov',
          'mapname': 'Warehouse',
          'player_num': 4,
          'player_max': 16,
          'gamename': 'SWAT 4X',
          'gamever': '1.0',
        },
      },
    ]);
    final parsed = parseSwat4(swatJson, swat4.name);
    expect(parsed.length, 2);
    expect(parsed[0].version, '1.1');
    expect(parsed[1].version, 'SWAT 4X 1.0');
  });

  test('Luanti HTTPS live fallback matches host case-insensitively and does not fail on DNS-less hostnames', () async {
    final luanti = cat.byKey('luanti')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    // Intentionally NO DNS entry for 'Play.Example.ORG' (must still succeed via HTTPS live fallback).
    final body = Uint8List.fromList(utf8.encode(jsonEncode({
      'list': [
        {
          'address': 'play.example.org',
          'port': 30000,
          'name': 'Luanti World',
          'clients': 5,
          'clients_max': 40,
          'clients_list': ['BuilderA', 'BuilderB'],
          'gameid': 'minetest_game',
          'version': '5.9.0',
          'ping': 0.045,
        },
      ],
    })));
    net.web['https://servers.luanti.org/list'] = (_, _) => HttpAnswer(200, body);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final live = await clock.run(() => Queries(env).live(luanti, 'Play.Example.ORG', 30000));
    expect(live.info, isNotNull);
    expect(live.info!.name, 'Luanti World');
    expect(live.players.map((p) => p.name), ['BuilderA', 'BuilderB']);

    final snap = await clock.run(() => httpsRequerySnapshot(env, luanti, [const Endpoint('PLAY.EXAMPLE.ORG', 30000)]));
    expect(snap, isNotNull);
    expect(snap!.length, 1);
    expect(snap.single.name, 'Luanti World');
  });
}
