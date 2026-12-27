import 'dart:io';

import 'log_redact.dart';

export 'log_redact.dart';

/// Errors of this run into `errors.log` of the user folder (at most 1 MB, then started again), secrets hidden.
class ErrorLog {
  String? path;

  /// Optional mirror hook invoked with each scrubbed error line (used when `--debug-log` is enabled).
  void Function(String text)? onAdd;

  void add(String text) {
    final clean = redactAll(text);
    final mirror = onAdd;
    if (mirror != null) {
      try {
        mirror(clean);
      } on Object {
        // never throw out of error mirroring
      }
    }
    final p = path;
    if (p == null) {
      return;
    }
    try {
      final f = File(p);
      if (FileSystemEntity.isLinkSync(f.path) || FileSystemEntity.isLinkSync(f.parent.path)) {
        return;
      }
      if (f.existsSync() && f.lengthSync() > 1 << 20) {
        f.deleteSync();
      }
      f.writeAsStringSync('${DateTime.now().toIso8601String()} $clean\n', mode: FileMode.append);
    } on FileSystemException {
      // nowhere to write
    }
  }
}
