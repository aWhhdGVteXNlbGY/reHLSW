/// Left 4 Dead 2 campaign/chapter metadata, mode extraction, VTF lookup, and official Valve server matching.
library;

import '../masters/lists.dart' show unmap, v4Bytes;
import 'hll.dart';

/// Official Left 4 Dead 2 campaign chapter entry.
class L4d2MapInfo {
  const L4d2MapInfo({
    required this.map,
    required this.campaign,
    required this.chapter,
    required this.total,
    required this.chapterTitle,
    required this.vtfName,
    required this.campaignId,
  });

  final String map;
  final String campaign;
  final int chapter;
  final int total;
  final String chapterTitle;
  final String vtfName;
  final String campaignId;

  /// Compact user-facing campaign + chapter label (e.g. `Dark Carnival 1/5`).
  String get label => '$campaign $chapter/$total';
}

/// All 14 official Left 4 Dead 2 campaigns (57 chapter BSPs `c1m1_hotel`..`c14m2_lighthouse`).
const Map<String, L4d2MapInfo> l4d2OfficialMaps = <String, L4d2MapInfo>{
  // C1: Dead Center (4)
  'c1m1_hotel': L4d2MapInfo(
    map: 'c1m1_hotel',
    campaign: 'Dead Center',
    chapter: 1,
    total: 4,
    chapterTitle: 'Hotel',
    vtfName: 'c1m1_hotel',
    campaignId: 'c1',
  ),
  'c1m2_streets': L4d2MapInfo(
    map: 'c1m2_streets',
    campaign: 'Dead Center',
    chapter: 2,
    total: 4,
    chapterTitle: 'Streets',
    vtfName: 'c1m2_streets',
    campaignId: 'c1',
  ),
  'c1m3_mall': L4d2MapInfo(
    map: 'c1m3_mall',
    campaign: 'Dead Center',
    chapter: 3,
    total: 4,
    chapterTitle: 'Mall',
    vtfName: 'c1m3_mall',
    campaignId: 'c1',
  ),
  'c1m4_atrium': L4d2MapInfo(
    map: 'c1m4_atrium',
    campaign: 'Dead Center',
    chapter: 4,
    total: 4,
    chapterTitle: 'Atrium',
    vtfName: 'c1m4_atrium',
    campaignId: 'c1',
  ),

  // C2: Dark Carnival (5)
  'c2m1_highway': L4d2MapInfo(
    map: 'c2m1_highway',
    campaign: 'Dark Carnival',
    chapter: 1,
    total: 5,
    chapterTitle: 'Highway',
    vtfName: 'c2m1_highway',
    campaignId: 'c2',
  ),
  'c2m2_fairgrounds': L4d2MapInfo(
    map: 'c2m2_fairgrounds',
    campaign: 'Dark Carnival',
    chapter: 2,
    total: 5,
    chapterTitle: 'Fairground',
    vtfName: 'c2m2_fairgrounds',
    campaignId: 'c2',
  ),
  'c2m3_coaster': L4d2MapInfo(
    map: 'c2m3_coaster',
    campaign: 'Dark Carnival',
    chapter: 3,
    total: 5,
    chapterTitle: 'Coaster',
    vtfName: 'c2m3_coaster',
    campaignId: 'c2',
  ),
  'c2m4_barns': L4d2MapInfo(
    map: 'c2m4_barns',
    campaign: 'Dark Carnival',
    chapter: 4,
    total: 5,
    chapterTitle: 'Barns',
    vtfName: 'c2m4_barns',
    campaignId: 'c2',
  ),
  'c2m5_concert': L4d2MapInfo(
    map: 'c2m5_concert',
    campaign: 'Dark Carnival',
    chapter: 5,
    total: 5,
    chapterTitle: 'Concert',
    vtfName: 'c2m5_concert',
    campaignId: 'c2',
  ),

  // C3: Swamp Fever (4)
  'c3m1_plankcountry': L4d2MapInfo(
    map: 'c3m1_plankcountry',
    campaign: 'Swamp Fever',
    chapter: 1,
    total: 4,
    chapterTitle: 'Plank Country',
    vtfName: 'c3m1_plankcountry',
    campaignId: 'c3',
  ),
  'c3m2_swamp': L4d2MapInfo(
    map: 'c3m2_swamp',
    campaign: 'Swamp Fever',
    chapter: 2,
    total: 4,
    chapterTitle: 'Swamp',
    vtfName: 'c3m2_swamp',
    campaignId: 'c3',
  ),
  'c3m3_shantytown': L4d2MapInfo(
    map: 'c3m3_shantytown',
    campaign: 'Swamp Fever',
    chapter: 3,
    total: 4,
    chapterTitle: 'Shanty Town',
    vtfName: 'c3m3_shantytown',
    campaignId: 'c3',
  ),
  'c3m4_plantation': L4d2MapInfo(
    map: 'c3m4_plantation',
    campaign: 'Swamp Fever',
    chapter: 4,
    total: 4,
    chapterTitle: 'Plantation',
    vtfName: 'c3m4_plantation',
    campaignId: 'c3',
  ),

  // C4: Hard Rain (5)
  'c4m1_milltown_a': L4d2MapInfo(
    map: 'c4m1_milltown_a',
    campaign: 'Hard Rain',
    chapter: 1,
    total: 5,
    chapterTitle: 'Milltown',
    vtfName: 'c4m1_milltown_a',
    campaignId: 'c4',
  ),
  'c4m2_sugarmill_a': L4d2MapInfo(
    map: 'c4m2_sugarmill_a',
    campaign: 'Hard Rain',
    chapter: 2,
    total: 5,
    chapterTitle: 'Sugar Mill',
    vtfName: 'c4m2_sugarmill_a',
    campaignId: 'c4',
  ),
  'c4m3_sugarmill_b': L4d2MapInfo(
    map: 'c4m3_sugarmill_b',
    campaign: 'Hard Rain',
    chapter: 3,
    total: 5,
    chapterTitle: 'Mill Escape',
    vtfName: 'c4m3_sugarmill_b',
    campaignId: 'c4',
  ),
  'c4m4_milltown_b': L4d2MapInfo(
    map: 'c4m4_milltown_b',
    campaign: 'Hard Rain',
    chapter: 4,
    total: 5,
    chapterTitle: 'Return to Town',
    vtfName: 'c4m4_milltown_b',
    campaignId: 'c4',
  ),
  'c4m5_milltown_escape': L4d2MapInfo(
    map: 'c4m5_milltown_escape',
    campaign: 'Hard Rain',
    chapter: 5,
    total: 5,
    chapterTitle: 'Town Escape',
    vtfName: 'c4m5_milltown_escape',
    campaignId: 'c4',
  ),

  // C5: The Parish (5)
  'c5m1_waterfront': L4d2MapInfo(
    map: 'c5m1_waterfront',
    campaign: 'The Parish',
    chapter: 1,
    total: 5,
    chapterTitle: 'Waterfront',
    vtfName: 'c5m1_waterfront',
    campaignId: 'c5',
  ),
  'c5m2_park': L4d2MapInfo(
    map: 'c5m2_park',
    campaign: 'The Parish',
    chapter: 2,
    total: 5,
    chapterTitle: 'Park',
    vtfName: 'c5m2_park',
    campaignId: 'c5',
  ),
  'c5m3_cemetery': L4d2MapInfo(
    map: 'c5m3_cemetery',
    campaign: 'The Parish',
    chapter: 3,
    total: 5,
    chapterTitle: 'Cemetery',
    vtfName: 'c5m3_cemetery',
    campaignId: 'c5',
  ),
  'c5m4_quarter': L4d2MapInfo(
    map: 'c5m4_quarter',
    campaign: 'The Parish',
    chapter: 4,
    total: 5,
    chapterTitle: 'Quarter',
    vtfName: 'c5m4_quarter',
    campaignId: 'c5',
  ),
  'c5m5_bridge': L4d2MapInfo(
    map: 'c5m5_bridge',
    campaign: 'The Parish',
    chapter: 5,
    total: 5,
    chapterTitle: 'Bridge',
    vtfName: 'c5m5_bridge',
    campaignId: 'c5',
  ),

  // C6: The Passing (3)
  'c6m1_riverbank': L4d2MapInfo(
    map: 'c6m1_riverbank',
    campaign: 'The Passing',
    chapter: 1,
    total: 3,
    chapterTitle: 'Riverbank',
    vtfName: 'c6m1_riverbank',
    campaignId: 'c6',
  ),
  'c6m2_bedlam': L4d2MapInfo(
    map: 'c6m2_bedlam',
    campaign: 'The Passing',
    chapter: 2,
    total: 3,
    chapterTitle: 'Underground',
    vtfName: 'c6m2_bedlam',
    campaignId: 'c6',
  ),
  'c6m3_port': L4d2MapInfo(
    map: 'c6m3_port',
    campaign: 'The Passing',
    chapter: 3,
    total: 3,
    chapterTitle: 'Port',
    vtfName: 'c6m3_port',
    campaignId: 'c6',
  ),

  // C7: The Sacrifice (3) - VTF names use l4d_river01..03
  'c7m1_docks': L4d2MapInfo(
    map: 'c7m1_docks',
    campaign: 'The Sacrifice',
    chapter: 1,
    total: 3,
    chapterTitle: 'Docks',
    vtfName: 'l4d_river01_docks',
    campaignId: 'c7',
  ),
  'c7m2_barge': L4d2MapInfo(
    map: 'c7m2_barge',
    campaign: 'The Sacrifice',
    chapter: 2,
    total: 3,
    chapterTitle: 'Barge',
    vtfName: 'l4d_river02_barge',
    campaignId: 'c7',
  ),
  'c7m3_port': L4d2MapInfo(
    map: 'c7m3_port',
    campaign: 'The Sacrifice',
    chapter: 3,
    total: 3,
    chapterTitle: 'Port',
    vtfName: 'l4d_river03_port',
    campaignId: 'c7',
  ),

  // C8: No Mercy (5) - VTF names use l4d_hospital01..05
  'c8m1_apartment': L4d2MapInfo(
    map: 'c8m1_apartment',
    campaign: 'No Mercy',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Apartments',
    vtfName: 'l4d_hospital01_apartment',
    campaignId: 'c8',
  ),
  'c8m2_subway': L4d2MapInfo(
    map: 'c8m2_subway',
    campaign: 'No Mercy',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Subway',
    vtfName: 'l4d_hospital02_subway',
    campaignId: 'c8',
  ),
  'c8m3_sewers': L4d2MapInfo(
    map: 'c8m3_sewers',
    campaign: 'No Mercy',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Sewer',
    vtfName: 'l4d_hospital03_sewers',
    campaignId: 'c8',
  ),
  'c8m4_interior': L4d2MapInfo(
    map: 'c8m4_interior',
    campaign: 'No Mercy',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Hospital',
    vtfName: 'l4d_hospital04_interior',
    campaignId: 'c8',
  ),
  'c8m5_rooftop': L4d2MapInfo(
    map: 'c8m5_rooftop',
    campaign: 'No Mercy',
    chapter: 5,
    total: 5,
    chapterTitle: 'Rooftop Finale',
    vtfName: 'l4d_hospital05_rooftop',
    campaignId: 'c8',
  ),

  // C9: Crash Course (2)
  'c9m1_alleys': L4d2MapInfo(
    map: 'c9m1_alleys',
    campaign: 'Crash Course',
    chapter: 1,
    total: 2,
    chapterTitle: 'The Alleys',
    vtfName: 'c9m1_alleys',
    campaignId: 'c9',
  ),
  'c9m2_lots': L4d2MapInfo(
    map: 'c9m2_lots',
    campaign: 'Crash Course',
    chapter: 2,
    total: 2,
    chapterTitle: 'The Truck Depot Finale',
    vtfName: 'c9m2_lots',
    campaignId: 'c9',
  ),

  // C10: Death Toll (5)
  'c10m1_caves': L4d2MapInfo(
    map: 'c10m1_caves',
    campaign: 'Death Toll',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Turnpike',
    vtfName: 'c10m1_caves',
    campaignId: 'c10',
  ),
  'c10m2_drainage': L4d2MapInfo(
    map: 'c10m2_drainage',
    campaign: 'Death Toll',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Drains',
    vtfName: 'c10m2_drainage',
    campaignId: 'c10',
  ),
  'c10m3_ranchhouse': L4d2MapInfo(
    map: 'c10m3_ranchhouse',
    campaign: 'Death Toll',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Church',
    vtfName: 'c10m3_ranchhouse',
    campaignId: 'c10',
  ),
  'c10m4_mainstreet': L4d2MapInfo(
    map: 'c10m4_mainstreet',
    campaign: 'Death Toll',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Town',
    vtfName: 'c10m4_mainstreet',
    campaignId: 'c10',
  ),
  'c10m5_houseboat': L4d2MapInfo(
    map: 'c10m5_houseboat',
    campaign: 'Death Toll',
    chapter: 5,
    total: 5,
    chapterTitle: 'Boathouse Finale',
    vtfName: 'c10m5_houseboat',
    campaignId: 'c10',
  ),

  // C11: Dead Air (5)
  'c11m1_greenhouse': L4d2MapInfo(
    map: 'c11m1_greenhouse',
    campaign: 'Dead Air',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Greenhouse',
    vtfName: 'c11m1_greenhouse',
    campaignId: 'c11',
  ),
  'c11m2_offices': L4d2MapInfo(
    map: 'c11m2_offices',
    campaign: 'Dead Air',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Crane',
    vtfName: 'c11m2_offices',
    campaignId: 'c11',
  ),
  'c11m3_garage': L4d2MapInfo(
    map: 'c11m3_garage',
    campaign: 'Dead Air',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Construction Site',
    vtfName: 'c11m3_garage',
    campaignId: 'c11',
  ),
  'c11m4_terminal': L4d2MapInfo(
    map: 'c11m4_terminal',
    campaign: 'Dead Air',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Terminal',
    vtfName: 'c11m4_terminal',
    campaignId: 'c11',
  ),
  'c11m5_runway': L4d2MapInfo(
    map: 'c11m5_runway',
    campaign: 'Dead Air',
    chapter: 5,
    total: 5,
    chapterTitle: 'Runway Finale',
    vtfName: 'c11m5_runway',
    campaignId: 'c11',
  ),

  // C12: Blood Harvest (5)
  'c12m1_hilltop': L4d2MapInfo(
    map: 'c12m1_hilltop',
    campaign: 'Blood Harvest',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Woods',
    vtfName: 'c12m1_hilltop',
    campaignId: 'c12',
  ),
  'c12m2_traintunnel': L4d2MapInfo(
    map: 'c12m2_traintunnel',
    campaign: 'Blood Harvest',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Tunnel',
    vtfName: 'c12m2_traintunnel',
    campaignId: 'c12',
  ),
  'c12m3_bridge': L4d2MapInfo(
    map: 'c12m3_bridge',
    campaign: 'Blood Harvest',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Bridge',
    vtfName: 'c12m3_bridge',
    campaignId: 'c12',
  ),
  'c12m4_barn': L4d2MapInfo(
    map: 'c12m4_barn',
    campaign: 'Blood Harvest',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Train Station',
    vtfName: 'c12m4_barn',
    campaignId: 'c12',
  ),
  'c12m5_cornfield': L4d2MapInfo(
    map: 'c12m5_cornfield',
    campaign: 'Blood Harvest',
    chapter: 5,
    total: 5,
    chapterTitle: 'Farmhouse Finale',
    vtfName: 'c12m5_cornfield',
    campaignId: 'c12',
  ),

  // C13: Cold Stream (4)
  'c13m1_alpinecreek': L4d2MapInfo(
    map: 'c13m1_alpinecreek',
    campaign: 'Cold Stream',
    chapter: 1,
    total: 4,
    chapterTitle: 'Alpine Creek',
    vtfName: 'c13m1_alpinecreek',
    campaignId: 'c13',
  ),
  'c13m2_southpinestream': L4d2MapInfo(
    map: 'c13m2_southpinestream',
    campaign: 'Cold Stream',
    chapter: 2,
    total: 4,
    chapterTitle: 'South Pine Stream',
    vtfName: 'c13m2_southpinestream',
    campaignId: 'c13',
  ),
  'c13m3_memorialbridge': L4d2MapInfo(
    map: 'c13m3_memorialbridge',
    campaign: 'Cold Stream',
    chapter: 3,
    total: 4,
    chapterTitle: 'Memorial Bridge',
    vtfName: 'c13m3_memorialbridge',
    campaignId: 'c13',
  ),
  'c13m4_cutthroatcreek': L4d2MapInfo(
    map: 'c13m4_cutthroatcreek',
    campaign: 'Cold Stream',
    chapter: 4,
    total: 4,
    chapterTitle: 'Cut-throat Creek',
    vtfName: 'c13m4_cutthroatcreek',
    campaignId: 'c13',
  ),

  // C14: The Last Stand (2)
  'c14m1_junkyard': L4d2MapInfo(
    map: 'c14m1_junkyard',
    campaign: 'The Last Stand',
    chapter: 1,
    total: 2,
    chapterTitle: 'The Junkyard',
    vtfName: 'c14m1_junkyard',
    campaignId: 'c14',
  ),
  'c14m2_lighthouse': L4d2MapInfo(
    map: 'c14m2_lighthouse',
    campaign: 'The Last Stand',
    chapter: 2,
    total: 2,
    chapterTitle: 'Lighthouse Finale',
    vtfName: 'c14m2_lighthouse',
    campaignId: 'c14',
  ),
};

