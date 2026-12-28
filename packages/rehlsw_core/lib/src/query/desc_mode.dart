/// The mode of an A2S answer from its game description (02 rule 18a): what the server names beyond its game.
library;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import 'hll.dart' show hllModeFromMap;
import 'l4d2.dart' show l4d2CanonicalMode, l4d2ModeFromKeywords;
import 'record.dart';

final Expando<(int, Set<String>)> _plainOf = Expando<(int, Set<String>)>('plain descriptions');
final Expando<(int, Map<String, Set<String>>)> _modsOf = Expando<(int, Map<String, Set<String>>)>('mod names by folder');

final RegExp _wsRx = RegExp(r'\s+');
final RegExp _parenTailRx = RegExp(r'\s*\([^)]*\)$');
final RegExp _compactRx = RegExp(r'[\s\-]+');
final RegExp _rehldsWonRx = RegExp(r'^rehldswon\b');
final RegExp _kwSplitRx = RegExp(r'[\s,]+');
final RegExp _nmrihPrefixRx = RegExp(r'^nmrih\s*:\s*', caseSensitive: false);

const Map<String, String> _kf2Modes = {
  'm:0': 'Survival',
  'm:1': 'Versus Survival',
  'm:2': 'Endless',
  'm:3': 'Weekly Outbreak',
  'm:4': 'Objective',
};

const Map<String, String> _nmrihLocModes = {
  '#nmrih_difficulty_classic': 'Classic',
  '#nmrih_difficulty_casual': 'Casual',
  '#nmrih_difficulty_nightmare': 'Nightmare',
  '#nmrih_difficulty_realism': 'Realism',
};

const Map<String, String> _nmrihAllowModes = {
  'objective': 'Objective',
  'survival': 'Survival',
  'classic': 'Classic',
  'casual': 'Casual',
  'nightmare': 'Nightmare',
  'realism': 'Realism',
  'extraction': 'Extraction',
  'runners': 'Runners',
  'pvp': 'PVP',
};

const Map<String, String> _l4d1Modes = {
  'coop': 'Co-op',
  'co-op': 'Co-op',
  'versus': 'Versus',
  'survival': 'Survival',
};

const Map<String, String> _rs2vAllowModes = {
  'territories': 'Territories',
  'supremacy': 'Supremacy',
  'skirmish': 'Skirmish',
  'campaign': 'Campaign',
};

const Map<String, String> _blackMesaAllowModes = {
  'deathmatch': 'Deathmatch',
  'dm': 'Deathmatch',
  'team deathmatch': 'Team Deathmatch',
  'tdm': 'Team Deathmatch',
  'co-op': 'Co-op',
  'coop': 'Co-op',
  'campaign': 'Campaign',
};

const Map<String, String> _dinoDDayFallbackModes = {
  'dm': 'Deathmatch',
  'tdm': 'Team Deathmatch',
  'cp': 'Control Point',
  'koth': 'King of the Hill',
  'obj': 'Objective',
  'fortress': 'Fortress',
  'escort': 'Escort',
  'ctf': 'Capture the Flag',
};

/// Killing Floor 2 mode from A2S keywords (`m:0`..`m:4`). Never falls back to noisy server descriptions.
String kf2ModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  for (final raw in keywords.split(',')) {
    final t = raw.trim().toLowerCase();
    final m = _kf2Modes[t];
    if (m != null) return m;
  }
  return '';
}

/// Normalizes a No More Room in Hell mode string against the known allowlist so ad spam stays out of Mode.
String nmrihNormalizeMode(String raw) {
  var t = raw.replaceAll('\u0001', '').trim();
  if (t.isEmpty) return '';
  final loc = _nmrihLocModes[t.toLowerCase()];
  if (loc != null) return loc;
  t = t.replaceFirst(_nmrihPrefixRx, '').trim();
  final loc2 = _nmrihLocModes[t.toLowerCase()];
  if (loc2 != null) return loc2;
  return _nmrihAllowModes[t.toLowerCase()] ?? '';
}

