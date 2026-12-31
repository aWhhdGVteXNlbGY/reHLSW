/// The text of the Credits window: "# " a heading, `[name](https://address)` a link
/// anywhere in a line, an empty line a gap, `{version}` the version.
const String creditsText = '''
Copyright (C) 2026 triple030 and reHLSW contributors
Licensed under GNU AGPL-3.0-or-later. Comes with ABSOLUTELY NO WARRANTY.
Source code: [github.com/triple030/reHLSW](https://github.com/triple030/reHLSW)

Author: [triple](https://github.com/triple030)

# BUILT WITH
[Flutter](https://flutter.dev) & [Dart](https://dart.dev) - Cross-platform UI framework and runtime (Google, BSD-3-Clause)
[Dart core packages](https://github.com/dart-lang/core) - SHA-256 hashing and FFI bindings (Dart team, BSD-3-Clause)
[material_color_utilities](https://github.com/material-foundation/material-color-utilities) - Perceptual color palette calculations (Google / Material Foundation, Apache-2.0)
[archive](https://github.com/brendan-duncan/archive) - Archive extraction (ZIP, TAR, gzip, bzip2, xz) (Brendan Duncan, MIT)
[posix](https://pub.dev/packages/posix) - POSIX file permission helpers on Linux (Brett Sutton, MIT)
[PointyCastle](https://github.com/bcgit/pc-dart) - Signature verification for app updates (Bouncy Castle, MIT)
[WineTahoma](https://www.winehq.org) - Classic pixel font metrics (Larry Snyder, 2004, LGPL-2.1-or-later, based on Bitstream Vera Sans, Bitstream Inc., 2003)

# COMMUNITY MASTER SERVERS
Valve / Steam Web API (api.steampowered.com) - GoldSrc and Source server lists
[333networks](https://333networks.com) - Unreal, UT99, UT2004, Rune, and GameSpy server lists
[GoneSpy](https://gonespy.com) - Classic GameSpy and UT2004 master server
[QTracker](https://qtracker.com) - GameSpy master server
[GS4u.net](https://gs4u.net) - GameSpy and Steam master server
[OldUnreal](https://github.com/OldUnreal) - Unreal and Unreal Tournament master server
[The Errorist network](https://errorist.eu) - GameSpy and UT2004 master server
master.hypercoop.tk - Classic Unreal and GameSpy master server
[bflist.io](https://bflist.io) - Battlefield 1942, Vietnam, 2, and 2142 server lists
[playbf2.ru](https://playbf2.ru) - Battlefield 2 server list
[SWAT4Stats](https://swat4stats.com) - SWAT 4 server list
[cs16.net](https://cs16.net) - Counter-Strike 1.6 master server
won2.steamlessproject.nl & baseq.fr - WON2 Half-Life and mod master servers
[order-of-phalanx.net](https://order-of-phalanx.net) - WON2 master server
[FWGS server list](https://github.com/FWGS/server-list) - Xash3D FWGS server list
[W3D Hub](https://w3dhub.com) - C&C Renegade and W3D Hub server list
[TribesNext](https://www.tribesnext.com) - Tribes 2 server list
[CryMP](https://crymp.org) - Crysis multiplayer server list
[dpmaster](https://dpmaster.deathmask.net) - Quake 3, Warsow, Warfork, and id Tech 3 master
[ioquake3](https://ioquake3.org) - Quake 3 Arena master server
[QuakeServers](https://www.quakeservers.net) - Quake 2 and QuakeWorld master
[QuakeWorld.nu](https://www.quakeworld.nu) - QuakeWorld master server
[QuakeOne](https://quakeone.com) - NetQuake server list
[ioRTCW](https://github.com/iortcw/iortcw) - Return to Castle Wolfenstein community master
[ET: Legacy](https://www.etlegacy.com) - Wolfenstein: Enemy Territory master server
[JK2MV](https://jk2mv.org) & [JKHub](https://jkhub.org) - Jedi Outcast and Jedi Academy community masters
[cod.pm](https://cod.pm) - Call of Duty 1, 2, and 4 master servers
[Plutonium](https://plutonium.pw) - Call of Duty WaW, BO1, BO2, and MW3 server lists
[IW4x](https://iw4x.io) - Call of Duty MW2 server list
[AlterWare](https://alterware.dev) - Call of Duty client and master infrastructure
[open.mp](https://www.open.mp) - SA-MP and open.mp server list
[MTA:SA](https://multitheftauto.com) - Multi Theft Auto server list
[DDNet](https://ddnet.org) - DDNet and Teeworlds server list
[Odamex](https://odamex.net) & [Zandronum](https://zandronum.com) - Classic Doom multiplayer masters
[Beamdog](https://www.beamdog.com) - Neverwinter Nights: Enhanced Edition server list
[OpenRA](https://www.openra.net) - OpenRA, Combined Arms, and OpenHV server lists
[OpenTTD](https://www.openttd.org) - OpenTTD server list
[Soldat](https://www.soldat.pl) - Soldat server list
[Space Station 14](https://spacestation14.com) - Space Station 14 server hub
[Luanti](https://www.luanti.org) - Luanti public server list
[OpenRCT2](https://openrct2.io) - OpenRCT2 server list
[Wardog Servers](https://wardogservers.com) by @xcausxn - WARDOGS live server API ([Discord](https://discord.gg/ER5bkkm7ba))
[WARDOGS Server List](https://wardogserverlist.com) by @inch - WARDOGS Steam lobby links ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/))
[AssaultCube](https://assault.cubers.net) & [Red Eclipse](https://www.redeclipse.net) - Cube engine master servers (plus sauerbraten.org)
frag-net.com & noccer.de - Unreal Tournament 2004 master servers
ofpisnotdead.com, hosthpc.com, avp2msp.com, retro-core.de - Classic game community masters
excessiveplus.net, fodquake.net, etmaster.net, 1fxmod.org, stvef.org, tjps.eu, daggolin.de, quakehub.net, forbidden.gg - id Tech community masters
[Alien Arena](https://alienarena.org), [Smokin' Guns](https://www.smokin-guns.org), [Tremulous](https://tremulous.net), [Unvanquished](https://unvanquished.net), [Urban Terror](https://www.urbanterror.info), worldofpadman.com - Arena shooter masters

# DATA & LICENSES
[DB-IP](https://db-ip.com) - Offline IP geolocation (DB-IP Country Lite, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), modified binary conversion bundled offline with no external requests)
[Country Flags](https://github.com/hampusborgos/country-flags) - Public Domain local 3:2 flag sprite atlas

# GAME ICONS AND TRADEMARKS
Game and mod icons belong to their respective publishers, studios, and mod authors.
They are shown only to identify supported games and servers and are excluded from AGPL-3.0.
Rights-holder removal requests: rehlsw@proton.me or [GitHub Issues](https://github.com/triple030/reHLSW/issues)

# THANKS & SHOUTOUT
Everyone who keeps old servers & games alive
Timo Stripf
Steamlessproject for 20+ years of running WON2
[333networks](https://333networks.com), [GoneSpy](https://gonespy.com), [bflist.io](https://bflist.io) & [The Errorist network](https://errorist.eu)
The [OpenSpy](https://openspy.net) team for years of keeping classic GameSpy multiplayer alive
dpmaster and the community master servers
Juri Hahn for the gs4u master server & [GS4u.net](https://gs4u.net)
M. Duivenvoorde for master.hypercoop.tk
Smirftsch for [OldUnreal](https://github.com/OldUnreal) & their master server
[order-of-phalanx.net](https://order-of-phalanx.net) for their WON2 master server
ben from NDLP for his WON2 master server & cstrike.ndlp.info
[a1batross](https://github.com/a1batross) ([FWGS](https://github.com/FWGS)) for Xash3D FWGS and their server list
The whole WON2 community for keeping it going
Cnegurozka for betastrike.net
CS Beta 6.1 Discord
Ch0wW from BaseQ.fr for his HLDS docker images, WON2 master server & gameservers
Eisbaer for his support & eisbaer.essentrix.net
BAILOPAN for AMXX & CSDM
[ReHLDS team](https://github.com/rehlds/ReHLDS) for their incredible work
YaPB team for their incredible work
DAXS - Dachschaden for the good times in Wardogs
@xcausxn for [Wardog Servers](https://wardogservers.com) and the WARDOGS API
@inch for [WARDOGS Server List](https://wardogserverlist.com) and Steam lobby join links
schuh
w0000tz
huetchentraeger
ScreaMisKing
nonni
Chrizhype
Holly
Bzdelnick
croniXs
\$ilver\$oldier
Marcus for hl.la10cy.net
hypE
Froop
The old Warsow community
DM17*ELITE'Z* server
''';