final RegExp _l4d2MutationTokenRx = RegExp(r'^(?:team)?(?:mutation|community)\d+$');

/// True when [game] names Left 4 Dead 2 (display title or game key).
bool isL4d2GameName(String game) {
  final g = game.trim().toLowerCase();
  return g == 'left 4 dead 2' || g == 'left4dead2';
}

/// True when a server belongs to Left 4 Dead 2 by game name/key, gamedir [folder], or Steam [appId] (550).
bool isL4d2Server({String game = '', String folder = '', int appId = 0}) {
  if (appId == 550) return true;
  if (game.isNotEmpty && isL4d2GameName(game)) return true;
  return folder.trim().toLowerCase() == 'left4dead2';
}

/// Normalizes an L4D2 map string (strips directory prefix, `.bsp` extension, trims and lowercases).
String normL4d2MapName(String map) {
  var s = map.trim().toLowerCase();
  if (s.isEmpty) return '';
  final slash = s.lastIndexOf('/');
  final bslash = s.lastIndexOf('\\');
  final cut = slash > bslash ? slash : bslash;
  if (cut >= 0) s = s.substring(cut + 1);
  if (s.endsWith('.bsp')) s = s.substring(0, s.length - 4);
  return s;
}

/// Official Left 4 Dead 2 chapter metadata for [map], or null for custom/non-campaign maps.
L4d2MapInfo? l4d2MapInfo(String map) {
  final key = normL4d2MapName(map);
  if (key.isEmpty) return null;
  return l4d2OfficialMaps[key];
}

