import 'package:flutter/foundation.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show Traffic;

/// Traffic meter of the nav bar: In and Out rates from the core's counters (every query, master and rcon
/// byte), one sample a second for the graphs, session totals for the tooltip.
class TrafficMeter extends ChangeNotifier {
  TrafficMeter(this.traffic, {this.points = 60});

  final Traffic? traffic;

  /// Samples kept per graph: one a second, the last minute.
  final int points;
  final List<double> inRates = <double>[];
  final List<double> outRates = <double>[];
  int _nonZeroSamples = 0;

  /// One sample: the rate of the last whole second, the shown rate over the last 3 s. Listeners hear it only when the
  /// graphs or the rates look different (an idle meter draws no frame).
  void sample() {
    final t = traffic;
    if (t == null) {
      return;
    }
    final (i, o) = t.rate(seconds: 1);
    final ti = inText, to = outText;
    // Fast-path when completely idle: buffer is already flat at 0 and 3 s rate text is unchanged.
    if (i == 0 && o == 0 && _nonZeroSamples == 0 && ti == _inText && to == _outText) {
      if (inRates.length < points) {
        inRates.add(0);
        outRates.add(0);
      }
      return;
    }
    if (i != 0 || o != 0) {
      _nonZeroSamples++;
    }
    inRates.add(i);
    outRates.add(o);
    while (inRates.length > points) {
      final oldI = inRates.removeAt(0);
      final oldO = outRates.removeAt(0);
      if (oldI != 0 || oldO != 0) {
        _nonZeroSamples--;
      }
    }
    final li = graphLine(inRates, points), lo = graphLine(outRates, points);
    if (listEquals(li, _inLine) && listEquals(lo, _outLine) && ti == _inText && to == _outText) {
      return;
    }
    _inLine = li;
    _outLine = lo;
    _inText = ti;
    _outText = to;
    notifyListeners();
  }

  late List<double> _inLine = List<double>.filled(points, 0.0), _outLine = List<double>.filled(points, 0.0);
  String _inText = rateText(0), _outText = rateText(0);

  /// The graph lines: [points] values (the time before the first sample is 0), a 5 s moving average.
  List<double> get inLine => _inLine;
  List<double> get outLine => _outLine;

  (double, double) get shown => traffic?.rate(seconds: 3) ?? (0, 0);
  String get inText => rateText(shown.$1);
  String get outText => rateText(shown.$2);

  /// "This session: In 18.2 MB, Out 2.6 MB, 41,318 packets".
  String get tooltip {
    final t = traffic;
    if (t == null) {
      return 'This session: no network';
    }
    return 'This session: In ${sizeText(t.bytesIn)}, Out ${sizeText(t.bytesOut)}, ${grouped(t.packetsIn + t.packetsOut)} packets';
  }
}

/// "812 B/s", "12.4 KB/s", "1.2 MB/s".
String rateText(double bytesPerSecond) {
  final b = bytesPerSecond.isFinite && bytesPerSecond > 0 ? bytesPerSecond : 0.0;
  if (b < 1024) {
    return '${b.round()} B/s';
  }
  if (b < 1024 * 1024) {
    return '${(b / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB/s';
}

/// "640 B", "18.2 KB", "18.2 MB", "1.4 GB".
String sizeText(int bytes) {
  final b = bytes < 0 ? 0 : bytes;
  if (b < 1024) {
    return '$b B';
  }
  const units = <String>['KB', 'MB', 'GB', 'TB'];
  var v = b / 1024;
  var u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return '${v.toStringAsFixed(1)} ${units[u]}';
}

/// 41318 -> "41,318".
String grouped(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) {
      b.write(',');
    }
    b.write(s[i]);
  }
  return b.toString();
}

/// A graph line of [points] values from the last samples: left padded with 0, smoothed by a moving average of [window].
List<double> graphLine(List<double> samples, int points, {int window = 5}) {
  if (points <= 0) {
    return const <double>[];
  }
  final w = window < 1 ? 1 : window;
  final pad = (points - samples.length).clamp(0, points);
  final skip = (samples.length - points).clamp(0, samples.length);
  double rawAt(int i) => i < pad ? 0.0 : samples[skip + i - pad];
  final out = List<double>.filled(points, 0.0);
  var sum = 0.0;
  var nonZero = 0;
  for (var i = 0; i < points; i++) {
    final add = rawAt(i);
    if (add != 0.0) {
      sum += add;
      nonZero++;
    }
    if (i >= w) {
      final sub = rawAt(i - w);
      if (sub != 0.0) {
        sum -= sub;
        nonZero--;
      }
    }
    if (nonZero <= 0) {
      sum = 0.0;
      out[i] = 0.0;
    } else {
      final count = i + 1 < w ? i + 1 : w;
      out[i] = (sum < 0.0 ? 0.0 : sum) / count;
    }
  }
  return out;
}

/// The top of a graph: the largest value with 10 % room, at least [floor] (1 KB/s): idle traffic stays a flat line near the
/// bottom.
double graphTop(List<double> line, {double floor = 1024}) {
  final mx = line.fold<double>(0, (a, b) => a > b ? a : b) * 1.1;
  return mx < floor ? floor : mx;
}
