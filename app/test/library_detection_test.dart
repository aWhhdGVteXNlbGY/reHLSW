import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

class _NeverDl implements DownloadTransport {
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) =>
      Completer<DownloadResponse?>().future;
}

void main() {
  final catalog = Catalog.build(DirCatalogFiles('../data'));
  final manifests = loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows');

  test('nested Quake 3 executable is resolved by addLost, repairEntries, and recoverInstalledExe', () {
    // 1. addLost finds C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe via nested findProgram.
    final fsLost = MemLibFs()
      ..put(r'C:\Games\Quake3Arena\.rehlsw-game', utf8.encode('quake3'))
      ..put(r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36'));
    final libLost = Library(fsLost, '/user');
    final appLost = AppLibrary(catalog, libLost, clients: manifests, fs: fsLost, transport: _NeverDl());
    expect(appLost.addLost(r'C:\Games'), 1);
    final lostEntry = libLost.entries.single;
    expect(lostEntry.exePath, r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe');
    expect(lostEntry.clientName, 'ioquake3');
    expect(lostEntry.path, r'C:\Games\Quake3Arena');

    // 2. repairEntries repairs an existing entry with empty exePath and empty clientName.
    final fsRepair = MemLibFs()
      ..put(r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36'));
    final libRepair = Library(fsRepair, '/user');
    final broken = LibraryEntry(id: '11111111-1111-4111-8111-111111111111')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..path = r'C:\Games\Quake3Arena';
    libRepair.entries.add(broken);
    final appRepair = AppLibrary(catalog, libRepair, clients: manifests, fs: fsRepair, transport: _NeverDl());
    appRepair.repairEntries();
    expect(broken.exePath, r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe');
    expect(broken.clientName, 'ioquake3');

    // 3. GamesFlows.recoverInstalledExe handles multi-client games when clientName is empty.
    final fsRecover = MemLibFs()
      ..put(r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36'));
    final libRecover = Library(fsRecover, '/user');
    final emptyEntry = LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..path = r'C:\Games\Quake3Arena';
    libRecover.entries.add(emptyEntry);
    final appRecover = AppLibrary(catalog, libRecover, clients: manifests, fs: fsRecover, transport: _NeverDl());
    final flows = GamesFlows(appRecover, plat.Settings(), sys: GamesSys());
    expect(flows.manifestOfEntry(emptyEntry), isNull, reason: 'quake3 has multiple non-Steam clients');
    expect(flows.recoverInstalledExe(emptyEntry), isTrue);
    expect(emptyEntry.exePath, r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe');
    expect(emptyEntry.clientName, 'ioquake3');
  });

  test('source-port clientName inference on addExe and repairEntries backfill, while stock quake3.exe shows 1.32', () {
    final fs = MemLibFs()
      ..put(r'C:\Games\Quake-3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36 win-x64'))
      ..put(r'C:\Games\Quake-3-Stock\quake3.exe', utf8.encode('MZ Q3 1.32 win-x86'))
      ..put(r'C:\Games\Legacy-Q3\ioquake3.x86_64.exe', utf8.encode('MZ ioq3 1.36 win-x64'));
    final lib = Library(fs, '/user');
    final legacy = LibraryEntry(id: '33333333-3333-4333-8333-333333333333')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..path = r'C:\Games\Legacy-Q3'
      ..exePath = r'C:\Games\Legacy-Q3\ioquake3.x86_64.exe'
      ..buildVersion = '1.36';
    lib.entries.add(legacy);

    final app = AppLibrary(catalog, lib, clients: manifests, fs: fs, transport: _NeverDl());
    final q3Def = catalog.byKey('quake3')!;

    // Backfill existing entry with empty clientName.
    app.repairEntries();
    expect(legacy.clientName, 'ioquake3');
    expect(lib.listRows().firstWhere((r) => r.entry.id == legacy.id).note, 'ioquake3');

    // Newly added ioquake3 binary gets ioquake3 clientName instead of showing 1.36, and colliding ioquake3 entries
    // disambiguate their displayed notes by folder name.
    final addedPort = app.addExe(q3Def, r'C:\Games\Quake-3\ioquake3.x86_64.exe')!;
    final portEntry = lib.byId(addedPort.id)!;
    expect(portEntry.clientName, 'ioquake3');
    expect(lib.listRows().firstWhere((r) => r.entry.id == portEntry.id).note, 'ioquake3 (Quake-3)');
    expect(lib.listRows().firstWhere((r) => r.entry.id == legacy.id).note, 'ioquake3 (Legacy-Q3)');

    // Stock quake3.exe leaves clientName empty and displays 1.32.
    final addedStock = app.addExe(q3Def, r'C:\Games\Quake-3-Stock\quake3.exe')!;
    final stockEntry = lib.byId(addedStock.id)!;
    expect(stockEntry.clientName, '');
    expect(stockEntry.buildVersion, '1.32');
    expect(lib.listRows().firstWhere((r) => r.entry.id == stockEntry.id).note, '1.32');
  });

  test('startup rescan adds newly installed Steam games while skipping user-removed entries', () async {
    String acf(int id, String name, String dir) =>
        '"AppState"\n{\n\t"appid"\t\t"$id"\n\t"name"\t\t"$name"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"$dir"\n}\n';
    final fs = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steamapps\appmanifest_730.acf', utf8.encode(acf(730, 'Counter-Strike 2', 'Counter-Strike Global Offensive')))
      ..put(r'C:\Steam\steamapps\appmanifest_440.acf', utf8.encode(acf(440, 'Team Fortress 2', 'Team Fortress 2')))
      ..put(r'C:\Steam\steamapps\appmanifest_70.acf', utf8.encode(acf(70, 'Half-Life', 'Half-Life')))
      ..put(r'C:\Steam\steamapps\appmanifest_10.acf', utf8.encode(acf(10, 'Counter-Strike', 'Half-Life')))
      ..put(r'C:\Steam\steamapps\common\Half-Life\hl.exe', utf8.encode('MZ'))
      ..put(r'C:\Steam\steamapps\common\Half-Life\cstrike\liblist.gam', utf8.encode('game "Counter-Strike"'))
      ..put(r'C:\Games\Q3\Quake3.exe', utf8.encode('MZ Q3 1.32'));
    final reg = MapRegistry(<String, String>{
      r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam',
      r'HKEY_LOCAL_MACHINE\SOFTWARE\Id\Quake III Arena|INSTALLPATH': r'C:\Games\Q3',
    });

    // Initial discovery finds CS2, TF2, Half-Life (+ cstrike mod), and Quake 3.
    final lib1 = Library(fs, '/user')..load();
    final app1 = AppLibrary(catalog, lib1, registry: reg, fs: fs, transport: _NeverDl());
    expect(await app1.findInstalledAsync(), greaterThanOrEqualTo(4));
    expect(lib1.entries.where((e) => e.steamAppId == 730), hasLength(1));
    expect(lib1.entries.where((e) => e.steamAppId == 440), hasLength(1));
    expect(lib1.entries.where((e) => e.gameKey == 'quake3'), hasLength(1));
    expect(lib1.entries.where((e) => e.gameKey == 'halflife_steam' && lib1.modOf(e) == 'cstrike'), hasLength(1));

    // User removes TF2, Quake 3, and the cstrike mod of Half-Life.
    final tf2Id = lib1.entries.singleWhere((e) => e.steamAppId == 440).id;
    final q3Id = lib1.entries.singleWhere((e) => e.gameKey == 'quake3').id;
    final csModId = lib1.entries.singleWhere((e) => e.gameKey == 'halflife_steam' && lib1.modOf(e) == 'cstrike').id;
    expect(app1.removeEntry(tf2Id), isTrue);
    expect(app1.removeEntry(q3Id), isTrue);
    expect(app1.removeEntry(csModId), isTrue);

    // User later installs Left 4 Dead 2 (app 550) on Steam and restarts the app.
    fs.put(r'C:\Steam\steamapps\appmanifest_550.acf', utf8.encode(acf(550, 'Left 4 Dead 2', 'Left 4 Dead 2')));
    final lib2 = Library(fs, '/user')..load();
    final app2 = AppLibrary(catalog, lib2, registry: reg, fs: fs, transport: _NeverDl());

    // Automatic startup rescan adds L4D2, skips removed TF2/Quake 3/cstrike, and creates no duplicates.
    expect(await app2.findInstalledAsync(respectDismissed: true), 1);
    expect(lib2.entries.where((e) => e.steamAppId == 550), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 730), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 440), isEmpty);
    expect(lib2.entries.where((e) => e.gameKey == 'quake3'), isEmpty);
    expect(lib2.entries.where((e) => e.gameKey == 'counterstrike16'), isEmpty);
    expect(lib2.entries.where((e) => e.gameKey == 'halflife_steam' && lib2.modOf(e) == 'cstrike'), isEmpty);

    // Running startup rescan again adds nothing.
    expect(await app2.findInstalledAsync(respectDismissed: true), 0);

    // Explicit manual "Find installed games" clears dismissals and restores TF2, Quake 3, and cstrike without duplicates.
    expect(await app2.findInstalledAsync(), greaterThanOrEqualTo(3));
    expect(lib2.entries.where((e) => e.steamAppId == 550), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 730), hasLength(1));
    expect(lib2.entries.where((e) => e.steamAppId == 440), hasLength(1));
    expect(lib2.entries.where((e) => e.gameKey == 'quake3'), hasLength(1));
    expect(lib2.entries.where((e) => e.gameKey == 'halflife_steam' && lib2.modOf(e) == 'cstrike'), hasLength(1));
  });
}
