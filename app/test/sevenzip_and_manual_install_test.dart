import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw_core/io.dart' show IoLibFs, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_dialogs_test.dart' show library;
import 'install_test.dart' show FakeDl;
import 'support.dart';

Future<BuildContext> _host(WidgetTester t, String look) async {
  t.view.physicalSize = const Size(1000, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  final colors = look == 're' ? RehlswColors.dark : classicSkinThemes['$look Original']!;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: colors,
        metrics: RehlswMetrics.design,
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (c) {
                ctx = c;
                return const SizedBox.expand();
              },
            ),
          ],
        ),
      ),
    ),
  );
  return ctx;
}

void main() {
  group('7z tool detection and security pre-scan', () {
    test('parseLibarchiveSupportsSevenZip requires libarchive >= 3.6', () {
      expect(parseLibarchiveSupportsSevenZip('bsdtar 3.8.9 - libarchive 3.8.9 zlib/1.2.5.f-ipp'), isTrue);
      expect(parseLibarchiveSupportsSevenZip('bsdtar 3.6.0 - libarchive 3.6.0'), isTrue);
      expect(parseLibarchiveSupportsSevenZip('bsdtar 4.0.1 - libarchive 4.0.1'), isTrue);
      expect(parseLibarchiveSupportsSevenZip('bsdtar 3.5.2 - libarchive 3.5.2'), isFalse);
      expect(parseLibarchiveSupportsSevenZip('tar (GNU tar) 1.35'), isFalse);
      expect(parseLibarchiveSupportsSevenZip(''), isFalse);
    });

    test('parseRegQueryPathValue prefers Path64 and falls back to Path', () {
      const both = '''
HKEY_LOCAL_MACHINE\\SOFTWARE\\7-Zip
    Path64    REG_SZ    C:\\Program Files\\7-Zip\\
    Path    REG_SZ    C:\\Program Files (x86)\\7-Zip\\
''';
      expect(parseRegQueryPathValue(both), r'C:\Program Files\7-Zip\');
      const only32 = '''
HKEY_CURRENT_USER\\SOFTWARE\\7-Zip
    Path    REG_SZ    D:\\Tools\\7-Zip\\
''';
      expect(parseRegQueryPathValue(only32), r'D:\Tools\7-Zip\');
      expect(parseRegQueryPathValue('ERROR: The system was unable to find the specified registry key.'), isNull);
    });

    test('validateSevenZipSltListing accepts safe entries and rejects traversal, symlinks, encryption, and caps', () {
      final item = ClientItem(name: 'Xash3D');
      const safe = '''
Path = valve
Folder = +
Size = 0
Attributes = D

Path = xash3d.exe
Size = 1024
Attributes = A
Encrypted = -

Path = valve\\extras.pk3
Size = 2048
Attributes = A
Encrypted = -
''';
      expect(validateSevenZipSltListing(safe, item, allowPrograms: true), 2);

      final hostile = <String, String>{
        'parent traversal': 'Path = ../evil.exe\nSize = 10\nAttributes = A\n',
        'nested traversal': 'Path = valve/../../evil.exe\nSize = 10\nAttributes = A\n',
        'leading slash': 'Path = /etc/passwd\nSize = 10\nAttributes = A\n',
        'leading backslash': 'Path = \\Windows\\evil.dll\nSize = 10\nAttributes = A\n',
        'drive letter': 'Path = C:\\evil.exe\nSize = 10\nAttributes = A\n',
        'nul byte': 'Path = bad\x00name.txt\nSize = 10\nAttributes = A\n',
        'windows reparse point': 'Path = link.dll\nSize = 0\nAttributes = AL\n',
        'unix symlink attr': 'Path = link.so\nSize = 0\nAttributes = A lrwxrwxrwx\n',
        'symbolic link field': 'Path = link.txt\nSize = 0\nSymbolic Link = /etc/passwd\n',
        'hard link field': 'Path = hlink.txt\nSize = 0\nHard Link = other.txt\n',
        'encrypted entry': 'Path = secret.bin\nSize = 10\nEncrypted = +\n',
        'size cap exceeded': 'Path = huge.bin\nSize = ${maxUnpackedBytes + 1}\nAttributes = A\n',
        'trailing space after dotdot': 'Path = .. /evil.exe\nSize = 10\nAttributes = A\n',
        'triple dot segment': 'Path = .../evil.exe\nSize = 10\nAttributes = A\n',
        'trailing dot on dir': 'Path = dir./file.txt\nSize = 10\nAttributes = A\n',
        'trailing space on file': 'Path = file.txt \nSize = 10\nAttributes = A\n',
        'windows reserved CON': 'Path = CON\nSize = 10\nAttributes = A\n',
        'windows reserved NUL.txt': 'Path = sub/NUL.txt\nSize = 10\nAttributes = A\n',
        'windows reserved COM1': 'Path = COM1/data.pk3\nSize = 10\nAttributes = A\n',
        'forbidden angle bracket': 'Path = bad<name>.txt\nSize = 10\nAttributes = A\n',
        'forbidden pipe': 'Path = a|b.txt\nSize = 10\nAttributes = A\n',
        'forbidden wildcard': 'Path = a?b*.txt\nSize = 10\nAttributes = A\n',
      };
      for (final e in hostile.entries) {
        expect(
          () => validateSevenZipSltListing(e.value, item, allowPrograms: true),
          throwsA(isA<DownloadRefused>()),
          reason: e.key,
        );
      }

      // Directory entries also count against maxUnpackedFiles.
      expect(
        () => validateSevenZipSltListing('Path = emptyDir\nFolder = +\nAttributes = D\n', item, allowPrograms: true, existingFiles: maxUnpackedFiles),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', 'Too many files.')),
      );

      // Existing file count at cap triggers Too many files.
      expect(
        () => validateSevenZipSltListing(safe, item, allowPrograms: true, existingFiles: maxUnpackedFiles),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', 'Too many files.')),
      );
    });

    test('validateBsdtarListing handles owner/group spaces, caps directories, and rejects hostile paths', () {
      final item = ClientItem(name: 'Xash3D');
      const okTvf = '''
drwxr-xr-x  0 0      0           0 Dec 28 02:11 valve/
-rw-r--r--  0 0      0        1024 Dec 28 02:11 xash3d.exe
-rw-r--r--  0 Domain User Domain Group 4096 Jan  5  2025 libSDL2.so
''';
      const okTf = 'valve/\nxash3d.exe\nlibSDL2.so\n';
      expect(validateBsdtarListing(okTvf, okTf, item, allowPrograms: true), 2);
      expect(
        parseBsdtarLineSize('-rw-r--r-- 0 Domain User Domain Group 4096 Jan 5 2025 libSDL2.so'.split(RegExp(r'\s+'))),
        4096,
      );
      expect(
        () => validateBsdtarListing('drwxr-xr-x 0 0 0 0 Dec 28 02:11 d/\n', 'd/\n', item, allowPrograms: true, existingFiles: maxUnpackedFiles),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', 'Too many files.')),
      );

      // Symlink
      expect(
        () => validateBsdtarListing(
          'lrwxrwxrwx  0 0      0           0 Dec 28 02:11 bad -> /etc/passwd\n',
          'bad\n',
          item,
          allowPrograms: true,
        ),
        throwsA(isA<DownloadRefused>()),
      );

      // Path traversal
      expect(
        () => validateBsdtarListing(
          '-rw-r--r--  0 0      0          10 Dec 28 02:11 ../escape.exe\n',
          '../escape.exe\n',
          item,
          allowPrograms: true,
        ),
        throwsA(isA<DownloadRefused>()),
      );

      // Exceeds maxUnpackedBytes
      expect(
        () => validateBsdtarListing(
          '-rw-r--r--  0 0      0 ${maxUnpackedBytes + 1} Dec 28 02:11 bomb.bin\n',
          'bomb.bin\n',
          item,
          allowPrograms: true,
        ),
        throwsA(isA<DownloadRefused>()),
      );
    });

    test('extractSevenZip preserves mixed-case paths and skips disguised MZ extras without aborting', () async {
      final tool = findSevenZipTool();
      if (tool == null || tool.kind != SevenZipToolKind.sevenZip) {
        return;
      }
      final tmp = Directory.systemTemp.createTempSync('rehlsw_7z_test_');
      addTearDown(() {
        if (tmp.existsSync()) {
          tmp.deleteSync(recursive: true);
        }
      });
      final srcDir = Directory(pjoin(tmp.path, 'src'))..createSync();
      Directory(pjoin(srcDir.path, 'Valve')).createSync();
      File(pjoin(srcDir.path, 'Xash3D.exe')).writeAsBytesSync(const <int>[0x4D, 0x5A, 0x90, 0x00]);
      File(pjoin(pjoin(srcDir.path, 'Valve'), 'Extras.pk3')).writeAsStringSync('pk3-data');
      final arcPath = pjoin(tmp.path, 'sample.7z');
      final createRes = Process.runSync(tool.executable, <String>['a', '-y', arcPath, 'Xash3D.exe', 'Valve'], workingDirectory: srcDir.path);
      expect(createRes.exitCode, 0, reason: '${createRes.stdout}\n${createRes.stderr}');

      const fs = IoLibFs();
      final target = pjoin(tmp.path, 'out');
      final staged = StagedFiles(fs, target);
      final count = await extractSevenZip(
        tool: tool,
        archivePath: arcPath,
        item: ClientItem(name: 'Xash3D', required: true),
        staged: staged,
        fs: fs,
        allowPrograms: true,
      );
      expect(count, 2);
      expect(staged.files, containsAll(<String>['Xash3D.exe', 'Valve/Extras.pk3']));
      staged.commit();

      expect(File(pjoin(target, 'Xash3D.exe')).existsSync(), isTrue);
      expect(File(pjoin(pjoin(target, 'Valve'), 'Extras.pk3')).readAsStringSync(), 'pk3-data');
      expect(Directory('${staged.stage}.7z').existsSync(), isFalse);

      // Extra archive containing a disguised MZ program under a .pk3 extension skips it instead of aborting.
      final extraSrc = Directory(pjoin(tmp.path, 'extra_src'))..createSync();
      File(pjoin(extraSrc.path, 'Fake.pk3')).writeAsBytesSync(const <int>[0x4D, 0x5A, 0x90, 0x00]);
      File(pjoin(extraSrc.path, 'Real.pk3')).writeAsStringSync('REAL-PK3');
      final extraArc = pjoin(tmp.path, 'extra.7z');
      final extraRes = Process.runSync(tool.executable, <String>['a', '-y', extraArc, 'Fake.pk3', 'Real.pk3'], workingDirectory: extraSrc.path);
      expect(extraRes.exitCode, 0, reason: '${extraRes.stdout}\n${extraRes.stderr}');

      final extraTarget = pjoin(tmp.path, 'extra_out');
      final extraStaged = StagedFiles(fs, extraTarget);
      final extraCount = await extractSevenZip(
        tool: tool,
        archivePath: extraArc,
        item: ClientItem(name: 'ExtraPack'),
        staged: extraStaged,
        fs: fs,
        allowPrograms: false,
      );
      expect(extraCount, 1);
      expect(extraStaged.files, <String>{'Real.pk3'});
      extraStaged.commit();
      expect(File(pjoin(extraTarget, 'Real.pk3')).existsSync(), isTrue);
      expect(File(pjoin(extraTarget, 'Fake.pk3')).existsSync(), isFalse);
    });
  });

  group('Clean manual-only UX and graceful .7z degradation', () {
    for (final look in const <String>['re', '2003']) {
      testWidgets('$look skin: manual-only manifests hide 0 B sizes and show Open download page button', (t) async {
        final ctx = await _host(t, look);
        final lib = library();

        const winManualGames = <({String key, String expectedUrl})>[
          (key: 'unreal', expectedUrl: 'https://github.com/OldUnreal/FullGameInstallers'),
          (key: 'ut99', expectedUrl: 'https://github.com/OldUnreal/FullGameInstallers'),
          (key: 'ut2004', expectedUrl: 'https://github.com/OldUnreal/FullGameInstallers'),
          (key: 'multitheftauto', expectedUrl: 'https://github.com/multitheftauto/mtasa-blue/releases'),
          (key: 'assaultcube', expectedUrl: 'https://assault.cubers.net/download.html'),
          (key: 'sauerbraten', expectedUrl: 'https://sourceforge.net/projects/sauerbraten/files/'),
          (key: 'samp', expectedUrl: 'https://github.com/openmultiplayer/launcher/releases'),
          (key: 'warsow', expectedUrl: 'https://warsow.net/download'),
          (key: 'quakelive', expectedUrl: 'https://github.com/foressssst/quakezero/releases'),
        ];

        for (final g in winManualGames) {
          final def = lib.catalog.byKey(g.key)!;
          final clients = lib.clientsOf(g.key).where((m) => m.steamApp == 0).toList();
          final plan = InstallPlan(def, clients);
          expect(plan.chosen, isEmpty, reason: g.key);

          final opened = <String>[];
          final res = showOfficialInstall(
            ctx,
            plan,
            target: 'C:\\Games\\${plan.folder}',
            free: (_) => '50 GB free',
            openPage: opened.add,
          );
          await t.pumpAndSettle();

          expect(find.byKey(const ValueKey<String>('official:path')), findsNothing, reason: '$look ${g.key}: hide INSTALL TO for manual-only');
          expect(find.byKey(const ValueKey<String>('official:download')), findsNothing, reason: '$look ${g.key}');
          expect(find.byKey(const ValueKey<String>('official:disk')), findsNothing, reason: '$look ${g.key}');
          expect(find.byKey(const ValueKey<String>('dialog-button:Install')), findsNothing, reason: '$look ${g.key}');
          expect(find.byKey(const ValueKey<String>('dialog-button:Open download page')), findsOneWidget, reason: '$look ${g.key}');
          if (g.key == 'ut99') {
            final dlgH = t.getSize(find.byKey(const ValueKey<String>('dialog:official'))).height;
            expect(dlgH, lessThan(400), reason: '$look ut99 must use compact manual-only dialog height');
            expect(find.byKey(const ValueKey<String>('title:maximize')), findsNothing, reason: '$look install dialog must not show maximize button');
          }

          await t.tap(find.byKey(const ValueKey<String>('dialog-button:Open download page')));
          await t.pumpAndSettle();
          expect(await res, isNull, reason: 'must not proceed to Installing progress dialog');
          expect(opened, <String>[g.expectedUrl], reason: '$look ${g.key}');
        }

        // Luanti Linux manual-only check
        final luantiLin = parseManifests(
          File('../data/gamedownloader/luanti.yml').readAsStringSync(),
          'luanti.yml',
          'linux',
        );
        final luantiPlan = InstallPlan(catalog.byKey('luanti')!, luantiLin);
        final openedLuanti = <String>[];
        final luantiRes = showOfficialInstall(
          ctx,
          luantiPlan,
          target: '/home/player/Games/Luanti',
          free: (_) => '50 GB free',
          openPage: openedLuanti.add,
        );
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('official:download')), findsNothing);
        expect(find.byKey(const ValueKey<String>('dialog-button:Open download page')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Open download page')));
        await t.pumpAndSettle();
        expect(await luantiRes, isNull);
        expect(openedLuanti, <String>['https://github.com/luanti-org/luanti/releases']);
      });
    }

    testWidgets('when no .7z tool exists, Xash3D .7z client degrades gracefully to manual with 7-Zip note and Open download page', (t) async {
      final ctx = await _host(t, 're');
      final lib = library();
      final d = lib.catalog.byKey('halflife_xash3d')!;
      final clients = lib.clientsOf('halflife_xash3d');
      final plan = InstallPlan(d, clients, hasSevenZip: () => false);
      // Untick the zip libraries extra so nothing downloadable remains.
      plan.ticked.clear();
      expect(plan.chosen, isEmpty);

      final opened = <String>[];
      final res = showOfficialInstall(
        ctx,
        plan,
        target: r'C:\Games\HalfLifeXash3D',
        free: (_) => '50 GB free',
        openPage: opened.add,
      );
      await t.pumpAndSettle();

      expect(find.textContaining('Needs 7-Zip to unpack (.7z)'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('official:download')), findsNothing);
      expect(find.byKey(const ValueKey<String>('dialog-button:Install')), findsNothing);
      expect(find.byKey(const ValueKey<String>('dialog-button:Open download page')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Open download page')));
      await t.pumpAndSettle();
      expect(await res, isNull);
      expect(opened, <String>['https://github.com/FWGS/xash3d-fwgs/releases/tag/continuous']);
    });

    testWidgets('manual-only client with Copy game files checked shows Install and runInstall copies game data cleanly', (t) async {
      final ctx = await _host(t, 're');
      final m = ClientManifest()
        ..game = 'quake3'
        ..games = const ['quake3']
        ..name = 'ManualQ3'
        ..exe = 'q3.exe'
        ..openFolder = true
        ..gameData = const GameDataSpec(
          label: 'Quake III Arena',
          games: <String>['quake3'],
          requireAll: <String>['baseq3/pak0.pk3'],
          copy: <String>['baseq3/'],
        )
        ..items.add(
          ClientItem(
            name: 'ManualQ3',
            manual: true,
            page: 'https://github.com/example/q3/releases',
            required: true,
          ),
        );
      final plan = InstallPlan(catalog.byKey('quake3')!, <ClientManifest>[m]);
      expect(plan.chosen, isEmpty);

      final fs = MemLibFs()..put('/src/q3/baseq3/pak0.pk3', utf8.encode('PAK0-DATA'));
      final dialog = showOfficialInstall(
        ctx,
        plan,
        target: '/games/ManualQ3',
        free: (_) => '50 GB free',
        openPage: (_) {},
        dataCandidatesFor: (_, _) => <GameDataCandidate>[
          GameDataCandidate(
            label: 'Existing Q3',
            path: '/src/q3',
            check: validateGameDataSource(fs, m.gameData!, '/src/q3'),
          ),
        ],
        validateData: (spec, src, tgt) => validateGameDataSource(fs, spec, src, target: tgt),
      );
      await t.pumpAndSettle();

      // Initially manual-only without copyData -> INSTALL TO hidden, Open download page shown, Install hidden.
      expect(find.byKey(const ValueKey<String>('official:path')), findsNothing);
      expect(find.byKey(const ValueKey<String>('dialog-button:Open download page')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('dialog-button:Install')), findsNothing);

      // Tick Copy game files from existing folder -> INSTALL TO and Install appear!
      await t.tap(find.byKey(const ValueKey<String>('official:data-copy')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('official:path')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('dialog-button:Install')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('dialog-button:Open download page')), findsNothing);

      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Install')));
      await t.pumpAndSettle();
      final target = await dialog;
      expect(target, '/games/ManualQ3');
      expect(plan.copyGameData, isTrue);
      expect(plan.gameDataSource, '/src/q3');

      // Now execute runInstall: copies game data without failing with "Select at least one component".
      final lib = Library(fs, '/user');
      final env = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(FakeDl()),
        resolve: (_) async => throw const DownloadRefused('should not download'),
        downloadDir: '/user/downloads',
        inflate: lanInflate,
        newId: () => '00000000-0000-4000-8000-000000000099',
      );
      final job = JobState();
      final entry = await t.runAsync(() => runInstall(plan, target!, env, job));
      expect(job.problem, isNull, reason: job.text);
      expect(entry, isNotNull);
      expect(fs.exists('/games/ManualQ3/baseq3/pak0.pk3'), isTrue);
      expect(utf8.decode(fs.read('/games/ManualQ3/baseq3/pak0.pk3', max: 64)!), 'PAK0-DATA');
    });
  });
}