/// User-facing campaign + chapter label (e.g. `Dark Carnival 1/5`), or null if unknown.
String? l4d2MapLabel(String map) => l4d2MapInfo(map)?.label;

/// Display map name for list columns: human-readable labels for L4D2 and Hell Let Loose, raw [map] otherwise.
String displayMapName(String game, String map) {
  if (map.isEmpty) return map;
  if (isL4d2GameName(game)) return l4d2MapLabel(map) ?? map;
  if (isHllGameName(game)) return hllMapLabel(map) ?? map;
  return map;
}

/// Detail view map name: readable label with raw code for L4D2 and Hell Let Loose, raw [map] otherwise.
String detailMapName(String game, String map) {
  if (map.isEmpty) return map;
  if (isL4d2GameName(game)) {
    final label = l4d2MapLabel(map);
    return label == null ? map : '$label ($map)';
  }
  if (isHllGameName(game)) return hllDetailMapName(map);
  return map;
}

/// Ordered candidate VTF basenames (under `materials/vgui/maps/*.vtf`, without `.vtf`) for an L4D2 [map].
/// Official maps try exact chapter VTF -> raw map VTF -> official campaign fallback (`c1`..`c14`).
/// Non-official/custom maps try exact map VTF -> `addon` (never inheriting official campaign artwork).
List<String> l4d2VtfCandidates(String map) {
  final raw = normL4d2MapName(map);
  if (raw.isEmpty) return const <String>[];
  final out = <String>[];
  void add(String name) {
    if (name.isNotEmpty && !out.contains(name)) out.add(name);
  }

  final info = l4d2OfficialMaps[raw];
  if (info != null) {
    add(info.vtfName);
    add(raw);
    add(info.campaignId);
    return out;
  }
  add(raw);
  add('addon');
  return out;
}

