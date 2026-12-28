// What a page shows of a server it cannot ask: the Preview without the latency graph, the Ping line and a count of
// cvars, the empty tables with a link to the desktop app, and a list without the Latency column. The desktop keeps
// all of it.
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/band_data.dart';
import 'package:rehlsw/core/host_caps.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show FilterBand, footerNote;
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/info_window.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show showAddServer;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/desktop_app.dart';
import 'package:rehlsw/ui/widgets/menus.dart' show HoverTip;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

const String home = 'https://github.com/triple030/reHLSW';
const String plain = 'Live server queries require the desktop app.';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// A network that knows a server as a feed does: its row, no players and no cvars.
class _FeedNet extends FakeNet {
  _FeedNet({super.internet});

  @override
  Future<LiveResult> live(GameDef d, String host, int port, int qport) async =>
      LiveResult()..info = internet[d.name]?.where((r) => r.host == host && r.port == port).firstOrNull;
}

/// A page's answer to a list it has no feed for.
class _NoFeedNet extends FakeNet {
  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
  }) async => InternetResult(const [], note: needsDesktopNote);
}

/// The colours of [skin].
RehlswColors colorsOf(String skin) {
  if (skin == 'reHLSW' || skin == 'reHLSW Bright') {
    return skin == 'reHLSW' ? RehlswColors.dark : RehlswColors.bright;
  }
  final m = model();
  useSkin(m, skin);
  final c = UiSettings(m.settings).colors;
  m.dispose();
  return c;
}

