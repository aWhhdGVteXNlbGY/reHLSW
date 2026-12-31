// DayZ modded join and local Workshop install status tests.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

const _host = '198.51.100.20';
const _steam = r'C:\Steam';
const _exe = r'C:\Steam\steamapps\common\DayZ\DayZ_x64.exe';

class _DayzNet extends FakeNet {
  _DayzNet(this.mods, {this.cut = false, this.dlcFlags = 0})
      : super(answers: {'$_host:2302': rec('DayZ Modded EU1', _host, 2302, game: 'DayZ', map: 'chernarusplus')});
  final List<Arma3Mod>? mods;
  final bool cut;
  final int dlcFlags;
  int asked = 0;

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async {
    asked++;
    final r = await super.live(d, host, port, qport);
    final m = mods;
    if (m != null) {
      final info = Arma3Info(2, cut, dlcFlags, false, false, false, 0, 0, m);
      r.arma3 = info;
      r.rules.addAll(arma3Lines(info, have: dayzHave, dayz: true));
    }
    return r;
  }
}

const _defaultDayzAcf = '''
"AppWorkshop"
{
  "appid" "221100"
  "WorkshopItemsInstalled"
  {
    "1559212036" { "manifest" "100" }
  }
  "WorkshopItemDetails"
  {
    "1559212036" { "manifest" "100" "latest_manifest" "100" }
  }
}
''';

({JoinController join, ScriptUi ui, FakeLauncher launcher, _DayzNet net, ServersModel model}) _rig(
  List<Arma3Mod>? mods, {
  bool withSteamExe = true,
  bool cut = false,
  int dlcFlags = 0,
  String mode = 'direct',
}) {
  final fs = MemLibFs();
  fs.writeAtomic(_exe, 'MZ'.codeUnits);
  fs.mkdirs(r'C:\Steam\steamapps');
  if (withSteamExe) {
    fs.writeAtomic(r'C:\Steam\steam.exe', 'MZ'.codeUnits);
  }
  fs.mkdirs(r'C:\Steam\steamapps\workshop\content\221100\1559212036');
  fs.put(r'C:\Steam\steamapps\workshop\appworkshop_221100.acf', utf8.encode(_defaultDayzAcf));
  final lib = Library(fs, '/user')
    ..entries.add(
      LibraryEntry(id: '33333333-3333-4333-8333-333333333333')
        ..title = 'DayZ'
        ..exePath = _exe
        ..steamAppId = 221100
        ..gameKey = 'dayz',
    );
  final app = AppLibrary(
    catalog,
    lib,
    registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': _steam}),
    fs: fs,
    transport: null,
    nowMs: () => 0,
    windows: true,
  );
  final net = _DayzNet(mods, cut: cut, dlcFlags: dlcFlags);
  final ui = ScriptUi();
  final launcher = FakeLauncher();
  final m = model(net: net);
  m.settings.set('join.mode.dayz', mode);
  final join = JoinController(model: m, ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: app, windows: true);
  return (join: join, ui: ui, launcher: launcher, net: net, model: m);
}

ListRow _row() => ListRow(rec('DayZ Modded EU1', _host, 2302, game: 'DayZ', map: 'chernarusplus'), query: const Endpoint(_host, 27016));

const _cf = Arma3Mod(1, 1559212036, 'Community Framework');
const _winter = Arma3Mod(2, 2981609048, 'Winter Chernarus V2');