/// One piece of a credits line: text and its https address ('' = plain text).
typedef CreditsPiece = ({String text, String url});

/// One line of the credits: kind 0 text, 1 heading, 2 gap.
class CreditsLine {
  const CreditsLine(this.kind, this.pieces);
  final int kind;
  final List<CreditsPiece> pieces;
  String get text => pieces.map((p) => p.text).join();
}

final RegExp _link = RegExp(r'\[([^\]]+)\]\((https://[^\s)]+)\)');

/// Matches candidate bare hostnames in plain text; further filtered by boundaries and [_knownDomainTlds].
final RegExp _bareDomainRx = RegExp(
  r'[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?)+',
);

/// Known public TLDs linked automatically in credits text (excludes file extensions such as exe, dll, pk3, txt, cfg).
const Set<String> _knownDomainTlds = <String>{
  'com', 'net', 'org', 'info', 'io', 'gg', 'dev', 'app', 'co', 'me', 'tv', 'cc', 'pw', 'nu', 'mp', 'xyz', 'pro', 'live',
  'eu', 'fr', 'de', 'nl', 'tk', 'ru', 'pl', 'uk', 'us', 'ca', 'au', 'ch', 'at', 'be', 'dk', 'fi', 'no', 'se', 'is', 'ie',
  'cz', 'sk', 'hu', 'ro', 'bg', 'hr', 'rs', 'si', 'es', 'it', 'pt', 'gr', 'tr', 'ua', 'lt', 'lv', 'ee', 'jp', 'kr', 'tw',
  'br', 'mx', 'ar', 'cl', 'nz', 'za', 'sg', 'hk', 'in', 'edu', 'gov',
};

