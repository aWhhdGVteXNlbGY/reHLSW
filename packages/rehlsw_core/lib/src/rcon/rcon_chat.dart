/// Live-log chat parser for GoldSrc (HLDS), Source (SRCDS), and CS2 log lines.
library;

import '../common/text.dart';

const int _chatMaxLine = 2048;
const int _chatMaxName = 64;
const int _chatMaxText = 512;

/// One chat message parsed from a server live log stream.
class RconChatMessage {
  const RconChatMessage({
    required this.timestamp,
    required this.sender,
    required this.text,
    this.steamId = '',
    this.team = '',
    this.isTeamChat = false,
    this.isServer = false,
    this.isAdminAlert = false,
    this.isDead = false,
  });

  /// Time portion `HH:MM:SS` extracted from the log timestamp.
  final String timestamp;
  final String sender;
  final String steamId;
  final String team;
  final String text;
  final bool isTeamChat;
  final bool isServer;

  /// True for `@`-prefixed admin chat messages (AMX Mod X / SourceMod).
  final bool isAdminAlert;
  final bool isDead;

  /// Short uppercase display form of a team label (empty for unassigned/blank).
  static String shortTeam(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return '';
    return switch (t.toUpperCase()) {
      'TERRORIST' => 'T',
      'SPECTATOR' || 'SPEC' => 'SPEC',
      'UNASSIGNED' => '',
      _ => t,
    };
  }

  /// Human-readable single-line formatting for copy, archive, and classic chat views.
  String format() {
    final sb = StringBuffer();
    if (timestamp.isNotEmpty) sb.write('[$timestamp] ');
    if (isServer) {
      sb.write('$sender: $text');
      return sb.toString();
    }
    final teamLabel = shortTeam(team);
    if (teamLabel.isNotEmpty) sb.write('[$teamLabel] ');
    sb.write(sender);
    if (steamId.isNotEmpty) sb.write(' <$steamId>');
    if (isTeamChat) sb.write(' (team)');
    if (isDead) sb.write(' (dead)');
    sb.write(': $text');
    return sb.toString();
  }
}

final RegExp _logPrefixRx = RegExp(r'^(?:L\s+)?\d{2}/\d{2}/\d{4}\s+-\s+(\d{2}:\d{2}:\d{2}):\s*');
final RegExp _allDigitsRx = RegExp(r'^\d+$');

const Set<String> _nonUniqueChatIds = <String>{
  '4294967295',
  '0',
  'BOT',
  'HLTV',
  'UNKNOWN',
  'STEAM_ID_LAN',
  'STEAM_ID_PENDING',
  'VALVE_ID_LAN',
  'VALVE_ID_PENDING',
};

String _stripExtraServerQuote(String payload) {
  if (!payload.endsWith('"')) return payload;
  var quotes = 0;
  for (var i = 0; i < payload.length; i++) {
    if (payload.codeUnitAt(i) == 0x22) quotes++;
  }
  return quotes.isOdd ? payload.substring(0, payload.length - 1) : payload;
}

String _normalizeChatSteamId(String raw) {
  final s = TextSafe.clean(raw, 48).trim();
  if (s.isEmpty || _nonUniqueChatIds.contains(s.toUpperCase())) return '';
  return s;
}

String _normalizeChatTeam(String raw) {
  final t = TextSafe.clean(raw, 32).trim();
  if (t.isEmpty || _allDigitsRx.hasMatch(t)) return '';
  return t;
}

