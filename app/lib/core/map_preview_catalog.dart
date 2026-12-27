/// Game catalog metadata and normalization helpers for local map preview providers.
library;

import 'package:rehlsw_core/rehlsw_core.dart' show LibraryEntry, normL4d2MapName;

/// Provider kind used to index and decode local map previews for a game.
enum MapPreviewKind {
  l4d2,
  l4d1,
  cs2,
  csgo,
  tf2,
  dods,
  css,
  gmod,
  pk3,
  iwd,
  bf2,
}

/// Static preview specification for a supported game key.
class MapPreviewSpec {
  const MapPreviewSpec({
    required this.key,
    required this.kind,
    this.steamAppIds = const <int>[],
    this.subdirs = const <String>[],
    this.pk3Prefixes = const <String>['levelshots'],
    this.tryCcSuffix = false,
  });

  final String key;
  final MapPreviewKind kind;
  final List<int> steamAppIds;

  /// Relative subdirectories to search under an install root (highest priority first).
  final List<String> subdirs;

  /// Allowed archive/loose prefixes for `.pk3` games (highest priority first).
  final List<String> pk3Prefixes;

  /// Try `<map>_cc` levelshot fallback (Wolfenstein: Enemy Territory command map shots).
  final bool tryCcSuffix;
}

/// All games supported by the local desktop map preview loader, keyed by catalog game key.
const Map<String, MapPreviewSpec> mapPreviewSpecs = <String, MapPreviewSpec>{
  // Wave 1: Source and Source 2
  'left4dead2': MapPreviewSpec(
    key: 'left4dead2',
    kind: MapPreviewKind.l4d2,
    steamAppIds: <int>[550],
  ),
  'left4dead': MapPreviewSpec(
    key: 'left4dead',
    kind: MapPreviewKind.l4d1,
    steamAppIds: <int>[500],
    subdirs: <String>['left4dead_dlc3', 'left4dead_dlc2', 'left4dead_dlc1', 'left4dead'],
  ),
  'counterstrike2': MapPreviewSpec(
    key: 'counterstrike2',
    kind: MapPreviewKind.cs2,
    steamAppIds: <int>[730],
    subdirs: <String>['game/csgo'],
  ),
  'counterstrike_go': MapPreviewSpec(
    key: 'counterstrike_go',
    kind: MapPreviewKind.csgo,
    steamAppIds: <int>[4465480, 730],
    subdirs: <String>['csgo'],
  ),
  'teamfortress2': MapPreviewSpec(
    key: 'teamfortress2',
    kind: MapPreviewKind.tf2,
    steamAppIds: <int>[440],
    subdirs: <String>['tf'],
  ),
  'dod_source': MapPreviewSpec(
    key: 'dod_source',
    kind: MapPreviewKind.dods,
    steamAppIds: <int>[300],
    subdirs: <String>['dod'],
  ),
  'cs_source': MapPreviewSpec(
    key: 'cs_source',
    kind: MapPreviewKind.css,
    steamAppIds: <int>[240],
    subdirs: <String>['cstrike'],
  ),
  'garrysmod': MapPreviewSpec(
    key: 'garrysmod',
    kind: MapPreviewKind.gmod,
    steamAppIds: <int>[4000],
    subdirs: <String>['garrysmod'],
  ),

  // Wave 2: id Tech 3 .pk3 levelshots
  'quakelive': MapPreviewSpec(
    key: 'quakelive',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[282440],
    subdirs: <String>['baseq3'],
  ),
  'quake3': MapPreviewSpec(
    key: 'quake3',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[2200],
    subdirs: <String>['missionpack', 'baseq3'],
  ),
  'rtcw': MapPreviewSpec(
    key: 'rtcw',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[9010],
    subdirs: <String>['main'],
  ),
  'wolfenstein_et': MapPreviewSpec(
    key: 'wolfenstein_et',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[1873030],
    subdirs: <String>['etmain'],
    tryCcSuffix: true,
  ),
  'jediknight2': MapPreviewSpec(
    key: 'jediknight2',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[6030],
    subdirs: <String>['GameData/base', 'base'],
  ),
  'jediacademy': MapPreviewSpec(
    key: 'jediacademy',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[6020],
    subdirs: <String>['GameData/base', 'base'],
  ),
  'openarena': MapPreviewSpec(
    key: 'openarena',
    kind: MapPreviewKind.pk3,
    subdirs: <String>['baseoa'],
  ),
  'urbanterror': MapPreviewSpec(
    key: 'urbanterror',
    kind: MapPreviewKind.pk3,
    subdirs: <String>['q3ut4'],
  ),
  'warfork': MapPreviewSpec(
    key: 'warfork',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[671610],
    subdirs: <String>['Warfork.app/Contents/Resources/basewf', 'basewf'],
    pk3Prefixes: <String>['levelshots', 'maps'],
  ),
  'warsow': MapPreviewSpec(
    key: 'warsow',
    kind: MapPreviewKind.pk3,
    subdirs: <String>['basewsw'],
    pk3Prefixes: <String>['levelshots', 'maps'],
  ),
  'xonotic': MapPreviewSpec(
    key: 'xonotic',
    kind: MapPreviewKind.pk3,
    subdirs: <String>['data'],
    pk3Prefixes: <String>['maps', 'levelshots'],
  ),
  'callofduty': MapPreviewSpec(
    key: 'callofduty',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[2620],
    subdirs: <String>['main'],
  ),
  'callofduty_uo': MapPreviewSpec(
    key: 'callofduty_uo',
    kind: MapPreviewKind.pk3,
    steamAppIds: <int>[2640],
    subdirs: <String>['uo', 'main'],
  ),

  // Wave 2 optional: Call of Duty 2 / 4 (.iwd / .iwi)
  'callofduty2': MapPreviewSpec(
    key: 'callofduty2',
    kind: MapPreviewKind.iwd,
    steamAppIds: <int>[2630],
    subdirs: <String>['main'],
  ),
  'callofduty4': MapPreviewSpec(
    key: 'callofduty4',
    kind: MapPreviewKind.iwd,
    steamAppIds: <int>[7940],
    subdirs: <String>['main'],
  ),

  // Wave 2 optional: Battlefield 2 / 2142
  'battlefield2': MapPreviewSpec(
    key: 'battlefield2',
    kind: MapPreviewKind.bf2,
    subdirs: <String>['mods/bf2'],
  ),
  'battlefield2142': MapPreviewSpec(
    key: 'battlefield2142',
    kind: MapPreviewKind.bf2,
    subdirs: <String>['mods/bf2142'],
  ),
};