bool _isBoundaryBeforeDomain(String s, int start) {
  if (start == 0) {
    return true;
  }
  final prev = s.codeUnitAt(start - 1);
  // Reject emails (user@domain), URLs with explicit schemes (http://domain), paths (a/domain), or attached words.
  if (prev == 0x40 /* @ */ || prev == 0x2F /* / */ || prev == 0x5C /* \ */ || prev == 0x3A /* : */ || prev == 0x2E /* . */ || prev == 0x2D /* - */ || prev == 0x5F /* _ */) {
    return false;
  }
  final isAlnum = (prev >= 0x30 && prev <= 0x39) || (prev >= 0x41 && prev <= 0x5A) || (prev >= 0x61 && prev <= 0x7A);
  return !isAlnum;
}

bool _isBoundaryAfterDomain(String s, int end) {
  if (end >= s.length) {
    return true;
  }
  final next = s.codeUnitAt(end);
  if (next == 0x40 /* @ */ || next == 0x2F /* / */ || next == 0x5C /* \ */ || next == 0x2D /* - */ || next == 0x5F /* _ */) {
    return false;
  }
  if (next == 0x2E /* . */ && end + 1 < s.length) {
    final afterDot = s.codeUnitAt(end + 1);
    final isAlnum = (afterDot >= 0x30 && afterDot <= 0x39) || (afterDot >= 0x41 && afterDot <= 0x5A) || (afterDot >= 0x61 && afterDot <= 0x7A);
    if (isAlnum) {
      return false;
    }
  }
  final isAlnum = (next >= 0x30 && next <= 0x39) || (next >= 0x41 && next <= 0x5A) || (next >= 0x61 && next <= 0x7A);
  return !isAlnum;
}

void _appendPlainWithDomains(String seg, List<CreditsPiece> out) {
  if (seg.isEmpty) {
    return;
  }
  var at = 0;
  for (final m in _bareDomainRx.allMatches(seg)) {
    final cand = m.group(0)!;
    if (!_isBoundaryBeforeDomain(seg, m.start) || !_isBoundaryAfterDomain(seg, m.end)) {
      continue;
    }
    final lastDot = cand.lastIndexOf('.');
    if (lastDot <= 0 || lastDot >= cand.length - 1) {
      continue;
    }
    final tld = cand.substring(lastDot + 1).toLowerCase();
    if (!_knownDomainTlds.contains(tld)) {
      continue;
    }
    final url = 'https://${cand.toLowerCase()}';
    if (Uri.tryParse(url)?.host.isEmpty ?? true) {
      continue;
    }
    if (m.start > at) {
      out.add((text: seg.substring(at, m.start), url: ''));
    }
    out.add((text: cand, url: url));
    at = m.end;
  }
  if (at < seg.length) {
    out.add((text: seg.substring(at), url: ''));
  }
}

/// The lines of [text] (at most 400): leading blank lines dropped, `{version}` replaced, links only https.
/// Both explicit `[label](https://...)` links and bare domains become clickable `https://` pieces.
List<CreditsLine> creditsLines(String version, {String text = creditsText}) {
  final out = <CreditsLine>[];
  var lead = true;
  for (final raw in text.replaceAll('\r', '').split('\n').take(400)) {
    final t = raw.trimRight().replaceAll('{version}', version);
    if (lead && t.isEmpty) {
      continue;
    }
    lead = false;
    if (t.isEmpty) {
      out.add(const CreditsLine(2, []));
      continue;
    }
    final head = t.startsWith('# ');
    final s = head ? t.substring(2) : t;
    final pieces = <CreditsPiece>[];
    var at = 0;
    for (final m in _link.allMatches(s)) {
      if (m.start > at) {
        _appendPlainWithDomains(s.substring(at, m.start), pieces);
      }
      pieces.add((text: m[1]!, url: m[2]!));
      at = m.end;
    }
    if (at < s.length) {
      _appendPlainWithDomains(s.substring(at), pieces);
    }
    out.add(CreditsLine(head ? 1 : 0, pieces));
  }
  while (out.isNotEmpty && out.last.kind == 2) {
    out.removeLast();
  }
  return out;
}