/// The Preview of the first Quake 3 server, with or without queries of the host's own.
Future<(ServersModel, DetailsController)> pumpBand(WidgetTester t, {required bool queries, String skin = 'reHLSW'}) async {
  await faces(t);
  t.view.physicalSize = const Size(1200, 400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final m = model(net: _FeedNet(internet: q3Net().internet));
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  m.select(m.view.first);
  final ui = UiSettings(m.settings)..setInfo(true);
  final ctl = DetailsController(m, tick: const Duration(hours: 1), queries: queries);
  addTearDown(ctl.dispose);
  ctl.follow(true);
  await t.pumpWidget(
    RehlswHost(
      key: UniqueKey(),
      colors: colorsOf(skin),
      child: DetailsBand(controller: ctl, ui: ui, height: 300, onResize: (_) {}, onCollapse: () {}),
    ),
  );
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  await t.pump();
  await t.pump();
  return (m, ctl);
}

/// The link inside [hint]: its span, and a place on its words.
(TextSpan, Offset) linkOf(WidgetTester t, Finder hint) {
  final text = find.descendant(of: hint, matching: find.byType(RichText));
  final links = <(TextSpan, int)>[];
  var seen = 0;
  // the spans in the order of their letters
  t.widget<RichText>(text).text.visitChildren((s) {
    if (s is TextSpan) {
      if (s.recognizer != null) {
        links.add((s, seen));
      }
      seen += s.text?.length ?? 0;
    }
    return true;
  });
  final (link, from) = links.single;
  final box = t.renderObject<RenderParagraph>(text);
  final at = box.getBoxesForSelection(TextSelection(baseOffset: from, extentOffset: from + link.text!.length)).first.toRect();
  return (link, box.localToGlobal(at.center));
}

void main() {
  late List<String> opened;

  setUp(() {
    opened = <String>[];
    final before = openDesktopApp;
    openDesktopApp = opened.add;
    addTearDown(() => openDesktopApp = before);
  });

  group('a text with the words of a link', () {
    test('is cut at its marks', () {
      expect(trMarked('Live server queries require the [[desktop app]].'), (before: 'Live server queries require the ', marked: 'desktop app', after: '.'));
      expect(trMarked('[[Here]] it starts'), (before: '', marked: 'Here', after: ' it starts'));
      expect(trMarked('No link in it.'), (before: 'No link in it.', marked: '', after: ''));
    });

    test('never shows a mark, whatever a file says', () {
      expect(trMarked('One [[ without its end'), (before: 'One  without its end', marked: '', after: ''));
      expect(trMarked('Its end ]] alone'), (before: 'Its end  alone', marked: '', after: ''));
      expect(trMarked('[[a]] and [[b]]'), (before: '', marked: 'a', after: ' and b'));
      expect(trUnmarked('Live server queries require the [[desktop app]].'), plain);
      expect(trUnmarked('No link in it.'), 'No link in it.');
    });

    test('has its link in every language, and reads as the plain sentence does', () {
      addTearDown(() => Lang.use('English', const <String, String>{}));
      final files = Directory('../data/lang').listSync().whereType<File>().where((f) => f.path.endsWith('.txt') && !f.path.endsWith('_template.txt')).toList();
      expect(files.length, 28);
      for (final f in files) {
        final lang = f.uri.pathSegments.last.replaceAll('.txt', '');
        Lang.use(lang, plat.Languages.parse(f.readAsLinesSync()));
        final text = trMarked(needsDesktopQueriesNote);
        expect(text.marked.trim(), isNotEmpty, reason: lang);
        expect('${text.before}${text.marked}${text.after}', tr(needsDesktopText), reason: lang);
        expect(tr(needsDesktopText), isNot(plain), reason: '$lang has its own words');
        expect(tr(needsDesktopText).contains('['), isFalse, reason: lang);
      }
    });
  });

  test('the note of a list without a feed stays the mark of the model, the footer shows the plain sentence', () async {
    expect(needsDesktopNote, 'Live UDP browsing for this game requires the desktop app.');
    expect((shownNote(needsDesktopNote), shownNote('No network here.'), shownNote('')), (plain, 'No network here.', ''));
    final m = model(net: _NoFeedNet());
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.internetList?.note, needsDesktopNote);
    expect(m.listNeedsDesktop, isTrue);
    expect(footerNote(m), plain);
    m.dispose();
  });

  group('the hints of the tables', () {
    test('link to the desktop app where the host asks no server, and stay as they were where it does', () async {
      for (final queries in const <bool>[false, true]) {
        final m = model(net: _FeedNet(internet: q3Net().internet));
        m.chooseGame(q3);
        await pumpEventQueue();
        m.select(m.view.first);
        final ctl = DetailsController(m, tick: const Duration(hours: 1), queries: queries);
        expect((ctl.playersHint(0), ctl.cvarsHint()), (null, null), reason: 'nothing before the first answer');
        ctl.follow(true);
        await pumpEventQueue();
        expect(ctl.tried, isTrue);
        if (queries) {
          expect(ctl.playersHint(0), isNot(needsDesktopQueriesNote));
          expect(ctl.cvarsHint(), bandNoCvars);
        } else {
          expect((ctl.playersHint(0), ctl.cvarsHint()), (needsDesktopQueriesNote, needsDesktopQueriesNote));
        }
        expect(ctl.unpinged(m.view.first), !queries);
        ctl.dispose();
        m.dispose();
      }
    });
  });

  testWidgets('Preview of a page: no graph, no Ping line, no count of cvars, and the rows move up', (t) async {
    await pumpBand(t, queries: true);
    expect(t.takeException(), isNull);
    expect((find.byType(BandGraph).evaluate().length, find.text('Ping:').evaluate().length, key('details:ping').evaluate().length), (1, 1, 1));
    expect(find.text('0'), findsWidgets);
    expect(find.text('0 cvars'), findsNothing);
    expect(find.byType(DesktopQueryHint), findsNothing);
    expect(find.text(bandNoCvars), findsOneWidget);
    final desktopTop = t.getTopLeft(find.text('Map').first).dy;

    await pumpBand(t, queries: false);
    expect(t.takeException(), isNull);
    expect((find.byType(BandGraph).evaluate().length, find.text('Ping:').evaluate().length, key('details:ping').evaluate().length), (0, 0, 0));
    expect(find.text('0 cvars'), findsNothing);
    expect(find.text(bandNoCvars), findsNothing);
    expect((key('details:live').evaluate().length, key('details:snapshot').evaluate().length, key('details:refresh').evaluate().length), (0, 1, 0));
    expect(find.text('Limits'), findsNothing);
    expect(find.text('AddOns'), findsNothing);
    expect(find.text('None'), findsNothing);
    expect((key('hint:players').evaluate().length, key('hint:cvars').evaluate().length, key('details:snapshot-hint').evaluate().length), (1, 1, 1));
    expect(find.byType(DesktopQueryHint), findsNWidgets(3));
    expect(find.textContaining(plain, findRichText: true), findsNWidgets(2));
    // the place of the graph and of the Ping line is given back
    const m = RehlswMetrics.design;
    expect(desktopTop - t.getTopLeft(find.text('Map').first).dy, greaterThanOrEqualTo(m.heightPingGraphBand + m.rowInfo));
    // the name of the server and its fields are still there
    expect(find.byType(BandTitle), findsOneWidget);
    expect(find.text('Game'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the words of the link open the page of the desktop app, the other words nothing', (t) async {
    await pumpBand(t, queries: false);
    final (link, at) = linkOf(t, key('hint:players'));
    expect(link.text, 'desktop app');
    expect((link.mouseCursor, link.style!.decoration), (SystemMouseCursors.click, TextDecoration.underline));
    await t.tapAt(at);
    await t.pump();
    expect(opened, <String>[home]);
    // the start of the sentence is no link
    final hint = t.getRect(find.descendant(of: key('hint:players'), matching: find.byType(RichText)));
    await t.tapAt(hint.centerLeft + const Offset(6, 0));
    await t.pump();
    expect(opened, <String>[home]);
    // the other table has its own
    await t.tapAt(linkOf(t, key('hint:cvars')).$2);
    await t.pump();
    expect(opened, <String>[home, home]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the link takes the keyboard, shows it, and says that it is a link', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(const RehlswHost(child: SizedBox(width: 400, child: DesktopQueryHint())));
    expect(t.getSemantics(find.bySemanticsLabel(plain)), isSemantics(isLink: true, hasTapAction: true, isFocusable: true));
    final rest = linkOf(t, find.byType(DesktopQueryHint)).$1.style!.color;
    final node = Focus.of(t.element(find.byType(RichText)));
    node.requestFocus();
    await t.pump();
    await t.pump();
    expect(node.hasPrimaryFocus, isTrue);
    expect(linkOf(t, find.byType(DesktopQueryHint)).$1.style!.color, isNot(rest));
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(opened, <String>[home, home]);
    semantics.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the pointer over the link gets a hand, and the link is built with one recognizer for its life', (t) async {
    await t.pumpWidget(const RehlswHost(child: SizedBox(width: 400, child: DesktopQueryHint())));
    final (before, at) = linkOf(t, find.byType(DesktopQueryHint));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(at);
    await t.pump();
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.click);
    final over = linkOf(t, find.byType(DesktopQueryHint)).$1;
    expect(over.style!.color, isNot(before.style!.color), reason: 'built again for the pointer');
    expect(over.recognizer, same(before.recognizer));
    await mouse.moveTo(Offset.zero);
    await t.pump();
    final after = linkOf(t, find.byType(DesktopQueryHint)).$1;
    expect((after.style!.color, identical(after.recognizer, before.recognizer)), (before.style!.color, true));
    await mouse.removePointer();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the blue of the link reads on the table of every look', (t) async {
    await faces(t);
    final blues = <Color>{};
    for (final skin in const <String>['reHLSW', 'reHLSW Bright', 'Retro Dark', 'Retro Bright', '2003']) {
      final c = colorsOf(skin);
      await t.pumpWidget(RehlswHost(key: UniqueKey(), colors: c, child: const SizedBox(width: 400, child: DesktopQueryHint())));
      expect(t.takeException(), isNull, reason: skin);
      final link = linkOf(t, find.byType(DesktopQueryHint)).$1.style!;
      final ground = Color.alphaBlend(c.list, c.content);
      expect(DesktopAppBlue.contrast(link.color!, ground), greaterThanOrEqualTo(4.5), reason: '$skin: ${link.color} on $ground');
      expect(DesktopAppBlue.links, contains(link.color), reason: skin);
      expect((link.decoration, link.decorationColor), (TextDecoration.underline, link.color), reason: skin);
      blues.add(link.color!);
    }
    expect(blues.length, greaterThan(1), reason: 'dark and bright grounds take different blues');
    expect(colorsOf('reHLSW Bright').isDark, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  test('a blue is taken by its contrast: the first that reads, else the one that reads best', () {
    expect(DesktopAppBlue.linkOn(const Color(0xFF16181C)), const Color(0xFF3B82F6));
    expect(DesktopAppBlue.linkOn(const Color(0xFFFFFFFF)), const Color(0xFF2563EB));
    // the olive of 2003: only a light blue reads
    final olive = DesktopAppBlue.linkOn(const Color(0xFF3E4637));
    expect(DesktopAppBlue.contrast(olive, const Color(0xFF3E4637)), greaterThanOrEqualTo(4.5));
    expect(<Color>[const Color(0xFF7CB8FF), const Color(0xFFA9D0FF)], contains(olive));
    // a middle grey none reads on: the best of them
    const grey = Color(0xFF808890);
    final best = DesktopAppBlue.linkOn(grey);
    for (final c in DesktopAppBlue.links) {
      expect(DesktopAppBlue.contrast(best, grey), greaterThanOrEqualTo(DesktopAppBlue.contrast(c, grey)));
    }
  });

  testWidgets('in a narrow column the hint wraps, in the middle', (t) async {
    await t.pumpWidget(const RehlswHost(child: SizedBox(width: 96, child: DesktopQueryHint())));
    expect(t.takeException(), isNull);
    final text = t.widget<RichText>(find.byType(RichText));
    final box = t.renderObject<RenderParagraph>(find.byType(RichText));
    expect(text.textAlign, TextAlign.center);
    expect(box.size.width, lessThanOrEqualTo(96));
    expect(box.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 44)).map((b) => b.top).toSet().length, greaterThan(2), reason: 'several lines');
    await t.tapAt(linkOf(t, find.byType(DesktopQueryHint)).$2);
    expect(opened, <String>[home]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the 2003 list shows the hint with its link at the place of its painted hints', (t) async {
    await faces(t);
    final c = colorsOf('2003');
    Widget list(String hint) => RehlswHost(
      key: UniqueKey(),
      colors: c,
      child: SizedBox(
        width: 320,
        height: 140,
        child: PxList(headers: const <String>['#', 'Player'], colX: const <double>[0, 30], rows: const <PxRow>[], hint: hint, hintBaseline: 36),
      ),
    );
    await t.pumpWidget(list(needsDesktopQueriesNote));
    expect(t.takeException(), isNull);
    final listAt = t.getRect(find.byType(PxList));
    final hint = t.getRect(find.descendant(of: find.byType(DesktopQueryHint), matching: find.byType(RichText)));
    expect(t.widget<RichText>(find.descendant(of: find.byType(DesktopQueryHint), matching: find.byType(RichText))).textAlign, TextAlign.left);
    expect((hint.left - listAt.left, hint.top - listAt.top), (8, 25), reason: 'x 8, the baseline 36 less the 11 px of the face');
    expect(hint.right, lessThanOrEqualTo(listAt.right - 12));
    final (link, at) = linkOf(t, find.byType(DesktopQueryHint));
    expect(link.style!.fontFamily, startsWith('Px Tahoma 11'));
    expect(DesktopAppBlue.contrast(link.style!.color!, Color.alphaBlend(c.list, c.content)), greaterThanOrEqualTo(4.5));
    await t.tapAt(at);
    expect(opened, <String>[home]);
    // any other hint is painted as before
    await t.pumpWidget(list('Nobody is playing.'));
    expect(find.byType(DesktopQueryHint), findsNothing);
    // and with rows there is no hint at all
    await t.pumpWidget(
      RehlswHost(
        key: UniqueKey(),
        colors: c,
        child: const SizedBox(
          width: 320,
          height: 140,
          child: PxList(headers: <String>['#', 'Player'], colX: <double>[0, 30], rows: <PxRow>[PxRow(<String>['1', 'Ben'])], hint: needsDesktopQueriesNote),
        ),
      ),
    );
    expect(find.byType(DesktopQueryHint), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  group('the Latency, AddOns, and Limits columns', () {
    test('are left out where the host measures none, in the list and in its column menu', () {
      for (final tab in ServersTab.values) {
        final cols = <String>[for (final c in columnsFor(tab, extraShown: const <String>{'Country', 'Anti-Cheat', 'AddOns', 'Limits'}, queries: false)) c.id];
        final all = <String>[for (final c in tabColumns(tab, includeOptional: true, queries: false)) c.id];
        expect(cols, isNot(contains('Latency')), reason: '$tab');
        expect(cols, isNot(contains('AddOns')), reason: '$tab');
        expect(cols, isNot(contains('Limits')), reason: '$tab');
        expect(all, isNot(contains('Latency')), reason: '$tab');
        expect(all, isNot(contains('AddOns')), reason: '$tab');
        expect(all, isNot(contains('Limits')), reason: '$tab');
        expect(all, contains('Anti-Cheat'), reason: '$tab');
        expect(all, contains('Country'), reason: '$tab');
        // every other default column is there, in the same order
        expect(<String>[for (final c in columnsFor(tab, queries: false)) c.id], <String>[for (final c in columnsFor(tab, queries: true)) if (c.id != 'Latency') c.id], reason: '$tab');
      }
    });

    test('stays on the desktop, at its place', () {
      expect(hostHasQueries, isTrue);
      expect(<String>[for (final c in columnsFor(ServersTab.internet)) c.id], <String>['#', 'lock', 'Servers', 'Game', 'Mode', 'Players', 'Map', 'Latency', 'Version', 'IP address']);
      expect(<String>[for (final c in tabColumns(ServersTab.internet)) c.id], contains('Latency'));
      expect(<String>[for (final c in tabColumns(ServersTab.internet, includeOptional: true)) c.id], containsAll(<String>['AddOns', 'Limits']));
    });

    testWidgets('shows in the desktop list', (t) async {
      await pumpSkin(t, 'reHLSW');
      expect(find.text('Latency'), findsWidgets);
      await settle(t);
    });
  });

  group('Web Lite snapshot accuracy and clean controls', () {
    test('VAC/secure handling for Steam vs non-Steam feed rows and updateLiveMeta(queries: false)', () {
      final cs = catalog.byKey('counterstrike16')!;
      final q3Def = catalog.byKey('quake3')!;
      final m = model();
      addTearDown(m.dispose);

      final steamSecure = ServerRecord(
        name: 'CS VAC',
        game: cs.name,
        players: 8,
        max: 20,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.4.40',
        port: 27015,
        version: '1.1.2.7 (P48)',
        proto: 48,
        raw: const <String, String>{'secure': '1'},
      );
      final steamRow = ListRow(steamSecure, query: const Endpoint('8.8.4.40', 27015));
      expect(baselineDetailLines(catalog, cs, steamSecure), contains(('Anticheat', 'Valve Anti-Cheat')));
      expect(m.antiCheatCellOf(steamRow), 'VAC');

      // Feed row without secure/vac has empty Anti-Cheat and is not overwritten with 'None' by Web Lite updateLiveMeta.
      final steamUnknown = ServerRecord(
        name: 'CS Plain',
        game: cs.name,
        players: 4,
        max: 20,
        map: 'de_inferno',
        pingMs: 0,
        host: '8.8.4.41',
        port: 27015,
        version: '1.1.2.7 (P48)',
        proto: 48,
        raw: const <String, String>{'folder': 'cstrike'},
      );
      final unknownRow = ListRow(steamUnknown, query: const Endpoint('8.8.4.41', 27015));
      expect(baselineDetailLines(catalog, cs, steamUnknown).where((x) => x.$1 == 'Anticheat'), isEmpty);
      expect(m.antiCheatCellOf(unknownRow), '');
      m.updateLiveMeta(unknownRow, LiveResult()..info = steamUnknown, queries: false);
      expect(m.antiCheatCellOf(unknownRow), '');

      // Non-Steam classic row with raw['secure'] == '1' must not be labeled VAC.
      final q3Secure = ServerRecord(
        name: 'Q3 Classic',
        game: q3Def.name,
        players: 6,
        max: 16,
        map: 'q3dm6',
        pingMs: 0,
        host: '8.8.4.42',
        port: 27960,
        raw: const <String, String>{'secure': '1'},
      );
      final q3Row = ListRow(q3Secure, query: const Endpoint('8.8.4.42', 27960));
      expect(baselineDetailLines(catalog, q3Def, q3Secure).where((x) => x.$1 == 'Anticheat'), isEmpty);
      expect(m.antiCheatCellOf(q3Row), '');
    });

    test('DetailsController.refresh in Web Lite does not mark custom uncached server offline', () async {
      final m = model(net: _FeedNet(internet: const <String, List<ServerRecord>>{}));
      addTearDown(m.dispose);
      final custom = ListRow(
        rec('My Clan Server', '198.51.100.77', 27960, players: 4, max: 16, map: 'q3dm6'),
        query: const Endpoint('198.51.100.77', 27960),
        asked: true,
        online: true,
      );
      final ctl = DetailsController(m, tick: const Duration(hours: 1), queries: false);
      addTearDown(ctl.dispose);
      ctl.pin(custom);
      await ctl.refresh();
      expect(ctl.tried, isTrue);
      expect(custom.online, isTrue, reason: 'missing from public feed snapshot must not mark custom server offline');
      expect(custom.pings, isEmpty);
    });

    testWidgets('ServerInfoWindow hides dead latency, graph, auto-retry, refresh, and bogus None lines in Web Lite (modern and 2003)', (t) async {
      await faces(t);
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final cs = catalog.byKey('counterstrike16')!;
      final server = ServerRecord(
        name: 'Snapshot CS',
        game: cs.name,
        players: 12,
        max: 24,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.4.55',
        port: 27015,
        version: '1.1.2.7 (P48)',
        proto: 48,
        raw: const <String, String>{'secure': '1'},
      );
      final m = model(net: _FeedNet(internet: <String, List<ServerRecord>>{cs.name: <ServerRecord>[server]}));
      addTearDown(m.dispose);
      final r = ListRow(server, query: const Endpoint('8.8.4.55', 27015));

      for (final skin in const <String>['reHLSW', '2003']) {
        useSkin(m, skin);
        final ui = UiSettings(m.settings);
        await t.pumpWidget(
          RehlswHost(
            key: UniqueKey(),
            colors: ui.colors,
            child: SizedBox(
              width: 480,
              height: 620,
              child: ServerInfoWindow(
                model: m,
                ui: ui,
                row: r,
                queries: false,
                hasGames: false,
                onClose: () {},
              ),
            ),
          ),
        );
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        await t.pump();
        expect(t.takeException(), isNull, reason: skin);
        expect(key('info-field:Latency'), findsNothing, reason: skin);
        expect(key('info-graph'), findsNothing, reason: skin);
        expect(key('info:auto-retry'), findsNothing, reason: skin);
        expect(key('info:refresh'), findsNothing, reason: skin);
        expect(key('info-line:Limits'), findsNothing, reason: skin);
        expect(key('info-line:Friendly Fire'), findsNothing, reason: skin);
        expect(key('info-line:AddOns'), findsNothing, reason: skin);
        // Players box spans the full field width without shrinking for hidden latency/graph.
        expect(t.getSize(key('info-field:Players')).width, closeTo(t.getSize(key('info-field:Map')).width, 1), reason: skin);
        if (skin == 'reHLSW') {
          expect(find.text('Latency:'), findsNothing);
          expect(find.text('Valve Anti-Cheat'), findsOneWidget);
          expect(find.text('None'), findsNothing);
          expect(find.text('Not set'), findsNothing);
        }
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('FilterBand latency filter has HoverTip and Add a server shows Web Lite note when queries=false', (t) async {
      await faces(t);
      t.view.physicalSize = const Size(1000, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final m = model(net: q3Net());
      addTearDown(m.dispose);
      await t.pumpWidget(
        RehlswHost(
          child: FilterBand(model: m, height: 140, queries: false),
        ),
      );
      await t.pump();
      final tipFinder = find.ancestor(of: key('filter:latency'), matching: find.byType(HoverTip));
      expect(tipFinder, findsOneWidget);
      expect(t.widget<HoverTip>(tipFinder).message(), livePingDesktopTip);

      // WARDOGS has no live ping on Desktop either, so the Web Lite ping tip does not apply.
      m.chooseGame(catalog.byKey('wardogs')!.name);
      await t.pump();
      expect(t.widget<HoverTip>(tipFinder).message(), isNull);
      m.chooseGame(q3);
      await t.pump();

      // Show Add a server dialog with queries=false and verify Web Lite note appears.
      final ctx = t.element(find.byType(FilterBand));
      showAddServer(ctx, m, queries: false);
      await t.pumpAndSettle();
      expect(key('add:web-lite-note'), findsOneWidget);
      expect(find.textContaining('public snapshot', findRichText: true), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    test('new Web Lite UI strings translate across all 28 languages with intact link markers', () {
      addTearDown(() => Lang.use('English', const <String, String>{}));
      final files = Directory('../data/lang')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.txt') && !f.path.endsWith('_template.txt'))
          .toList();
      expect(files.length, 28);
      const markedKeys = <String>[snapshotDetailsDesktopNote, webLiteStripNote, addServerWebLiteNote];
      const plainKeys = <String>['Snapshot', livePingDesktopTip];
      for (final f in files) {
        final lang = f.uri.pathSegments.last.replaceAll('.txt', '');
        Lang.use(lang, plat.Languages.parse(f.readAsLinesSync()));
        for (final k in markedKeys) {
          final parsed = trMarked(k);
          expect(parsed.marked.trim(), isNotEmpty, reason: '$lang missing [[...]] in $k');
        }
        for (final k in plainKeys) {
          expect(Lang.exact(k), isNotNull, reason: '$lang missing $k');
          expect(Lang.exact(k)!.trim(), isNotEmpty, reason: '$lang empty $k');
        }
      }
    });
  });
}
