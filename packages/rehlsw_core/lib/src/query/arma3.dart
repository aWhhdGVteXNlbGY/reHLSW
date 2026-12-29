/// Arma 3 and DayZ required mods (02 rule 26): the rules answer (A2S_RULES) holds a binary block cut into
/// chunks; a chunk's name is two bytes (number, count), its value a piece of the block with 1, 0 and 255 escaped as
/// 01 01, 01 02 and 01 03. Arma 3 version 3: version, flags byte (bit 0 mods overflow, bit 1 sigs overflow,
/// bit 2 Apex/Tanoa, bit 3 Contact/Enoch), 2 bytes DLC flags, difficulty byte, crosshair byte, a 4 byte hash per
/// set DLC flag, then the mods: count, per mod hash (4), a byte (low 4 bits the id length, 0x10 a creator DLC),
/// the id (little endian), the name length, the name. DayZ version 2 omits the 2 difficulty/crosshair bytes.
/// Bounded: 64 KiB block, 512 mods, names 256.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/text.dart';
import '../library/library_steam.dart' show WorkshopItemInfo, WorkshopItemState;

class Arma3Mod {
  const Arma3Mod(this.hash, this.id, this.name, {this.dlc = false});
  final int hash;

  /// The Workshop id, or the Steam app id of a creator DLC (0 for private/local mods).
  final int id;
  final String name;
  final bool dlc;

  /// True for local or private mods without a Steam Workshop id.
  bool get isLocal => !dlc && id <= 0;
}

class Arma3Info {
  const Arma3Info(
    this.version,
    this.cut,
    this.dlcFlags,
    this.thirdPerson,
    this.advancedFlight,
    this.crosshair,
    this.aiLevel,
    this.difficulty,
    this.mods, {
    this.overflowFlags = 0,
    bool? modsOverflow,
    this.sigsOverflow = false,
    this.apexRequired = false,
    this.contactRequired = false,
    this.strictParsed = true,
  }) : modsOverflow = modsOverflow ?? cut;

  final int version, dlcFlags, aiLevel, difficulty, overflowFlags;
  final bool cut, modsOverflow, sigsOverflow, apexRequired, contactRequired, strictParsed;
  final bool thirdPerson, advancedFlight, crosshair;
  final List<Arma3Mod> mods;
}

/// Official Arma 3 DLCs: flag, name, Steam app id (0: free or part of another).
const List<(int, String, int)> arma3Dlcs = [
  (0x001, 'Karts', 288520), (0x002, 'Marksmen', 332350), (0x004, 'Helicopters', 304380), (0x008, 'Zeus', 0), //
  (0x010, 'Apex', 395180), (0x020, 'Jets', 601670), (0x040, 'Laws of War', 571710), (0x080, 'Argo', 0), //
  (0x100, 'Tac-Ops', 744950), (0x200, 'Tanks', 798390), (0x400, 'Contact', 1021790), (0x800, 'Livonia', 0), //
  (0x1000, 'Art of War', 1325500),
];

/// Official DayZ DLCs: flag, name, Steam app id.
const List<(int, String, int)> dayzDlcs = [
  (0x001, 'Livonia', 1151700), (0x002, 'Frostline', 2968040), (0x004, 'Badlands', 3816030), (0x008, 'Survivor GameZ', 830660),
];

/// Official Arma 3 Creator DLC Steam AppIDs mapped to their `-mod=` folder names.
const Map<int, String> arma3CreatorDlcFolders = <int, String>{
  1042220: 'GM',
  1175380: 'SPE',
  1227700: 'VN',
  1294440: 'CSLA',
  1681170: 'WS',
  2647760: 'RF',
  2647830: 'EF',
};

/// Official Arma 3 Creator DLC Steam AppIDs mapped to their display names.
const Map<int, String> arma3CreatorDlcNames = <int, String>{
  1042220: 'Global Mobilization',
  1175380: 'Spearhead 1944',
  1227700: 'S.O.G. Prairie Fire',
  1294440: 'CSLA Iron Curtain',
  1681170: 'Western Sahara',
  2647760: 'Reaction Forces',
  2647830: 'Expeditionary Forces',
};