const Map<String, String> _gameNameAliases = <String, String>{
  'left 4 dead 2': 'left4dead2',
  'l4d2': 'left4dead2',
  'left 4 dead': 'left4dead',
  'l4d': 'left4dead',
  'counter-strike 2': 'counterstrike2',
  'cs2': 'counterstrike2',
  'counter-strike: global offensive': 'counterstrike_go',
  'csgo': 'counterstrike_go',
  'cs:go': 'counterstrike_go',
  'team fortress 2': 'teamfortress2',
  'tf2': 'teamfortress2',
  'day of defeat: source': 'dod_source',
  'dods': 'dod_source',
  'counter-strike: source': 'cs_source',
  'css': 'cs_source',
  "garry's mod": 'garrysmod',
  'gmod': 'garrysmod',
  'quake live': 'quakelive',
  'ql': 'quakelive',
  'quake 3 arena': 'quake3',
  'quake iii arena': 'quake3',
  'q3': 'quake3',
  'q3a': 'quake3',
  'return to castle wolfenstein': 'rtcw',
  'wolfenstein - enemy territory': 'wolfenstein_et',
  'wolfenstein: enemy territory': 'wolfenstein_et',
  'enemy territory': 'wolfenstein_et',
  'et': 'wolfenstein_et',
  'jedi knight 2': 'jediknight2',
  'jedi knight ii': 'jediknight2',
  'jedi knight ii: jedi outcast': 'jediknight2',
  'jk2': 'jediknight2',
  'jedi knight: jedi academy': 'jediacademy',
  'jedi academy': 'jediacademy',
  'jka': 'jediacademy',
  'open arena': 'openarena',
  'urban terror': 'urbanterror',
  'urt': 'urbanterror',
  'call of duty': 'callofduty',
  'cod': 'callofduty',
  'cod1': 'callofduty',
  'call of duty: united offensive': 'callofduty_uo',
  'coduo': 'callofduty_uo',
  'cod:uo': 'callofduty_uo',
  'call of duty 2': 'callofduty2',
  'cod2': 'callofduty2',
  'call of duty 4': 'callofduty4',
  'call of duty 4: modern warfare': 'callofduty4',
  'cod4': 'callofduty4',
  'battlefield 2': 'battlefield2',
  'bf2': 'battlefield2',
  'battlefield 2142': 'battlefield2142',
  'bf2142': 'battlefield2142',
};

/// Resolves a catalog game key, display title, or common short alias to a supported canonical game key, or null.
String? normalizeMapPreviewGameKey(String game) {
  final g = game.trim().toLowerCase();
  if (g.isEmpty) return null;
  if (mapPreviewSpecs.containsKey(g)) return g;
  return _gameNameAliases[g];
}

/// Returns the [MapPreviewSpec] for [game], or null if unsupported.
MapPreviewSpec? mapPreviewSpecFor(String game) {
  final key = normalizeMapPreviewGameKey(game);
  return key == null ? null : mapPreviewSpecs[key];
}

/// Normalizes a server map name to a safe lowercase basename (strips workshop/folder prefixes and `.bsp`).
String normalizePreviewMapName(String map) {
  final norm = normL4d2MapName(map);
  if (norm.isEmpty || norm.contains('..')) return '';
  return norm;
}

String _parentDirOf(String path) {
  var p = path.trim();
  while (p.length > 1 && (p.endsWith('/') || p.endsWith(r'\'))) {
    p = p.substring(0, p.length - 1);
  }
  final slash = p.lastIndexOf('/');
  final bslash = p.lastIndexOf(r'\');
  final cut = slash > bslash ? slash : bslash;
  return cut > 0 ? p.substring(0, cut) : '';
}

/// Extracts candidate install directories from configured [LibraryEntry] items matching [game].
List<String> libraryInstallDirsFor(Iterable<LibraryEntry> entries, String game) {
  final targetKey = normalizeMapPreviewGameKey(game);
  if (targetKey == null) return const <String>[];
  final out = <String>[];
  final seen = <String>{};
  void add(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    final norm = trimmed.replaceAll(r'\', '/').toLowerCase();
    if (seen.add(norm)) out.add(trimmed);
  }

  for (final e in entries) {
    final ek = normalizeMapPreviewGameKey(e.gameKey);
    if (ek != targetKey) continue;
    if (e.workingDirectory.isNotEmpty) {
      add(e.workingDirectory);
    }
    if (e.exePath.isNotEmpty) {
      final parent = _parentDirOf(e.exePath);
      if (parent.isNotEmpty) {
        add(parent);
        final grand = _parentDirOf(parent);
        final lowParent = parent.replaceAll(r'\', '/').toLowerCase();
        if (grand.isNotEmpty &&
            (lowParent.endsWith('/gamedata') ||
                lowParent.endsWith('/bin/win64') ||
                lowParent.endsWith('/bin/win32'))) {
          add(grand);
        }
      }
    }
  }
  return out;
}
