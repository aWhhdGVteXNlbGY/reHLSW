// 02 rule 26a, 07 J7b: Arma 3 Hybrid Smart Join, batch Workshop inventory, Creator DLC folder detection,
// Pre-Join Mod Dialog (modern and 2003 Original), Retry loop, Launcher handoff, and non-standard qport guard.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

const _host = '198.51.100.7';
const _steam = r'C:\Steam';
const _exe = r'C:\Steam\steamapps\common\Arma 3\arma3_x64.exe';

/// A network whose detail answer carries the Arma 3 mod block (or none: [mods] null).
class _ArmaNet extends FakeNet {
  _ArmaNet(this.mods, {this.cut = false, this.strictParsed = true, this.sigsOnly = false})
      : super(answers: {'$_host:2302': rec('Arma Night', _host, 2302, game: 'Arma 3', map: 'Altis')});
  List<Arma3Mod>? mods;
  bool cut;
  bool strictParsed;
  bool sigsOnly;
  int asked = 0;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    asked++;
    final r = await super.live(d, host, port, qport);
    final m = mods;
    if (m != null) {
      r.arma3 = Arma3Info(
        3,
        cut,
        0,
        false,
        false,
        false,
        0,
        0,
        m,
        overflowFlags: cut ? 0x03 : (sigsOnly ? 0x02 : 0x00),
        modsOverflow: cut,
        sigsOverflow: cut || sigsOnly,
        strictParsed: strictParsed,
      );
    }
    return r;
  }
}

const _defaultArmaAcf = '''
"AppWorkshop"
{
  "appid" "107410"
  "WorkshopItemsInstalled"
  {
    "450814997" { "manifest" "100" }
  }
  "WorkshopItemDetails"
  {
    "450814997" { "manifest" "100" "latest_manifest" "100" }
  }
}
''';

({JoinController join, ScriptUi ui, FakeLauncher launcher, _ArmaNet net, ServersModel model, MemLibFs fs}) _rig(
  List<Arma3Mod>? mods, {
  bool withSteamExe = true,
  bool withGmDlc = false,
  bool withAppManifest = false,
  bool cut = false,
  bool strictParsed = true,
  bool sigsOnly = false,
  String mode = '',
  String launchOptions = '',
  bool windows = true,
  String? acf,
  bool omitAcf = false,
}) {
  final fs = MemLibFs();
  fs.writeAtomic(_exe, 'MZ'.codeUnits);
  fs.mkdirs(r'C:\Steam\steamapps');
  if (withSteamExe) {
    fs.writeAtomic(r'C:\Steam\steam.exe', 'MZ'.codeUnits);
  }
  fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\450814997');
  if (!omitAcf) {
    fs.put(r'C:\Steam\steamapps\workshop\appworkshop_107410.acf', utf8.encode(acf ?? _defaultArmaAcf));
  }
  if (withAppManifest) {
    fs.put(
      r'C:\Steam\steamapps\appmanifest_107410.acf',
      utf8.encode('"AppState" { "appid" "107410" "name" "Arma 3" "StateFlags" "4" "installdir" "Arma 3" }'),
    );
  }
  if (withGmDlc) {
    fs.mkdirs(r'C:\Steam\steamapps\common\Arma 3\GM');
  }
  final lib = Library(fs, '/user')
    ..entries.add(
      LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
        ..title = 'Arma 3'
        ..exePath = _exe
        ..steamAppId = 107410
        ..launchOptions = launchOptions
        ..gameKey = 'arma3',
    );
  final app = AppLibrary(
    catalog,
    lib,
    registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': _steam}),
    fs: fs,
    transport: null,
    nowMs: () => 0,
    windows: windows,
  );
  final net = _ArmaNet(mods, cut: cut, strictParsed: strictParsed, sigsOnly: sigsOnly);
  final ui = ScriptUi();
  final launcher = FakeLauncher();
  final m = model(net: net);
  if (mode.isNotEmpty) {
    m.settings.set('join.mode.arma3', mode);
  }
  final join = JoinController(
    model: m,
    ui: ui,
    launcher: launcher,
    store: MemStore(),
    system: FakeSystem(),
    library: app,
    windows: windows,
  );
  return (join: join, ui: ui, launcher: launcher, net: net, model: m, fs: fs);
}

