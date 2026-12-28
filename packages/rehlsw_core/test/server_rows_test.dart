import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

void main() {
  group('computeOccupancy, serverOccupancy and playersText unification', () {
    test('bots > players treats players as humans and total as players + bots', () {
      final occ = computeOccupancy(players: 8, bots: 9, max: 32);
      expect((occ.humans, occ.bots, occ.total, occ.full), (8, 9, 17, false));

      const rec = ServerRecord(
        name: 'CS 1.6',
        game: 'Counter-Strike 1.6',
        players: 8,
        bots: 9,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '198.51.100.10',
        port: 27015,
        appId: 10,
      );
      expect(serverOccupancy(rec), occ);
      expect(playersText(rec), '8 (17) / 32');
      expect(fakeItemOf(rec).humanPlayers, 8);
    });

    test('playersExcludeBots preserves human count even when 0 < bots <= players', () {
      final occ = computeOccupancy(players: 20, bots: 5, max: 32, playersExcludeBots: true);
      expect((occ.humans, occ.bots, occ.total, occ.full), (20, 5, 25, false));

      const rec = ServerRecord(
        name: 'Feed Server',
        game: 'Counter-Strike 1.6',
        players: 20,
        bots: 5,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '198.51.100.11',
        port: 27015,
        appId: 10,
      );
      expect(serverOccupancy(rec, playersExcludeBots: true), occ);
      expect(playersText(rec, playersExcludeBots: true), '20 (25) / 32');
      expect(fakeItemOf(rec, playersExcludeBots: true).humanPlayers, 20);
    });

    test('A2S inclusive totals subtract bots when 0 < bots < players or certainBots is true', () {
      expect(computeOccupancy(players: 20, bots: 5, max: 32), (humans: 15, bots: 5, total: 20, full: false));
      expect(
        computeOccupancy(players: 16, bots: 16, max: 16, certainBots: true),
        (humans: 0, bots: 16, total: 16, full: false),
      );
      expect(
        computeOccupancy(players: 16, bots: 16, max: 16, certainBots: false),
        (humans: 16, bots: 0, total: 16, full: true),
      );
    });

    test('negative counts clamp safely to zero', () {
      expect(computeOccupancy(players: -5, bots: -2, max: -32), (humans: 0, bots: 0, total: 0, full: false));
    });
  });

  group('players sort ranks online rows ahead of offline rows', () {
    test('unresponsive rows with stale humans or bots never mix into live servers across all 4 sort paths', () {
      final catalog = Rig.catalog;
      final rows = <ServerRow>[
        ServerRow(name: 'SE_OfflineStale', game: 'Space Engineers', players: '10 / 16', latency: '', online: false, no: 1),
        ServerRow(name: 'DoDS_OfflineBots', game: 'Day of Defeat: Source', players: '0 (32) / 32', latency: '', bots: 32, botsByServer: true, online: false, no: 2),
        ServerRow(name: 'LiveHigh', game: 'Space Engineers', players: '12 / 16', latency: '25', online: true, no: 3),
        ServerRow(name: 'LiveLow', game: 'Space Engineers', players: '2 / 16', latency: '40', online: true, no: 4),
        ServerRow(name: 'LiveEmpty', game: 'Space Engineers', players: '0 / 16', latency: '15', online: true, no: 5),
        ServerRow(name: 'OfflineEmpty', game: 'Space Engineers', players: '0 / 16', latency: '', online: false, no: 6),
      ];

      final desc = sortRows(rows, 'players', false, catalog);
      expect(desc.map((r) => r.name).toList(), <String>[
        'LiveHigh',
        'LiveLow',
        'LiveEmpty',
        'SE_OfflineStale',
        'DoDS_OfflineBots',
        'OfflineEmpty',
      ]);

      final asc = sortRows(rows, 'players', true, catalog);
      expect(asc.map((r) => r.name).toList(), <String>[
        'LiveEmpty',
        'LiveLow',
        'LiveHigh',
        'OfflineEmpty',
        'DoDS_OfflineBots',
        'SE_OfflineStale',
      ]);

      expect(reverseSortedByRows(desc, (r) => r, 'players', catalog).map((r) => r.no).toList(), asc.map((r) => r.no).toList());
      expect(reverseSortedByRows(asc, (r) => r, 'players', catalog).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
      expect((List.of(rows)..sort(rowComparator('players', false, catalog))).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
      expect((List.of(rows)..sort(rowComparator('players', true, catalog))).map((r) => r.no).toList(), asc.map((r) => r.no).toList());
      expect((List.of(rows)..sort((a, b) => compareRows(a, b, 'players', false, catalog))).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
      expect((List.of(rows)..sort((a, b) => compareRows(a, b, 'players', true, catalog))).map((r) => r.no).toList(), asc.map((r) => r.no).toList());
    });

    test('online-first ordering holds on the >255 players fallback path', () {
      final catalog = Rig.catalog;
      final rows = <ServerRow>[
        ServerRow(name: 'OfflineMega', game: 'Rust', players: '320 / 400', latency: '', online: false, no: 1),
        ServerRow(name: 'OnlineSmall', game: 'Rust', players: '5 / 400', latency: '30', online: true, no: 2),
        ServerRow(name: 'OnlineMega', game: 'Rust', players: '300 / 400', latency: '45', online: true, no: 3),
      ];
      final desc = sortRows(rows, 'players', false, catalog);
      expect(desc.map((r) => r.name).toList(), <String>['OnlineMega', 'OnlineSmall', 'OfflineMega']);
      expect((List.of(rows)..sort(rowComparator('players', false, catalog))).map((r) => r.no).toList(), desc.map((r) => r.no).toList());
    });
  });
}
