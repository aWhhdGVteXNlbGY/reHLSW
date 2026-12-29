// 07 J12c: a join that Steam starts shows the game as playing while its program runs.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

void main() {
  test('07 J12c: a join by Steam is followed by the program name of the entry', () async {
    final fs = MemLibFs();
    final lib = Library(fs, r'C:\User')
      ..entries.add(
        LibraryEntry(id: '33333333-3333-4333-8333-333333333333')
          ..title = 'Counter-Strike 2'
          ..gameKey = 'counterstrike2'
          ..exePath = r'C:\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe'
          ..steamAppId = 730,
      );
    final clock = FakeClock();
    final sys = FakeSystem()..withJob = false;
    final m = model();
    final launcher = FakeLauncher();
    final jc = JoinController(model: m, ui: ScriptUi(), launcher: launcher, store: MemStore(), system: sys, library: AppLibrary(catalog, lib, fs: fs), clock: clock);
    final row = ListRow(
      const ServerRecord(name: 'CS2 DM', game: 'Counter-Strike 2', players: 8, max: 16, map: 'de_dust2', pingMs: 25, host: '198.51.100.10', port: 27015),
      query: const Endpoint('198.51.100.10', 27015),
    );
    await clock.run(() async {
      final out = await jc.connect(row, force: true);
      expect(out.kind, 'steam');
      expect(launcher.opened, contains('steam://connect/198.51.100.10:27015'));
      expect(m.playing, endsWith('on 198.51.100.10:27015'));
      expect(jc.playingKey, row.key);
      expect(jc.quiet(row), isTrue);
      // Steam needs a while, then the program runs, then it is gone
      await clock.delay(20000);
      expect(m.playing, isNotEmpty);
      sys.names = <String>{'cs2'};
      await clock.delay(10000);
      expect(m.playing, isNotEmpty);
      sys.names = <String>{};
      await clock.delay(10000);
      expect(m.playing, '');
      expect(jc.playingKey, '');
    });
    jc.dispose();
    m.dispose();
  });

  test('V Rising JoinController reads PersistenceVersion from Steam app folder and opens steam://run/1604030//connect=.../', () async {
    final fs = MemLibFs()..mkdirs(r'C:\Steam\steamapps');
    fs.put(r'C:\Steam\steam.exe', const <int>[0x4D, 0x5A]);
    fs.put(
      r'C:\Steam\steamapps\appmanifest_1604030.acf',
      utf8.encode('"AppState"\n{\n  "appid" "1604030"\n  "name" "V Rising"\n  "StateFlags" "4"\n  "installdir" "VRising"\n}\n'),
    );
    fs.put(
      r'C:\Steam\steamapps\common\VRising\VRising_Data\VersionDataSettings.json',
      utf8.encode('{"PersistenceVersion": 5}'),
    );
    final lib = Library(fs, r'C:\User')
      ..entries.add(
        LibraryEntry(id: '44444444-4444-4444-8444-444444444444')
          ..title = 'V Rising'
          ..gameKey = 'vrising'
          ..steamAppId = 1604030,
      );
    final reg = MapRegistry({r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'});
    final appLib = AppLibrary(catalog, lib, fs: fs, registry: reg);
    final clock = FakeClock();
    final sys = FakeSystem()..withJob = false;
    final m = model();
    final launcher = FakeLauncher();
    final jc = JoinController(model: m, ui: ScriptUi(), launcher: launcher, store: MemStore(), system: sys, library: appLib, clock: clock);
    final row = ListRow(
      const ServerRecord(
        name: 'Blood Castle',
        game: 'V Rising',
        players: 4,
        max: 40,
        map: 'World',
        pingMs: 18,
        host: '134.255.221.187',
        port: 9876,
        queryPort: 9877,
        password: true,
      ),
      query: const Endpoint('134.255.221.187', 9877),
    );
    await clock.run(() async {
      final out = await jc.connect(row, force: true);
      final expectedUrl = vrisingConnectUrl(
        ipv4: '134.255.221.187',
        gamePort: 9876,
        queryPort: 9877,
        expectPassword: true,
        persistenceVersion: 5,
      )!;
      expect(out.kind, 'steam');
      expect(out.detail, expectedUrl);
      expect(launcher.started, isEmpty, reason: 'must never use steam.exe -applaunch for V Rising');
      expect(launcher.opened, [expectedUrl]);
    });
    jc.dispose();
    m.dispose();
  });

  test('Steam join appearance timeout clears playing after 90 s when game process never appears', () async {
    final fs = MemLibFs();
    final lib = Library(fs, r'C:\User')
      ..entries.add(
        LibraryEntry(id: '55555555-5555-4555-8555-555555555555')
          ..title = 'Counter-Strike 2'
          ..gameKey = 'counterstrike2'
          ..exePath = r'C:\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe'
          ..steamAppId = 730,
      );
    final clock = FakeClock();
    final sys = FakeSystem()..withJob = false;
    final m = model();
    final jc = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: FakeLauncher(),
      store: MemStore(),
      system: sys,
      library: AppLibrary(catalog, lib, fs: fs),
      clock: clock,
    );
    final row = ListRow(
      const ServerRecord(name: 'CS2 DM', game: 'Counter-Strike 2', players: 8, max: 16, map: 'de_dust2', pingMs: 25, host: '198.51.100.11', port: 27015),
      query: const Endpoint('198.51.100.11', 27015),
    );
    await clock.run(() async {
      final out = await jc.connect(row, force: true);
      expect(out.kind, 'steam');
      expect(m.playing, isNotEmpty);
      await clock.delay(80000);
      expect(m.playing, isNotEmpty, reason: 'still waiting before 90 s timeout');
      await clock.delay(15000);
      expect(m.playing, isEmpty, reason: 'playing clears after 90 s appearance timeout');
      expect(jc.playingKey, isEmpty);
    });
    jc.dispose();
    m.dispose();
  });

  test('LOW16: Linux _watchSteamByName tracks 15-char truncated comm names (e.g. left4dead2_linu)', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/home/u/.config/rehlsw')
      ..entries.add(
        LibraryEntry(id: '66666666-6666-4666-8666-666666666666')
          ..title = 'Left 4 Dead 2'
          ..gameKey = 'left4dead2'
          ..exePath = '/home/u/.steam/steam/steamapps/common/Left 4 Dead 2/left4dead2_linux'
          ..steamAppId = 550,
      );
    final clock = FakeClock();
    final sys = FakeSystem()..withJob = false;
    final m = model();
    final launcher = FakeLauncher();
    final jc = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: launcher,
      store: MemStore(),
      system: sys,
      library: AppLibrary(catalog, lib, fs: fs, windows: false),
      clock: clock,
      windows: false,
    );
    final row = ListRow(
      const ServerRecord(name: 'L4D2 Coop', game: 'Left 4 Dead 2', players: 2, max: 4, map: 'c1m1_hotel', pingMs: 20, host: '198.51.100.55', port: 27015),
      query: const Endpoint('198.51.100.55', 27015),
    );
    await clock.run(() async {
      final out = await jc.connect(row, force: true);
      expect(out.kind, 'steam');
      expect(m.playing, isNotEmpty);
      sys.names = <String>{'left4dead2_linu'};
      await clock.delay(100000);
      expect(m.playing, isNotEmpty, reason: '15-char truncated comm must match left4dead2_linux and keep playing past 90 s');
      sys.names = <String>{};
      await clock.delay(10000);
      expect(m.playing, '');
    });
    jc.dispose();
    m.dispose();
  });
}
