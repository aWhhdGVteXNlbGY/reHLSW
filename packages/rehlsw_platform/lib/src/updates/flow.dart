import 'dart:convert';

import 'package:crypto/crypto.dart' as c;

import '../common/errors.dart';

/// When the program looks for updates and what it says (14 U37 to U39).
abstract final class UpdateFlow {
  static const Duration firstLook = Duration(seconds: 20), between = Duration(hours: 24), maxEtagAge = Duration(days: 7);
  static const int maxEtagLength = 256;
  static const int _maxEpochSec = 253402300799;
  static final RegExp _etagPattern = RegExp(r'^(?:W/)?"[\x21\x23-\x7E]+"$');
  static final RegExp _digits = RegExp(r'^[0-9]+$');

  static bool _validScopeField(String s) {
    if (s.isEmpty || s.contains('|')) return false;
    for (var i = 0; i < s.length; i++) {
      final cu = s.codeUnitAt(i);
      if (cu < 0x20 || cu >= 0x7F) return false;
    }
    return true;
  }

  static String _sourceHash(String sourceUrl) => c.sha256.convert(utf8.encode(sourceUrl)).toString().substring(0, 16);

  /// Validates an HTTP ETag header value against strict RFC 9110 section 8.8.3 single ASCII entity-tag syntax.
  static String? sanitizeEtag(String? raw) {
    if (raw == null || raw.isEmpty || raw.length > maxEtagLength * 2) return null;
    for (var i = 0; i < raw.length; i++) {
      final cu = raw.codeUnitAt(i);
      if (cu < 0x20 || cu >= 0x7F) return null;
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > maxEtagLength) return null;
    if (!_etagPattern.hasMatch(trimmed)) return null;
    return trimmed;
  }

  /// Encodes a validated ETag bound to [currentVersion], [rid], [sourceUrl], [verifiedAt], and optional [until]:
  /// `<version>|<rid>|<srcHash>|<verifiedSec>|<untilSec>|<etag>`, or '' if invalid.
  static String encodeEtag({
    required String currentVersion,
    required String rid,
    required String sourceUrl,
    required DateTime verifiedAt,
    DateTime? until,
    required String? rawEtag,
  }) {
    final tag = sanitizeEtag(rawEtag);
    if (tag == null || !_validScopeField(currentVersion) || !_validScopeField(rid) || sourceUrl.isEmpty) return '';
    final verifiedSec = verifiedAt.toUtc().millisecondsSinceEpoch ~/ 1000;
    if (verifiedSec <= 0) return '';
    final untilSec = until == null ? 0 : (until.toUtc().millisecondsSinceEpoch ~/ 1000);
    if (until != null && untilSec <= 0) return '';
    return '$currentVersion|$rid|${_sourceHash(sourceUrl)}|$verifiedSec|$untilSec|$tag';
  }

  /// Decodes a stored `<version>|<rid>|<srcHash>|<verifiedSec>|<untilSec>|<etag>` setting if it matches
  /// [currentVersion], [rid], [sourceUrl], is within [maxEtagAge] without clock rollback, has not reached
  /// manifest `until`, and passes ETag validation. Returns '' otherwise.
  static String decodeEtag(
    String? stored, {
    required String currentVersion,
    required String rid,
    required String sourceUrl,
    required DateTime now,
  }) {
    if (stored == null || stored.isEmpty || !_validScopeField(currentVersion) || !_validScopeField(rid) || sourceUrl.isEmpty) {
      return '';
    }
    final parts = <String>[];
    var start = 0;
    for (var i = 0; i < 5; i++) {
      final sep = stored.indexOf('|', start);
      if (sep < 0) return '';
      parts.add(stored.substring(start, sep));
      start = sep + 1;
    }
    final rawTag = stored.substring(start);
    if (parts[0] != currentVersion || parts[1] != rid || parts[2] != _sourceHash(sourceUrl)) return '';
    if (!_digits.hasMatch(parts[3]) || !_digits.hasMatch(parts[4])) return '';
    final verifiedSec = int.tryParse(parts[3]);
    final untilSec = int.tryParse(parts[4]);
    if (verifiedSec == null || verifiedSec <= 0 || verifiedSec > _maxEpochSec || untilSec == null || untilSec < 0 || untilSec > _maxEpochSec) {
      return '';
    }
    final nowUtc = now.toUtc();
    final verifiedAt = DateTime.fromMillisecondsSinceEpoch(verifiedSec * 1000, isUtc: true);
    if (nowUtc.isBefore(verifiedAt)) return '';
    if (nowUtc.difference(verifiedAt) >= maxEtagAge) return '';
    if (untilSec > 0) {
      final untilAt = DateTime.fromMillisecondsSinceEpoch(untilSec * 1000, isUtc: true);
      if (!nowUtc.isBefore(untilAt)) return '';
    }
    return sanitizeEtag(rawTag) ?? '';
  }

  /// The automatic look (U37): update.auto not 0, no game runs, check is enabled, no look running.
  /// Runs once on startup ([startup] true); while the app stays open, waits [between] (24 h) after the last look.
  static bool autoLook({
    required String updateAuto,
    required String lastCheck,
    required DateTime now,
    required bool gameRunning,
    required bool canReplace,
    required bool looking,
    bool startup = false,
  }) {
    if (updateAuto == '0' || gameRunning || !canReplace || looking) return false;
    if (startup) return true;
    final last = DateTime.tryParse(lastCheck);
    // U37a: a last look after now (the clock jumped) counts as no look
    return last == null || last.toUtc().isAfter(now.toUtc()) || now.toUtc().difference(last.toUtc()) >= between;
  }

  static String upToDate(String version) => 'reHLSW $version is up to date.';
  static const String noSource = 'No update source is set.';
  static String lookFailed(String reason) => 'Could not look for updates: $reason';
  static const String title = 'Update';
  static String available(String v) => 'reHLSW $v is available.';
  static String youHave(String current, String size) => 'You have $current. The download is $size, checked before it is used.';
  static const List<String> buttons = ['Update now', 'Later'];
  static const String badVersionLine = 'This version did not start last time.';
  static const String folderProgram =
      'Download the update from the release page. Portable builds: keep your data/user/ folder (and data/usergames/ or data/games_user.yml if present) when replacing the app folder.';
  static String downloading(String percent) => 'Downloading $percent%';
  static String percent(double f) => '${(f * 100).floor().clamp(0, 100)}';
  static const String installing = 'Installing ...';
  static const String installRuns = 'An update is being installed already.';
  static String failed(String reason) => 'Update failed: $reason';

  static const String unreachable = 'The update server could not be reached.', notDone = 'The update could not be completed.';

  /// U38a: the text of an error of the program's own (a sentence), else [plain]: never `SocketException: ...`.
  static String reasonOf(Object e, String plain) => e is DataError || e is LookError || e is FsError ? '$e' : plain;

  static String sizeText(int bytes) {
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes bytes';
  }

}