/// Space Engineers mode from A2S keywords (`gamemodeS` -> Survival, `gamemodeC` -> Creative).
String spaceEngineersModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  for (final raw in keywords.split(_kwSplitRx)) {
    final t = raw.trim().toLowerCase();
    if (t == 'gamemodes') return 'Survival';
    if (t == 'gamemodec') return 'Creative';
  }
  return '';
}

/// Left 4 Dead 1 mode from `mp_gamemode` rule.
String l4d1ModeFromRules(String? mpGamemode) {
  if (mpGamemode == null) return '';
  return _l4d1Modes[mpGamemode.trim().toLowerCase()] ?? '';
}

/// Left 4 Dead 1 mode from A2S keywords (`coop`, `versus`, `survival`).
String l4d1ModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  for (final raw in keywords.split(_kwSplitRx)) {
    final m = _l4d1Modes[raw.trim().toLowerCase()];
    if (m != null) return m;
  }
  return '';
}

/// Rising Storm 2: Vietnam allowlisted mode so clan/ad strings do not pollute Mode.
String risingStorm2Mode(String raw) {
  final n = _norm(raw.replaceAll('\u0001', ''));
  if (n.isEmpty) return '';
  return _rs2vAllowModes[n] ?? '';
}

/// Black Mesa allowlisted mode so clan/ad strings do not pollute Mode.
String blackMesaMode(String raw) {
  final n = _norm(raw.replaceAll('\u0001', ''));
  if (n.isEmpty) return '';
  return _blackMesaAllowModes[n] ?? '';
}

/// Dino D-Day mode from `d.modes` (or fallback table) checked against description and keywords.
String dinoDDayMode(GameDef d, String rawDesc, String keywords) {
  final table = (d.modes != null && d.modes!.isNotEmpty) ? d.modes! : _dinoDDayFallbackModes;
  String? lookup(String token) {
    final l = token.trim().toLowerCase();
    if (l.isEmpty) return null;
    for (final e in table.entries) {
      if (e.key.toLowerCase() == l || e.value.toLowerCase() == l) return e.value;
    }
    return null;
  }

  final dHit = lookup(rawDesc.replaceAll('\u0001', ''));
  if (dHit != null) return dHit;
  if (keywords.isNotEmpty) {
    for (final tok in keywords.split(_kwSplitRx)) {
      final kHit = lookup(tok);
      if (kHit != null) return kHit;
    }
  }
  return '';
}

bool _isLowerAlnum(int c) => (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39);

String _norm(String s) => s.toLowerCase().replaceAll(_wsRx, ' ').trim();

/// Game names and their keywords: a description that only names a game.
Set<String> _plain(Catalog c) {
  final cached = _plainOf[c];
  if (cached != null && cached.$1 == c.generation) return cached.$2;
  final s = {
    for (final g in c.games) ...[
      _norm(g.name),
      _norm(g.name.replaceFirst(_parenTailRx, '')),
      for (final t in g.titles) _norm(t),
    ],
  }..remove('');
  _plainOf[c] = (c.generation, s);
  return s;
}

/// The mod names of the join templates by folder (any template).
Map<String, Set<String>> _mods(Catalog c) {
  final cached = _modsOf[c];
  if (cached != null && cached.$1 == c.generation) return cached.$2;
  final out = <String, Set<String>>{};
  final t = c.sections['join-templates'];
  final mods = t is Map ? t['mods'] : null;
  if (mods is Map) {
    for (final m in mods.values) {
      if (m is! Map) continue;
      m.forEach((k, v) {
        if (k is String && v is String) (out[_norm(k)] ??= <String>{}).add(_norm(v));
      });
    }
  }
  _modsOf[c] = (c.generation, out);
  return out;
}

const Map<String, String> _hllAllowModes = {
  'warfare': 'Warfare',
  'offensive': 'Offensive',
  'skirmish': 'Skirmish',
  'conquest': 'Conquest',
};

/// Hell Let Loose allowlisted mode so custom descriptions never pollute Mode.
String hllNormalizeMode(String raw) {
  final n = _norm(raw.replaceAll('\u0001', ''));
  if (n.isEmpty) return '';
  return _hllAllowModes[n] ?? '';
}

