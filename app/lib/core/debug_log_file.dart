import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' show DebugLog;

import 'log_redact.dart';

/// Opt-in local file writer for [DebugLog] (IO-only, desktop builds).
/// Activated only via `--debug-log`, `--debug-log=PATH`, or `REHLSW_DEBUG_LOG=1`.
class DebugLogFile {
  DebugLogFile(
    this.path, {
    this.maxBytes = defaultMaxBytes,
    this.flushThresholdBytes = defaultFlushThresholdBytes,
    this.flushInterval = defaultFlushInterval,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const int defaultMaxBytes = 5 * 1024 * 1024;
  static const int defaultFlushThresholdBytes = 4096;
  static const Duration defaultFlushInterval = Duration(milliseconds: 250);
  static const String envVarName = 'REHLSW_DEBUG_LOG';

  static final RegExp _winReservedNameRx = RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
    caseSensitive: false,
  );
  static final RegExp _winUserPathRx = RegExp(
    r'\b([A-Za-z]:[\\/])Users([\\/])[^\\/\s"' "'" r'<>|]+',
    caseSensitive: false,
  );
  static final RegExp _linuxUserPathRx = RegExp(r'(/home/)[^/\s"' "'" r'<>]+');
  static final RegExp _macUserPathRx = RegExp(r'(/Users/)[^/\s"' "'" r'<>]+');
  static final RegExp _urlCredsRx = RegExp(
    r'([a-z][a-z0-9+.-]*://)([^/\s:@"' "'" r'<>]+:[^/\s@"' "'" r'<>]+)@',
    caseSensitive: false,
  );

  final String path;
  final int maxBytes;
  final int flushThresholdBytes;
  final Duration flushInterval;
  final DateTime Function() _now;

  RandomAccessFile? _raf;
  final BytesBuilder _buf = BytesBuilder(copy: false);
  Timer? _flushTimer;
  int _writtenBytes = 0;
  bool _closed = false;
  bool _writing = false;
  bool _openFailed = false;
  late final void Function(String tag, String message) _sinkFn = write;

  /// True if opening or validating [path] failed.
  bool get openFailed => _openFailed;

  /// Normalizes mixed `/` and `\` separators for the host OS (preserving Windows UNC prefixes).
  static String normalizePath(String raw) {
    if (Platform.isWindows) {
      final unc = raw.startsWith(r'\\') || raw.startsWith('//');
      final body = (unc ? raw.substring(2) : raw).replaceAll('/', r'\').replaceAll(RegExp(r'\\{2,}'), r'\');
      return unc ? '\\\\$body' : body;
    }
    return raw.replaceAll(r'\', '/').replaceAll(RegExp(r'/{2,}'), '/');
  }

  /// Validates that [rawPath] contains no control chars, UNC/device prefixes, or Windows reserved names.
  static bool isSafeLogPath(String rawPath, {bool? windows}) {
    if (rawPath.isEmpty) return false;
    final isWin = windows ?? Platform.isWindows;
    for (var i = 0; i < rawPath.length; i++) {
      final c = rawPath.codeUnitAt(i);
      if (c < 0x20 || c == 0x7F) return false;
    }
    if (isWin) {
      if (rawPath.startsWith(r'\\') || rawPath.startsWith('//')) return false;
      final parts = rawPath.split(RegExp(r'[\\/]'));
      for (final seg in parts) {
        final cleaned = seg.replaceFirst(RegExp(r'[\s.]+$'), '');
        if (cleaned.isNotEmpty && _winReservedNameRx.hasMatch(cleaned)) {
          return false;
        }
      }
    }
    return true;
  }

  /// Scrubs OS user profile directory names and URL credentials (`user:pass@`).
  static String scrubUserPaths(String text) {
    var out = text.replaceAllMapped(_winUserPathRx, (m) => '${m.group(1)}Users${m.group(2)}<user>');
    out = out.replaceAllMapped(_linuxUserPathRx, (m) => '${m.group(1)}<user>');
    out = out.replaceAllMapped(_macUserPathRx, (m) => '${m.group(1)}<user>');
    out = out.replaceAllMapped(_urlCredsRx, (m) => '${m.group(1)}***@');
    return out;
  }

  /// Resolves the target log path when debug logging is requested, or null when off.
  static String? resolvePath(
    List<String> args,
    Map<String, String> env, {
    required String userDir,
    bool skipEnv = false,
  }) {
    final defaultPath = normalizePath('$userDir${Platform.pathSeparator}debug.log');
    String? flagPath;
    var enabled = false;
    for (final a in args) {
      if (a == '--debug-log') {
        enabled = true;
      } else if (a.startsWith('--debug-log=')) {
        enabled = true;
        final raw = a.substring('--debug-log='.length).trim();
        if (raw.isNotEmpty) {
          flagPath = normalizePath(raw);
        }
      }
    }
    if (!enabled && !skipEnv && (env[envVarName]?.trim() == '1')) {
      enabled = true;
    }
    if (!enabled) {
      return null;
    }
    return flagPath ?? defaultPath;
  }

  /// Rotation sibling path (for `debug.log` -> `debug.prev.log`).
  static String prevPathOf(String logPath) {
    if (logPath.toLowerCase().endsWith('.log')) {
      return '${logPath.substring(0, logPath.length - 4)}.prev.log';
    }
    return '$logPath.prev';
  }

  /// Formats local wall-clock timestamp matching screenshot filenames: `YYYY-MM-DD HH:MM:SS.mmm`.
  static String formatTimestamp(DateTime dt) {
    final local = dt.isUtc ? dt.toLocal() : dt;
    final y = local.year.toString().padLeft(4, '0');
    final mo = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    final s = local.second.toString().padLeft(2, '0');
    final ms = local.millisecond.toString().padLeft(3, '0');
    return '$y-$mo-$d $h:$mi:$s.$ms';
  }

  static bool _isRegularOrMissing(String filePath) {
    final type = FileSystemEntity.typeSync(filePath, followLinks: false);
    return type == FileSystemEntityType.notFound || type == FileSystemEntityType.file;
  }

  static bool _hasSymlinkAncestor(String targetPath) {
    var cur = File(targetPath).absolute.path;
    while (true) {
      final type = FileSystemEntity.typeSync(cur, followLinks: false);
      if (type == FileSystemEntityType.link) return true;
      final parent = Directory(cur).parent.path;
      if (parent == cur) break;
      cur = parent;
    }
    return false;
  }

  bool _isSafeTarget(File f) {
    if (!isSafeLogPath(f.path)) return false;
    final prevPath = prevPathOf(f.path);
    if (!isSafeLogPath(prevPath)) return false;
    try {
      if (_hasSymlinkAncestor(f.path)) return false;
      if (_hasSymlinkAncestor(prevPath)) return false;
      if (!_isRegularOrMissing(f.path)) return false;
      if (!_isRegularOrMissing(prevPath)) return false;
      return true;
    } on FileSystemException {
      return false;
    }
  }

  bool _ensureOpen() {
    if (_closed) return false;
    if (_raf != null) return true;
    try {
      final f = File(path);
      if (!_isSafeTarget(f)) {
        _openFailed = true;
        return false;
      }
      if (!f.parent.existsSync()) {
        f.parent.createSync(recursive: true);
      }
      if (!_isSafeTarget(f)) {
        _openFailed = true;
        return false;
      }
      _writtenBytes = f.existsSync() ? f.lengthSync() : 0;
      _raf = f.openSync(mode: FileMode.append);
      _openFailed = false;
      return true;
    } on FileSystemException {
      _raf = null;
      _openFailed = true;
      return false;
    }
  }

  /// Eagerly validates and opens [path], returning true on success.
  bool open() => _ensureOpen();

  void _closeRaf() {
    final raf = _raf;
    _raf = null;
    if (raf != null) {
      try {
        raf.closeSync();
      } on FileSystemException {
        // ignore close errors
      }
    }
  }

  void _rotate() {
    _closeRaf();
    try {
      final f = File(path);
      if (!_isSafeTarget(f)) return;
      final prev = File(prevPathOf(path));
      if (prev.existsSync()) {
        prev.deleteSync();
      }
      if (f.existsSync()) {
        f.renameSync(prev.path);
      }
      _writtenBytes = 0;
      _raf = f.openSync(mode: FileMode.write);
    } on FileSystemException {
      // Fallback: truncate in place if rename fails (for example another viewer locked prev).
      try {
        final f = File(path);
        if (!_isSafeTarget(f)) return;
        _writtenBytes = 0;
        _raf = f.openSync(mode: FileMode.write);
      } on FileSystemException {
        _raf = null;
      }
    }
  }

  void _scheduleFlush() {
    if (_flushTimer != null || _closed) return;
    _flushTimer = Timer(flushInterval, () {
      _flushTimer = null;
      flush();
    });
  }

  void _flushNow() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_buf.isEmpty) return;
    final bytes = _buf.takeBytes();
    if (bytes.isEmpty) return;
    if (!_ensureOpen()) return;
    if (_writtenBytes > 0 && _writtenBytes + bytes.length > maxBytes) {
      _rotate();
    }
    final raf = _raf;
    if (raf == null) return;
    try {
      raf.writeFromSync(bytes);
      _writtenBytes += bytes.length;
    } on FileSystemException {
      _closeRaf();
    }
  }

  /// Flushes any buffered log bytes synchronously to disk.
  void flush() {
    if (_writing || _buf.isEmpty) return;
    _writing = true;
    try {
      _flushNow();
    } finally {
      _writing = false;
    }
  }

  /// Appends one formatted log line to the buffer and flushes on cap, timer, or `'err'` tag.
  /// Assumes [DebugLog.scrub] already ran in [DebugLog.log]; runs [redactAll] and user-path/URL scrubbing only.
  void write(String tag, String message) {
    if (_closed || _writing) return;
    _writing = true;
    try {
      final clean = scrubUserPaths(redactAll(message));
      final line = '${formatTimestamp(_now())} [$tag] $clean\n';
      final bytes = utf8.encode(line);
      if (_writtenBytes > 0 && _buf.length > 0 && _writtenBytes + _buf.length + bytes.length > maxBytes) {
        _flushNow();
      }
      _buf.add(bytes);
      if (tag == 'err' || _buf.length >= flushThresholdBytes || (_writtenBytes + _buf.length > maxBytes)) {
        _flushNow();
      } else {
        _scheduleFlush();
      }
    } finally {
      _writing = false;
    }
  }

  /// Installs this writer as [DebugLog.sink].
  void attach() {
    _closed = false;
    DebugLog.sink = _sinkFn;
  }

  /// Detaches from [DebugLog.sink] if active, flushes buffered bytes, and closes the file handle.
  void close() {
    if (identical(DebugLog.sink, _sinkFn)) {
      DebugLog.sink = null;
    }
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!_closed && !_writing && _buf.isNotEmpty) {
      _writing = true;
      try {
        _flushNow();
      } finally {
        _writing = false;
      }
    }
    _buf.clear();
    _closed = true;
    _closeRaf();
  }
}
