import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

void _file(MemLibFs fs, String path, [String text = 'x']) => fs.writeAtomic(path, utf8.encode(text));

String _acf(int id, String name, String dir) =>
    '"AppState"\n{\n\t"appid"\t\t"$id"\n\t"name"\t\t"$name"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"$dir"\n}\n';

void main() {
  test('Steam GoldSrc mod deduplication skips standalone AppIDs for cstrike (10), tfc (20), dod (30), and czero (80)', () {
    final fs = MemLibFs();
    const steam = r'C:\Steam';
    _file(fs, '$steam\\steamapps\\libraryfolders.vdf', '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"C:\\\\Steam"\n\t}\n}\n');
    _file(fs, '$steam\\steamapps\\appmanifest_70.acf', _acf(70, 'Half-Life', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_10.acf', _acf(10, 'Counter-Strike', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_20.acf', _acf(20, 'Team Fortress Classic', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_30.acf', _acf(30, 'Day of Defeat', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\appmanifest_80.acf', _acf(80, 'Condition Zero', 'Half-Life'));
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\hl.exe');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\valve\\liblist.gam', 'game "Half-Life"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\cstrike\\liblist.gam', 'game "Counter-Strike"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\tfc\\liblist.gam', 'game "Team Fortress"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\dod\\liblist.gam', 'game "Day of Defeat"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\czero\\liblist.gam', 'game "Condition Zero"\n');
    _file(fs, '$steam\\steamapps\\common\\Half-Life\\svencoop40b\\liblist.gam', 'game "Sven Co-op"\nversion "4.0"\n');

    final reg = MapRegistry(<String, String>{
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': steam,
    });
    final lib = Library(fs, '/user')..load();
    final app = AppLibrary(catalog, lib, registry: reg, fs: fs, nowMs: () => 0);

    final found = app.findInstalled();
    expect(found, greaterThan(0));

    // Only hl.exe -game <mod> entries exist, no duplicate steamAppId-only entries for 10/20/30/80.
    expect(lib.entries.where((e) => e.steamAppId == 10), isEmpty);
    expect(lib.entries.where((e) => e.steamAppId == 20), isEmpty);
    expect(lib.entries.where((e) => e.steamAppId == 30), isEmpty);
    expect(lib.entries.where((e) => e.steamAppId == 80), isEmpty);

    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'cstrike'), hasLength(1));
    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'tfc'), hasLength(1));
    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'dod'), hasLength(1));
    expect(lib.entries.where((e) => e.gameKey == 'halflife_steam' && lib.modOf(e) == 'czero'), hasLength(1));

    final sven = lib.entries.singleWhere((e) => lib.modOf(e) == 'svencoop40b');
    expect(sven.title, 'Sven Co-op (Steam)');
    expect(sven.modVersion, '4.0b');
    expect(lib.versionNote(sven, lib.entries), '4.0b (HL Steam)');

    // Installed set includes all four standalone catalog games served by the hl.exe mod entries.
    expect(app.installed, containsAll(<String>['Counter-Strike 1.6', 'Team Fortress Classic', 'Day of Defeat', 'Counter-Strike: Condition Zero']));
  });

  test('repairEntries cleans duplicate Steam GoldSrc mod entries and retitles raw-slug mod entries', () {
    final fs = MemLibFs();
    const hlExe = r'C:\Steam\steamapps\common\Half-Life\hl.exe';
    _file(fs, hlExe);
    _file(fs, r'C:\Steam\steamapps\common\Half-Life\dod\liblist.gam', 'game "Day of Defeat"\n');
    _file(fs, r'C:\Steam\steamapps\common\Half-Life\svencoop40b\liblist.gam', 'game "Sven Co-op"\nversion "4.0"\n');
    _file(fs, r'C:\Steam\steamapps\common\Half-Life\custommod\liblist.gam', 'game "Custom Lab"\nversion "1.4"\n');

    final lib = Library(fs, '/user');
    final dodMod = LibraryEntry(id: '00000000-0000-4000-8000-000000000001')
      ..title = 'Day of Defeat (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game dod -console';
    final dodDup = LibraryEntry(id: '00000000-0000-4000-8000-000000000002')
      ..title = 'Day of Defeat'
      ..gameKey = 'dod_13'
      ..steamAppId = 30;
    final svenRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000003')
      ..title = 'svencoop40b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game svencoop40b -console';
    final customRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000004')
      ..title = 'custommod (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game custommod -console';
    final manualRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000005')
      ..title = 'svencoop40b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game svencoop40b -console'
      ..manual = true;
    final renamedRaw = LibraryEntry(id: '00000000-0000-4000-8000-000000000006')
      ..title = 'svencoop40b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = hlExe
      ..launchOptions = '-game svencoop40b -console';
    lib.entries.addAll([dodMod, dodDup, svenRaw, customRaw, manualRaw, renamedRaw]);
    lib.rename(renamedRaw.id, 'svencoop40b (Steam)');

    final app = AppLibrary(catalog, lib, fs: fs, nowMs: () => 0);
    app.repairEntries();

    expect(lib.byId(dodDup.id), isNull, reason: 'duplicate Steam AppID 30 entry removed');
    expect(lib.byId(dodMod.id), isNotNull);
    expect(svenRaw.title, 'Sven Co-op (Steam)');
    expect(svenRaw.modVersion, '4.0b');
    expect(customRaw.title, 'Custom Lab (Steam)');
    expect(customRaw.modVersion, '1.4');
    expect(manualRaw.title, 'svencoop40b (Steam)', reason: 'manual entry untouched');
    expect(manualRaw.modVersion, '4.0b');
    expect(renamedRaw.title, 'svencoop40b (Steam)', reason: 'user-renamed entry untouched');
    expect(renamedRaw.modVersion, '4.0b');
  });

  test('end-to-end idempotent migration reproduces Peer 4 Sven Co-op entries + WON 3.0 + DoD Beta 3.1 + q3tc045', () {
    final fs = MemLibFs();
    const steamSvenExe = r'C:\Program Files (x86)\Steam\steamapps\common\Sven Co-op\svencoop.exe';
    const steamHlExe = r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\hl.exe';
    const wonHlExe = r'C:\Games\Half-Life 1.1.1.0\hl.exe';
    const q3Exe = r'C:\Games\Quake3\quake3.exe';
    const uncExe = r'\\fileserver\games\hl\hl.exe';

    _file(fs, steamSvenExe);
    _file(fs, r'C:\Program Files (x86)\Steam\steamapps\common\Sven Co-op\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "5.26"\n');
    _file(fs, steamHlExe);
    _file(fs, r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "4.8"\n');
    _file(fs, r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\svencoop40b\liblist.gam', 'game "Sven Co-op"\nversion "4.0"\n');
    _file(fs, wonHlExe);
    _file(fs, r'C:\Games\Half-Life 1.1.1.0\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "3.0"\n');
    _file(fs, r'C:\Games\Half-Life 1.1.1.0\dodbeta31\liblist.gam', 'game "Day of Defeat"\nversion "Beta 3.1"\n');
    _file(fs, q3Exe);
    _file(fs, r'C:\Games\Quake3\q3tc045\pak0.pk3');
    _file(fs, uncExe);

    final lib = Library(fs, '/user');
    final sven5 = LibraryEntry(id: '11111111-1111-4111-8111-000000000001')
      ..title = 'Sven Co-op'
      ..gameKey = 'svencoop'
      ..exePath = steamSvenExe
      ..steamAppId = 225840
      ..buildVersion = '5.0.1.8'
      ..launchOptions = '-console';
    final svenStubDup = LibraryEntry(id: '11111111-1111-4111-8111-000000000002')
      ..title = 'Sven Co-op'
      ..gameKey = 'svencoop'
      ..steamAppId = 225840;
    final sven48 = LibraryEntry(id: '11111111-1111-4111-8111-000000000003')
      ..title = 'Sven Co-op 4 (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = steamHlExe
      ..launchOptions = '-game svencoop -console -novid'
      ..iconFile = 'custom-sven.png';
    final sven40b = LibraryEntry(id: '11111111-1111-4111-8111-000000000004')
      ..title = 'Sven Co-op 4.0b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = steamHlExe
      ..launchOptions = '-game svencoop40b -console -novid';
    final svenCustomVer = LibraryEntry(id: '11111111-1111-4111-8111-000000000005')
      ..title = 'Sven Co-op 4.0b (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = steamHlExe
      ..launchOptions = '-game svencoop40b -dev'
      ..customVersion = '4.0b';
    final svenWon30 = LibraryEntry(id: '11111111-1111-4111-8111-000000000006')
      ..title = 'Sven Co-op 4 (WON 1.1.1.0)'
      ..gameKey = 'halflife_won'
      ..exePath = wonHlExe
      ..launchOptions = '-game svencoop -console';
    final dodBeta31 = LibraryEntry(id: '11111111-1111-4111-8111-000000000007')
      ..title = 'Day of Defeat Beta 3.1 (WON 1.1.1.0)'
      ..gameKey = 'halflife_won'
      ..exePath = wonHlExe
      ..launchOptions = '-game dodbeta31 -console';
    final tc045 = LibraryEntry(id: '11111111-1111-4111-8111-000000000008')
      ..title = 'True Combat 0.45'
      ..gameKey = 'quake3'
      ..exePath = q3Exe
      ..launchOptions = '+set fs_game q3tc045';
    final uncEntry = LibraryEntry(id: '11111111-1111-4111-8111-000000000009')
      ..title = 'Sven Co-op 4 (WON 1.1.1.0)'
      ..gameKey = 'halflife_won'
      ..exePath = uncExe
      ..launchOptions = '-game svencoop';

    lib.entries.addAll([
      sven5,
      svenStubDup,
      sven48,
      sven40b,
      svenCustomVer,
      svenWon30,
      dodBeta31,
      tc045,
      uncEntry,
    ]);

    final app = AppLibrary(catalog, lib, fs: fs, nowMs: () => 0);
    app.repairEntries();

    // Clean exe-less Steam stub duplicate removed directly without recording in dismissed.
    expect(lib.byId(svenStubDup.id), isNull);
    expect(lib.dismissed, isEmpty);

    // Titles, modVersions, and preserved user fields.
    expect(sven5.title, 'Sven Co-op');
    expect(sven5.modVersion, '5.26');
    expect(sven5.launchOptions, '-console');

    expect(sven48.title, 'Sven Co-op (Steam)');
    expect(sven48.modVersion, '4.8');
    expect(sven48.launchOptions, '-game svencoop -console -novid');
    expect(sven48.iconFile, 'custom-sven.png');

    expect(sven40b.title, 'Sven Co-op (Steam)');
    expect(sven40b.modVersion, '4.0b');

    // customVersion matching old title tail is preserved because migration runs BEFORE redundant-version cleanup.
    expect(svenCustomVer.title, 'Sven Co-op (Steam)');
    expect(svenCustomVer.customVersion, '4.0b');

    expect(svenWon30.title, 'Sven Co-op (WON 1.1.1.0)');
    expect(svenWon30.modVersion, '3.0');

    expect(dodBeta31.title, 'Day of Defeat (WON 1.1.1.0)');
    expect(dodBeta31.modVersion, 'Beta 3.1');

    expect(tc045.title, 'True Combat');
    expect(tc045.modVersion, '0.45');

    // UNC entry is skipped untouched.
    expect(uncEntry.title, 'Sven Co-op 4 (WON 1.1.1.0)');
    expect(uncEntry.modVersion, '');

    // Option B notes in Games list and Choose a version.
    final rowsById = {for (final r in lib.listRows()) r.entry.id: (r.title, r.note)};
    expect(rowsById[sven5.id], ('Sven Co-op', '5.26 (Steam)'));
    expect(rowsById[sven48.id], ('Sven Co-op', '4.8 (HL Steam)'));
    expect(rowsById[sven40b.id], ('Sven Co-op', '4.0b (HL Steam)'));
    expect(rowsById[svenCustomVer.id], ('Sven Co-op', '4.0b'));
    expect(rowsById[svenWon30.id], ('Sven Co-op', '3.0 (WON 1.1.1.0)'));
    expect(rowsById[dodBeta31.id], ('Day of Defeat', 'Beta 3.1 (WON 1.1.1.0)'));
    expect(rowsById[tc045.id], ('True Combat', '0.45'));

    final joinsById = {for (final j in libraryJoinEntries(lib)) j.id: j};
    expect(joinsById[sven5.id]!.note, '5.26 (Steam)');
    expect(joinsById[sven48.id]!.note, '4.8 (HL Steam)');
    expect(joinsById[sven40b.id]!.note, '4.0b (HL Steam)');
    expect(joinsById[svenWon30.id]!.note, '3.0 (WON 1.1.1.0)');
    expect(joinsById[dodBeta31.id]!.note, 'Beta 3.1 (WON 1.1.1.0)');

    // Safety checks: DoD Beta 3.1 never becomes cstrk31, standalone Sven excluded from HL clients,
    // HL1 Steam Sven mods route to AppID 70 (never 225840).
    expect(csBetaGameDirForEntry(joinsById[dodBeta31.id]!), '');
    expect(isHalfLifeClientEntry(joinsById[sven5.id]!), isFalse);
    final svenDef = catalog.byKey('svencoop')!;
    expect(steamAppOf(joinsById[sven48.id]!, svenDef, folder: 'svencoop', chosen: true), 70);
    expect(steamAppOf(joinsById[sven40b.id]!, svenDef, folder: 'svencoop', chosen: true), 70);
    expect(steamAppOf(joinsById[sven5.id]!, svenDef, folder: 'svencoop', chosen: true), 225840);

    // Second repairEntries() call is strictly idempotent (zero extra writes).
    final writesAfterFirst = fs.writes;
    app.repairEntries();
    expect(fs.writes, writesAfterFirst);
  });

  test('dismissing a Steam game exe prevents startup rescan from re-adding an exe-less Steam stub', () {
    final fs = MemLibFs();
    const steam = r'C:\Steam';
    const svenExe = r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe';
    _file(fs, '$steam\\steamapps\\libraryfolders.vdf', '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"C:\\\\Steam"\n\t}\n}\n');
    _file(fs, '$steam\\steamapps\\appmanifest_225840.acf', _acf(225840, 'Sven Co-op', 'Sven Co-op'));
    _file(fs, svenExe);
    _file(fs, r'C:\Steam\steamapps\common\Sven Co-op\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "5.26"\n');

    final reg = MapRegistry(<String, String>{
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': steam,
    });
    final lib = Library(fs, '/user')..load();
    final app = AppLibrary(catalog, lib, registry: reg, fs: fs, nowMs: () => 0);

    // Initial discovery finds standalone svencoop.exe with modVersion 5.26.
    expect(app.findInstalled(), greaterThanOrEqualTo(1));
    final found = lib.entries.singleWhere((e) => e.gameKey == 'svencoop');
    expect(found.exePath, svenExe);
    expect(found.modVersion, '5.26');

    // Simulate an entry that only had exePath (steamAppId 0) and is removed by user.
    found.steamAppId = 0;
    expect(app.removeEntry(found.id), isTrue);
    expect(lib.isDismissedSteam(225840), isFalse);
    expect(lib.isDismissedExe(svenExe), isTrue);

    // Startup rescan must NOT resurrect an exe-less SteamAppId 225840 stub.
    expect(app.findInstalled(respectDismissed: true), 0);
    expect(lib.entries.where((e) => e.gameKey == 'svencoop'), isEmpty);
  });

  test('migration preserves edited Steam stubs, manual customVersion, non-legacy titles, manual WON tails, and refreshes stale modVersion', () {
    final fs = MemLibFs();
    const steamSvenExe = r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe';
    const steamHlExe = r'C:\Steam\steamapps\common\Half-Life\hl.exe';
    const wonHlExe = r'C:\Games\HL1110\hl.exe';

    _file(fs, steamSvenExe);
    _file(fs, r'C:\Steam\steamapps\common\Sven Co-op\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "5.26"\n');
    _file(fs, steamHlExe);
    _file(fs, r'C:\Steam\steamapps\common\Half-Life\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "4.8"\n');
    _file(fs, wonHlExe);
    _file(fs, r'C:\Games\HL1110\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "3.0"\n');

    final lib = Library(fs, '/user-edge');
    final svenExe = LibraryEntry(id: '22222222-2222-4222-8222-000000000001')
      ..title = 'Sven Co-op'
      ..gameKey = 'svencoop'
      ..exePath = steamSvenExe
      ..steamAppId = 225840;
    final editedStub = LibraryEntry(id: '22222222-2222-4222-8222-000000000002')
      ..title = 'Sven Co-op'
      ..gameKey = 'svencoop'
      ..steamAppId = 225840
      ..launchIds = <String, String>{'steam': '225840'};
    final manualCustom = LibraryEntry(id: '22222222-2222-4222-8222-000000000003')
      ..title = 'Sven Co-op 4.8 (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = steamHlExe
      ..launchOptions = '-game svencoop'
      ..customVersion = '4.8'
      ..manual = true;
    final customNumber = LibraryEntry(id: '22222222-2222-4222-8222-000000000004')
      ..title = 'Sven Co-op 9.9 (Steam)'
      ..gameKey = 'halflife_steam'
      ..exePath = steamHlExe
      ..launchOptions = '-game svencoop';
    final manualWonTail = LibraryEntry(id: '22222222-2222-4222-8222-000000000005')
      ..title = 'Sven Co-op 4 (WON 1.1.0.8)'
      ..gameKey = 'halflife_won'
      ..exePath = wonHlExe
      ..launchOptions = '-game svencoop'
      ..goldVersion = '1.1.0.8';
    lib.entries.addAll([svenExe, editedStub, manualCustom, customNumber, manualWonTail]);

    final app = AppLibrary(catalog, lib, fs: fs, nowMs: () => 0);
    app.repairEntries();

    expect(lib.byId(editedStub.id), isNotNull, reason: 'stub with launchIds must not be deleted');
    expect(manualCustom.title, 'Sven Co-op 4.8 (Steam)');
    expect(manualCustom.customVersion, '4.8', reason: 'manual entry customVersion must not be wiped');
    expect(customNumber.title, 'Sven Co-op 9.9 (Steam)', reason: 'non-legacy version suffix must not be rewritten');
    expect(manualWonTail.title, 'Sven Co-op (WON 1.1.0.8)', reason: 'existing manual WON tail must be preserved');
    expect(manualWonTail.modVersion, '3.0');

    // Replacing liblist.gam with placeholder version "1" clears stale modVersion on repair.
    _file(fs, r'C:\Games\HL1110\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "1"\n');
    app.repairEntries();
    expect(manualWonTail.modVersion, '');

    // detectVersions refreshes modVersion immediately after OptionsDraft clears it on exePath change.
    svenExe.modVersion = '';
    expect(app.detectVersions(), greaterThanOrEqualTo(1));
    expect(svenExe.modVersion, '5.26');

    // Legacy hl.exe entry carrying steamAppId 225840 must not suppress standalone svencoop.exe Steam scan.
    final scanFs = MemLibFs();
    const scanSteamRoot = r'C:\Steam';
    const scanSvenExe = r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe';
    _file(scanFs, '$scanSteamRoot\\steamapps\\libraryfolders.vdf', '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"C:\\\\Steam"\n\t}\n}\n');
    _file(scanFs, '$scanSteamRoot\\steamapps\\appmanifest_225840.acf', _acf(225840, 'Sven Co-op', 'Sven Co-op'));
    _file(scanFs, scanSvenExe);
    _file(scanFs, r'C:\Steam\steamapps\common\Sven Co-op\svencoop\liblist.gam', 'game "Sven Co-op"\nversion "5.26"\n');
    _file(scanFs, steamHlExe);
    final scanLib = Library(scanFs, '/user-sven-scan');
    scanLib.entries.add(
      LibraryEntry(id: '33333333-3333-4333-8333-000000000001')
        ..title = 'Sven Co-op 4'
        ..gameKey = 'halflife_steam'
        ..exePath = steamHlExe
        ..launchOptions = '-game svencoop'
        ..steamAppId = 225840,
    );
    final scanApp = AppLibrary(
      catalog,
      scanLib,
      fs: scanFs,
      registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': scanSteamRoot}),
      nowMs: () => 0,
    );
    final added = scanApp.findInstalled();
    expect(added, greaterThanOrEqualTo(1));
    expect(scanLib.entries.any((e) => e.gameKey == 'svencoop' && e.exePath == scanSvenExe), isTrue);
  });
}