/// Formats a local mod path for Arma 3 / DayZ `-mod=` launch arguments.
/// On Linux/Proton, absolute POSIX paths (`/a/b`) map to Proton's `Z:\a\b` drive.
/// Relative paths (such as Creator DLC folders `GM`, `VN`) stay unchanged.
String formatArmaModPath(String path, {required bool windows}) {
  if (windows || path.isEmpty) return path;
  if (path.startsWith('/')) {
    return 'Z:${path.replaceAll('/', r'\')}';
  }
  return path;
}

/// Whether an Arma 3 mod is on this computer (the app sets it from the Steam Workshop folders); null: not known.
bool? Function(Arma3Mod m)? arma3Have;

/// Whether a DayZ mod is on this computer (the app sets it from the Steam Workshop folders); null: not known.
bool? Function(Arma3Mod m)? dayzHave;

const int _maxBlock = 64 * 1024, _maxMods = 512, _maxModName = 256;

/// Extracts the DayZ player queue length (`lqsN`) from the `A2S_INFO` keywords string, or 0 when absent.
int dayzQueueFromKeywords(String keywords) {
  if (keywords.isEmpty) return 0;
  for (final rawTag in keywords.split(',')) {
    final tag = rawTag.trim();
    if (tag.length > 3 && tag.startsWith('lqs')) {
      final n = int.tryParse(tag.substring(3));
      if (n != null && n > 0) return n.clamp(0, 999);
    }
  }
  return 0;
}

List<int> _unescape(List<int> b) {
  final o = <int>[];
  for (var i = 0; i < b.length; i++) {
    if (b[i] == 1 && i + 1 < b.length) {
      i++;
      o.add(switch (b[i]) { 1 => 1, 2 => 0, 3 => 0xFF, _ => b[i] });
    } else {
      o.add(b[i]);
    }
  }
  return o;
}

/// The block of a whole rules answer (FF FF FF FF 45 ...); null: no rules answer or chunks missing.
Uint8List? arma3Block(Uint8List rules) {
  if (rules.length < 7 || rules[4] != 0x45) return null;
  final parts = <int, List<int>>{};
  var total = 0, q = 7;
  while (q < rules.length && parts.length <= 255) {
    var e = rules.indexOf(0, q);
    if (e < 0) break;
    final name = rules.sublist(q, e);
    q = e + 1;
    e = rules.indexOf(0, q);
    if (e < 0) e = rules.length;
    final val = rules.sublist(q, e);
    q = e + 1;
    if (name.length != 2 || name[0] == 0 || name[1] == 0 || name[0] > name[1]) continue;
    if (name[1] > total) total = name[1];
    parts[name[0]] = _unescape(val);
  }
  if (total == 0 || parts.length != total) return null;
  final out = BytesBuilder(copy: false);
  for (final k in (parts.keys.toList()..sort())) {
    out.add(parts[k]!);
    if (out.length > _maxBlock) return null;
  }
  return out.takeBytes();
}

bool _readable(Uint8List b, int at, int len) {
  for (var i = at; i < at + len; i++) {
    if (b[i] < 0x20 || b[i] == 0x7F) return false;
  }
  return len > 0;
}

List<Arma3Mod>? _modsAt(Uint8List b, int i, {bool dayz = false}) {
  if (i >= b.length) return null;
  final count = b[i];
  if (count > _maxMods) return null;
  final res = <Arma3Mod>[];
  var p = i + 1;
  for (var m = 0; m < count; m++) {
    if (p + 5 > b.length) return null;
    final hash = b[p] | b[p + 1] << 8 | b[p + 2] << 16 | b[p + 3] << 24;
    final idByte = b[p + 4];
    if ((idByte & 0xE0) != 0) return null;
    final idLen = idByte & 0x0F;
    final dlc = !dayz && (idByte & 0x10) != 0;
    if (idLen > 8 || (dlc && idLen == 0) || p + 5 + idLen + 1 > b.length) return null;
    var id = 0;
    for (var k = idLen - 1; k >= 0; k--) {
      id = id * 256 + b[p + 5 + k];
    }
    final nl = b[p + 5 + idLen];
    final ns = p + 6 + idLen;
    if (nl > _maxModName || ns + nl > b.length || (nl == 0 && !dlc) || (nl > 0 && !_readable(b, ns, nl))) return null;
    final name = nl == 0
        ? (arma3CreatorDlcNames[id] ?? 'DLC $id')
        : TextSafe.clean(utf8.decode(b.sublist(ns, ns + nl), allowMalformed: true), _maxModName);
    res.add(Arma3Mod(hash, id, name, dlc: dlc));
    p = ns + nl;
  }
  return res;
}