(int, String) _resolveL4d2ModeToken(String token) {
  return switch (token) {
    'teammutation12' => (11, 'Team Realism Versus'),
    'mutation12' => (10, 'Realism Versus'),
    'teaml4d1vs' => (10, 'Team L4D1 Versus'),
    'l4d1coop' => (9, 'L4D1 Coop'),
    'l4d1vs' => (9, 'L4D1 Versus'),
    'tankrun' => (9, 'Tank Run'),
    'rocketdude' => (9, 'RocketDude'),
    'holdout' => (9, 'Holdout'),
    'dash' => (9, 'Dash'),
    'shootzones' => (9, 'Shoot Zones'),
    'teamversus' => (8, 'Team Versus'),
    'teamscavenge' => (8, 'Team Scavenge'),
    'realism' => (6, 'Realism'),
    'versus' => (5, 'Versus'),
    'scavenge' => (5, 'Scavenge'),
    'survival' => (5, 'Survival'),
    'coop' => (4, 'Coop'),
    _ => _l4d2MutationTokenRx.hasMatch(token) ? (7, 'Mutation') : (0, ''),
  };
}

/// Canonical Left 4 Dead 2 mode label for either a raw Valve token (`mp_gamemode`/keyword) or an existing label.
/// Returns `''` when unrecognized.
String l4d2CanonicalMode(String? raw) {
  if (raw == null) return '';
  final m = raw.trim().toLowerCase();
  if (m.isEmpty) return '';
  final direct = _resolveL4d2ModeToken(m).$2;
  if (direct.isNotEmpty) return direct;
  return switch (m) {
    'team realism versus' => 'Team Realism Versus',
    'realism versus' => 'Realism Versus',
    'team l4d1 versus' => 'Team L4D1 Versus',
    'l4d1 coop' => 'L4D1 Coop',
    'l4d1 versus' => 'L4D1 Versus',
    'tank run' => 'Tank Run',
    'rocket dude' => 'RocketDude',
    'shoot zones' => 'Shoot Zones',
    'team versus' => 'Team Versus',
    'team scavenge' => 'Team Scavenge',
    'mutation' => 'Mutation',
    _ => '',
  };
}

