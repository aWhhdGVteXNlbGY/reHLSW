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
/// A hidden panel gives its width to the others. [info], [playersW], and [cvarsW] are the dragged widths (null: the
/// design's, growing proportionally when the window is wider than the compact reference frame); Cvars or Map takes the
/// rest. Minimums: info 240, Players 240 (200 when Map preview is shown), Cvars 220 (180 when Map preview is shown); with less room the minimums win
/// from the right. When [mapPreview] is true, the right-hand Map slot is shown whenever the band can satisfy all visible
/// column minimums; during grip drags, Map and un-dragged columns yield down to their minimums without collapsing Map.
({double info, double players, double cvars, double mapPreview}) bandColumns(
  double width, {
  required bool players,
  required bool cvars,
  bool mapPreview = false,
  double? info,
  double? playersW,
  double? cvarsW,
  double gap = 18,
  double infoDesign = 316,
  double playersDesign = 300,
  double infoMin = 240,
  double playersMin = 240,
  double cvarsMin = 220,
  double mapPreviewMin = 200,
  double mapPreviewDesign = 212,
  double mapPreviewMax = double.infinity,
  double infoMax = double.infinity,
}) {
  final scale = infoDesign / 316.0;
  if (mapPreview) {
    final previewParts = 2 + (players ? 1 : 0) + (cvars ? 1 : 0);
    final previewAvail = width - gap * (previewParts - 1);
    final slimmerPlayersMin = math.min(playersMin, (200.0 * scale).roundToDouble());
    final slimmerCvarsMin = math.min(cvarsMin, (180.0 * scale).roundToDouble());
    final neededMin = infoMin + (players ? slimmerPlayersMin : 0.0) + (cvars ? slimmerCvarsMin : 0.0) + mapPreviewMin;
    if (previewAvail >= neededMin) {
      if (!players && !cvars) {
        final maxMp = math.min(mapPreviewMax, previewAvail - infoMin);
        if (maxMp >= mapPreviewMin) {
          final maxIw = math.max(infoMin, previewAvail - mapPreviewMin);
          var iw = (info ?? math.min(infoMax, infoDesign)).clamp(infoMin, maxIw).roundToDouble();
          var mp = previewAvail - iw;
          if (mp > maxMp) {
            mp = maxMp;
            iw = previewAvail - mp;
          }
          return (info: iw, players: 0, cvars: 0, mapPreview: mp);
        }
      } else if (!players || !cvars) {
        // Three columns: Info plus equal-width table (Players or Cvars) and Map preview.
        final restMin = players ? slimmerPlayersMin : slimmerCvarsMin;
        final maxMp = math.min(mapPreviewMax, previewAvail - infoMin - restMin);
        if (maxMp >= mapPreviewMin) {
          final refDesign = infoDesign + restMin + mapPreviewMin;
          final extra = math.max(0.0, previewAvail - refDesign);
          final maxIw = math.max(infoMin, previewAvail - restMin - mapPreviewMin);
          final draggedTbl = players ? playersW : cvarsW;
          var iw = info ?? math.min(infoMax, (infoDesign + extra * 0.15).roundToDouble());
          if (info == null && draggedTbl != null) {
            final wantTbl = draggedTbl.clamp(restMin, math.max(restMin, previewAvail - infoMin - mapPreviewMin));
            iw = math.min(iw, previewAvail - wantTbl - mapPreviewMin);
          }
          iw = iw.clamp(infoMin, maxIw);
          final rem = previewAvail - iw;
          var tbl = draggedTbl != null
              ? draggedTbl.clamp(restMin, math.max(restMin, rem - mapPreviewMin)).toDouble()
              : (rem / 2.0).floorToDouble();
          var mp = rem - tbl;
          if (mp > maxMp) {
            mp = maxMp;
            tbl = rem - mp;
          } else if (mp < mapPreviewMin) {
            mp = mapPreviewMin;
            tbl = rem - mp;
          } else if (tbl < restMin) {
            tbl = restMin;
            mp = rem - tbl;
          }
          if (tbl >= restMin && mp >= mapPreviewMin) {
            return (info: iw, players: players ? tbl : 0, cvars: cvars ? tbl : 0, mapPreview: mp);
          }
        }
      } else {
        // Four columns: Info, then Players, Cvars, and Map preview sharing remaining space equally (flex 1 each).
        final maxMp = math.min(mapPreviewMax, previewAvail - infoMin - slimmerPlayersMin - slimmerCvarsMin);
        if (maxMp >= mapPreviewMin) {
          final infoSlimDesign = (264.0 * scale).roundToDouble();
          final refTotal = infoSlimDesign + slimmerPlayersMin + slimmerCvarsMin + mapPreviewMin;
          final extra = math.max(0.0, previewAvail - refTotal);
          final maxIw = math.max(infoMin, previewAvail - slimmerPlayersMin - slimmerCvarsMin - mapPreviewMin);
          var iw = info ?? math.min(infoMax, (infoSlimDesign + extra * 0.14).roundToDouble());
          if (info == null && playersW != null) {
            // Yield un-dragged info down toward infoMin when the user widens Players.
            final wantPw = playersW.clamp(slimmerPlayersMin, math.max(slimmerPlayersMin, previewAvail - infoMin - slimmerCvarsMin - mapPreviewMin));
            iw = math.min(iw, previewAvail - wantPw - slimmerCvarsMin - mapPreviewMin);
          }
          if (info == null && cvarsW != null) {
            final basePw = playersW != null
                ? playersW.clamp(slimmerPlayersMin, math.max(slimmerPlayersMin, previewAvail - infoMin - slimmerCvarsMin - mapPreviewMin))
                : slimmerPlayersMin;
            final wantCw = cvarsW.clamp(slimmerCvarsMin, math.max(slimmerCvarsMin, previewAvail - infoMin - basePw - mapPreviewMin));
            iw = math.min(iw, previewAvail - basePw - wantCw - mapPreviewMin);
          }
          iw = iw.clamp(infoMin, maxIw);
          final rem = previewAvail - iw;
          double pw, cw, mp;
          if (playersW != null && cvarsW != null) {
            pw = playersW.clamp(slimmerPlayersMin, math.max(slimmerPlayersMin, rem - slimmerCvarsMin - mapPreviewMin));
            final rem2 = rem - pw;
            cw = cvarsW.clamp(slimmerCvarsMin, math.max(slimmerCvarsMin, rem2 - mapPreviewMin));
            mp = rem2 - cw;
            if (mp > maxMp) {
              mp = maxMp;
              cw = rem2 - mp;
            } else if (mp < mapPreviewMin) {
              mp = mapPreviewMin;
              cw = rem2 - mp;
            }
          } else if (playersW != null) {
            pw = playersW.clamp(slimmerPlayersMin, math.max(slimmerPlayersMin, rem - slimmerCvarsMin - mapPreviewMin));
            final rem2 = rem - pw;
            cw = (rem2 / 2.0).floorToDouble();
            mp = rem2 - cw;
            if (mp > maxMp) {
              mp = maxMp;
              cw = rem2 - mp;
            } else if (mp < mapPreviewMin) {
              mp = mapPreviewMin;
              cw = rem2 - mp;
            } else if (cw < slimmerCvarsMin) {
              cw = slimmerCvarsMin;
              mp = rem2 - cw;
            }
          } else if (cvarsW != null) {
            final each = (rem / 3.0).floorToDouble();
            cw = cvarsW.clamp(slimmerCvarsMin, math.max(slimmerCvarsMin, rem - slimmerPlayersMin - mapPreviewMin));
            pw = each.clamp(slimmerPlayersMin, math.max(slimmerPlayersMin, rem - cw - mapPreviewMin));
            mp = rem - pw - cw;
            if (mp > maxMp) {
              mp = maxMp;
              pw = math.max(slimmerPlayersMin, rem - cw - mp);
            } else if (mp < mapPreviewMin) {
              mp = mapPreviewMin;
              pw = math.max(slimmerPlayersMin, rem - cw - mp);
              cw = rem - pw - mp;
            }
          } else {
            final each = (rem / 3.0).floorToDouble();
            if (each >= slimmerPlayersMin && each >= slimmerCvarsMin && each >= mapPreviewMin && (rem - each * 2) <= maxMp) {
              pw = each;
              cw = each;
              mp = rem - pw - cw;
            } else {
              mp = each.clamp(mapPreviewMin, maxMp);
              final rem2 = rem - mp;
              pw = math.max(slimmerPlayersMin, (rem2 / 2.0).floorToDouble());
              cw = rem2 - pw;
              if (cw < slimmerCvarsMin) {
                cw = slimmerCvarsMin;
                pw = rem2 - cw;
              }
            }
          }
          if (pw >= slimmerPlayersMin && cw >= slimmerCvarsMin && mp >= mapPreviewMin) {
            return (info: iw, players: pw, cvars: cw, mapPreview: mp);
          }
        }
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