/// Header and mods of a block. Arma 3 version 3 and DayZ version 2 field by field; otherwise the mods are looked for
/// with [Arma3Info.strictParsed] set to false.
Arma3Info arma3Read(Uint8List b, {bool dayz = false}) {
  if (dayz && b.length >= 4 && b[0] == 2) {
    final flags = b[1];
    final modsOverflow = (flags & 0x01) != 0;
    final sigsOverflow = (flags & 0x02) != 0;
    final dlc = b[2] | b[3] << 8;
    var bits = 0;
    for (var x = dlc; x != 0; x >>= 1) {
      bits += x & 1;
    }
    final mods = _modsAt(b, 4 + 4 * bits, dayz: true);
    if (mods != null) {
      return Arma3Info(
        2,
        modsOverflow,
        dlc,
        false,
        false,
        false,
        0,
        0,
        mods,
        overflowFlags: flags,
        modsOverflow: modsOverflow,
        sigsOverflow: sigsOverflow,
        strictParsed: true,
      );
    }
  }
  if (!dayz && b.length >= 6 && b[0] == 3) {
    final flags = b[1];
    final modsOverflow = (flags & 0x01) != 0;
    final sigsOverflow = (flags & 0x02) != 0;
    final apexRequired = (flags & 0x04) != 0;
    final contactRequired = (flags & 0x08) != 0;
    final dlc = b[2] | b[3] << 8;
    var bits = 0;
    for (var x = dlc; x != 0; x >>= 1) {
      bits += x & 1;
    }
    final mods = _modsAt(b, 6 + 4 * bits);
    if (mods != null) {
      return Arma3Info(
        3,
        modsOverflow,
        dlc,
        (b[4] & 0x80) != 0,
        (b[4] & 0x40) != 0,
        (b[5] & 1) != 0,
        b[4] >> 3 & 7,
        b[4] & 7,
        mods,
        overflowFlags: flags,
        modsOverflow: modsOverflow,
        sigsOverflow: sigsOverflow,
        apexRequired: apexRequired,
        contactRequired: contactRequired,
        strictParsed: true,
      );
    }
  }
  var found = const <Arma3Mod>[];
  for (var i = 0; i < b.length; i++) {
    final m = _modsAt(b, i, dayz: dayz);
    if (m != null && m.isNotEmpty) {
      found = m;
      break;
    }
  }
  return Arma3Info(
    b.isEmpty ? 0 : b[0],
    false,
    0,
    false,
    false,
    false,
    0,
    0,
    found,
    strictParsed: false,
  );
}

/// The readable lines that replace the binary rules (old `Arma3.Lines`): "mod 0" the summary, one line per mod with its
/// state when [have] knows it, the Workshop and DLC ids; version 3 (Arma 3) and version 2 (DayZ) also the DLCs.
List<(String, String)> arma3Lines(Arma3Info info, {bool? Function(Arma3Mod m)? have, bool dayz = false}) {
  final l = <(String, String)>[];
  var missing = 0;
  final mods = info.mods;
  for (var i = 0; i < mods.length; i++) {
    final h = have?.call(mods[i]);
    if (h == false) missing++;
    final state = h == null ? '' : (h ? ' (installed)' : ' (missing)');
    l.add(('${mods[i].dlc ? 'dlc' : 'mod'} ${i + 1}$state', mods[i].name));
  }
  l.insert(0, ('mod 0', mods.isEmpty ? 'none required' : have == null ? '${mods.length} required' : '${mods.length} required, $missing missing'));
  final ws = [for (final m in mods) if (!m.dlc && m.id > 0) m.id];
  final dl = [for (final m in mods) if (m.dlc && m.id > 0) m.id];
  if (ws.isNotEmpty) l.add(('workshop ids', ws.join(' ')));
  if (dl.isNotEmpty) l.add(('dlc app ids', dl.join(' ')));
  if (dayz && info.version == 2) {
    final names = [for (final d in dayzDlcs) if (info.dlcFlags & d.$1 != 0) d.$2];
    l.add(('dlc on server', names.isEmpty ? 'none' : names.join(', ')));
    if (info.modsOverflow) l.add(('note', 'the server cut its list (too long for one packet)'));
  } else if (info.version == 3) {
    final names = [for (final d in arma3Dlcs) if (info.dlcFlags & d.$1 != 0) d.$2];
    l.add(('dlc on server', names.isEmpty ? 'none' : names.join(', ')));
    l.add((
      'settings',
      'difficulty ${info.difficulty}, AI ${info.aiLevel}, 3rd person ${info.thirdPerson ? 'on' : 'off'}, '
          'crosshair ${info.crosshair ? 'on' : 'off'}, adv. flight ${info.advancedFlight ? 'on' : 'off'}',
    ));
    if (info.modsOverflow) l.add(('note', 'the server cut its list (too long for one packet)'));
  }
  return l;
}

