/// An open Options window and changes made elsewhere (13 S52l): the values left alone follow the entry, OK writes only
/// what the user changed in the window.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

LibraryEntry _q3() => LibraryEntry(id: '00000000-0000-0000-0000-000000000001')
  ..title = 'Quake 3 Arena'
  ..gameKey = 'quake3'
  ..path = 'C:/Games/Quake 3 Arena'
  ..exePath = 'C:/Games/Quake 3 Arena/quake3.exe'
  ..launchOptions = '+set fs_game osp';

void main() {
  final cat = shippedCatalog();

  test('13 S52l OK after a move elsewhere: the new program stays, a typed value still wins', () {
    final fs = MemLibFs();
    final g = _q3();
    final lib = Library(fs, 'C:/d')..entries.add(g);
    final d = OptionsDraft(GameOptions(cat, fs, g), lib);
    // the user types launch options in the open window
    d.launchOptions = '+set fs_game cpma';
    // Move library of another window: the entry has its new place
    g
      ..path = 'D:/Games/Quake 3 Arena'
      ..exePath = 'D:/Games/Quake 3 Arena/quake3.exe'
      ..customVersion = '1.32e';
    d.apply();
    expect(g.exePath, 'D:/Games/Quake 3 Arena/quake3.exe', reason: 'OK never writes the program the window opened with');
    expect(g.customVersion, '1.32e', reason: 'a value the user left alone keeps the change made elsewhere');
    expect(g.launchOptions, '+set fs_game cpma', reason: 'the typed value wins');
  });

  test('13 S52l the window follows: values left alone take the new ones, changed ones keep what the user set', () {
    final fs = MemLibFs();
    final g = _q3();
    final lib = Library(fs, 'C:/d')..entries.add(g);
    final d = OptionsDraft(GameOptions(cat, fs, g), lib);
    d
      ..exe = 'E:/q3/quake3.exe'
      ..launcher = 'steam';
    // Update client: a new program and a new icon
    g
      ..exePath = 'C:/Games/Quake 3 Arena/quake3e.exe'
      ..iconFile = 'C:/d/icons/x-32.png'
      ..launchOptions = '+set fs_game baseq3';
    d.refresh();
    expect([d.exe, d.launcher], ['E:/q3/quake3.exe', 'steam'], reason: 'changed in the window');
    expect([d.iconFile, d.launchOptions], ['C:/d/icons/x-32.png', '+set fs_game baseq3'], reason: 'left alone: the new values');
    // a second change elsewhere after the window followed the first one
    g.launchOptions = '+set fs_game defrag';
    d.apply();
    expect([g.exePath, g.useSteam, g.launchOptions, g.iconFile], ['E:/q3/quake3.exe', true, '+set fs_game defrag', 'C:/d/icons/x-32.png']);
  });

  test('13 S52l a value changed back to what it was counts as left alone', () {
    final fs = MemLibFs();
    final g = _q3();
    final lib = Library(fs, 'C:/d')..entries.add(g);
    final d = OptionsDraft(GameOptions(cat, fs, g), lib);
    d.exe = 'X:/other.exe';
    d.exe = 'C:/Games/Quake 3 Arena/quake3.exe';
    g.exePath = 'D:/moved/quake3.exe';
    d.apply();
    expect(g.exePath, 'D:/moved/quake3.exe');
  });

  test('13 S52l the join mode of a launcher game left alone keeps a change of another window', () {
    final fs = MemLibFs();
    final g = LibraryEntry(id: '00000000-0000-0000-0000-000000000002')
      ..gameKey = 'arma3'
      ..exePath = 'C:/A3/arma3.exe';
    final lib = Library(fs, 'C:/d')..entries.add(g);
    final settings = <String, String>{};
    final d = OptionsDraft(GameOptions(cat, fs, g), lib, settings: settings, launcherGame: true);
    settings['join.mode.arma3'] = 'direct';
    d.apply();
    expect(settings, {'join.mode.arma3': 'direct'});
  });

  test('editable gameKey updates draft getters live and clears buildVersion on apply without wiping launchOptions', () {
    final fs = MemLibFs();
    final jt = JoinTemplates(cat);
    final g = LibraryEntry(id: '00000000-0000-0000-0000-000000000003')
      ..title = 'Counter-Strike'
      ..gameKey = 'halflife_won'
      ..exePath = 'C:/Games/HL/hl.exe'
      ..launchOptions = '-game cstrike -console'
      ..buildVersion = '1.1.1.0';
    final lib = Library(fs, 'C:/d')..entries.add(g);
    final settings = <String, String>{'join.mode.arma3': 'direct'};
    final d = OptionsDraft(GameOptions(cat, fs, g), lib, settings: settings);

    expect(d.preset?.key, 'halflife_won');
    expect(d.presetText, 'Half-Life (WON)');
    expect(d.presetNote, 'Used to join Half-Life (WON) servers.');
    expect(d.launcherGame, isFalse);
    expect(d.params(jt).map((p) => p.name), contains('Enable console'));
    expect(d.example(jt), contains('+connect 192.168.1.10:27015'));

    // Switching to Arma 3 updates launcherGame, joinMode, params, presetNote, and planned/example live.
    d.gameKey = 'arma3';
    expect(d.preset?.key, 'arma3');
    expect(d.presetText, 'Arma 3');
    expect(d.presetNote, 'Used to join Arma 3 servers.');
    expect(d.launcherGame, isTrue);
    expect(d.joinMode, 'direct');
    expect(d.params(jt), isEmpty);
    expect(d.planned.gameKey, 'arma3');
    expect(d.example(jt), contains('-connect=192.168.1.10'));

    // Switching to unassigned clears preset and uses fallback example.
    d.gameKey = '';
    expect(d.preset, isNull);
    expect(d.presetText, '(not assigned)');
    expect(d.presetNote, GameOptions.notAssigned);
    expect(d.launcherGame, isFalse);
    expect(d.params(jt), isEmpty);
    expect(d.example(jt), 'Example: +connect 192.168.1.10:27015');

    // Switching to Quake 3 and applying writes gameKey, clears buildVersion, preserves launchOptions.
    d.gameKey = 'quake3';
    expect(d.params(jt).map((p) => p.name), contains('Allow custom pk3 files'));
    expect(d.example(jt), contains('+set fs_game <MOD>'));
    d.apply();
    expect(g.gameKey, 'quake3');
    expect(g.buildVersion, isNull);
    expect(g.launchOptions, '-game cstrike -console');
  });

  test('13 S52l gameKey follows external change when left alone, and edited gameKey wins on refresh and apply', () {
    final fs = MemLibFs();
    final g = _q3();
    final lib = Library(fs, 'C:/d')..entries.add(g);
    final d1 = OptionsDraft(GameOptions(cat, fs, g), lib);
    g.gameKey = 'halflife_won';
    d1.refresh();
    expect(d1.gameKey, 'halflife_won');
    expect(d1.preset?.key, 'halflife_won');

    final d2 = OptionsDraft(GameOptions(cat, fs, g), lib)..gameKey = 'ut99';
    g.gameKey = 'quake3';
    d2.refresh();
    expect(d2.gameKey, 'ut99');
    d2.apply();
    expect(g.gameKey, 'ut99');
  });

  test('changing exePath updates source-port clientName or clears it for stock exe while preserving customVersion', () {
    final fs = MemLibFs();
    final g = _q3()
      ..buildVersion = '1.32'
      ..customVersion = 'LAN 2026';
    final lib = Library(fs, 'C:/d')..entries.add(g);

    // Stock quake3.exe -> ioquake3.x86_64.exe infers ioquake3, clears buildVersion, preserves customVersion.
    final d1 = OptionsDraft(GameOptions(cat, fs, g), lib)..exe = 'C:/Games/Quake-3/ioquake3.x86_64.exe';
    d1.apply();
    expect(g.clientName, 'ioquake3');
    expect(g.buildVersion, isNull);
    expect(g.customVersion, 'LAN 2026');

    // Switching to Quake3e updates clientName to Quake3e and keeps customVersion untouched.
    final d2 = OptionsDraft(GameOptions(cat, fs, g), lib)..exe = 'C:/Games/Quake-3/quake3e.x64.exe';
    d2.apply();
    expect(g.clientName, 'Quake3e');
    expect(g.customVersion, 'LAN 2026');

    // Switching back to stock quake3.exe clears clientName so stock build version can show.
    final d3 = OptionsDraft(GameOptions(cat, fs, g), lib)..exe = 'C:/Games/Quake-3/quake3.exe';
    d3.apply();
    expect(g.clientName, '');
    expect(g.customVersion, 'LAN 2026');

    // Editing launch options without changing exe keeps an explicit clientName intact.
    final nq = LibraryEntry(id: '00000000-0000-0000-0000-000000000009')
      ..title = 'QuakeWorld'
      ..gameKey = 'quakeworld'
      ..exePath = 'C:/Games/nQuake/ezquake.exe'
      ..clientName = 'nQuake';
    lib.entries.add(nq);
    final d4 = OptionsDraft(GameOptions(cat, fs, nq), lib)..launchOptions = '+set cl_onload console';
    d4.apply();
    expect(nq.clientName, 'nQuake');
  });

  test('Xash3D CS 1.6 resolves all 14 Xash3D params including FastDL User-Agent and updates live on exe change', () {
    final fs = MemLibFs();
    final jt = JoinTemplates(cat);
    final csXash = LibraryEntry(id: '00000000-0000-0000-0000-000000000010')
      ..title = 'Counter-Strike 1.6'
      ..gameKey = 'counterstrike16'
      ..exePath = 'C:/Games/CounterStrike16/xash3d.exe'
      ..launchOptions = '-game cstrike -nointro -console +http_useragent Half-Life';
    final lib = Library(fs, 'C:/d')..entries.add(csXash);
    final opts = GameOptions(cat, fs, csXash);

    final params = opts.params(jt);
    expect(params.length, 14);
    final fastDl = params.firstWhere((p) => p.name == 'FastDL User-Agent');
    expect(fastDl.values, ['+http_useragent', 'Half-Life']);
    expect(GameOptions.paramOn(fastDl, csXash.launchOptions), isTrue);

    final draft = OptionsDraft(opts, lib);
    expect(draft.params(jt).length, 14);
    expect(draft.params(jt).map((p) => p.name), contains('FastDL User-Agent'));

    // Switching exe away from xash3d.exe updates params live; switching back restores Xash3D params.
    draft.exe = 'C:/Steam/steamapps/common/Half-Life/hl.exe';
    expect(draft.params(jt), isEmpty);
    draft.exe = '/opt/cs16/xash3d';
    expect(draft.params(jt).length, 14);
    draft.exe = '/opt/cs16/xash3d.sh';
    expect(draft.params(jt).length, 14);

    // Unassigned preset stays empty even with xash3d.exe.
    draft.gameKey = '';
    expect(draft.params(jt), isEmpty);
  });
}
