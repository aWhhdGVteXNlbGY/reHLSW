import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

bool _isValid16x16Png(File f) {
  if (!f.existsSync()) return false;
  final b = f.readAsBytesSync();
  if (b.length < 24 || b.length > 64 * 1024) return false;
  const sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < sig.length; i++) {
    if (b[i] != sig[i]) return false;
  }
  final bd = ByteData.sublistView(b);
  final w = bd.getUint32(16);
  final h = bd.getUint32(20);
  return w == 16 && h == 16;
}

void main() {
  late Catalog catalog;
  late GameIcons icons;
  late JoinTemplates templates;
  late String iconDir;

  setUpAll(() {
    catalog = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
    icons = GameIcons(catalog);
    templates = JoinTemplates(catalog);
    iconDir = '${Directory.current.path}/../../assets/icons/games';
  });

  test('catalog builds cleanly and every HL/HLWON mod icon in _icons.yml exists as a valid 16x16 PNG', () {
    expect(catalog.problems, isEmpty);
    final sec = catalog.sections['icons']! as Map;
    final mods = sec['mods']! as Map;
    for (final group in const ['HL', 'HLWON']) {
      final map = (mods[group]! as Map).cast<String, Object?>();
      expect(map, isNotEmpty, reason: group);
      for (final e in map.entries) {
        final name = e.value as String;
        final f = File('$iconDir/$name.png');
        expect(_isValid16x16Png(f), isTrue, reason: '$group/${e.key} -> $name.png');
      }
    }
  });

  test('all newly imported GoldSrc mod icons resolve for Steam, WON, and Xash3D', () {
    const expected = <String, String>{
      '3wave': 'hl_dmc',
      'bc': 'hl_bc',
      'bg': 'hl_bg',
      'dcrisis': 'hl_dcrisis',
      'dpb': 'hl_dpb',
      'fa': 'hl_fa',
      'hostileintent': 'hl_hostileintent',
      'hunger': 'hl_th',
      'ms': 'hl_ms',
      'op4': 'gearbox',
      'rspecies': 'hl_rspecies',
      'ship': 'hl_ship',
      'snow': 'hl_snow',
      'th': 'hl_th',
      'wizwars': 'hl_wizwars',
    };
    for (final game in const ['Half-Life (Steam)', 'Half-Life (WON)', 'Half-Life (Xash3D)']) {
      expected.forEach((folder, icon) {
        expect(icons.of(game, folder), icon, reason: '$game / $folder');
      });
    }
  });

  test('svencoop40b resolves to Sven Co-op + modVersion 4.0b, keeps Server Browser modDisplay versioned, and inherits the svencoop icon', () {
    final hlSteam = catalog.byKey('halflife_steam')!;
    final hlWon = catalog.byKey('halflife_won')!;
    final finder = GameFinder(catalog, MemLibFs());

    expect(templates.modDisplay('svencoop40b', proto: 48), 'Sven Co-op 4.0b (svencoop40b)');
    expect(finder.goldModInfo('svencoop40b', hlSteam, ''), (title: 'Sven Co-op (Steam)', modVersion: '4.0b'));
    expect(finder.goldModInfo('svencoop40b', hlWon, '1.1.1.0'), (title: 'Sven Co-op (WON 1.1.1.0)', modVersion: '4.0b'));

    expect(icons.of('Half-Life (Steam)', 'svencoop40b'), 'svencoop');
    expect(icons.of('Half-Life (WON)', 'svencoop40b'), 'svencoop');
    expect(icons.of('Half-Life (Xash3D)', 'svencoop40b'), 'svencoop');
  });

  test('versioned mod folder suffix stripping inherits the base mod icon and splits non-CS versions into modVersion', () {
    const iconCases = <String, String>{
      'svencoop40b': 'svencoop',
      'svencoop48': 'svencoop',
      'esf123': 'hl_esf',
      'ts30': 'hl_ts',
      'dod13': 'hl_dod',
      'dodbeta31': 'hl_dod',
      'ag66': 'hl_ag',
      'aghl63': 'hl_ag',
      'ahl10': 'hl_ahl',
      'bg10f': 'hl_bg',
      'bg121': 'hl_bg',
      'firearms30': 'hl_fa',
      'ns33b9': 'hl_ns',
      'si097b': 'hl_si',
      'vs60': 'hl_vs',
      'dcrisis15c': 'hl_dcrisis',
      'csbeta52': 'hl_csbeta',
      'cs15': 'hl_cs',
    };
    iconCases.forEach((folder, icon) {
      expect(icons.of('Half-Life (Steam)', folder), icon, reason: 'Steam $folder');
      expect(icons.of('Half-Life (WON)', folder), icon, reason: 'WON $folder');
    });

    final hlSteam = catalog.byKey('halflife_steam')!;
    final finder = GameFinder(catalog, MemLibFs());
    const nameCases = <String, (String, String)>{
      'svencoop40b': ('Sven Co-op (Steam)', '4.0b'),
      'svencoop48': ('Sven Co-op (Steam)', '4.8'),
      'esf123': ('Earths Special Forces (Steam)', '1.2.3'),
      'ts30': ('The Specialists (Steam)', '3.0'),
      'dod13': ('Day of Defeat (Steam)', '1.3'),
      'dodbeta31': ('Day of Defeat (Steam)', 'Beta 3.1'),
      'ag66': ('Adrenaline Gamer (Steam)', '6.6'),
      'bg10f': ('The Battle Grounds (Steam)', '1.0f'),
      'bg121': ('The Battle Grounds (Steam)', '1.2.1'),
      'flf18b': ('Front Line Force (Steam)', '1.8b'),
      'si097b': ('Science and Industry (Steam)', '0.97b'),
      'ahl10': ('Action Half-Life (Steam)', '1.0'),
      'action': ('Action Half-Life (Steam)', ''),
      'csbeta52': ('Counter-Strike Beta 5.2 (Steam)', ''),
      'cs15': ('Counter-Strike 1.5 (Steam)', ''),
      'hc': ('Hazardous Course (Steam)', ''),
      'bc': ('Bumper Cars (Steam)', ''),
      'frontline': ('Front Line Force (Steam)', ''),
      'hostileintent': ('Hostile Intent (Steam)', ''),
      'hunger': ('They Hunger (Steam)', ''),
      'jailbreak': ('Jailbreak (Steam)', ''),
      'ms': ('Master Sword (Steam)', ''),
      'rspecies': ('Rival Species (Steam)', ''),
      'scihunt': ('Scientist Hunt (Steam)', ''),
      'ship': ('The Ship (Steam)', ''),
      'snow': ('Snow-War (Steam)', ''),
      'underworld': ('Underworld: Bloodline (Steam)', ''),
      'wantedhl': ('Wanted! (Steam)', ''),
      'wizwars': ('Wizard Wars (Steam)', ''),
    };
    nameCases.forEach((folder, expected) {
      final info = finder.goldModInfo(folder, hlSteam, '');
      expect((info.title, info.modVersion), expected, reason: folder);
    });
  });

  test('liblist.gam fallback splits game and version into title and modVersion for unknown GoldSrc mod folders', () {
    final fs = MemLibFs()
      ..put(r'C:\HL\hl.exe', [1, 2])
      ..put(r'C:\HL\valve\liblist.gam', utf8.encode('game "Half-Life"\n'))
      ..put(
        r'C:\HL\customarena\liblist.gam',
        utf8.encode('// custom mod\ngame "Custom Arena"\nversion "2.4"\n'),
      )
      ..put(
        r'C:\HL\alreadyver\liblist.gam',
        utf8.encode('game "Retro Siege 1.5"\nversion "1.5"\n'),
      )
      ..put(
        r'C:\HL\badchars\liblist.gam',
        Uint8List.fromList(<int>[...utf8.encode('game "Alpha\x01\x02  Beta'), 0xC3, 0xA4, ...utf8.encode('"\nversion "0.9"\n')]),
      )
      ..put(
        r'C:\HL\sequel\liblist.gam',
        utf8.encode('game "Arena 2"\nversion "2"\n'),
      )
      ..put(
        r'C:\HL\crafted\liblist.gam',
        utf8.encode('game "Sven Co-op 1${'a' * 45}!"\n'),
      )
      ..put(r'C:\HL\emptygam\liblist.gam', [1]);

    final hlSteam = catalog.byKey('halflife_steam')!;
    final finder = GameFinder(catalog, fs);
    final entries = {
      for (final e in finder.goldSrcEntrySpecs(r'C:\HL\hl.exe', hlSteam)) e.launchOptions: (e.title, e.modVersion),
    };

    expect(entries['-game customarena'], ('Custom Arena (Steam)', '2.4'));
    expect(entries['-game alreadyver'], ('Retro Siege (Steam)', '1.5'));
    expect(entries['-game badchars'], ('Alpha Beta (Steam)', '0.9'));
    expect(entries['-game sequel'], ('Arena 2 (Steam)', '2'));
    expect(entries['-game crafted']?.$1, startsWith('Sven Co-op 1'));
    expect(entries['-game emptygam'], ('emptygam (Steam)', ''));
  });
}
