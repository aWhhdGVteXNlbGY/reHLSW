import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  test('ListRow.answer does not overwrite a real version with degraded P0 or marker-only reHLDSWON', () {
    final row = ListRow(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 5,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        version: '1.1.2.x (P48)',
      ),
      query: const Endpoint('192.168.0.101', 27015),
    );

    row.answer(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 1,
        max: 12,
        map: 'de_dust2',
        pingMs: 4,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 0,
        version: 'P0',
      ),
    );

    expect(row.rec.version, '1.1.2.x (P48)');
    expect(row.rec.proto, 48);
    expect(row.rec.players, 1);

    row.answer(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 2,
        max: 12,
        map: 'de_dust2',
        pingMs: 4,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        version: '(reHLDSWON)',
      ),
    );
    expect(row.rec.version, '1.1.2.x (P48)');

    // An empty version still accepts P0, and a subsequent real version upgrades P0.
    final emptyRow = ListRow(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: '',
        pingMs: 0,
        host: '192.168.0.101',
        port: 27016,
      ),
      query: const Endpoint('192.168.0.101', 27016),
    );
    emptyRow.answer(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 3,
        host: '192.168.0.101',
        port: 27016,
        proto: 0,
        version: 'P0',
      ),
    );
    expect(emptyRow.rec.version, 'P0');

    emptyRow.answer(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 3,
        host: '192.168.0.101',
        port: 27016,
        proto: 48,
        version: '1.1.2.x (P48)',
      ),
    );
    expect(emptyRow.rec.version, '1.1.2.x (P48)');
    expect(emptyRow.rec.proto, 48);
  });

  test('listVersionFor always shows announced version, adds (WON/Steam) only on crossplay, and never shows reHLDSWON', () {
    const berlinCs13Won = ServerRecord(
      name: 'Berlin CS 1.3',
      game: 'Half-Life (WON)',
      players: 2,
      max: 16,
      map: 'de_dust',
      pingMs: 12,
      host: '198.51.100.10',
      port: 27013,
      folder: 'cstrike',
      proto: 45,
      version: '1.1.0.8 (reHLDSWON) (P45)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[45],
        clients: <String>['cs13'],
        baseVersion: 'Counter-Strike 1.3',
      ),
    );
    const berlinBeta61Won = ServerRecord(
      name: 'Berlin CS Beta 6.1',
      game: 'Half-Life (WON)',
      players: 4,
      max: 16,
      map: 'cs_militia',
      pingMs: 14,
      host: '198.51.100.10',
      port: 27016,
      folder: 'cstrk61',
      proto: 40,
      version: '1.0.1.6 (reHLDSWON) (P40)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[40, 39, 38],
        clients: <String>['b61'],
        baseVersion: 'Counter-Strike Beta 6.1',
      ),
    );
    const berlinCs15CrossWon = ServerRecord(
      name: 'Berlin CS 1.5 | WON/Steam Crossplay',
      game: 'Half-Life (WON)',
      players: 6,
      max: 20,
      map: 'de_dust2',
      pingMs: 11,
      host: '198.51.100.10',
      port: 27020,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[48, 46],
        clients: <String>['cs16', 'cs15'],
        baseVersion: 'Counter-Strike 1.5',
      ),
    );
    const berlinCs15CrossSteam = ServerRecord(
      name: 'Berlin CS 1.5 | WON/Steam Crossplay',
      game: 'Half-Life (Steam)',
      players: 6,
      max: 20,
      map: 'de_dust2',
      pingMs: 11,
      host: '198.51.100.10',
      port: 27020,
      folder: 'cstrike',
      proto: 48,
      version: '1.1.2.x (reHLDSWON) (P48)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[48, 46],
        clients: <String>['cs16', 'cs15'],
        baseVersion: 'Counter-Strike 1.5',
      ),
    );
    const steamOnlyRehldsWon = ServerRecord(
      name: 'Steam Only reHLDSWON',
      game: 'Half-Life (Steam)',
      players: 0,
      max: 16,
      map: 'de_nuke',
      pingMs: 15,
      host: '198.51.100.10',
      port: 27021,
      folder: 'cstrike',
      proto: 48,
      version: '1.1.2.x (reHLDSWON) (P48)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0',
        protocols: <int>[48],
        clients: <String>['cs16'],
        baseVersion: 'Counter-Strike 1.6',
      ),
    );
    const rulesTimedOut = ServerRecord(
      name: 'No Rules Yet',
      game: 'Half-Life (WON)',
      players: 0,
      max: 16,
      map: 'de_inferno',
      pingMs: 18,
      host: '198.51.100.10',
      port: 27022,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
    );

    expect(listVersionFor(berlinCs13Won), '1.1.0.8');
    expect(listVersionFor(berlinBeta61Won), '1.0.1.6');
    expect(listVersionFor(berlinCs15CrossWon), '1.1.1.0 (WON/Steam)');
    expect(listVersionFor(berlinCs15CrossSteam), '1.1.2.x (WON/Steam)');
    expect(listVersionFor(steamOnlyRehldsWon), '1.1.2.x');
    expect(listVersionFor(rulesTimedOut), '1.1.1.0');

    for (final rec in const <ServerRecord>[
      berlinCs13Won,
      berlinBeta61Won,
      berlinCs15CrossWon,
      berlinCs15CrossSteam,
      steamOnlyRehldsWon,
      rulesTimedOut,
    ]) {
      final shown = listVersionFor(rec);
      expect(shown.toLowerCase(), isNot(contains('rehldswon')), reason: '${rec.name} showed "$shown"');
    }

    // Display-only P0 suppression: non-crossplay bare P0 or (P0) renders blank while rec.version stays intact.
    const bareP0 = ServerRecord(
      name: 'WON Zero Proto',
      game: 'Half-Life (WON)',
      players: 0,
      max: 16,
      map: 'de_dust2',
      pingMs: 12,
      host: '198.51.100.10',
      port: 27023,
      proto: 0,
      version: 'P0',
    );
    expect(bareP0.version, 'P0');
    expect(listVersionFor(bareP0), '');
    expect(listVersionFor(bareP0.copyWith(version: '(P0)')), '');
    expect(listVersionFor(bareP0.copyWith(version: 'P0 (reHLDSWON)')), '');
  });

  test('recordFromJson sanitizes junk modes and ListRow.answer clears sticky junk while keeping valid modes', () {
    final vrising = recordFromJson(<String, Object?>{
      'name': 'V Rising Server',
      'game': 'V Rising',
      'gameKey': 'vrising',
      'appId': 1604030,
      'host': '198.51.100.40',
      'port': 9876,
      'mode': '55860c17-3acd-4040-ae0b-4e82c12b97b2',
    });
    expect(vrising, isNotNull);
    expect(vrising!.mode, '');

    final dayzSpam = recordFromJson(<String, Object?>{
      'name': 'DayZ Box',
      'game': 'DayZ',
      'host': '198.51.100.41',
      'port': 2302,
      'mode': 'WIPE TODAY 10x LOOT discord.gg/abc',
    });
    expect(dayzSpam, isNotNull);
    expect(dayzSpam!.mode, '');

    final dayzValid = recordFromJson(<String, Object?>{
      'name': 'DayZ Vanilla',
      'game': 'DayZ',
      'host': '198.51.100.42',
      'port': 2302,
      'mode': 'Vanilla+',
    });
    expect(dayzValid!.mode, 'Vanilla+');

    final arma = recordFromJson(<String, Object?>{
      'name': 'Arma 3 Box',
      'game': 'Arma 3',
      'gameKey': 'arma3',
      'host': '198.51.100.43',
      'port': 2302,
      'mode': 'CTI%2034%20KP%20Liberation',
    });
    expect(arma!.mode, 'CTI 34 KP Liberation');

    final digits = recordFromJson(<String, Object?>{
      'name': 'TW Box',
      'game': 'Teeworlds',
      'host': '198.51.100.44',
      'port': 8303,
      'mode': '2026',
    });
    expect(digits!.mode, '');

    // Sticky junk mode on an existing ListRow is cleared when a sanitized live answer has empty mode.
    final junkRow = ListRow(
      const ServerRecord(
        name: 'Spam Box',
        game: 'DayZ',
        gameKey: 'dayz',
        players: 4,
        max: 60,
        map: 'chernarusplus',
        pingMs: 25,
        host: '198.51.100.45',
        port: 2302,
        mode: 'discord.gg/fakespam',
      ),
      query: const Endpoint('198.51.100.45', 2302),
    );
    junkRow.answer(
      const ServerRecord(
        name: 'Spam Box',
        game: 'DayZ',
        gameKey: 'dayz',
        players: 5,
        max: 60,
        map: 'chernarusplus',
        pingMs: 22,
        host: '198.51.100.45',
        port: 2302,
        mode: '',
      ),
    );
    expect(junkRow.rec.mode, '');

    // Valid mode on an existing ListRow stays when a live answer omits mode.
    final validRow = ListRow(
      const ServerRecord(
        name: 'CTF Box',
        game: 'Quake 3 Arena',
        gameKey: 'quake3',
        players: 6,
        max: 16,
        map: 'q3ctf1',
        pingMs: 20,
        host: '198.51.100.46',
        port: 27960,
        mode: 'Capture the Flag',
      ),
      query: const Endpoint('198.51.100.46', 27960),
    );
    validRow.answer(
      const ServerRecord(
        name: 'CTF Box',
        game: 'Quake 3 Arena',
        gameKey: 'quake3',
        players: 7,
        max: 16,
        map: 'q3ctf1',
        pingMs: 19,
        host: '198.51.100.46',
        port: 27960,
        mode: '',
      ),
    );
    expect(validRow.rec.mode, 'Capture the Flag');
  });

  test('ListRow.answer preserves proto, version, rehldsWon, appId, and desc across proto=0 viewport fallback updates', () {
    const rw = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: <int>[48, 46, 45, 43, 42, 41],
      clients: <String>['cs16', 'cs15', 'cs13'],
      baseVersion: 'Counter-Strike 1.5',
    );
    final row = ListRow(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        players: 2,
        max: 20,
        map: 'de_dust2',
        pingMs: 22,
        host: '128.140.39.234',
        port: 27020,
        folder: 'cstrike',
        desc: 'Counter-Strike 1.5',
        appId: 10,
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: rw,
      ),
      query: const Endpoint('128.140.39.234', 27020),
    );
    row.viewportMiss();
    expect(row.consecutiveSilent, 1);

    row.answer(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        players: 5,
        max: 20,
        map: 'fy_snow4',
        pingMs: 23,
        host: '128.140.39.234',
        port: 27020,
        folder: 'cstrike',
        desc: '',
        appId: 0,
        proto: 0,
        version: 'P0 (reHLDSWON)',
      ),
    );

    expect(row.online, isTrue);
    expect(row.consecutiveSilent, 0);
    expect(row.rec.players, 5);
    expect(row.rec.map, 'fy_snow4');
    expect(row.rec.proto, 46);
    expect(row.rec.version, '1.1.1.0 (reHLDSWON) (P46)');
    expect(row.rec.rehldsWon, rw);
    expect(row.rec.appId, 10);
    expect(row.rec.desc, 'Counter-Strike 1.5');
    expect(listVersionFor(row.rec), '1.1.1.0 (WON/Steam)');

    // Switching to a different mod folder on the same address drops stale appId when the new reply has appId 0.
    row.answer(
      const ServerRecord(
        name: 'Berlin HLDM',
        game: 'Half-Life (WON)',
        players: 3,
        max: 20,
        map: 'crossfire',
        pingMs: 22,
        host: '128.140.39.234',
        port: 27020,
        folder: 'valve',
        desc: 'Half-Life',
        appId: 0,
        proto: 0,
        version: 'P0',
      ),
    );
    expect(row.rec.folder, 'valve');
    expect(row.rec.appId, 0);
  });

  test('P48 crossplay halflife_won row keeps 1.1.2.x (WON/Steam) and metadata across two consecutive proto=0 viewport updates', () {
    const rw = RehldsWonInfo(
      engineVersion: '1.0',
      protocols: <int>[48, 46, 45, 43, 42, 41],
      clients: <String>['cs16', 'cs15', 'cs13'],
      baseVersion: 'Counter-Strike 1.5',
    );
    final row = ListRow(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        gameKey: 'halflife_won',
        players: 2,
        max: 20,
        map: 'de_dust2',
        pingMs: 21,
        host: '128.140.39.234',
        port: 27020,
        folder: 'cstrike',
        desc: 'Counter-Strike 1.5',
        appId: 10,
        proto: 48,
        version: '1.1.2.x (reHLDSWON) (P48)',
        rehldsWon: rw,
      ),
      query: const Endpoint('128.140.39.234', 27020),
    );
    expect(listVersionFor(row.rec), '1.1.2.x (WON/Steam)');

    // First consecutive 0x6D details (proto=0) viewport update.
    row.answer(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        gameKey: 'halflife_won',
        players: 6,
        max: 20,
        map: 'de_inferno',
        pingMs: 22,
        host: '128.140.39.234',
        port: 27020,
        folder: 'cstrike',
        desc: '',
        appId: 0,
        proto: 0,
        version: 'P0',
      ),
    );
    expect(row.online, isTrue);
    expect(row.consecutiveSilent, 0);
    expect(row.rec.map, 'de_inferno');
    expect(row.rec.players, 6);
    expect(row.rec.proto, 48);
    expect(row.rec.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(listVersionFor(row.rec), '1.1.2.x (WON/Steam)');
    expect(row.rec.rehldsWon, rw);
    expect(row.rec.desc, 'Counter-Strike 1.5');
    expect(row.rec.appId, 10);

    // Second consecutive 0x6D details (proto=0) viewport update.
    row.answer(
      const ServerRecord(
        name: 'Berlin CS 1.5 | WON/Steam Crossplay',
        game: 'Half-Life (WON)',
        gameKey: 'halflife_won',
        players: 9,
        max: 20,
        map: 'de_nuke',
        pingMs: 20,
        host: '128.140.39.234',
        port: 27020,
        folder: 'cstrike',
        desc: '',
        appId: 0,
        proto: 0,
        version: 'P0 (reHLDSWON)',
      ),
    );
    expect(row.online, isTrue);
    expect(row.consecutiveSilent, 0);
    expect(row.rec.map, 'de_nuke');
    expect(row.rec.players, 9);
    expect(row.rec.proto, 48);
    expect(row.rec.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(listVersionFor(row.rec), '1.1.2.x (WON/Steam)');
    expect(row.rec.rehldsWon, rw);
    expect(row.rec.desc, 'Counter-Strike 1.5');
    expect(row.rec.appId, 10);
  });
}