/// Canonical Left 4 Dead 2 mode label from an `mp_gamemode` cvar value, or `''` when unrecognized.
String l4d2ModeFromRules(String? mpGamemode) {
  if (mpGamemode == null) return '';
  final m = mpGamemode.trim().toLowerCase();
  if (m.isEmpty) return '';
  return _resolveL4d2ModeToken(m).$2;
}

/// Extracts the canonical Left 4 Dead 2 mode from comma-separated Steam `gametype` or A2S `keywords`.
/// Specific mutations and team modes take priority over base mode tags; noise tags (`secure`, `empty`, etc.) are ignored.
String l4d2ModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  var bestRank = 0;
  var bestMode = '';
  for (final raw in keywords.split(',')) {
    final token = raw.trim().toLowerCase();
    if (token.isEmpty) continue;
    final (rank, mode) = _resolveL4d2ModeToken(token);
    if (rank > bestRank) {
      bestRank = rank;
      bestMode = mode;
    }
  }
  return bestMode;
}

/// Official Valve L4D2 server hostname pattern (closing `)` optional only when truncated near the 63-byte wire limit).
final RegExp _l4d2ValveNameRx = RegExp(
  r'^Valve Left4Dead 2 ([^\x00-\x1F\x7F]{1,36}) Server \(srcds\d+[A-Za-z0-9._-]*\)?$',
);

