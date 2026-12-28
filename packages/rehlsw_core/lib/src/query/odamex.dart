/// Odamex (Doom): int32 777123, answer int32 5560020 (02-queries rule 60).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'doom_wads.dart';
import 'native.dart';
import 'record.dart';

final Uint8List odamexRequest = Uint8List.fromList([0xA3, 0xDB, 0x0B, 0x00]);
const int odamexMaxWads = 32;

String _cs(ByteReader rd, int max) {
  final e = indexOfByte(rd.b, 0, rd.pos);
  if (e < 0 || e - rd.pos > max) throw const PacketError('odamex string');
  final t = rawText(latin1Of(rd.b, rd.pos, e), RawText.latin1);
  rd.pos = e + 1;
  return t;
}

NativeAnswer? buildOdamex(GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  final rd = ByteReader(r[0]!, 8);
  final name = _cs(rd, 200);
  final np = rd.u8(), mx = rd.u8();
  final map = _cs(rd, 200);
  final nw = rd.u8();
  final wads = <String>[];
  for (var i = 0; i < nw && i < odamexMaxWads; i++) {
    wads.add(_cs(rd, 200));
  }
  final rules = <(String, String)>[if (wads.isNotEmpty) ('wads', TextSafe.clean(wads.join(', '), 200))];
  var mode = '';
  var ver = '';
  var password = false;
  try {
    for (var i = odamexMaxWads; i < nw; i++) {
      _cs(rd, 200);
    }
    final dm = rd.u8();
    rd.u8(); // skill
    final teamplay = rd.u8();
    final ctf = rd.u8();
    if (ctf != 0) {
      mode = 'Capture the Flag';
    } else if (dm != 0 && teamplay != 0) {
      mode = 'Team Deathmatch';
    } else if (dm != 0) {
      mode = 'Deathmatch';
    } else {
      mode = 'Co-op';
    }
    final afterHeaderPos = rd.pos;
    if (np == 0) {
      for (var i = 0; i < nw; i++) {
        _cs(rd, 64); // WAD MD5
      }
      _cs(rd, 256); // website
      if (teamplay != 0 || ctf != 0) {
        rd.u32le(); // scorelimit
        for (var t = 0; t < 3; t++) {
          if (rd.u8() != 0) rd.i32le();
        }
      }
      rd.u16le(); // legacy protocol version
      _cs(rd, 256); // email
      rd.u16le(); // timelimit
      rd.u16le(); // timeleft
      rd.u16le(); // fraglimit
      for (var i = 0; i < 14; i++) {
        rd.u8(); // server boolean flags
      }
      while (rd.left >= 4) {
        final tag = rd.u32le();
        if (tag == 0x01020304) {
          rd.u16le(); // maxplayers
        } else if (tag == 0x01020305) {
          final pwByte = rd.u8();
          rd.u8(); // revision
          final minorPatch = rd.u8();
          final major = rd.u32le();
          password = pwByte != 0;
          if (major >= 1 && major <= 99 && minorPatch <= 99) {
            ver = '$major.${minorPatch ~/ 10}.${minorPatch % 10}';
          }
        } else {
          break;
        }
      }
    }
    if (ver.isEmpty) {
      final b = rd.b;
      for (var i = afterHeaderPos; i + 17 <= b.length; i++) {
        if (b[i] == 0x04 &&
            b[i + 1] == 0x03 &&
            b[i + 2] == 0x02 &&
            b[i + 3] == 0x01 &&
            b[i + 6] == 0x05 &&
            b[i + 7] == 0x03 &&
            b[i + 8] == 0x02 &&
            b[i + 9] == 0x01) {
          final pwByte = b[i + 10];
          final rev = b[i + 11];
          final minorPatch = b[i + 12];
          final major = b[i + 13] | (b[i + 14] << 8) | (b[i + 15] << 16) | (b[i + 16] << 24);
          if (pwByte <= 1 && rev <= 10 && minorPatch <= 99 && major >= 1 && major <= 99) {
            password = pwByte != 0;
            ver = '$major.${minorPatch ~/ 10}.${minorPatch % 10}';
            break;
          }
        }
      }
    }
  } on PacketError {
    // Keep header and WAD list intact on truncated or legacy packets.
  }
  // the first wad after odamex.wad is the IWAD: it decides Doom or Doom II, another one is the mod (03 rule 20d)
  final iwad = TextSafe.clean(wads.where((w) => w.toLowerCase() != 'odamex.wad').firstOrNull ?? '', 64);
  final f = nativeRecord(d, name, np < mx ? np : mx, mx, map, ping, from, password, mode, ver, iwad.isEmpty ? null : (ciMap<String>()..['iwad'] = iwad));
  return NativeAnswer(f.copyWith(folder: doomConversionOf(iwad), gameKey: d.key), [], rules);
}