/// Status of one required server mod during pre-join evaluation.
enum Arma3ModStatus {
  ready,
  missing,
  outdated,
  downloading,
  unknown,
  missingDlc,
  local,
}

/// Pre-join decision returned by Smart Join / the Pre-Join Mod Dialog.
enum Arma3JoinAction { direct, launcher, retry, cancel }

class Arma3JoinDecision {
  const Arma3JoinDecision.direct([this.modArg = '']) : action = Arma3JoinAction.direct;
  const Arma3JoinDecision.launcher() : action = Arma3JoinAction.launcher, modArg = '';
  const Arma3JoinDecision.retry() : action = Arma3JoinAction.retry, modArg = '';
  const Arma3JoinDecision.cancel() : action = Arma3JoinAction.cancel, modArg = '';

  final Arma3JoinAction action;
  final String modArg;
}

/// Structured result of evaluating an Arma 3 or DayZ server's mod requirements against local Steam inventory.
class Arma3ModPlan {
  const Arma3ModPlan({
    this.info,
    this.queryFailed = false,
    this.parseUncertain = false,
    this.modsCut = false,
    this.transportTooLong = false,
    this.joinAnywayTooLong = false,
    this.readyPaths = const <String>[],
    this.availablePaths = const <String>[],
    this.missingWorkshop = const <Arma3Mod>[],
    this.outdatedWorkshop = const <Arma3Mod>[],
    this.downloadingWorkshop = const <Arma3Mod>[],
    this.unknownWorkshop = const <Arma3Mod>[],
    this.missingDlcs = const <Arma3Mod>[],
    this.localMods = const <Arma3Mod>[],
    this.invalidPathMods = const <Arma3Mod>[],
    this.advisories = const <String>[],
    this.isDayz = false,
    this.windows = true,
  });

  final Arma3Info? info;
  final bool queryFailed;
  final bool parseUncertain;
  final bool modsCut;
  final bool transportTooLong;
  final bool joinAnywayTooLong;
  final bool isDayz;
  final bool windows;

  /// Paths of ready mods and installed Creator DLCs in exact wire order for automatic direct launch.
  final List<String> readyPaths;

  /// Paths of all locally available mods (ready, outdated, unverified, and installed Creator DLCs) in wire order.
  final List<String> availablePaths;

  final List<Arma3Mod> missingWorkshop;
  final List<Arma3Mod> outdatedWorkshop;
  final List<Arma3Mod> downloadingWorkshop;
  final List<Arma3Mod> unknownWorkshop;
  final List<Arma3Mod> missingDlcs;
  final List<Arma3Mod> localMods;
  final List<Arma3Mod> invalidPathMods;

  /// Non-blocking informational advisories (e.g. DayZ DLC flags or replaced manual `-mod=` option).
  final List<String> advisories;

  int get totalRequired => info?.mods.length ?? 0;

  bool get hasInvalidModPath => invalidPathMods.isNotEmpty;

  bool get hasIssues =>
      queryFailed ||
      parseUncertain ||
      modsCut ||
      transportTooLong ||
      invalidPathMods.isNotEmpty ||
      missingWorkshop.isNotEmpty ||
      outdatedWorkshop.isNotEmpty ||
      downloadingWorkshop.isNotEmpty ||
      unknownWorkshop.isNotEmpty ||
      missingDlcs.isNotEmpty ||
      localMods.isNotEmpty;

  bool get canAutoDirect => !hasIssues;

  /// `-mod=...` argument for automatic direct launch.
  String get directModArg =>
      readyPaths.isEmpty ? '' : '-mod=${readyPaths.map((p) => formatArmaModPath(p, windows: windows)).join(';')}';