/// True when [name] matches Valve's official Left 4 Dead 2 dedicated server naming format.
bool isL4d2OfficialValveName(String name) {
  final s = name.trim();
  if (!s.startsWith('Valve Left4Dead 2 ')) return false;
  if (!s.endsWith(')') && s.length < 60) return false;
  final m = _l4d2ValveNameRx.firstMatch(s);
  if (m == null) return false;
  final region = m.group(1)!.trim();
  if (region.isEmpty || region.toLowerCase().contains('srcds')) return false;
  return true;
}

/// True when [host] belongs to Valve AS32590 IPv4 space or verified Hetzner/DataPacket Valve L4D2 partner `/24`s.
bool isValveOfficialIp(String host) {
  final q = v4Bytes(unmap(host.trim()));
  if (q == null) return false;
  final a = q[0];
  final b = q[1];
  final c = q[2];
  // Valve AS32590 allocations
  if (a == 45 && b == 121 && c >= 184 && c <= 187) return true; // 45.121.184.0/22
  if (a == 103 && b == 10 && (c == 124 || c == 125)) return true; // 103.10.124.0/23
  if (a == 103 && b == 28 && (c == 54 || c == 55)) return true; // 103.28.54.0/23
  if (a == 143 && b == 137 && c == 146) return true; // 143.137.146.0/24
  if (a == 146 && b == 66 && c >= 152 && c <= 159) return true; // 146.66.152.0/21
  if (a == 153 && b == 254 && c == 86) return true; // 153.254.86.0/24
  if (a == 155 && b == 133 && c >= 224 && c <= 255) return true; // 155.133.224.0/19
  if (a == 162 && b == 254 && c >= 192 && c <= 199) return true; // 162.254.192.0/21
  if (a == 185 && b == 25 && c >= 180 && c <= 183) return true; // 185.25.180.0/22
  if (a == 190 && b == 217 && c >= 32 && c <= 35) return true; // 190.217.32.0/22
  if (a == 192 && b == 69 && c >= 96 && c <= 99) return true; // 192.69.96.0/22
  if (a == 193 && b == 111 && c == 198) return true; // 193.111.198.0/24
  if (a == 205 && b == 196 && c == 6) return true; // 205.196.6.0/24
  if (a == 208 && b == 64 && c >= 200 && c <= 203) return true; // 208.64.200.0/22
  if (a == 208 && b == 78 && c >= 164 && c <= 167) return true; // 208.78.164.0/22
  if (a == 209 && b == 197 && (c == 25 || c == 29)) return true; // 209.197.25.0/24, 209.197.29.0/24
  // Verified Valve L4D2 Hetzner / DataPacket partner /24s
  if (a == 138 && b == 199 && c == 142) return true; // Hetzner Falkenstein (fsn-hetz)
  if (a == 157 && b == 180 && c == 58) return true; // Hetzner Helsinki (hel-hetz)
  if (a == 65 && b == 109 && c == 72) return true; // Hetzner Helsinki (hel-hetz)
  if (a == 89 && b == 222 && c == 108) return true; // DataPacket Frankfurt (fra-dpkt)
  return false;
}

/// Minimum number of official-named Valve L4D2 instances on a single IP to treat an unknown partner IP as a Valve cluster.
const int l4d2ValveClusterMinCount = 16;

/// True when a server passes strict official Valve L4D2 checks:
/// official Valve hostname, standard Valve max players (`4` or `8` on answered rows; `0`, `4`, or `8` before answer),
/// and either a known Valve/partner IP or a dense Valve cluster (`valveIpClusterCount >= 16`).
bool isL4d2OfficialServer({
  required String name,
  required String host,
  required int maxPlayers,
  bool answered = false,
  int valveIpClusterCount = 0,
}) {
  final validMax = answered ? (maxPlayers == 4 || maxPlayers == 8) : (maxPlayers == 0 || maxPlayers == 4 || maxPlayers == 8);
  if (!validMax) return false;
  if (!isL4d2OfficialValveName(name)) return false;
  return isValveOfficialIp(host) || valveIpClusterCount >= l4d2ValveClusterMinCount;
}
