/// Opt-in diagnostic log sink shared across core and app (pure Dart, web-safe).
/// Off by default (sink == null) with zero work when disabled.
library;

abstract final class DebugLog {
  /// Optional destination receiving (tag, message) pairs. Null means disabled.
  static void Function(String tag, String message)? sink;

  /// True when diagnostic logging is active. Guard call sites with this to avoid allocations.
  static bool get enabled => sink != null;

  static final RegExp _querySecretRx = RegExp(
    r'([?&](?:key|api_key|apikey|token|access_token|auth|auth_token|password|rcon_password|sv_password|secret)=)[^&\s"' "'" r'<>]+',
    caseSensitive: false,
  );

  static final RegExp _kvSecretRx = RegExp(
    r'((?:^|[\s,])(?:\+|-)?(?:rcon_password|sv_password|password|steam_key|steamkey|rehlsw_steam_key|lb_steam_key|api_key|apikey|auth_token|access_token|token|secret)\s*[:=]\s*)(?:"[^"]*"|' "'" r"[^']*'" r'|[^\s,"' "'" r']+)',
    caseSensitive: false,
  );

  static final RegExp _flagPasswordRx = RegExp(
    r'((?:^|\s)(?:\+|-)(?:rcon_password|sv_password|password)\s+)(?:"[^"]*"|' "'" r"[^']*'" r'|[^\s"' "'" r']+)',
    caseSensitive: false,
  );

  static final RegExp _cvarPasswordRx = RegExp(
    r'((?:^|\s)(?:rcon_password|sv_password)\s+)(?:"[^"]*"|' "'" r"[^']*'" r'|[^\s"' "'" r']+)',
    caseSensitive: false,
  );

  static final RegExp _authHeaderRx = RegExp(
    r'((?:^|\s)authorization\s*:\s*(?:bearer|basic|token)\s+)[^\s,"' "'" r']+',
    caseSensitive: false,
  );

  static final RegExp _bearerRx = RegExp(
    r'(\bbearer\s+)[A-Za-z0-9._~+/=-]{8,}',
    caseSensitive: false,
  );

  static final RegExp _lineBreakRx = RegExp(r'[\r\n]+');
  static final Set<String> _onceKeys = <String>{};
  static const int _maxOnceKeys = 512;

  /// True when a setting or field key name looks sensitive and its value must be redacted.
  static bool isSensitiveKey(String key) {
    final k = key.toLowerCase();
    return k.contains('pass') ||
        k.contains('key') ||
        k.contains('token') ||
        k.contains('secret') ||
        k.contains('rcon') ||
        k.contains('auth');
  }

  /// Formats a single diagnostic value safely: masks sensitive keys, flattens line breaks, and bounds length.
  static String safeVal(String key, String value, {int maxLen = 96}) {
    if (isSensitiveKey(key)) return '***';
    var clean = scrub(value).trim();
    if (clean.length > maxLen) {
      clean = '${clean.substring(0, maxLen)}...';
    }
    return clean;
  }

  /// Removes secrets (passwords, Steam API keys, auth tokens) and flattens line breaks.
  static String scrub(String text) {
    var out = text.replaceAll(_lineBreakRx, ' ');
    out = out.replaceAllMapped(_querySecretRx, (m) => '${m.group(1)}***');
    out = out.replaceAllMapped(_kvSecretRx, (m) => '${m.group(1)}***');
    out = out.replaceAllMapped(_flagPasswordRx, (m) => '${m.group(1)}***');
    out = out.replaceAllMapped(_cvarPasswordRx, (m) => '${m.group(1)}***');
    out = out.replaceAllMapped(_authHeaderRx, (m) => '${m.group(1)}***');
    out = out.replaceAllMapped(_bearerRx, (m) => '${m.group(1)}***');
    return out;
  }

  /// Writes a scrubbed diagnostic line to [sink]. No-op when disabled, never throws.
  static void log(String tag, String message) {
    final s = sink;
    if (s == null) return;
    try {
      s(tag, scrub(message));
    } on Object {
      // Diagnostic logging must never break normal execution.
    }
  }

  /// Logs once per session for [dedupeKey] (bounded to avoid unbounded memory growth).
  static bool logOnce(String dedupeKey, String tag, String message) {
    if (sink == null) return false;
    if (_onceKeys.contains(dedupeKey)) return false;
    if (_onceKeys.length >= _maxOnceKeys) return false;
    _onceKeys.add(dedupeKey);
    log(tag, message);
    return true;
  }

  /// Clears per-session dedupe keys (used by tests).
  static void resetOnce() => _onceKeys.clear();
}
