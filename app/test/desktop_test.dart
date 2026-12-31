// Platform seam (DesktopPlatform): isolates Win32 calls and prepares Linux support.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/linux_runner.dart';
import 'package:rehlsw/core/win32.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

class _LinuxStub extends StubDesktopPlatform {
  const _LinuxStub();
  @override
  bool get isLinux => true;
}

void main() {
  test('Windows and Linux desktop implementations expose their OS flags and folder openers', () {
    const win = WinDesktopPlatform();
    const lin = LinuxDesktopPlatform();
    const stub = StubDesktopPlatform();
    expect((win.isWindows, win.isLinux), (true, false));
    // by its full path on Windows (audit S-54) and Linux (audit 16)
    expect(win.folderOpener.toLowerCase(), endsWith('explorer.exe'));
    expect((lin.isWindows, lin.isLinux), (false, true));
    expect(lin.folderOpener, startsWith('/'));
    expect(lin.folderOpener, endsWith('/xdg-open'));
    expect((stub.isWindows, stub.isLinux), (false, false));
    expect(stub.runningNames(), isEmpty);
  });

  test('posixTool resolves existing candidate path or falls back to absolute path', () {
    expect(
      posixTool('chmod', candidates: const <String>['/bin/chmod', '/usr/bin/chmod'], exists: (p) => p == '/usr/bin/chmod'),
      '/usr/bin/chmod',
    );
    expect(
      posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open'], exists: (_) => false),
      '/usr/bin/xdg-open',
    );
    expect(posixTool('/usr/bin/fc-list', exists: (_) => false), '/usr/bin/fc-list');
  });

  test('LinuxDesktopPlatform reads numeric /proc/<pid>/comm entries and ignores non-pid dirs', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_proc_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    Directory('${tmp.path}/1234').createSync();
    File('${tmp.path}/1234/comm').writeAsStringSync('quake3\n');
    Directory('${tmp.path}/5678').createSync();
    File('${tmp.path}/5678/comm').writeAsStringSync('etlegacy\n');
    Directory('${tmp.path}/self').createSync();
    File('${tmp.path}/self/comm').writeAsStringSync('ignored\n');

    expect(LinuxDesktopPlatform.readProcComm(tmp), {'quake3', 'etlegacy'});
  });

  test('LinuxDesktopPlatform resolves HOME/Desktop only when it exists', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_home_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(LinuxDesktopPlatform.desktopDirOf(tmp.path, Directory.new), isNull);
    final desk = Directory('${tmp.path}/Desktop')..createSync();
    expect(LinuxDesktopPlatform.desktopDirOf(tmp.path, Directory.new), desk.path);
  });

  test('isSafeHttpsUrl rejects shell metacharacters and stray percent variables while keeping query params', () {
    expect(isSafeHttpsUrl('https://example.com/path?a=1&b=2&q=hello%20world#top'), isTrue);
    for (final bad in const <String>[
      'https://example.com/a;b',
      'https://example.com/a!b',
      'https://example.com/a,b',
      'https://example.com/a(b)',
      'https://example.com/%COMSPEC%',
      'https://example.com/100%',
    ]) {
      expect(isSafeHttpsUrl(bad), isFalse, reason: bad);
    }
  });

  test('LinuxInstallerTrust.holdAsync hashes directly via held fd and rejects wrong hash or directory', () async {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_linux_trust_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    const trust = LinuxInstallerTrust();
    expect(await trust.holdAsync(tmp.path, null), isNull);

    final f = File('${tmp.path}/installer.bin')..writeAsBytesSync(utf8.encode('installer-payload'));
    final want = sha256Hex(utf8.encode('installer-payload'));
    final held = await trust.holdAsync(f.path, want);
    expect(held, isNotNull);
    held!.release();

    expect(await trust.holdAsync(f.path, '0' * 64), isNull);
  });

  test('Linux native build and drag-and-drop handler enable hardening flags and lstat checks', () {
    final cmake = File('linux/CMakeLists.txt').readAsStringSync();
    expect(cmake, contains('-fstack-protector-strong'));
    expect(cmake, contains('-D_FORTIFY_SOURCE=2'));
    expect(cmake, contains('-Wl,-z,now'));
    expect(cmake, contains(' -s'));

    final appCc = File('linux/runner/my_application.cc').readAsStringSync();
    expect(appCc, contains('lstat(filename, &st)'));
    expect(appCc, contains('S_ISLNK(st.st_mode)'));
    expect(appCc, contains('".desktop"'));
  });

  test('Linux gameFolder preserves forward slashes and addDesktopShortcut writes .desktop entry', () {
    final prev = DesktopPlatform.current;
    DesktopPlatform.current = const _LinuxStub();
    addTearDown(() => DesktopPlatform.current = prev);

    final entry = LibraryEntry(id: 'linux-1')..exePath = '/home/alice/games/quake3/ioquake3';
    expect(gameFolder(entry), '/home/alice/games/quake3');

    final written = <String, List<int>>{};
    final sys = GameActionSys(
      isDir: (p) => p == '/home/alice/Desktop',
      exists: (p) => p == '/home/alice/games/quake3/ioquake3' || written.containsKey(p),
      write: (p, b) => written[p] = b,
      start: (_, _) async {},
      desktop: () => '/home/alice/Desktop',
    );
    const plan = StartPlan.program(
      LaunchSpec('/home/alice/games/quake3/ioquake3', <String>['+connect', '1.2.3.4:27960'], '/home/alice/games/quake3'),
    );
    final note = addDesktopShortcut(plan, 'Quake 3 Arena', sys);
    expect(note, 'Shortcut added: Quake 3 Arena.desktop');
    expect(written.keys.single, '/home/alice/Desktop/Quake 3 Arena.desktop');
    final body = utf8.decode(written.values.single);
    expect(body, contains('[Desktop Entry]'));
    expect(body, contains('Name=Quake 3 Arena'));
    expect(body, contains('Path=/home/alice/games/quake3'));
  });

  test('Win32.isSteamAppRunning reads exact per-AppID registry state without cross-app false positives', () {
    int? regFrom(Map<String, int> table, String subKey, String valueName) => table['$subKey|$valueName'];

    // Apps\550\Running == 1 -> true for 550, false for 240 and 440.
    final l4d2Table = <String, int>{
      r'Software\Valve\Steam\Apps\550|Running': 1,
      r'Software\Valve\Steam\Apps\240|Running': 0,
      r'Software\Valve\Steam|RunningAppID': 550,
    };
    expect(Win32.isSteamAppRunning(550, readDword: (k, v) => regFrom(l4d2Table, k, v)), isTrue);
    expect(Win32.isSteamAppRunning(240, readDword: (k, v) => regFrom(l4d2Table, k, v)), isFalse);
    expect(Win32.isSteamAppRunning(440, readDword: (k, v) => regFrom(l4d2Table, k, v)), isFalse);

    // Fallback to RunningAppID when Apps\<id>\Running is absent.
    final activeOnly = <String, int>{r'Software\Valve\Steam|RunningAppID': 440};
    expect(Win32.isSteamAppRunning(440, readDword: (k, v) => regFrom(activeOnly, k, v)), isTrue);
    expect(Win32.isSteamAppRunning(240, readDword: (k, v) => regFrom(activeOnly, k, v)), isFalse);

    // Registry unavailable -> null so caller can fall back to unique-only process names.
    expect(Win32.isSteamAppRunning(550, readDword: (_, _) => null), isNull);
    expect(Win32.isSteamAppRunning(0, readDword: (_, _) => 1), isFalse);
  });

  test('LinuxDesktopPlatform.isLinuxSteamAppRunning handles 15-char comm truncation and disambiguates shared hl2', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw-proc-steam-');
    addTearDown(() => tmp.deleteSync(recursive: true));

    void addProc(int pid, String comm, {String? environ, String? cmdline}) {
      final dir = Directory('${tmp.path}/$pid')..createSync(recursive: true);
      File('${dir.path}/comm').writeAsStringSync('$comm\n');
      if (environ != null) File('${dir.path}/environ').writeAsStringSync(environ);
      if (cmdline != null) File('${dir.path}/cmdline').writeAsStringSync(cmdline);
    }

    // 1. Truncated 15-char comm (case-insensitive) matches left4dead2_linux, insurgency_linux, cstrike_win64.exe, nucleardawn_linux.
    addProc(1001, 'LEFT4DEAD2_LINU');
    addProc(1002, 'insurgency_linu');
    addProc(1003, 'cstrike_win64.e');
    addProc(1004, 'insurgency_x64.');
    addProc(1005, 'nucleardawn_lin');
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmp, 550, exePath: '/steam/Left 4 Dead 2/left4dead2_linux'),
      isTrue,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmp, 222880, exePath: '/steam/insurgency2/insurgency_linux'),
      isTrue,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmp, 240, exePath: '/steam/Counter-Strike Source/cstrike_win64.exe'),
      isTrue,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmp, 222880, exePath: '/steam/insurgency2/insurgency_x64.exe'),
      isTrue,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmp, 17710, exePath: '/steam/Nuclear Dawn/nucleardawn_linux'),
      isTrue,
    );

    // 2. Shared hl2_linux NEVER matches bare hl2 blindly; requires environ SteamAppId or cmdline mod/dir match.
    final tmpHl2 = Directory.systemTemp.createTempSync('rehlsw-proc-hl2-');
    addTearDown(() => tmpHl2.deleteSync(recursive: true));
    void addHl2Proc(int pid, String comm, {String? environ, String? cmdline}) {
      final dir = Directory('${tmpHl2.path}/$pid')..createSync(recursive: true);
      File('${dir.path}/comm').writeAsStringSync('$comm\n');
      if (environ != null) File('${dir.path}/environ').writeAsStringSync(environ);
      if (cmdline != null) File('${dir.path}/cmdline').writeAsStringSync(cmdline);
    }

    // Bare hl2_linux without environ or cmdline -> false for every app.
    addHl2Proc(2001, 'hl2_linux');
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHl2, 240, exePath: '/steam/Counter-Strike Source/hl2_linux', modFolder: 'cstrike'),
      isFalse,
    );

    // hl2_linux running TF2 (SteamAppId=440) -> true for 440, false for CS:S 240 and DoD:S 300!
    addHl2Proc(2002, 'hl2_linux', environ: 'HOME=/home/u\u0000SteamAppId=440\u0000PATH=/usr/bin\u0000');
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHl2, 440, exePath: '/steam/Team Fortress 2/hl2_linux', modFolder: 'tf'),
      isTrue,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHl2, 240, exePath: '/steam/Counter-Strike Source/hl2_linux', modFolder: 'cstrike'),
      isFalse,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHl2, 300, exePath: '/steam/Day of Defeat Source/hl2_linux', modFolder: 'dod'),
      isFalse,
    );

    // hl2_linux without environ disambiguated via cmdline (-game dod) -> true for 300, false for 240.
    addHl2Proc(
      2003,
      'hl2_linux',
      cmdline: '/steam/steamapps/common/Day of Defeat Source/hl2_linux\u0000-game\u0000dod\u0000',
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHl2, 300, exePath: '/steam/Day of Defeat Source/hl2_linux', modFolder: 'dod'),
      isTrue,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHl2, 240, exePath: '/steam/Counter-Strike Source/hl2_linux', modFolder: 'cstrike'),
      isFalse,
    );

    // Steam helper process (reaper) carrying SteamAppId=550 does not falsely report app 550 running.
    addHl2Proc(2004, 'reaper', environ: 'SteamAppId=550\u0000');
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHl2, 550, exePath: '/steam/Left 4 Dead 2/left4dead2_linux'),
      isFalse,
    );
  });

  test('M5: Win32.isSteamAppRunning rejects stale registry when Steam is stopped, Running==0, or unique exe crashed', () {
    int? regFrom(Map<String, int> table, String subKey, String valueName) => table['$subKey|$valueName'];

    // Steam closed (ActiveProcess\pid == 0) -> false even when stale Apps\550\Running == 1.
    final closedSteam = <String, int>{
      r'Software\Valve\Steam\Apps\550|Running': 1,
      r'Software\Valve\Steam|RunningAppID': 550,
      r'Software\Valve\Steam\ActiveProcess|pid': 0,
    };
    expect(Win32.isSteamAppRunning(550, readDword: (k, v) => regFrom(closedSteam, k, v)), isFalse);

    // Dead Steam PID -> false.
    final deadSteam = <String, int>{
      r'Software\Valve\Steam\Apps\550|Running': 1,
      r'Software\Valve\Steam\ActiveProcess|pid': 4242,
    };
    expect(
      Win32.isSteamAppRunning(550, readDword: (k, v) => regFrom(deadSteam, k, v), isPidAlive: (_) => false),
      isFalse,
    );

    // Explicit Apps\<id>\Running == 0 overrides stale RunningAppID == id.
    final explicitZero = <String, int>{
      r'Software\Valve\Steam\Apps\550|Running': 0,
      r'Software\Valve\Steam|RunningAppID': 550,
      r'Software\Valve\Steam\ActiveProcess|pid': 4242,
    };
    expect(
      Win32.isSteamAppRunning(
        550,
        readDword: (k, v) => regFrom(explicitZero, k, v),
        isPidAlive: (_) => true,
        runningProcessNames: () => const {'steam', 'left4dead2'},
      ),
      isFalse,
    );

    // Unique non-shared exe crashed (not in runningProcessNames) -> false even with Running == 1.
    final liveSteam = <String, int>{
      r'Software\Valve\Steam\Apps\550|Running': 1,
      r'Software\Valve\Steam\ActiveProcess|pid': 4242,
    };
    expect(
      Win32.isSteamAppRunning(
        550,
        exePath: r'C:\Steam\steamapps\common\Left 4 Dead 2\left4dead2.exe',
        readDword: (k, v) => regFrom(liveSteam, k, v),
        isPidAlive: (_) => true,
        runningProcessNames: () => const {'steam'},
      ),
      isFalse,
    );
    expect(
      Win32.isSteamAppRunning(
        550,
        exePath: r'C:\Steam\steamapps\common\Left 4 Dead 2\left4dead2.exe',
        readDword: (k, v) => regFrom(liveSteam, k, v),
        isPidAlive: (_) => true,
        runningProcessNames: () => const {'steam', 'left4dead2'},
      ),
      isTrue,
    );
  });

  test('M6/M7/M8: Linux /proc check treats hl_linux/hl.exe as shared, rejects conflicting -game, ignores generic dirs and helpers, and returns null on PID cap', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw-proc-hardening-');
    addTearDown(() => tmp.deleteSync(recursive: true));

    void addProc(int pid, String comm, {String? environ, String? cmdline}) {
      final dir = Directory('${tmp.path}/$pid')..createSync(recursive: true);
      File('${dir.path}/comm').writeAsStringSync('$comm\n');
      if (environ != null) File('${dir.path}/environ').writeAsStringSync(environ);
      if (cmdline != null) File('${dir.path}/cmdline').writeAsStringSync(cmdline);
    }

    // M6: bare hl_linux (no -game, no environ) must NOT match CS 1.6 (AppID 10); only matches HL (70, valve) via cmdline.
    addProc(3001, 'hl_linux', cmdline: '/steam/steamapps/common/Half-Life/hl_linux\u0000');
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmp, 10, exePath: '/steam/steamapps/common/Half-Life/hl_linux', modFolder: 'cstrike'),
      isFalse,
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(tmp, 70, exePath: '/steam/steamapps/common/Half-Life/hl_linux', modFolder: 'valve'),
      isTrue,
    );

    // M7: conflicting -game cspromod rejects CS:S cstrike even when Counter-Strike Source path is in cmdline.
    addProc(
      3002,
      'hl2_linux',
      cmdline: '/steam/steamapps/common/Counter-Strike Source/hl2_linux\u0000-game\u0000cspromod\u0000',
    );
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(
        tmp,
        240,
        exePath: '/steam/steamapps/common/Counter-Strike Source/hl2_linux',
        modFolder: 'cstrike',
      ),
      isFalse,
    );

    // M7: generic parent dir (bin, win64) must not match unrelated process.
    addProc(3003, 'hl2.exe', cmdline: '/other/SomeOtherGame/bin/win64/hl2.exe\u0000');
    expect(
      LinuxDesktopPlatform.isLinuxSteamAppRunning(
        tmp,
        320,
        exePath: '/other/Half-Life 2 Deathmatch/bin/win64/hl2.exe',
        modFolder: 'hl2mp',
      ),
      isFalse,
    );

    // M8: expanded Steam helper comms + steam-runtime- prefix are ignored even with matching SteamAppId in environ.
    final tmpHelpers = Directory.systemTemp.createTempSync('rehlsw-proc-helpers-');
    addTearDown(() => tmpHelpers.deleteSync(recursive: true));
    void addHelper(int pid, String comm) {
      final dir = Directory('${tmpHelpers.path}/$pid')..createSync(recursive: true);
      File('${dir.path}/comm').writeAsStringSync('$comm\n');
      File('${dir.path}/environ').writeAsStringSync('SteamAppId=550\u0000');
    }

    addHelper(4001, 'crashpad_handle');
    addHelper(4002, 'fossilize_repla');
    addHelper(4003, 'gamemoderun');
    addHelper(4004, 'gamescope');
    addHelper(4005, 'wineboot.exe');
    addHelper(4006, 'rundll32.exe');
    addHelper(4007, 'steam-runtime-l');
    expect(LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpHelpers, 550), isFalse);

    // M8: numeric PID cap ignores non-numeric dirs and returns null when exceeded.
    final tmpCap = Directory.systemTemp.createTempSync('rehlsw-proc-cap-');
    addTearDown(() => tmpCap.deleteSync(recursive: true));
    for (final name in const ['net', 'sys', 'bus', 'driver', 'fs']) {
      Directory('${tmpCap.path}/$name').createSync();
    }
    for (final pid in const [10, 20, 30]) {
      final dir = Directory('${tmpCap.path}/$pid')..createSync();
      File('${dir.path}/comm').writeAsStringSync('unrelated\n');
    }
    expect(LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpCap, 550, maxPids: 3), isFalse);
    final dir4 = Directory('${tmpCap.path}/40')..createSync();
    File('${dir4.path}/comm').writeAsStringSync('unrelated\n');
    expect(LinuxDesktopPlatform.isLinuxSteamAppRunning(tmpCap, 550, maxPids: 3), isNull);
  });
}
