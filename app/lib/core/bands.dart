import 'dart:math' as math;

/// The bands under the server list (06 S0), top to bottom in this order; Filters always last.
enum Band { info, rcon, filters }

/// One open band: the height it asks for and the least it takes.
class BandAsk {
  const BandAsk(this.band, this.wanted, this.min);
  final Band band;
  final double wanted;
  final double min;
}

/// Heights of the open bands in [room] (the height the list leaves: content minus the list's minimum).
/// Each band gets its height; when they do not fit, the upper bands give way first, down to their minimum.
List<double> stackBands(double room, List<BandAsk> bands) {
  final h = [for (final b in bands) math.max(b.wanted, b.min)];
  var over = h.fold<double>(0, (a, b) => a + b) - room;
  for (var i = 0; i < h.length && over > 0; i++) {
    final cut = math.min(over, h[i] - bands[i].min);
    h[i] -= cut;
    over -= cut;
  }
  return h;
}

/// The largest height band [i] may take by its splitter: what the list gives above its minimum.
double bandMax(double room, List<double> heights, int i) {
  var others = 0.0;
  for (var k = 0; k < heights.length; k++) {
    if (k != i) {
      others += heights[k];
    }
  }
  return math.max(heights[i], room - others);
}

/// Widths of the Preview band's columns (06 S0): info, Players, Cvars, and optional desktop Map preview.
/// A hidden panel gives its width to the others. [info] and [playersW] are the dragged widths (null: the design's,
/// growing proportionally when the window is wider than the compact reference frame); Cvars takes the rest.
/// Minimums: info 240, Players 200, Cvars 220 (180 when Map preview is shown); with less room the minimums win from
/// the right. When [mapPreview] is true, the right-hand Map slot is shown only if the band has comfortable width for
/// all visible columns without squishing; otherwise `mapPreview` is 0 and the standard layout is used.
({double info, double players, double cvars, double mapPreview}) bandColumns(
  double width, {
  required bool players,
  required bool cvars,
  bool mapPreview = false,
  double? info,
  double? playersW,
  double gap = 18,
  double infoDesign = 316,
  double playersDesign = 300,
  double infoMin = 240,
  double playersMin = 200,
  double cvarsMin = 220,
  double mapPreviewMin = 200,
  double mapPreviewDesign = 220,
  double mapPreviewMax = 256,
  double infoMax = double.infinity,
}) {
  final scale = infoDesign / 316.0;
  if (mapPreview) {
    final previewParts = 2 + (players ? 1 : 0) + (cvars ? 1 : 0);
    final previewAvail = width - gap * (previewParts - 1);
    final slimmerCvarsMin = math.min(cvarsMin, (180.0 * scale).roundToDouble());
    final reqInfo = info != null ? math.max(infoMin, info) : infoMin;
    final reqPlayers = players ? (playersW != null ? math.max(playersMin, playersW) : playersMin) : 0.0;
    final reqCvars = cvars ? slimmerCvarsMin : 0.0;
    final needed = reqInfo + reqPlayers + reqCvars + mapPreviewMin;
    if (previewAvail >= needed) {
      if (!players && !cvars) {
        final mp = math.min(mapPreviewMax, math.max(mapPreviewMin, mapPreviewDesign)).roundToDouble();
        final iw = (previewAvail - mp).clamp(infoMin, previewAvail - mapPreviewMin);
        return (info: iw, players: 0, cvars: 0, mapPreview: previewAvail - iw);
      }
      if (!players || !cvars) {
        final restMin = players ? playersMin : slimmerCvarsMin;
        final refDesign = infoDesign + (players ? playersDesign : (200.0 * scale).roundToDouble()) + mapPreviewDesign;
        final extra = math.max(0.0, previewAvail - refDesign);
        final mp = (mapPreviewDesign + extra * 0.15).clamp(mapPreviewMin, mapPreviewMax).roundToDouble();
        final rem = previewAvail - mp;
        var iw = info ?? math.min(infoMax, (infoDesign + extra * 0.20).roundToDouble());
        iw = iw.clamp(infoMin, math.max(infoMin, rem - restMin));
        final rest = rem - iw;
        return (info: iw, players: players ? rest : 0, cvars: cvars ? rest : 0, mapPreview: mp);
      }
      // Four columns: info, Players, slimmer Cvars, Map preview.
      final infoSlimDesign = (276.0 * scale).roundToDouble();
      final playersSlimDesign = (240.0 * scale).roundToDouble();
      final cvarsSlimDesign = (200.0 * scale).roundToDouble();
      final refTotal = infoSlimDesign + playersSlimDesign + cvarsSlimDesign + mapPreviewDesign;
      final extra = math.max(0.0, previewAvail - refTotal);
      final mp = (mapPreviewDesign + extra * 0.15).clamp(mapPreviewMin, mapPreviewMax).roundToDouble();
      final rem = previewAvail - mp;
      final remExtra = math.max(0.0, rem - (infoSlimDesign + playersSlimDesign + cvarsSlimDesign));
      var iw = info ?? math.min(infoMax, (infoSlimDesign + remExtra * (playersW == null ? 0.28 : 0.40)).roundToDouble());
      var pw = playersW ?? (playersSlimDesign + remExtra * (info == null ? 0.36 : 0.50)).roundToDouble();
      iw = iw.clamp(infoMin, math.max(infoMin, rem - playersMin - slimmerCvarsMin));
      pw = pw.clamp(playersMin, math.max(playersMin, rem - iw - slimmerCvarsMin));
      final cw = rem - iw - pw;
      if (cw >= slimmerCvarsMin) {
        return (info: iw, players: pw, cvars: cw, mapPreview: mp);
      }
    }
  }
  final parts = 1 + (players ? 1 : 0) + (cvars ? 1 : 0);
  final avail = width - gap * (parts - 1);
  if (!players && !cvars) {
    return (info: avail, players: 0, cvars: 0, mapPreview: 0);
  }
  if (!players || !cvars) {
    // two parts: above the 1200 px reference width both grow proportionally unless info was dragged
    final restMin = players ? playersMin : cvarsMin;
    final refAvail = (990.0 - 18.0) * scale;
    final extra = math.max(0.0, avail - refAvail);
    var iw = info ?? math.min(infoMax, (infoDesign + extra * 0.15).roundToDouble());
    iw = iw.clamp(infoMin, math.max(infoMin, avail - restMin));
    final rest = avail - iw;
    return (info: iw, players: players ? rest : 0, cvars: cvars ? rest : 0, mapPreview: 0);
  }
  // three parts: above the 1200 px reference width (954 = 316 + 300 + 338) distribute extra across un-dragged panels
  final cvarsDesign = 338.0 * scale;
  final extra = math.max(0.0, avail - (infoDesign + playersDesign + cvarsDesign));
  var iw = info ?? math.min(infoMax, (infoDesign + extra * (playersW == null ? 0.28 : 0.40)).roundToDouble());
  var pw = playersW ?? (playersDesign + extra * (info == null ? 0.36 : 0.50)).roundToDouble();
  iw = iw.clamp(infoMin, math.max(infoMin, avail - playersMin - cvarsMin));
  pw = pw.clamp(playersMin, math.max(playersMin, avail - iw - cvarsMin));
  return (info: iw, players: pw, cvars: avail - iw - pw, mapPreview: 0);
}