void main() {
  test('every mod installed: -applaunch 221100 via steam.exe with -nolauncher and -mod=, never bare DayZ_x64.exe', () async {
    final r = _rig(const [_cf]);
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.net.asked, 1);
    expect(r.ui.asked.where((a) => a.contains('Mods missing')), isEmpty);
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    final args = r.launcher.started.single.args;
    expect(args.take(2).toList(), ['-applaunch', '221100']);
    expect(args, contains('-nolauncher'));
    expect(args, contains(r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036'));
    expect(args, contains('-connect=$_host'));
    expect(args, contains('-port=2302'));
    r.join.dispose();
  });

  test('missing DayZ mod: invokes mod check; Cancel starts nothing, Join anyway passes installed mods', () async {
    final r = _rig(const [_cf, _winter]);
    r.ui.answer = 'Cancel';
    await r.join.connect(_row());
    expect(r.ui.asked.single, startsWith('ask: Mods required ('));
    expect(r.launcher.started, isEmpty);
    r.ui
      ..asked.clear()
      ..answer = 'Join anyway';
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    final args = r.launcher.started.single.args.join(' ');
    expect(args, contains(r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036'));
    expect(args, isNot(contains('2981609048')));
    r.join.dispose();
  });

  test('no mod block in answer: asks instead of silently launching vanilla; Join anyway falls back to steam://run when steam.exe absent', () async {
    final r = _rig(null, withSteamExe: false);
    r.ui.answer = 'Cancel';
    expect((await r.join.connect(_row())).kind, 'cancel');
    expect(r.ui.asked.single, startsWith('ask: Could not check server mods ('));
    expect(r.launcher.opened, isEmpty);

    r.ui.answer = 'Join anyway';
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.launcher.started, isEmpty);
    expect(r.launcher.opened.single, startsWith('steam://run/221100//'));
    expect(r.launcher.opened.single, isNot(contains('-mod%3D')));
    r.join.dispose();
  });

  test('cut mod list prompts and sets status notice after Join anyway', () async {
    final r = _rig(const [_cf], cut: true);
    r.ui.answer = 'Join anyway';
    final out = await r.join.connect(_row());
    expect(out.kind, 'steam');
    expect(r.model.note, arma3CutModsNotice);
    r.join.dispose();
  });

  test('launcher mode passes -connect and -port without -nolauncher via steam.exe -applaunch 221100', () async {
    final r = _rig(const [_cf], mode: 'launcher');
    final out = await r.join.connect(_row());
    expect(out.kind, 'launcher');
    expect(r.launcher.started.single.file, r'C:\Steam\steam.exe');
    expect(r.launcher.started.single.args, ['-applaunch', '221100', '-connect=$_host', '-port=2302']);
    expect(r.launcher.started.single.args, isNot(contains('-nolauncher')));
    r.join.dispose();
  });

  test('DayZ DLC flags do not block direct join when mods are ready, forward advisory notice, and appear when dialog opens', () async {
    final rDirect = _rig(const [_cf], dlcFlags: 0x06);
    final out = await rDirect.join.connect(_row());
    expect(out.kind, 'steam');
    expect(rDirect.ui.asked, isEmpty);
    expect(rDirect.model.note, 'Server DLC flag: Frostline, Badlands');
    rDirect.join.dispose();

    final rDialog = _rig(const [_cf, _winter], dlcFlags: 0x06);
    Arma3ModPlan? captured;
    rDialog.join.armaModDialog = (row, plan, {required nonStandardQport, required windows}) async {
      captured = plan;
      return const Arma3JoinDecision.cancel();
    };
    expect((await rDialog.join.connect(_row())).kind, 'cancel');
    expect(captured, isNotNull);
    expect(captured!.advisories, ['Server DLC flag: Frostline, Badlands']);
    rDialog.join.dispose();
  });

  test('JoinController wires dayzHave so Details Cvars shows installed vs missing and restores on dispose', () async {
    expect(dayzHave, isNull);
    final r = _rig(const [_cf, _winter]);
    expect(dayzHave, isNotNull);
    final live = await r.net.live(catalog.byKey('dayz')!, _host, 2302, 27016);
    expect(live.rule('mod 0'), '2 required, 1 missing');
    expect(live.rule('mod 1 (installed)'), 'Community Framework');
    expect(live.rule('mod 2 (missing)'), 'Winter Chernarus V2');
    r.join.dispose();
    expect(dayzHave, isNull);
  });
}