  /// `-mod=...` argument for "Join anyway".
  String get joinAnywayModArg =>
      availablePaths.isEmpty ? '' : '-mod=${availablePaths.map((p) => formatArmaModPath(p, windows: windows)).join(';')}';

  /// Steam Workshop PublishedFileIDs that are missing locally and need subscription.
  List<int> get workshopIdsToOpen => <int>[
        for (final m in missingWorkshop) if (m.id > 0) m.id,
      ];

  Arma3ModPlan withTransportTooLong(bool value, {bool? joinAnywayTooLong}) => Arma3ModPlan(
        info: info,
        queryFailed: queryFailed,
        parseUncertain: parseUncertain,
        modsCut: modsCut,
        transportTooLong: value,
        joinAnywayTooLong: joinAnywayTooLong ?? this.joinAnywayTooLong,
        readyPaths: readyPaths,
        availablePaths: availablePaths,
        missingWorkshop: missingWorkshop,
        outdatedWorkshop: outdatedWorkshop,
        downloadingWorkshop: downloadingWorkshop,
        unknownWorkshop: unknownWorkshop,
        missingDlcs: missingDlcs,
        localMods: localMods,
        invalidPathMods: invalidPathMods,
        advisories: advisories,
        isDayz: isDayz,
        windows: windows,
      );

  Arma3ModPlan withAdvisory(String note) => Arma3ModPlan(
        info: info,
        queryFailed: queryFailed,
        parseUncertain: parseUncertain,
        modsCut: modsCut,
        transportTooLong: transportTooLong,
        joinAnywayTooLong: joinAnywayTooLong,
        readyPaths: readyPaths,
        availablePaths: availablePaths,
        missingWorkshop: missingWorkshop,
        outdatedWorkshop: outdatedWorkshop,
        downloadingWorkshop: downloadingWorkshop,
        unknownWorkshop: unknownWorkshop,
        missingDlcs: missingDlcs,
        localMods: localMods,
        invalidPathMods: invalidPathMods,
        advisories: <String>[...advisories, note],
        isDayz: isDayz,
        windows: windows,
      );
}

/// Advisory shown when a local mod folder path contains `;`, which cannot be safely passed in `-mod=`.
const String arma3InvalidModPathText =
    'Some mod folder paths contain ";" and cannot be passed in -mod=. Open the launcher instead.';

/// Evaluates an Arma 3 or DayZ server's [info] against a batch [workshopLookup] and optional [dlcFolder] check.
/// Preserves exact wire mod order, query failure (`info == null`), and uncertain heuristic parses (`!info.strictParsed`).
Arma3ModPlan evaluateArma3Mods(
  Arma3Info? info, {
  required WorkshopItemInfo Function(int id) workshopLookup,
  String? Function(int appId)? dlcFolder,
  bool isDayz = false,
  bool windows = true,
}) {
  if (info == null) {
    return Arma3ModPlan(queryFailed: true, isDayz: isDayz, windows: windows);
  }
  final readyPaths = <String>[];
  final availablePaths = <String>[];
  final missingWorkshop = <Arma3Mod>[];
  final outdatedWorkshop = <Arma3Mod>[];
  final downloadingWorkshop = <Arma3Mod>[];
  final unknownWorkshop = <Arma3Mod>[];
  final missingDlcs = <Arma3Mod>[];
  final localMods = <Arma3Mod>[];
  final invalidPathMods = <Arma3Mod>[];
  for (final m in info.mods) {
    if (m.dlc) {
      final dir = isDayz ? null : dlcFolder?.call(m.id);
      if (dir != null && dir.isNotEmpty) {
        if (formatArmaModPath(dir, windows: windows).contains(';')) {
          invalidPathMods.add(m);
        } else {
          readyPaths.add(dir);
          availablePaths.add(dir);
        }
      } else {
        missingDlcs.add(m);
      }
    } else if (m.isLocal) {
      localMods.add(m);
    } else {
      final item = workshopLookup(m.id);
      switch (item.state) {
        case WorkshopItemState.ready:
          if (item.path != null && item.path!.isNotEmpty) {
            if (formatArmaModPath(item.path!, windows: windows).contains(';')) {
              invalidPathMods.add(m);
            } else {
              readyPaths.add(item.path!);
              availablePaths.add(item.path!);
            }
          } else {
            missingWorkshop.add(m);
          }
        case WorkshopItemState.outdated:
          outdatedWorkshop.add(m);
          if (item.path != null && item.path!.isNotEmpty) {
            if (formatArmaModPath(item.path!, windows: windows).contains(';')) {
              invalidPathMods.add(m);
            } else {
              availablePaths.add(item.path!);
            }
          }
        case WorkshopItemState.downloading:
          downloadingWorkshop.add(m);
        case WorkshopItemState.unknown:
          unknownWorkshop.add(m);
          if (item.path != null && item.path!.isNotEmpty) {
            if (formatArmaModPath(item.path!, windows: windows).contains(';')) {
              invalidPathMods.add(m);
            } else {
              availablePaths.add(item.path!);
            }
          }
        case WorkshopItemState.missing:
          missingWorkshop.add(m);
      }
    }
  }
  final advisories = <String>[];
  if (invalidPathMods.isNotEmpty) {
    advisories.add(arma3InvalidModPathText);
  }
  if (isDayz && info.dlcFlags != 0) {
    final dlcNames = <String>[
      if ((info.dlcFlags & 0x02) != 0) 'Frostline',
      if ((info.dlcFlags & 0x04) != 0) 'Badlands',
    ];
    if (dlcNames.isNotEmpty) {
      advisories.add('Server DLC flag: ${dlcNames.join(', ')}');
    }
  }
  return Arma3ModPlan(
    info: info,
    parseUncertain: !info.strictParsed,
    modsCut: info.modsOverflow,
    readyPaths: readyPaths,
    availablePaths: availablePaths,
    missingWorkshop: missingWorkshop,
    outdatedWorkshop: outdatedWorkshop,
    downloadingWorkshop: downloadingWorkshop,
    unknownWorkshop: unknownWorkshop,
    missingDlcs: missingDlcs,
    localMods: localMods,
    invalidPathMods: invalidPathMods,
    advisories: advisories,
    isDayz: isDayz,
    windows: windows,
  );
}