ListRow _row({int qport = 2303, bool locked = false}) =>
    ListRow(rec('Arma Night', _host, 2302, game: 'Arma 3', map: 'Altis', password: locked), query: Endpoint(_host, qport));

const _cba = Arma3Mod(1, 450814997, 'CBA_A3');
const _ace = Arma3Mod(2, 463939057, 'ace');
const _local = Arma3Mod(0, 0, '@Private');
const _gmDlc = Arma3Mod(3, 1042220, 'Global Mobilization', dlc: true);

void main() {
  test('Smart Join with unset mode skips "How to start" and launches directly when all mods and CDLCs are ready', () async {
    final r = _rig(const [_cba, _gmDlc], withGmDlc: true, withAppManifest: true, sigsOnly: true, mode: '');
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.net.asked, 1);
    expect(r.ui.asked, isEmpty, reason: 'must skip "How to start Arma 3?" and sigs-only overflow must not block');
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    final args = r.launcher.started.single.args;
    expect(args.take(2).toList(), ['-applaunch', '107410']);
    expect(args, contains('-noLauncher'));
    expect(args, contains(r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997;GM'));
    expect(args, contains('-connect=$_host'));
    expect(args, contains('-port=2302'));
    r.join.dispose();
  });

  test('missing mod triggers Pre-Join dialog: Cancel stops, Launcher hands off, Retry re-checks inventory, Join anyway keeps installed', () async {
    final r = _rig(const [_cba, _ace], mode: '');
    final seenPlans = <Arma3ModPlan>[];
    var step = 0;
    r.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      seenPlans.add(plan);
      step++;
      if (step == 1) return const Arma3JoinDecision.cancel();
      if (step == 2) return const Arma3JoinDecision.launcher();
      if (step == 3) {
        // User installs ace while dialog is open, then presses Retry.
        r.fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\463939057');
        r.fs.put(
          r'C:\Steam\steamapps\workshop\appworkshop_107410.acf',
          utf8.encode('''
"AppWorkshop"
{
  "appid" "107410"
  "WorkshopItemsInstalled"
  {
    "450814997" { "manifest" "100" }
    "463939057" { "manifest" "200" }
  }
}
'''),
        );
        return const Arma3JoinDecision.retry();
      }
      return Arma3JoinDecision.direct(plan.joinAnywayModArg);
    };

    // 1. Cancel starts nothing.
    expect((await r.join.connect(_row())).kind, 'cancel');
    expect(r.launcher.started, isEmpty);
    expect(seenPlans.single.missingWorkshop, [_ace]);

    // 2. Open in Arma 3 Launcher hands off without -noLauncher.
    final launcherOut = await r.join.connect(_row());
    expect(launcherOut.kind, 'launcher');
    expect(r.launcher.started.single.args, ['-applaunch', '107410', '-connect=$_host', '-port=2302']);
    r.launcher.started.clear();

    // 3. Retry re-queries and re-checks inventory, then launches directly once ace is present.
    final retryOut = await r.join.connect(_row());
    expect(retryOut.kind, 'steam');
    expect(r.launcher.started.single.args, contains('-noLauncher'));
    expect(
      r.launcher.started.single.args,
      contains(r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997;C:\Steam\steamapps\workshop\content\107410\463939057'),
    );
    r.join.dispose();
  });

  test('mods == null query failure NEVER silently launches vanilla; opens Pre-Join dialog and respects Join anyway / Cancel', () async {
    final r = _rig(null, withSteamExe: false, mode: '');
    Arma3ModPlan? captured;
    r.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      captured = plan;
      return const Arma3JoinDecision.cancel();
    };
    final cancelled = await r.join.connect(_row());
    expect(cancelled.kind, 'cancel');
    expect(captured, isNotNull);
    expect(captured!.queryFailed, isTrue);
    expect(r.launcher.opened, isEmpty);

    r.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async =>
        Arma3JoinDecision.direct(plan.joinAnywayModArg);
    final forced = await r.join.connect(_row());
    expect(forced.kind, 'steam');
    expect(r.launcher.opened.single, startsWith('steam://run/107410//'));
    expect(r.launcher.opened.single, isNot(contains('-mod%3D')));
    r.join.dispose();
  });

  test('cut mod list, outdated ACF mod, and local id=0 mod block auto-direct and emit cut notice on Join anyway', () async {
    const outdatedAcf = '''
"AppWorkshop"
{
  "appid" "107410"
  "WorkshopItemsInstalled"
  {
    "450814997" { "manifest" "100" }
  }
  "WorkshopItemDetails"
  {
    "450814997" { "manifest" "100" "latest_manifest" "200" }
  }
}
''';
    final r = _rig(const [_cba, _local], cut: true, acf: outdatedAcf, mode: '');
    Arma3ModPlan? captured;
    r.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      captured = plan;
      return Arma3JoinDecision.direct(plan.joinAnywayModArg);
    };
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(captured!.modsCut, isTrue);
    expect(captured!.outdatedWorkshop, [_cba]);
    expect(captured!.localMods, [_local]);
    expect(r.model.note, arma3CutModsNotice);
    r.join.dispose();
  });

  test('launcher mode passes -connect/-port for standard qport and omits them with note for non-standard qport', () async {
    final r = _rig(const [_cba], mode: 'launcher');
    final stdOut = await r.join.connect(_row(qport: 2303));
    expect(stdOut.kind, 'launcher');
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    expect(r.launcher.started.single.args, ['-applaunch', '107410', '-connect=$_host', '-port=2302']);
    expect(r.launcher.started.single.args, isNot(contains('-noLauncher')));

    r.launcher.started.clear();
    final weirdOut = await r.join.connect(_row(qport: 2317));
    expect(weirdOut.kind, 'launcher');
    expect(r.launcher.started.single.args, ['-applaunch', '107410']);
    expect(r.model.note, contains('2317'));
    r.join.dispose();
  });

  test('missing ACF marks local Workshop folders unknown and blocks silent auto-direct', () async {
    final r = _rig(const [_cba], omitAcf: true, mode: '');
    Arma3ModPlan? captured;
    r.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      captured = plan;
      return Arma3JoinDecision.direct(plan.joinAnywayModArg);
    };
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(captured, isNotNull);
    expect(captured!.unknownWorkshop, [_cba]);
    expect(captured!.joinAnywayModArg, r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997');
    r.join.dispose();
  });

  test('validates final serialized args (launchOptions + joinAnywayModArg) against Steam URL limit and warns on manual -mod=', () async {
    // 1. Long user launchOptions pushes final steam://run URL over limit when steam.exe is absent
    final longOpts = '-nosplash ${List.generate(60, (i) => '-customArg$i=veryLongOptionValue$i').join(' ')}';
    final rLong = _rig(const [_cba], withSteamExe: false, launchOptions: longOpts, mode: '');
    Arma3ModPlan? longPlan;
    rLong.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      longPlan = plan;
      return const Arma3JoinDecision.cancel();
    };
    expect((await rLong.join.connect(_row())).kind, 'cancel');
    expect(longPlan, isNotNull);
    expect(longPlan!.transportTooLong, isTrue);
    rLong.join.dispose();

    // 2. Long joinAnywayModArg (outdated mods, empty directModArg) also triggers transportTooLong when steam.exe is absent
    final manyOutdated = [for (var i = 0; i < 40; i++) Arma3Mod(i, 600000000 + i, 'OutdatedMod$i')];
    final acfBuf = StringBuffer('"AppWorkshop"\n{\n  "appid" "107410"\n  "WorkshopItemsInstalled"\n  {\n');
    for (final m in manyOutdated) {
      acfBuf.writeln('    "${m.id}" { "manifest" "1" "NeedsUpdate" "1" }');
    }
    acfBuf.writeln('  }\n}');
    final rOutdated = _rig(manyOutdated, withSteamExe: false, acf: acfBuf.toString(), mode: '');
    for (final m in manyOutdated) {
      rOutdated.fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\' '${m.id}');
    }
    Arma3ModPlan? outdatedPlan;
    rOutdated.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      outdatedPlan = plan;
      return const Arma3JoinDecision.cancel();
    };
    expect((await rOutdated.join.connect(_row())).kind, 'cancel');
    expect(outdatedPlan, isNotNull);
    expect(outdatedPlan!.directModArg, isEmpty);
    expect(outdatedPlan!.joinAnywayModArg.length, greaterThan(1500));
    expect(outdatedPlan!.transportTooLong, isTrue);
    rOutdated.join.dispose();

    // 3. Manual -mod= in launchOptions emits notice and is not duplicated in final -applaunch args
    final rManual = _rig(const [_cba], launchOptions: '-nosplash -mod=@MyManualMod', mode: '');
    final out = await rManual.join.connect(_row());
    expect(out.kind, 'steam');
    expect(rManual.model.note, steamManualModReplacedText);
    final modArgs = rManual.launcher.started.single.args.where((a) => a.toLowerCase().startsWith('-mod=')).toList();
    expect(modArgs, [r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997']);
    rManual.join.dispose();
  });

  test('unified SteamModResolver checks all 7 Creator DLC folders inside appInstallDir without steamInstalled(dlcId)', () {
    const expectedCdlcs = <int, (String, String)>{
      1042220: ('GM', 'Global Mobilization'),
      1175380: ('SPE', 'Spearhead 1944'),
      1227700: ('VN', 'S.O.G. Prairie Fire'),
      1294440: ('CSLA', 'CSLA Iron Curtain'),
      1681170: ('WS', 'Western Sahara'),
      2647760: ('RF', 'Reaction Forces'),
      2647830: ('EF', 'Expeditionary Forces'),
    };
    final r = _rig(const [_cba, _gmDlc], withGmDlc: true, withAppManifest: true);
    expect(arma3Have, isNotNull);
    expect(arma3Have!(_cba), isTrue);
    expect(arma3Have!(_gmDlc), isTrue);
    expect(arma3Have!(const Arma3Mod(4, 1294440, 'CSLA Iron Curtain', dlc: true)), isFalse);
    expect(arma3Have!(_local), isFalse);
    for (final kv in expectedCdlcs.entries) {
      final id = kv.key;
      final (folder, name) = kv.value;
      expect(arma3CreatorDlcFolders[id], folder, reason: 'folder for $id');
      expect(arma3CreatorDlcNames[id], name, reason: 'name for $id');
      r.fs.mkdirs('C:\\Steam\\steamapps\\common\\Arma 3\\$folder');
      expect(arma3Have!(Arma3Mod(id, id, name, dlc: true)), isTrue, reason: 'installed CDLC $id -> $folder');
    }
    r.join.dispose();
  });

  test('double-click / superseded join and dispose during 4s live query cancel cleanly without launching or stacking dialogs', () async {
    final c1 = Completer<LiveResult>();
    final c2 = Completer<LiveResult>();
    var calls = 0;
    final fs = MemLibFs();
    fs.writeAtomic(_exe, 'MZ'.codeUnits);
    fs.mkdirs(r'C:\Steam\steamapps');
    fs.writeAtomic(r'C:\Steam\steam.exe', 'MZ'.codeUnits);
    fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\450814997');
    fs.put(r'C:\Steam\steamapps\workshop\appworkshop_107410.acf', utf8.encode(_defaultArmaAcf));
    final lib = Library(fs, '/user')
      ..entries.add(
        LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
          ..title = 'Arma 3'
          ..exePath = _exe
          ..steamAppId = 107410
          ..gameKey = 'arma3',
      );
    final app = AppLibrary(
      catalog,
      lib,
      registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': _steam}),
      fs: fs,
      transport: null,
      nowMs: () => 0,
    );
    final net = _DelayedArmaNet(() {
      calls++;
      return calls == 1 ? c1.future : c2.future;
    });
    final launcher = FakeLauncher();
    final m = model(net: net);
    final join = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      library: app,
      windows: true,
    );
    var dialogOpens = 0;
    join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      dialogOpens++;
      return const Arma3JoinDecision.cancel();
    };

    // Start join 1 (stalls in 4s live query), then trigger join 2 (supersedes join 1).
    final row1 = _row();
    final f1 = join.connect(row1);
    await Future<void>.delayed(Duration.zero);
    final f2 = join.connect(row1);
    await Future<void>.delayed(Duration.zero);

    // Complete join 1 first: it is stale so it MUST cancel and NEVER open a dialog or launch.
    c1.complete(LiveResult()..arma3 = const Arma3Info(3, false, 0, false, false, false, 0, 0, [_cba, _ace]));
    expect((await f1).kind, 'cancel');
    expect(dialogOpens, 0);
    expect(launcher.started, isEmpty);

    // Complete join 2: opens exactly one dialog.
    c2.complete(LiveResult()..arma3 = const Arma3Info(3, false, 0, false, false, false, 0, 0, [_cba, _ace]));
    expect((await f2).kind, 'cancel');
    expect(dialogOpens, 1);
    expect(launcher.started, isEmpty);

    // Dispose during pending live query cancels cleanly without opening dialog or launching.
    final c3 = Completer<LiveResult>();
    net.next = () => c3.future;
    final f3 = join.connect(row1);
    await Future<void>.delayed(Duration.zero);
    join.dispose();
    c3.complete(LiveResult()..arma3 = const Arma3Info(3, false, 0, false, false, false, 0, 0, [_cba]));
    expect((await f3).kind, 'cancel');
    expect(dialogOpens, 1);
    expect(launcher.started, isEmpty);
  });

  test('locked server reserves password room in steam://run preflight and Windows checks 32767-char CreateProcessW limit', () async {
    // Locked server near steam://run 1500-char limit reserves 64-char password room.
    final nearLimitMods = [for (var i = 0; i < 20; i++) Arma3Mod(i, 700000000 + i, 'Mod$i')];
    final acfBuf = StringBuffer('"AppWorkshop"\n{\n  "appid" "107410"\n  "WorkshopItemsInstalled"\n  {\n');
    for (final m in nearLimitMods) {
      acfBuf.writeln('    "${m.id}" { "manifest" "1" }');
    }
    acfBuf.writeln('  }\n}');
    final baseUrlLen = steamRunUrl(107410, [
      '-noLauncher',
      '-useBE',
      '-connect=$_host',
      '-port=2302',
      '-mod=${nearLimitMods.map((m) => 'C:\\Steam\\steamapps\\workshop\\content\\107410\\${m.id}').join(';')}',
    ])!.length;
    final padLen = 1480 - baseUrlLen;
    final padOpt = padLen > 0 ? '-x=${'a' * padLen}' : '';
    final rLocked = _rig(nearLimitMods, withSteamExe: false, acf: acfBuf.toString(), launchOptions: padOpt, mode: '');
    for (final m in nearLimitMods) {
      rLocked.fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\' '${m.id}');
    }
    Arma3ModPlan? lockedPlan;
    rLocked.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      lockedPlan = plan;
      return const Arma3JoinDecision.cancel();
    };
    // Unlocked fits under 1500 chars; locked reserves 64-char password room and triggers transportTooLong.
    expect((await rLocked.join.connect(_row(locked: true), force: true)).kind, 'cancel');
    expect(lockedPlan, isNotNull);
    expect(lockedPlan!.transportTooLong, isTrue);
    expect(lockedPlan!.joinAnywayTooLong, isTrue);
    rLocked.join.dispose();

    // Windows 32,767-char CreateProcessW limit flags transportTooLong + joinAnywayTooLong even with steam.exe present.
    final hugeList = [for (var i = 0; i < 650; i++) Arma3Mod(i, 800000000 + i, 'M$i')];
    final hugeAcf = StringBuffer('"AppWorkshop"\n{\n  "appid" "107410"\n  "WorkshopItemsInstalled"\n  {\n');
    for (final m in hugeList) {
      hugeAcf.writeln('    "${m.id}" { "manifest" "1" }');
    }
    hugeAcf.writeln('  }\n}');
    final rHuge = _rig(hugeList, withSteamExe: true, acf: hugeAcf.toString(), mode: '', windows: true);
    for (final m in hugeList) {
      rHuge.fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\' '${m.id}');
    }
    Arma3ModPlan? hugePlan;
    rHuge.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      hugePlan = plan;
      return const Arma3JoinDecision.cancel();
    };
    expect((await rHuge.join.connect(_row())).kind, 'cancel');
    expect(hugePlan, isNotNull);
    expect(hugePlan!.transportTooLong, isTrue);
    expect(hugePlan!.joinAnywayTooLong, isTrue);
    rHuge.join.dispose();
  });

  test('Linux/Proton Smart Join formats absolute POSIX Workshop paths as Z:\\... in -mod=', () async {
    final fs = MemLibFs();
    fs.writeAtomic('/usr/bin/steam', '#!/bin/sh'.codeUnits);
    fs.writeAtomic('/home/peer/.steam/steam/steamapps/common/Arma 3/arma3_x64.exe', 'MZ'.codeUnits);
    fs.mkdirs('/home/peer/.steam/steam/steamapps/workshop/content/107410/450814997');
    fs.put('/home/peer/.steam/steam/steamapps/workshop/appworkshop_107410.acf', utf8.encode(_defaultArmaAcf));
    final lib = Library(fs, '/user')
      ..entries.add(
        LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
          ..title = 'Arma 3'
          ..exePath = '/home/peer/.steam/steam/steamapps/common/Arma 3/arma3_x64.exe'
          ..steamAppId = 107410
          ..gameKey = 'arma3',
      );
    final app = AppLibrary(
      catalog,
      lib,
      fs: fs,
      home: '/home/peer',
      windows: false,
      transport: null,
      nowMs: () => 0,
    );
    final launcher = FakeLauncher();
    final m = model(net: _ArmaNet(const [_cba]));
    final join = JoinController(
      model: m,
      ui: ScriptUi(),
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      library: app,
      windows: false,
    );
    final out = await join.connect(_row());
    expect(out.kind, 'steam');
    expect(
      launcher.started.single.args,
      contains(r'-mod=Z:\home\peer\.steam\steam\steamapps\workshop\content\107410\450814997'),
    );
    join.dispose();
  });

  testWidgets('Pre-Join Mod Dialog renders issues, caps Workshop opens at 10, and prioritizes Launcher on Windows vs Retry on Linux', (t) async {
    var hostSeq = 0;
    Future<BuildContext> mountHost({bool classic2003 = false}) async {
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      late BuildContext ctx;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classic2003 ? classicSkinThemes['2003 Original']! : RehlswColors.bright,
            metrics: RehlswMetrics.design,
            child: Overlay(
              key: ValueKey<int>(++hostSeq),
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

    final manyMissing = [for (var i = 0; i < 12; i++) Arma3Mod(i, 500000 + i, 'Mod $i')];
    const dlMod = Arma3Mod(99, 999999, 'DownloadingMod');
    final plan = Arma3ModPlan(
      info: Arma3Info(3, true, 0, false, false, false, 0, 0, [...manyMissing, dlMod, _gmDlc, _local]),
      modsCut: true,
      missingWorkshop: manyMissing,
      downloadingWorkshop: const [dlMod],
      missingDlcs: const [_gmDlc],
      localMods: const [_local],
      advisories: const ['Server DLC flag: Frostline'],
      availablePaths: const [r'C:\Steam\steamapps\workshop\content\107410\450814997'],
    );
    const row = JoinRow(host: _host, port: 2302, qport: 2317, game: 'Arma 3', title: 'TacOps Server');

    // Modern skin on Windows
    final ctxWin = await mountHost();
    final opened = <String>[];
    var allowOpen = false;
    final futWin = showArma3ModDialog(
      ctxWin,
      row: row,
      plan: plan,
      nonStandardQport: true,
      windows: true,
      openUrl: (url) {
        if (!allowOpen) return false;
        opened.add(url);
        return true;
      },
    );
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('arma-mods:list')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('arma-mods:qport-note')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('arma-mods:advisory-0')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('join-button:Open Workshop pages')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('join-button:Open in Arma 3 Launcher')), findsOneWidget);
    // Failed openUrl must not advance batch offset and shows error feedback.
    await t.tap(find.byKey(const ValueKey<String>('join-button:Open Workshop pages')));
    await t.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.textContaining('Could not open Steam Workshop pages'), findsOneWidget);
    // Now allow openUrl: Click 1 opens batch 1-10 (500000..500009), skipping downloading item 999999
    allowOpen = true;
    await t.tap(find.byKey(const ValueKey<String>('join-button:Open Workshop pages')));
    await t.pumpAndSettle();
    expect(opened.length, maxWorkshopPagesPerClick);
    expect(opened.first, 'steam://url/CommunityFilePage/500000');
    expect(opened.last, 'steam://url/CommunityFilePage/500009');
    expect(opened, isNot(contains('steam://url/CommunityFilePage/999999')));
    // Click 2 advances batch offset to 11-12 (500010..500011)
    await t.tap(find.byKey(const ValueKey<String>('join-button:Open Workshop pages')));
    await t.pumpAndSettle();
    expect(opened.length, 12);
    expect(opened[10], 'steam://url/CommunityFilePage/500010');
    expect(opened[11], 'steam://url/CommunityFilePage/500011');
    await t.tap(find.byKey(const ValueKey<String>('join-button:Open in Arma 3 Launcher')));
    await t.pumpAndSettle();
    expect((await futWin).action, Arma3JoinAction.launcher);

    // Join anyway button is disabled when joinAnywayTooLong is true.
    final ctxDisabled = await mountHost();
    final tooLongPlan = plan.withTransportTooLong(true, joinAnywayTooLong: true);
    var resolvedTooLong = false;
    final futTooLong = showArma3ModDialog(
      ctxDisabled,
      row: row,
      plan: tooLongPlan,
      nonStandardQport: false,
      windows: true,
    ).then((d) {
      resolvedTooLong = true;
      return d;
    });
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('join-button:Join anyway')));
    await t.pumpAndSettle();
    expect(resolvedTooLong, isFalse, reason: 'Join anyway must be disabled when joinAnywayTooLong is true');
    await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
    await t.pumpAndSettle();
    expect((await futTooLong).action, Arma3JoinAction.cancel);

    // 2003 Original skin on Linux (Retry primary, Launcher deprioritized)
    final ctxOld = await mountHost(classic2003: true);
    final futOld = showArma3ModDialog(
      ctxOld,
      row: row,
      plan: plan,
      nonStandardQport: false,
      windows: false,
      openUrl: (url) {
        opened.add(url);
        return true;
      },
    );
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('arma-mods:list')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Join anyway')));
    await t.pumpAndSettle();
    final dec = await futOld;
    expect(dec.action, Arma3JoinAction.direct);
    expect(dec.modArg, r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997');
  });
}

class _DelayedArmaNet extends FakeNet {
  _DelayedArmaNet(this.next)
      : super(answers: {'$_host:2302': rec('Arma Night', _host, 2302, game: 'Arma 3', map: 'Altis')});
  Future<LiveResult> Function() next;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) => next();
}