/// Left 4 Dead 2 allowlisted mode from existing mode, keywords, or description.
/// Rejects arbitrary custom server descriptions and ad spam.
String l4d2Mode(String mode, String desc, String keywords) {
  if (mode.isNotEmpty) {
    final canon = l4d2CanonicalMode(mode);
    if (canon.isNotEmpty) return canon;
  }
  final kwMode = l4d2ModeFromKeywords(keywords);
  if (kwMode.isNotEmpty) return kwMode;
  return l4d2CanonicalMode(desc.replaceAll('\u0001', ''));
}

/// The mode of [f]: its own mode when it has one; else its description when that says more than the game: not a game
/// name or keyword, not the folder or its mod name, not the start of the game's own name ("Counter-Strike" of "Counter-Strike 1.6").
String descMode(Catalog c, GameDef d, ServerRecord f) {
  final key = d.key;
  final app = f.appId;
  final keywords = f.raw?['keywords'] ?? '';
  if (key == 'killingfloor2' || app == 232090) {
    if (f.mode.isNotEmpty) return f.mode;
    return kf2ModeFromKeywords(keywords);
  }
  if (key == 'nmrih' || app == 224260) {
    if (f.mode.isNotEmpty) return nmrihNormalizeMode(f.mode);
    return nmrihNormalizeMode(f.desc);
  }
  if (key == 'spaceengineers' || app == 244850) {
    if (f.mode.isNotEmpty) return f.mode;
    return spaceEngineersModeFromKeywords(keywords);
  }
  if (key == 'left4dead' || app == 500) {
    if (f.mode.isNotEmpty) {
      final canon = l4d1ModeFromRules(f.mode);
      if (canon.isNotEmpty) return canon;
    }
    final kwMode = l4d1ModeFromKeywords(keywords);
    if (kwMode.isNotEmpty) return kwMode;
    return l4d1ModeFromRules(f.desc.replaceAll('\u0001', ''));
  }
  if (key == 'left4dead2' || app == 550) {
    return l4d2Mode(f.mode, f.desc, keywords);
  }
  if (key == 'hellletloose' || app == 686810) {
    final norm = hllNormalizeMode(f.mode.isNotEmpty ? f.mode : f.desc);
    if (norm.isNotEmpty) return norm;
    return f.map.isNotEmpty ? hllModeFromMap(f.map) : '';
  }
  if (key == 'risingstorm2' || app == 418460) {
    if (f.mode.isNotEmpty) return risingStorm2Mode(f.mode);
    return risingStorm2Mode(f.desc);
  }
  if (key == 'blackmesa' || app == 362890) {
    if (f.mode.isNotEmpty) return blackMesaMode(f.mode);
    return blackMesaMode(f.desc);
  }
  if (key == 'dinodday' || app == 70000) {
    if (f.mode.isNotEmpty) return f.mode;
    return dinoDDayMode(d, f.desc, keywords);
  }
  if (f.mode.isNotEmpty) return f.mode;
  // the cleaner keeps U+0001 (notice marker, 16 X10); a mode shows none
  final desc = f.desc.replaceAll('\u0001', '').trim();
  final n = _norm(desc);
  if (n.isEmpty || n == _norm(f.name)) return '';
  final folder = _norm(f.folder);
  final compact = n.replaceAll(_compactRx, '');
  if (n == folder ||
      compact == 'counterstrike' ||
      _rehldsWonRx.hasMatch(n) ||
      _plain(c).contains(n) ||
      (_mods(c)[folder]?.contains(n) ?? false)) return '';
  bool matchesGameName(String name) {
    final g = _norm(name);
    return g.startsWith(n) && (g.length == n.length || !_isLowerAlnum(g.codeUnitAt(n.length)));
  }

  if (matchesGameName(d.name) || (f.game != d.name && matchesGameName(f.game))) return '';
  // cut as every mode (rule 84), never inside a character
  return desc.runes.length > 64 ? String.fromCharCodes(desc.runes.take(64)) : desc;
}
