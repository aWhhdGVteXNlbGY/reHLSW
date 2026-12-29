/// Steam on this computer (08-library G11 to G13): its folder, the libraries, installed apps, start URLs. Read only.
library;

import 'dart:convert';

import '../join/start_plan.dart' show steamStartUrl;
import 'library_fs.dart';

/// GoldSrc mod folder -> Steam app (all live in the Half-Life folder).
const Map<String, int> goldSrcApps = {
  'valve': 70, 'cstrike': 10, 'czero': 80, 'czeror': 100, 'dod': 30, 'tfc': 20, 'dmc': 40, 'ricochet': 60, 'gearbox': 50, 'bshift': 130, 'svencoop': 225840,
};

/// The Windows registry, read only (hives HKLM, HKCU, HKCR, 64 and 32 bit views). The real one in io.dart.
abstract class RegistryReader {
  /// A string value; [key] like `HKEY_LOCAL_MACHINE\Software\Valve\Steam`, [view64] false = the 32 bit view. null = none.
  String? value(String key, String name, {bool view64 = true});

  /// The names of the sub keys (at most [max]).
  List<String> subKeys(String key, {bool view64 = true, int max = 500});
}

/// No registry (Linux, tests).
class NoRegistry implements RegistryReader {
  const NoRegistry();
  @override
  String? value(String key, String name, {bool view64 = true}) => null;
  @override
  List<String> subKeys(String key, {bool view64 = true, int max = 500}) => const [];
}

/// A registry in memory: "KEY|NAME" -> value (both views).
class MapRegistry implements RegistryReader {
  MapRegistry(this.values);
  final Map<String, String> values;
  static String _n(String k) => k.toLowerCase();
  @override
  String? value(String key, String name, {bool view64 = true}) {
    for (final kv in values.entries) {
      if (_n(kv.key) == _n('$key|$name')) return kv.value;
    }
    return null;
  }