/// Status notice when an Arma 3 or DayZ server truncated its A2S_RULES mod list.
const String arma3CutModsNotice =
    'This server cut its mod list (too long for one query packet). Some required mods may be missing.';

/// Join (07 J7b): `-mod=` with the Workshop folders and installed Creator DLCs of
/// the server's required mods; when mods or creator DLCs are missing, the question "Mods missing" (Join anyway, Cancel).
/// '' = nothing to add, null = Cancel.
Future<String?> arma3JoinArg(
  List<Arma3Mod>? mods, {
  required String? Function(int id) folder,
  required bool Function(int app) owned,
  required Future<String> Function(String title, String text, List<String> buttons) ask,
  String? Function(int app)? dlcFolder,
  bool cut = false,
  bool windows = true,
  String missingTail = 'Without them the mission will not load.',
  void Function(String text)? onNotice,
}) async {
  if (cut) onNotice?.call(arma3CutModsNotice);
  if (mods == null || mods.isEmpty) return '';
  final paths = <String>[];
  final missing = <Arma3Mod>[];
  for (final m in mods) {
    if (m.dlc) {
      final dir = dlcFolder?.call(m.id) ?? (owned(m.id) ? arma3CreatorDlcFolders[m.id] : null);
      if (dir != null && dir.isNotEmpty) {
        final formatted = formatArmaModPath(dir, windows: windows);
        if (!formatted.contains(';')) {
          paths.add(formatted);
        } else {
          missing.add(m);
        }
      } else {
        missing.add(m);
      }
    } else {
      final p = m.id > 0 ? folder(m.id) : null;
      if (p != null && p.isNotEmpty) {
        final formatted = formatArmaModPath(p, windows: windows);
        if (!formatted.contains(';')) {
          paths.add(formatted);
        } else {
          missing.add(m);
        }
      } else {
        missing.add(m);
      }
    }
  }
  final arg = paths.isEmpty ? '' : '-mod=${paths.join(';')}';
  if (missing.isEmpty) return arg;
  final names = missing.take(4).map((m) => m.name).join(', ') + (missing.length > 4 ? ', ...' : '');
  final b = await ask('Mods missing',
      '${missing.length} of ${mods.length} mods of this server are not installed: $names. $missingTail',
      const ['Join anyway', 'Cancel']);
  return b == 'Join anyway' ? arg : null;
}
