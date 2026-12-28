/// Unit tests for ServerInfo detailLines, cvarRows, AutoRetry, JoinTemplates.isBaseFolder, and game YAML metadata.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

String? _line(List<(String, String)> lines, String label) {
  for (final (k, v) in lines) {
    if (k == label) return v;
  }
  return null;
}

void main() {
  final cat = shippedCatalog();
  final jt = JoinTemplates(cat);

  group('detailLines fixes', () {
    test('Q3 strips color codes from Mod, hides capturelimit in FFA, and uses g_match_time for Warfork', () {
      final jk2 = cat.byKey('jediknight2')!;
      final ffa = LiveResult()
        ..info = const ServerRecord(
          name: 'JK2 FFA',
          game: 'Jedi Knight 2',
          players: 4,
          max: 16,
          map: 'ffa_bespin',
          pingMs: 25,
          host: '198.51.100.1',
          port: 28070,
          mode: 'Free For All',
        )
        ..rules = const [
          ('timelimit', '20'),
          ('fraglimit', '30'),
          ('capturelimit', '8'),
          ('g_gametype', '0'),
          ('fs_game', '^1JK2^7MV'),
        ];
      final ffaLines = detailLines(cat, jk2, ffa);
      expect(_line(ffaLines, 'Limits'), '20 min, 30 frags');
      expect(_line(ffaLines, 'Mod'), 'JK2MV');

      final ctf = LiveResult()
        ..info = const ServerRecord(
          name: 'JK2 CTF',
          game: 'Jedi Knight 2',
          players: 6,
          max: 16,
          map: 'ctf_ns_streets',
          pingMs: 25,
          host: '198.51.100.2',
          port: 28070,
          mode: 'Capture the Flag',
        )
        ..rules = const [
          ('timelimit', '20'),
          ('capturelimit', '5'),
          ('g_gametype', '7'),
          ('gamename', '^2basejk'),
        ];
      final ctfLines = detailLines(cat, jk2, ctf);
      expect(_line(ctfLines, 'Limits'), '20 min, 5 caps');
      expect(_line(ctfLines, 'Mod'), 'basejk');

      final wf = cat.byKey('warfork')!;
      final wfLive = LiveResult()
        ..rules = const [
          ('g_match_time', '05:30 / 10:00'),
          ('fraglimit', '25'),
        ];
      expect(_line(detailLines(cat, wf, wfLive), 'Limits'), '05:30 / 10:00, 25 frags');
    });

    test('Quake Live and Arma 2 goldsrc limits', () {
      final ql = cat.byKey('quakelive')!;
      final qlFfa = LiveResult()
        ..info = const ServerRecord(
          name: 'QL FFA',
          game: 'Quake Live',
          players: 6,
          max: 16,
          map: 'campgrounds',
          pingMs: 20,
          host: '198.51.100.3',
          port: 27960,
          mode: 'Free For All',
        )
        ..rules = const [
          ('timelimit', '15'),
          ('fraglimit', '50'),
          ('capturelimit', '8'),
          ('g_gametype', '0'),
        ];
      expect(_line(detailLines(cat, ql, qlFfa), 'Limits'), '15 min, 50 frags');

      final qlCtf = LiveResult()
        ..info = const ServerRecord(
          name: 'QL CTF',
          game: 'Quake Live',
          players: 8,
          max: 16,
          map: 'ironworks',
          pingMs: 20,
          host: '198.51.100.4',
          port: 27960,
          mode: 'Capture the Flag',
        )
        ..rules = const [
          ('timelimit', '20'),
          ('capturelimit', '8'),
          ('g_gametype', '4'),
        ];
      expect(_line(detailLines(cat, ql, qlCtf), 'Limits'), '20 min, 8 caps');

      final arma2 = cat.byKey('arma2')!;
      final armaLive = LiveResult()..rules = const [('timeleft', '42')];
      expect(_line(detailLines(cat, arma2, armaLive), 'Limits'), '42 min left');
    });

    test('BF2 singular round/map vs plural rounds/map', () {
      final bf2 = cat.byKey('battlefield2')!;
      final oneRound = LiveResult()
        ..rules = const [
          ('timelimit', '1800'),
          ('roundtime', '1'),
          ('gametype', 'gpm_aas'),
        ];
      final oneLines = detailLines(cat, bf2, oneRound);
      expect(_line(oneLines, 'Limits'), '30 min, 1 round/map');
      expect(_line(oneLines, 'Mode'), 'Advance and Secure');

      final threeRounds = LiveResult()
        ..rules = const [
          ('roundtime', '3'),
        ];
      expect(_line(detailLines(cat, bf2, threeRounds), 'Limits'), '3 rounds/map');
    });

    test('GS1 scorelimit fallback, CTF captures, opflashpoint timeleft, and digit-only v-prefix', () {
      final halo = cat.byKey('halo')!;
      final haloCtf = LiveResult()
        ..rules = const [
          ('gametype', 'Capture the Flag'),
          ('scorelimit', '3'),
          ('gamever', '01.00.10.0621'),
        ];
      final haloLines = detailLines(cat, halo, haloCtf);
      expect(_line(haloLines, 'Limits'), '3 captures');
      expect(_line(haloLines, 'Version'), 'v01.00.10.0621');

      final haloSlayer = LiveResult()
        ..rules = const [
          ('gametype', 'Slayer'),
          ('scorelimit', '25'),
        ];
      expect(_line(detailLines(cat, halo, haloSlayer), 'Limits'), '25 frags');

      final igi2 = cat.byKey('projectigi2')!;
      final igiLive = LiveResult()..rules = const [('gamever', 'STR-1.6')];
      expect(_line(detailLines(cat, igi2, igiLive), 'Version'), 'STR-1.6');

      final ofp = cat.byKey('opflashpoint')!;
      final ofpLive = LiveResult()..rules = const [('timeleft', '18')];
      expect(_line(detailLines(cat, ofp, ofpLive), 'Limits'), '18 min left');
    });

    test('AssaultCube includes positive minutes left in Limits', () {
      final ac = cat.byKey('assaultcube')!;
      final live = LiveResult()
        ..info = const ServerRecord(
          name: 'AC Pub',
          game: 'AssaultCube',
          players: 8,
          max: 16,
          map: 'ac_desert',
          pingMs: 30,
          host: '198.51.100.9',
          port: 28763,
          version: '1.3 (P1202)',
          mode: 'Team Deathmatch',
        )
        ..rules = const [('minutes left', '11')];
      expect(_line(detailLines(cat, ac, live), 'Limits'), '11 min left');
    });

    test('Black Mesa converts mp_timelimit seconds to minutes', () {
      final bms = cat.byKey('blackmesa')!;
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '1200')]), 'Limits'), '20 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '900')]), 'Limits'), '15 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '1800')]), 'Limits'), '30 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '90')]), 'Limits'), '1.5 min');
      expect(_line(detailLines(cat, bms, LiveResult()..rules = const [('mp_timelimit', '0')]), 'Limits'), 'None');
    });

    test('HLL and EAC games report Easy Anti-Cheat instead of Valve Anti-Cheat', () {
      for (final key in const ['hellletloose', 'rust', '7daystodie', 'risingstorm2', 'squad', 'postscriptum', 'sandstorm']) {
        final d = cat.byKey(key)!;
        final fromEacRaw = LiveResult()
          ..info = ServerRecord(
            name: 'EAC Server',
            game: d.name,
            players: 10,
            max: 100,
            map: 'Foy',
            pingMs: 25,
            host: '198.51.100.10',
            port: 7777,
            appId: d.steamApp,
            raw: const {'eac': '1'},
          );
        expect(_line(detailLines(cat, d, fromEacRaw), 'Anticheat'), 'Easy Anti-Cheat', reason: '$key raw eac');

        final fromVacRaw = LiveResult()
          ..info = ServerRecord(
            name: 'Legacy VAC Flag',
            game: d.name,
            players: 10,
            max: 100,
            map: 'Foy',
            pingMs: 25,
            host: '198.51.100.11',
            port: 7777,
            appId: d.steamApp,
            raw: const {'vac': '1', 'secure': '1'},
          )
          ..rules = const [('secure', '1')];
        expect(_line(detailLines(cat, d, fromVacRaw), 'Anticheat'), 'Easy Anti-Cheat', reason: '$key never VAC');
      }
    });

    test('KF2 Linux dedicated server reporting serverType Listen displays Dedicated', () {
      final kf2 = cat.byKey('killingfloor2')!;
      final linuxLive = LiveResult()
        ..info = const ServerRecord(
          name: 'Tripwire Official',
          game: 'Killing Floor 2',
          players: 4,
          max: 6,
          map: 'KF-BioticsLab',
          pingMs: 22,
          host: '198.51.100.20',
          port: 7777,
          appId: 232090,
          proto: 17,
          version: '1140 (P17)',
        )
        ..protocol = 17
        ..os = 'Linux'
        ..type = 'Listen';
      expect(_line(detailLines(cat, kf2, linuxLive), 'Version'), '1140 (Linux, Dedicated, Protocol 17)');

      final winListen = LiveResult()
        ..info = linuxLive.info
        ..protocol = 17
        ..os = 'Windows'
        ..type = 'Listen';
      expect(_line(detailLines(cat, kf2, winListen), 'Version'), '1140 (Windows, Listen, Protocol 17)');
    });

    test('Space Engineers and ARK report active mods in AddOns instead of None', () {
      final se = cat.byKey('spaceengineers')!;
      expect(_line(detailLines(cat, se, LiveResult()..rules = const [('mods', '17')]), 'AddOns'), '17 mods');
      expect(_line(detailLines(cat, se, LiveResult()..rules = const [('mods', '1')]), 'AddOns'), '1 mod');
      expect(_line(detailLines(cat, se, LiveResult()..rules = const [('mods', '0')]), 'AddOns'), 'None');
      final seKw = LiveResult()
        ..info = const ServerRecord(
          name: 'SE Pub',
          game: 'Space Engineers',
          players: 3,
          max: 16,
          map: 'Star System',
          pingMs: 30,
          host: '198.51.100.30',
          port: 27016,
          appId: 244850,
          raw: {'keywords': 'gamemodeS,mods:4'},
        );
      expect(_line(detailLines(cat, se, seKw), 'AddOns'), '4 mods');

      final ark = cat.byKey('ark_evolved')!;
      expect(_line(detailLines(cat, ark, LiveResult()..rules = const [('HASACTIVEMODS_i', '1')]), 'AddOns'), 'Active mods');
      expect(_line(detailLines(cat, ark, LiveResult()..rules = const [('HASMODS_i', '1')]), 'AddOns'), 'Active mods');
      expect(_line(detailLines(cat, ark, LiveResult()..rules = const [('ModId_l', '731604991')]), 'AddOns'), 'Active mods');
      expect(
        _line(
          detailLines(cat, ark, LiveResult()..rules = const [('HASACTIVEMODS_i', '0'), ('HASMODS_i', '0'), ('ModId_l', '0')]),
          'AddOns',
        ),
        'None',
      );
    });
  });

  group('cvarRows natural sort and noise filtering', () {
    test('GoldSrc sorts keys naturally and drops empty Rust description_XX cvars', () {
      final rows = cvarRows('goldsrc', const [
        ('sc10', 'a'),
        ('sc2', 'b'),
        ('sc0', 'c'),
        ('sc1', 'd'),
        ('description_00', 'Hello Rust'),
        ('description_01', ''),
        ('description_02', '   '),
      ]);
      expect(rows.map((r) => r[1]).toList(), ['description_00', 'sc0', 'sc1', 'sc2', 'sc10']);
    });

    test('Q3 drops empty challenge cvar while keeping non-empty challenge', () {
      final rows = cvarRows('q3', const [
        ('sv_hostname', 'Arena'),
        ('challenge', ''),
        ('Challenge', '   '),
        ('mapname', 'q3dm17'),
      ]);
      expect(rows.map((r) => r[1]).toList(), ['sv_hostname', 'mapname']);

      final kept = cvarRows('q3', const [
        ('challenge', 'abc123'),
      ]);
      expect(kept.map((r) => r[1]).toList(), ['challenge']);
    });
  });

  group('AutoRetry capacity and bot-slot safety', () {
    test('never joins on 0 / 0 unknown capacity', () {
      final ar = AutoRetry();
      expect(ar.tick('0 / 0'), isFalse);
      expect(ar.on, isTrue);
    });

    test('joins on Space Engineers 0 (39) / 30 and 12 (51) / 30, waits on 30 (69) / 30 and 8 (16) / 16', () {
      final ar1 = AutoRetry();
      expect(ar1.tick('8 (16) / 16'), isFalse);
      expect(ar1.tick('30 (69) / 30'), isFalse);
      expect(ar1.on, isTrue);
      expect(ar1.tick('0 (39) / 30'), isTrue);
      expect(ar1.on, isFalse);

      final ar2 = AutoRetry();
      expect(ar2.tick('12 (51) / 30'), isTrue);
      expect(ar2.on, isFalse);
    });
  });

  group('JoinTemplates.isBaseFolder and game YAML metadata', () {
    test('recognizes declared d.folders and expanded Q3/GoldSrc base folders', () {
      const expectedTrue = <(String, String)>[
        ('counterstrike_go', 'csgo'),
        ('blackmesa', 'bms'),
        ('garrysmod', 'garrysmod'),
        ('killingfloor2', 'kf2'),
        ('nmrih', 'nmrih'),
        ('left4dead', 'left4dead'),
        ('left4dead2', 'left4dead2'),
        ('dinodday', 'dinodday'),
        ('risingstorm2', 'rs2'),
        ('quakelive', 'baseq3'),
        ('spaceengineers', 'Space Engineers'),
        ('spaceengineers', 'spaceengineers'),
        ('jediknight2', 'base'),
        ('jediknight2', 'basejk'),
        ('jediknight2', 'basemv'),
        ('eliteforce', 'baseef'),
        ('eliteforce2', 'base'),
        ('rtcw', 'main'),
        ('wolfenstein_et', 'etmain'),
        ('warsow', 'basewsw'),
        ('warfork', 'basewf'),
        ('openarena', 'baseoa'),
        ('padman', 'wop'),
        ('smokinguns', 'smokinguns'),
      ];
      for (final (key, folder) in expectedTrue) {
        final d = cat.byKey(key)!;
        expect(jt.isBaseFolder(d, folder), isTrue, reason: '$key / $folder');
      }
      expect(jt.isBaseFolder(cat.byKey('jediknight2'), 'japlus'), isFalse);
      expect(jt.isBaseFolder(cat.byKey('quake3'), 'osp'), isFalse);
      expect(jt.isBaseFolder(cat.byKey('halflife_steam'), 'cstrike'), isFalse);
    });

    test('Halo: Combat Evolved metadata, template key, and icon lookup', () {
      final halo = cat.byKey('halo')!;
      expect(halo.name, 'Halo: Combat Evolved');
      expect(halo.titles, containsAll(<String>['halo', 'halo combat evolved', 'halo 1']));
      expect(halo.templateKey, 'HALO');
      expect(jt.keyFor(halo).$1, 'HALO');
      final icons = GameIcons(cat);
      expect(icons.of('Halo: Combat Evolved'), 'halo');
    });

    test('BF2 mod names and new game YAML mode tables', () {
      final bf2 = cat.byKey('battlefield2')!;
      expect(jt.modNameFor(bf2, 'aix2'), 'Allied Intent Extended');
      expect(jt.modNameFor(bf2, 'aix'), 'Allied Intent Extended');
      expect(jt.modNameFor(bf2, 'bf2all64'), 'BF2 All64');
      expect(jt.modNameFor(bf2, 'bf2rw'), 'BF2 Real War');
      expect(jt.modNameFor(bf2, 'bf2sf64'), 'Special Forces 64');
      expect(jt.modNameFor(bf2, 'naw'), 'Nations at War');
      expect(jt.modNameFor(bf2, 'ap'), 'Alpha Project');
      expect(jt.modNameFor(bf2, 'bf2ram'), 'BF2 RAM');
      expect(jt.modNameFor(bf2, '64coop20ya'), '64-Player Coop 20th Anniversary');

      expect(cat.byKey('jediknight2')!.modes?['8'], 'Capture the Ysalamiri');
      expect(cat.byKey('jediacademy')!.modes?['7'], 'Siege');
      expect(cat.byKey('openarena')!.modes?['11'], 'Double Domination');
      expect(cat.byKey('openarena')!.modes?['13'], 'Possession');
      expect(cat.byKey('padman')!.modes?['6'], 'Capture the Lolly');
      expect(cat.byKey('smokinguns')!.modes?['5'], 'Bank Robbery');
      expect(cat.byKey('q3rally')!.modes?['0'], 'Racing');
      expect(cat.byKey('eliteforce2')!.modes?['0'], 'Holomatch');
      expect(cat.byKey('warfork')!.modes?['ca'], 'Clan Arena');
      expect(cat.byKey('warfork')!.modes?['duel_ranked'], 'Ranked Duel');
      expect(cat.byKey('dinodday')!.modes?['koth'], 'King of the Hill');
      expect(cat.byKey('battlefield2')!.modes?['gpm_aas'], 'Advance and Secure');
      expect(cat.byKey('battlefield2')!.modes?['gpm_cnc'], 'Command & Control');
    });
  });
}