  @override
  List<String> subKeys(String key, {bool view64 = true, int max = 500}) {
    final p = '${_n(key)}\\';
    final s = <String>{};
    for (final k in values.keys) {
      final kk = _n(k.split('|').first);
      if (kk.startsWith(p)) s.add(k.split('|').first.substring(p.length).split(r'\').first);
    }
    return s.take(max).toList();
  }
}

class SteamApp {
  const SteamApp(this.id, this.name, this.dir);
  final int id;
  final String name, dir;
}

/// Local Steam Workshop state of one item.
enum WorkshopItemState { ready, outdated, downloading, unknown, missing }

/// Local Steam Workshop status and normalized folder path of one item.
class WorkshopItemInfo {
  const WorkshopItemInfo(this.id, this.state, {this.path});
  final int id;
  final WorkshopItemState state;
  final String? path;

  bool get isReady => state == WorkshopItemState.ready && path != null && path!.isNotEmpty;
}

/// Single-pass Workshop inventory for one Steam app across all Steam roots and libraries.
class SteamWorkshopInventory {
  const SteamWorkshopInventory(
    this.appId,
    this.items, {
    this.needsDownload = false,
    this.needsUpdate = false,
  });
  final int appId;
  final Map<int, WorkshopItemInfo> items;

  /// Aggregate top-level `NeedsDownload` flag from `appworkshop_<appId>.acf` (distinct from per-item state).
  final bool needsDownload;

  /// Aggregate top-level `NeedsUpdate` flag from `appworkshop_<appId>.acf` (distinct from per-item state).
  final bool needsUpdate;

  WorkshopItemInfo lookup(int id) => items[id] ?? WorkshopItemInfo(id, WorkshopItemState.missing);

  String? pathOf(int id) {
    final item = items[id];
    return item != null && item.isReady ? item.path : null;
  }
}

/// `steam://rungameid/N`, with options `steam://run/N//OPTIONS/` ("-game FOLDER" left out when the app names the mod)
/// (G13); the one encoder of the planned start (07 J10d).
String steamGameUrl(int id, [String options = '']) => steamStartUrl(id, options);

/// A field of an app manifest or vdf ("" when missing).
String acfField(String acf, String key) =>
    RegExp('"${RegExp.escape(key)}"\\s+"([^"]*)"', caseSensitive: false).firstMatch(acf)?.group(1) ?? '';

class SteamLibrary {
  SteamLibrary(this.fs, {this.registry = const NoRegistry(), this.home = '', this.windows = true});
  final LibFs fs;
  final RegistryReader registry;
  final String home;
  final bool windows;

  /// All distinct existing Steam root folders on this computer.
  List<String> roots() {
    final c = <String>[];
    if (windows) {
      final p = registry.value(r'HKEY_CURRENT_USER\Software\Valve\Steam', 'SteamPath');
      if (p != null) c.add(p);
      for (final v64 in [false, true]) {
        final q = registry.value(r'HKEY_LOCAL_MACHINE\SOFTWARE\Valve\Steam', 'InstallPath', view64: v64);
        if (q != null) c.add(q);
      }
    } else if (home.isNotEmpty) {
      c.addAll([
        pjoin(home, '.steam/steam'),
        pjoin(home, '.steam/debian-installation'),
        pjoin(home, '.local/share/Steam'),
        pjoin(home, '.var/app/com.valvesoftware.Steam/.local/share/Steam'),
        pjoin(home, 'snap/steam/common/.local/share/Steam'),
      ]);
    }
    final out = <String>[];
    final seen = <String>{};
    for (final x in c) {
      if (x.trim().isEmpty) continue;
      if (!fs.dirExists(pjoin(x, 'steamapps'))) continue;
      if (seen.add(_pathKey(x))) out.add(x);
    }
    return out;
  }

  /// The Steam folder (G11): registry SteamPath, InstallPath; on Linux ~/.steam/steam, debian-installation, ~/.local/share/Steam, Flatpak, Snap.
  String? root() {
    final all = roots();
    return all.isEmpty ? null : all.first;
  }

  /// The Steam client binary (`steam.exe` on Windows, `steam.sh` / `steam` on Linux); null when not found.
  String? steamExecutable() {
    final r = root();
    if (windows) {
      final regExe = registry.value(r'HKEY_CURRENT_USER\Software\Valve\Steam', 'SteamExe');
      if (regExe != null && regExe.isNotEmpty) {
        final norm = regExe.replaceAll('/', r'\');
        if (fs.exists(norm)) return norm;
        if (fs.exists(regExe)) return regExe;
      }
      if (r != null) {
        final p = pjoin(r, 'steam.exe');
        if (fs.exists(p)) return p;
      }
      return null;
    }
    final normRoot = r?.replaceAll(r'\', '/');
    final sandboxed = normRoot != null && (normRoot.contains('/.var/app/') || normRoot.contains('/snap/steam/'));
    for (final candidate in <String>[
      '/usr/bin/steam',
      '/usr/local/bin/steam',
      '/bin/steam',
      '/snap/bin/steam',
      if (r != null && !sandboxed) pjoin(r, 'steam.sh'),
      if (r != null && !sandboxed) pjoin(r, 'steam'),
    ]) {
      if (fs.exists(candidate)) return candidate;
    }
    return null;
  }

  /// Resolves a relative executable path (e.g. `CoDMP.exe` or `ShareThePain/System/Postal2MP.exe`) inside a Steam
  /// app's install directory, checking direct path, case-insensitive segments, and common subdirectories for bare names.
  String? appExecutable(SteamApp app, String relExe) {
    final clean = relExe.trim().replaceAll(r'\', '/');
    if (clean.isEmpty || clean.contains('..') || clean.startsWith('/')) return null;
    final segs = clean.split('/').where((s) => s.isNotEmpty).toList();
    if (segs.isEmpty) return null;

    String? resolveFrom(String baseDir, List<String> parts) {
      var cur = baseDir;
      for (final s in parts) {
        cur = pjoin(cur, s);
      }
      if (fs.exists(cur)) return cur;
      var dir = baseDir;
      for (var i = 0; i < parts.length; i++) {
        final want = parts[i].toLowerCase();
        final isLast = i == parts.length - 1;
        final items = isLast ? fs.files(dir) : fs.dirs(dir);
        final hit = items.where((c) => c.toLowerCase() == want).firstOrNull;
        if (hit == null) return null;
        dir = pjoin(dir, hit);
      }
      return fs.exists(dir) ? dir : null;
    }

    final direct = resolveFrom(app.dir, segs);
    if (direct != null) return direct;
    if (segs.length == 1) {
      for (final sub in const <List<String>>[
        ['GameData'],
        ['System'],
        ['Main'],
        ['Binaries'],
        ['Binaries', 'Win32'],
        ['Binaries', 'Win64'],
      ]) {
        final hit = resolveFrom(app.dir, [...sub, segs.single]);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  /// Every steamapps folder: Steam's own and each existing "path" of libraryfolders.vdf (under 1 MB, one spelling per folder).
  List<String> libraries(String root) {
    final res = [pjoin(root, 'steamapps')];
    final seen = <String>{_pathKey(res.first)};
    final b = fs.read(pjoin(pjoin(root, 'steamapps'), 'libraryfolders.vdf'), max: 1000000 - 1);
    if (b == null) return res;
    for (final m in RegExp(r'"path"\s+"([^"]+)"').allMatches(utf8.decode(b, allowMalformed: true)).take(64)) {
      final raw = windows ? m.group(1)!.replaceAll(r'\\', r'\') : m.group(1)!.replaceAll(r'\\', '/');
      final p = pjoin(raw, 'steamapps');
      if (fs.dirExists(p) && seen.add(_pathKey(p))) res.add(p);
    }
    return res;
  }

  /// The apps that are completely installed (StateFlags bit 4), manifests under 200 KB, installdir a plain name (G12).
  List<SteamApp> installed() => installedSteps().whereType<SteamApp>().toList();

  /// [installed] one manifest at a time, null after a manifest that is no app, so a caller can give the event loop back (08 G12a).
  Iterable<SteamApp?> installedSteps() sync* {
    final libs = _allSteamApps();
    if (libs.isEmpty) return;
    var n = 0;
    final manifest = RegExp(r'^appmanifest_\d+\.acf$', caseSensitive: false);
    for (final lib in libs) {
      yield null;
      for (final f in fs.files(lib)) {
        if (!manifest.hasMatch(f)) continue;
        final b = fs.read(pjoin(lib, f), max: 200000);
        if (b == null) {
          yield null;
          continue;
        }
        final t = utf8.decode(b, allowMalformed: true);
        final id = int.tryParse(acfField(t, 'appid')), fl = int.tryParse(acfField(t, 'StateFlags'));
        if (id == null || fl == null || fl & 4 == 0) {
          yield null;
          continue;
        }
        final dir = acfField(t, 'installdir');
        if (dir.isEmpty || dir.contains('/') || dir.contains(r'\') || dir.contains('..')) {
          yield null;
          continue;
        }
        yield SteamApp(id, acfField(t, 'name'), pjoin(pjoin(lib, 'common'), dir));
        if (++n >= 2000) return;
      }
    }
  }

  /// The install folder of a completely installed Steam app (StateFlags bit 4), or null when not found.
  /// Enumerates all distinct Steam roots; when [verifyDir] is true, requires the resolved install directory to exist.
  String? appInstallDir(int appId, {bool verifyDir = false}) {
    if (appId <= 0) return null;
    final seenLibs = <String>{};
    for (final r in roots()) {
      for (final lib in libraries(r)) {
        if (!seenLibs.add(_pathKey(lib))) continue;
        final b = fs.read(pjoin(lib, 'appmanifest_$appId.acf'), max: 200000);
        if (b == null) continue;
        final t = utf8.decode(b, allowMalformed: true);
        final fl = int.tryParse(acfField(t, 'StateFlags'));
        if (fl == null || fl & 4 == 0) continue;
        final dir = acfField(t, 'installdir');
        if (dir.isEmpty || dir.contains('/') || dir.contains(r'\') || dir.contains('..')) continue;
        final full = pjoin(pjoin(lib, 'common'), dir);
        if (verifyDir && !fs.dirExists(full)) continue;
        return full;
      }
    }
    return null;
  }

  /// Path deduplication key: case-insensitive on Windows, case-preserving on Linux/POSIX.
  String _pathKey(String path) => windows ? pnorm(path) : _normSep(path);

  String _normSep(String path) {
    if (path.isEmpty) return '';
    if (windows) {
      final unc = path.startsWith(r'\\') || path.startsWith('//');
      var s = path.replaceAll('/', r'\').replaceAll(RegExp(r'\\+'), r'\');
      if (unc && !s.startsWith(r'\\')) s = '\\$s';
      while (s.length > 3 && s.endsWith(r'\')) {
        s = s.substring(0, s.length - 1);
      }
      return s;
    }
    var s = path.replaceAll(r'\', '/').replaceAll(RegExp('/+'), '/');
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  String _joinClean(String base, List<String> parts) {
    final sep = windows ? r'\' : '/';
    var cur = _normSep(base);
    for (final part in parts) {
      if (part.isEmpty) continue;
      final cleanPart = part.replaceAll('/', sep).replaceAll(r'\', sep);
      cur = cur.isEmpty ? cleanPart : (cur.endsWith(sep) ? '$cur$cleanPart' : '$cur$sep$cleanPart');
    }
    return _normSep(cur);
  }

  /// All distinct `steamapps` folders across all Steam roots and their `libraryfolders.vdf` entries.
  List<String> _allSteamApps() {
    final out = <String>[];
    final seen = <String>{};
    for (final r in roots()) {
      for (final lib in libraries(r)) {
        if (seen.add(_pathKey(lib))) out.add(lib);
      }
    }
    return out;
  }

  /// All distinct `steamapps` folders ordered with libraries holding `appmanifest_<appId>.acf` first.
  ({List<String> libs, Set<String> active}) _steamAppsForApp(int appId) {
    final libs = _allSteamApps();
    if (appId <= 0) return (libs: libs, active: const <String>{});
    final installedActive = <String>{};
    final presentActive = <String>{};
    for (final lib in libs) {
      final b = fs.read(pjoin(lib, 'appmanifest_$appId.acf'), max: 200000);
      if (b == null) continue;
      final key = _pathKey(lib);
      presentActive.add(key);
      final t = utf8.decode(b, allowMalformed: true);
      final fl = int.tryParse(acfField(t, 'StateFlags'));
      if (fl != null && (fl & 4) != 0) {
        installedActive.add(key);
      }
    }
    final active = installedActive.isNotEmpty ? installedActive : presentActive;
    if (active.isEmpty || libs.length <= 1) return (libs: libs, active: active);
    final ordered = <String>[
      for (final lib in libs) if (active.contains(_pathKey(lib))) lib,
      for (final lib in libs) if (!active.contains(_pathKey(lib))) lib,
    ];
    return (libs: ordered, active: active);
  }

  /// Single-pass Steam Workshop inventory for [appId] across all Steam roots and libraries.
  /// Prefers the Steam library holding `appmanifest_<appId>.acf`, reads `appworkshop_<appId>.acf` once per library,
  /// and marks folder-only items as [WorkshopItemState.unknown] when the ACF is missing, truncated, or unreadable.
  SteamWorkshopInventory workshopInventory(int appId) {
    if (appId <= 0) return SteamWorkshopInventory(appId, const <int, WorkshopItemInfo>{});
    final items = <int, WorkshopItemInfo>{};
    final fromActive = <int, bool>{};
    int rank(WorkshopItemState s) => switch (s) {
          WorkshopItemState.ready => 4,
          WorkshopItemState.outdated => 3,
          WorkshopItemState.downloading => 2,
          WorkshopItemState.unknown => 1,
          WorkshopItemState.missing => 0,
        };
    void put(WorkshopItemInfo next, {required bool isActive}) {
      final prev = items[next.id];
      final prevActive = fromActive[next.id] ?? false;
      if (prev == null) {
        items[next.id] = next;
        fromActive[next.id] = isActive;
        return;
      }
      if (isActive && !prevActive) {
        items[next.id] = next;
        fromActive[next.id] = true;
        return;
      }
      if (!isActive && prevActive) return;
      if (rank(next.state) > rank(prev.state)) {
        items[next.id] = next;
      }
    }

    const maxAcfBytes = 4 * 1024 * 1024;
    final (:libs, :active) = _steamAppsForApp(appId);
    var anyNeedsDownload = false;
    var anyNeedsUpdate = false;
    for (final lib in libs) {
      final isActive = active.contains(_pathKey(lib));
      final contentDir = _joinClean(lib, ['workshop', 'content', '$appId']);
      final acfPath = _joinClean(lib, ['workshop', 'appworkshop_$appId.acf']);
      final raw = fs.read(acfPath, max: maxAcfBytes);
      Map<String, Object>? acf;
      if (raw != null && raw.isNotEmpty) {
        final parsed = _parseVdf(utf8.decode(raw, allowMalformed: true));
        if (parsed.complete) {
          final inner = parsed.map['appworkshop'];
          if (inner is Map<String, Object>) {
            acf = inner;
          } else if (parsed.map.containsKey('workshopitemsinstalled') || parsed.map.containsKey('workshopitemdetails')) {
            acf = parsed.map;
          }
        }
      }
      final installedSec = acf?['workshopitemsinstalled'];
      final detailsSec = acf?['workshopitemdetails'];
      final hasAcfSections = installedSec is Map<String, Object> || detailsSec is Map<String, Object>;
      if (hasAcfSections) {
        final installedMap = installedSec is Map<String, Object> ? installedSec : const <String, Object>{};
        final detailsMap = detailsSec is Map<String, Object> ? detailsSec : const <String, Object>{};
        final topNeedsDownload = acf?['needsdownload'] == '1';
        final topNeedsUpdate = acf?['needsupdate'] == '1';
        if (isActive || active.isEmpty) {
          if (topNeedsDownload) anyNeedsDownload = true;
          if (topNeedsUpdate) anyNeedsUpdate = true;
        }
        final seenIds = <int>{};
        final classifiedInLib = <int>{};

        for (final kv in installedMap.entries) {
          final id = int.tryParse(kv.key);
          if (id == null || id <= 0) continue;
          seenIds.add(id);
          final inst = kv.value is Map<String, Object> ? kv.value as Map<String, Object> : const <String, Object>{};
          final detObj = detailsMap[kv.key];
          final det = detObj is Map<String, Object> ? detObj : const <String, Object>{};
          final dir = _joinClean(contentDir, ['$id']);
          final dirOk = fs.dirExists(dir);
          final itemDownloading = det['needsdownload'] == '1' ||
              inst['needsdownload'] == '1' ||
              det['downloading'] == '1' ||
              inst['downloading'] == '1';
          final needsUpdate = det['needsupdate'] == '1' || inst['needsupdate'] == '1';
          final instManifest = inst['manifest'] is String ? (inst['manifest']! as String).trim() : '';
          final detManifest = det['manifest'] is String ? (det['manifest']! as String).trim() : '';
          final latestManifest = det['latest_manifest'] is String ? (det['latest_manifest']! as String).trim() : '';
          final manifest = instManifest.isNotEmpty ? instManifest : detManifest;
          final latestDiff = latestManifest.isNotEmpty &&
              latestManifest != '0' &&
              ((manifest.isNotEmpty && manifest != latestManifest) ||
                  (detManifest.isNotEmpty && detManifest != latestManifest));
          final detailDiff = instManifest.isNotEmpty &&
              instManifest != '0' &&
              detManifest.isNotEmpty &&
              detManifest != '0' &&
              instManifest != detManifest;
          final manifestDiff = latestDiff || detailDiff;

          if (itemDownloading) {
            put(WorkshopItemInfo(id, WorkshopItemState.downloading), isActive: isActive);
            classifiedInLib.add(id);
          } else if (!dirOk) {
            put(WorkshopItemInfo(id, WorkshopItemState.missing), isActive: isActive);
            classifiedInLib.add(id);
          } else if (needsUpdate || manifestDiff) {
            put(WorkshopItemInfo(id, WorkshopItemState.outdated, path: dir), isActive: isActive);
            classifiedInLib.add(id);
          } else {
            put(WorkshopItemInfo(id, WorkshopItemState.ready, path: dir), isActive: isActive);
            classifiedInLib.add(id);
          }
        }

        for (final kv in detailsMap.entries) {
          final id = int.tryParse(kv.key);
          if (id == null || id <= 0 || seenIds.contains(id)) continue;
          final det = kv.value is Map<String, Object> ? kv.value as Map<String, Object> : const <String, Object>{};
          final dir = _joinClean(contentDir, ['$id']);
          final dirOk = fs.dirExists(dir);
          final itemDownloading = det['needsdownload'] == '1' || det['downloading'] == '1';
          final needsUpdate = det['needsupdate'] == '1';
          final detManifest = det['manifest'] is String ? (det['manifest']! as String).trim() : '';
          final latestManifest = det['latest_manifest'] is String ? (det['latest_manifest']! as String).trim() : '';
          final manifestDiff = latestManifest.isNotEmpty &&
              latestManifest != '0' &&
              detManifest.isNotEmpty &&
              detManifest != latestManifest;
          if (itemDownloading || (detManifest.isEmpty && latestManifest.isNotEmpty && latestManifest != '0')) {
            put(WorkshopItemInfo(id, WorkshopItemState.downloading), isActive: isActive);
            classifiedInLib.add(id);
          } else if (needsUpdate || manifestDiff) {
            put(
              WorkshopItemInfo(id, dirOk ? WorkshopItemState.outdated : WorkshopItemState.missing, path: dirOk ? dir : null),
              isActive: isActive,
            );
            classifiedInLib.add(id);
          }
        }

        if (fs.dirExists(contentDir)) {
          for (final name in fs.dirs(contentDir)) {
            final id = int.tryParse(name);
            if (id == null || id <= 0 || classifiedInLib.contains(id)) continue;
            final dir = _joinClean(contentDir, [name]);
            if (fs.dirExists(dir)) {
              put(WorkshopItemInfo(id, WorkshopItemState.unknown, path: dir), isActive: isActive);
            }
          }
        }
      } else if (fs.dirExists(contentDir)) {
        for (final name in fs.dirs(contentDir)) {
          final id = int.tryParse(name);
          if (id == null || id <= 0) continue;
          final dir = _joinClean(contentDir, [name]);
          if (fs.dirExists(dir)) {
            put(WorkshopItemInfo(id, WorkshopItemState.unknown, path: dir), isActive: isActive);
          }
        }
      }
    }
    return SteamWorkshopInventory(
      appId,
      items,
      needsDownload: anyNeedsDownload,
      needsUpdate: anyNeedsUpdate,
    );
  }

  /// A workshop item folder across all Steam roots and libraries, with normalized separators; null when not there.
  String? workshopItem(int appId, int id) {
    if (appId <= 0 || id <= 0) return null;
    for (final lib in _steamAppsForApp(appId).libs) {
      final p = _joinClean(lib, ['workshop', 'content', '$appId', '$id']);
      if (fs.dirExists(p)) return p;
    }
    return null;
  }
}

/// Bounded Valve KeyValues (VDF/ACF) parser returning nested lowercase-keyed maps, string values,
/// and [complete] = false when truncated, malformed, or capped by [maxEntries].
({Map<String, Object> map, bool complete}) _parseVdf(String text, {int maxDepth = 6, int maxEntries = 20000}) {
  var pos = 0;
  var entries = 0;
  var complete = true;
  final len = text.length;

  void skipWs() {
    while (pos < len) {
      final c = text.codeUnitAt(pos);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        pos++;
      } else if (c == 0x2F && pos + 1 < len && text.codeUnitAt(pos + 1) == 0x2F) {
        pos += 2;
        while (pos < len && text.codeUnitAt(pos) != 0x0A) {
          pos++;
        }
      } else {
        break;
      }
    }
  }

  String? readToken() {
    skipWs();
    if (pos >= len) return null;
    final c = text.codeUnitAt(pos);
    if (c == 0x7B || c == 0x7D) {
      pos++;
      return String.fromCharCode(c);
    }
    if (c == 0x22) {
      pos++;
      final sb = StringBuffer();
      while (pos < len) {
        final ch = text.codeUnitAt(pos++);
        if (ch == 0x22) return sb.toString();
        if (ch == 0x5C) {
          if (pos >= len) {
            complete = false;
            return null;
          }
          final esc = text.codeUnitAt(pos++);
          sb.writeCharCode(switch (esc) { 0x6E => 0x0A, 0x74 => 0x09, _ => esc });
        } else {
          sb.writeCharCode(ch);
        }
      }
      complete = false;
      return null;
    }
    final start = pos;
    while (pos < len) {
      final ch = text.codeUnitAt(pos);
      if (ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D || ch == 0x7B || ch == 0x7D || ch == 0x22) {
        break;
      }
      pos++;
    }
    return text.substring(start, pos);
  }

  Map<String, Object> parseObject(int depth) {
    final map = <String, Object>{};
    while (entries < maxEntries) {
      final key = readToken();
      if (key == null) {
        if (depth > 0) complete = false;
        return map;
      }
      if (key == '}') {
        if (depth == 0) complete = false;
        return map;
      }
      if (key == '{') {
        complete = false;
        return map;
      }
      final val = readToken();
      if (val == null || val == '}') {
        complete = false;
        return map;
      }
      entries++;
      if (val == '{') {
        if (depth >= maxDepth) {
          // Skip nested block beyond max depth.
          var nest = 1;
          while (nest > 0) {
            final t = readToken();
            if (t == null) {
              complete = false;
              break;
            }
            if (t == '{') nest++;
            if (t == '}') nest--;
          }
        } else {
          map[key.toLowerCase()] = parseObject(depth + 1);
        }
      } else {
        map[key.toLowerCase()] = val;
      }
    }
    if (readToken() != null) complete = false;
    return map;
  }

  final map = parseObject(0);
  return (map: map, complete: complete);
}