/// Parses a single HLDS/SRCDS/CS2 live log line into an [RconChatMessage], or null if it is not a chat line.
RconChatMessage? parseRconChatLine(String line) {
  if (line.isEmpty || line.length > _chatMaxLine) return null;
  final prefix = _logPrefixRx.firstMatch(line);
  final ts = prefix != null ? prefix.group(1)! : '';
  final body = (prefix != null ? line.substring(prefix.end) : line).trim();
  if (body.isEmpty) return null;

  // Server say "text" or Console say "text" (GoldSrc live wire often appends one stray trailing quote)
  if (body.startsWith('Server say "') && body.endsWith('"') && body.length >= 13) {
    final text = _cleanText(_stripExtraServerQuote(body.substring(12, body.length - 1)));
    if (text.isEmpty) return null;
    return RconChatMessage(
      timestamp: ts,
      sender: 'Server',
      text: text,
      isServer: true,
      isAdminAlert: false,
    );
  }
  if (body.startsWith('Console say "') && body.endsWith('"') && body.length >= 14) {
    final text = _cleanText(_stripExtraServerQuote(body.substring(13, body.length - 1)));
    if (text.isEmpty) return null;
    return RconChatMessage(
      timestamp: ts,
      sender: 'Console',
      text: text,
      isServer: true,
      isAdminAlert: false,
    );
  }

  // Player ref: "Name<uid><steamid><team>" say[_team] "text" [(dead)]
  if (!body.startsWith('"')) return null;
  for (final ref in _parsePlayerRefs(body)) {
    final rest = body.substring(ref.end);
    bool isTeam;
    String afterVerb;
    if (rest.startsWith(' say_team "')) {
      isTeam = true;
      afterVerb = rest.substring(11);
    } else if (rest.startsWith(' say "')) {
      isTeam = false;
      afterVerb = rest.substring(6);
    } else {
      continue;
    }

    var isDead = false;
    var payload = afterVerb;
    if (payload.endsWith('" (dead)')) {
      isDead = true;
      payload = payload.substring(0, payload.length - 8);
    } else if (payload.endsWith('"')) {
      payload = payload.substring(0, payload.length - 1);
    } else {
      continue;
    }

    final text = _cleanText(payload);
    if (text.isEmpty) return null;
    final sender = TextSafe.clean(ref.name, _chatMaxName).trim();
    final rawSid = TextSafe.clean(ref.steamId, 48).trim();
    final isConsole = sender.toLowerCase() == 'console' && rawSid.toLowerCase() == 'console';
    final team = isConsole ? '' : _normalizeChatTeam(ref.team);
    final sid = isConsole ? '' : _normalizeChatSteamId(rawSid);
    return RconChatMessage(
      timestamp: ts,
      sender: isConsole ? 'Console' : (sender.isEmpty ? '?' : sender),
      steamId: sid,
      team: team,
      text: text,
      isTeamChat: !isConsole && isTeam,
      isServer: isConsole,
      isAdminAlert: !isConsole && text.startsWith('@'),
      isDead: isDead,
    );
  }
  return null;
}

String _cleanText(String raw) => TextSafe.clean(raw, _chatMaxText).trim();

class _ChatPlayerRef {
  const _ChatPlayerRef(this.name, this.steamId, this.team, this.end);
  final String name, steamId, team;
  final int end;
}

List<_ChatPlayerRef> _parsePlayerRefs(String s) {
  final out = <_ChatPlayerRef>[];
  final limit = s.length - 1 < 240 ? s.length - 1 : 240;
  for (var q = 1; q < limit && out.length < 16; q++) {
    if (s[q] != '>' || s[q + 1] != '"') continue;
    final t0 = _openBracket(s, q - 1, 1, 32);
    if (t0 < 0 || t0 - 1 <= 0 || s[t0 - 1] != '>') continue;
    final s0 = _openBracket(s, t0 - 2, 1, 48);
    if (s0 < 0 || s0 - 1 <= 0 || s[s0 - 1] != '>') continue;
    final u0 = _openBracket(s, s0 - 2, 1, 8);
    if (u0 < 0) continue;
    final uid = int.tryParse(s.substring(u0 + 1, s0 - 1));
    if (uid == null) continue;
    out.add(_ChatPlayerRef(s.substring(1, u0), s.substring(s0 + 1, t0 - 1), s.substring(t0 + 1, q), q + 2));
  }
  return out;
}

int _openBracket(String s, int from, int min, int max) {
  for (var k = from; k >= min && from - k <= max; k--) {
    final c = s[k];
    if (c == '<') return k;
    if (c == '>' || c == '"') return -1;
  }
  return -1;
}
