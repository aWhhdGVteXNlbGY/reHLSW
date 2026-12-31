import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show Skin;
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// The window as drawn, RGBA.
Future<(Uint8List, int)> pixels(WidgetTester t) async {
  final img = await t.runAsync(() async {
    final i = await captureImage(t.element(find.byType(WindowFrame)));
    final b = await i.toByteData(format: ui.ImageByteFormat.rawRgba);
    return (b!.buffer.asUint8List(), i.width);
  });
  return img!;
}

/// The shadow margins: every pixel outside the visible frame.
List<int> margin(Uint8List px, int w, Rect frame) => [
  for (var y = 0; y < px.length ~/ (4 * w); y++)
    for (var x = 0; x < w; x++)
      if (!frame.contains(Offset(x + 0.5, y + 0.5))) ...px.sublist((y * w + x) * 4, (y * w + x) * 4 + 4),
];

void main() {
  testWidgets('a modal dims only the visible frame: scrim bounds == frame bounds, the shadow margin unchanged', (t) async {
    expect(NativeWindow.custom, isTrue, reason: 'the own frame with shadow margins (Windows)');
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.first);
    final ui = UiSettings(m.settings);
    await pumpApp(t, m, ui: ui);
    final frame = t.getRect(find.byKey(const ValueKey<String>('window-frame')));
    expect(frame, const Rect.fromLTRB(40, 28, 1160, 688));
    final (before, w) = await pixels(t);

    Future<void> check(String what) async {
      final scrim = find.byKey(const ValueKey<String>('modal-scrim'));
      expect(scrim, findsOneWidget, reason: what);
      expect(t.getRect(scrim), frame, reason: what);
      final (now, _) = await pixels(t);
      expect(margin(now, w, frame), margin(before, w, frame), reason: '$what: the shadow margin keeps its pixels');
    }

    // Server sources
    await t.tap(find.byKey(const ValueKey<String>('button:sources')));
    await t.pump();
    await check('sources');
    await t.tap(find.byKey(const ValueKey<String>('sources:close')));
    await t.pump();
    // Add a server
    await t.tap(find.byKey(const ValueKey<String>('button:add')));
    await t.pump();
    await check('add a server');
    await t.tap(find.text('Cancel'));
    await t.pump();
    // the join dialogs (password, choose a version, game required, rcon confirmations) share one dialog
    final ctx = t.element(find.byKey(const ValueKey<String>('button:sources')));
    final asked = AppJoinUi(() => ctx, iconOf: (_) => '').ask('Kick player', 'Kick Hex?', ['Kick', 'Cancel']);
    await t.pump();
    await check('join dialog');
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(await asked, 'Cancel');
    await t.pumpWidget(const SizedBox());
  }, tags: const <String>['win-only']);

  testWidgets('runInDialogWindow supports non-modal windows with per-key deduplication and stagger', (t) async {
    dialogWindows = true;
    NativeWindow.debugEngineId = 1;
    addTearDown(() {
      dialogWindows = false;
      NativeWindow.debugEngineId = null;
      WindowViews.instance.debugForgetOptions();
    });

    final opened = <Map<Object?, Object?>>[];
    final viewCalls = <int, List<String>>{};
    var nextId = 501;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      if (call.method == 'openWindow') {
        final args = call.arguments as Map<Object?, Object?>;
        opened.add(args);
        final id = nextId++;
        final ch = MethodChannel('rehlsw/window/$id');
        messenger.setMockMethodCallHandler(ch, (c) async {
          (viewCalls[id] ??= <String>[]).add(c.method);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(ch, null));
        return id;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));

    await t.pumpWidget(const RehlswHost(child: SizedBox(key: ValueKey<String>('opener'))));
    final ctx = t.element(find.byKey(const ValueKey<String>('opener')));

    // Default modal dialog includes modalOwner.
    final modalRun = runInDialogWindow(
      ctx,
      title: 'Modal Dialog',
      size: const Size(360, 200),
      run: (_) async {},
    );
    await t.pump();
    expect(opened, hasLength(1));
    expect(opened.last.containsKey('modalOwner'), isTrue);
    WindowViews.instance.dialogGone(opened.last['kind']! as String);
    await modalRun;

    // Non-modal install dialog omits modalOwner and deduplicates by windowKey.
    final first = runInDialogWindow(
      ctx,
      title: 'Install - Quake 3 Arena',
      size: const Size(440, 556),
      modal: false,
      windowKey: 'install:quake3',
      run: (_) async {},
    );
    await t.pump();
    expect(opened, hasLength(2));
    expect(opened.last.containsKey('modalOwner'), isFalse);
    final q3Kind = opened.last['kind']! as String;

    // Clicking Install on the same game again focuses the open window instead of opening a duplicate.
    await runInDialogWindow(
      ctx,
      title: 'Install - Quake 3 Arena',
      size: const Size(440, 556),
      modal: false,
      windowKey: 'install:quake3',
      run: (_) async {},
    );
    expect(opened, hasLength(2));
    expect(viewCalls[502], contains('activate'));

    // With awaitExisting: true, focusing an already-open keyed window awaits its completion.
    var awaitedDone = false;
    final waiting = runInDialogWindow(
      ctx,
      title: 'Install - Quake 3 Arena',
      size: const Size(440, 556),
      modal: false,
      windowKey: 'install:quake3',
      awaitExisting: true,
      run: (_) async {},
    ).then((_) => awaitedDone = true);
    await t.pump();
    expect(opened, hasLength(2));
    expect(awaitedDone, isFalse);

    // A different game opens a second staggered non-modal window.
    final second = runInDialogWindow(
      ctx,
      title: 'Install - Xonotic',
      size: const Size(440, 556),
      modal: false,
      windowKey: 'install:xonotic',
      run: (_) async {},
    );
    await t.pump();
    expect(opened, hasLength(3));
    expect(opened.last.containsKey('modalOwner'), isFalse);
    expect(opened[2]['dx'], greaterThan(opened[1]['dx'] as num));
    final xonKind = opened.last['kind']! as String;
    expect(WindowViews.instance.dialogCentres(q3Kind), isFalse);
    expect(WindowViews.instance.dialogCentres(xonKind), isFalse);

    // Closing the first window resolves both the original and awaitExisting callers,
    // and lets the same key open a fresh window later.
    WindowViews.instance.dialogGone(q3Kind);
    await Future.wait(<Future<void>>[first, waiting]);
    expect(awaitedDone, isTrue);
    final third = runInDialogWindow(
      ctx,
      title: 'Install - Quake 3 Arena',
      size: const Size(440, 556),
      modal: false,
      windowKey: 'install:quake3',
      run: (_) async {},
    );
    await t.pump();
    expect(opened, hasLength(4));
    WindowViews.instance.dialogGone(opened.last['kind']! as String);
    WindowViews.instance.dialogGone(xonKind);
    await Future.wait(<Future<void>>[second, third]);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('DialogHost passes centre: false on non-modal hosts and centre: true on modal hosts', (t) async {
    final sizeCalls = <Map<Object?, Object?>>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      if (call.method == 'setSize') {
        sizeCalls.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));

    late BuildContext nonModalCtx;
    late BuildContext modalCtx;
    await t.pumpWidget(
      RehlswHost(
        child: Column(
          children: <Widget>[
            DialogHost(
              sizes: <Size>[],
              centre: false,
              child: Builder(
                builder: (c) {
                  nonModalCtx = c;
                  return const SizedBox.shrink();
                },
              ),
            ),
            DialogHost(
              sizes: <Size>[],
              child: Builder(
                builder: (c) {
                  modalCtx = c;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ],
        ),
      ),
    );

    DialogHost.opened(nonModalCtx, const Size(440, 556));
    DialogHost.opened(nonModalCtx, const Size(392, 492));
    DialogHost.resized(DialogHost.maybeOf(nonModalCtx), nonModalCtx, const Size(392, 492), const Size(400, 500));
    DialogHost.closed(nonModalCtx, const Size(400, 500));
    expect(sizeCalls, hasLength(4));
    for (final call in sizeCalls) {
      expect(call['centre'], isFalse);
    }

    sizeCalls.clear();
    DialogHost.opened(modalCtx, const Size(440, 556));
    DialogHost.opened(modalCtx, const Size(392, 492));
    DialogHost.resized(DialogHost.maybeOf(modalCtx), modalCtx, const Size(392, 492), const Size(400, 500));
    DialogHost.closed(modalCtx, const Size(400, 500));
    expect(sizeCalls, hasLength(4));
    for (final call in sizeCalls) {
      expect(call['centre'], isTrue);
    }
  });

  testWidgets('Choose a version shows Other games separator label in Modern and 2003 Original looks', (t) async {
    const fit = <JoinEntry>[
      JoinEntry(id: 'q3-1', title: 'Quake 3 Arena', exe: r'C:\Games\Q3\quake3.exe', gameKey: 'quake3'),
    ];
    const others = <JoinEntry>[
      JoinEntry(id: 'ut-1', title: 'Unreal Tournament', exe: r'C:\Games\UT\UnrealTournament.exe', gameKey: 'ut99'),
    ];

    final rows = chooseRows(fit, others);

    // Modern skin: sentence-case "Other games"
    await t.pumpWidget(const RehlswHost(child: SizedBox(key: ValueKey<String>('host-modern'))));
    final modernCtx = t.element(find.byKey(const ValueKey<String>('host-modern')));
    final modernPick = AppJoinUi(() => modernCtx, iconOf: (_) => '').choose('Quake 3 Arena', rows);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('choose:heading')), findsOneWidget);
    expect(find.text('Other games'), findsOneWidget);
    expect(find.text('Available open-source clients'), findsNothing);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
    await t.pump();
    expect(await modernPick, isNull);

    // 2003 Original skin: upper-case "OTHER GAMES" painted via PxCanvas
    final uiSettings = UiSettings.memory()..setSkin('2003');
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Skin(
          ui: uiSettings,
          child: Overlay(
            initialEntries: <OverlayEntry>[
              OverlayEntry(builder: (_) => const SizedBox(key: ValueKey<String>('host-2003'))),
            ],
          ),
        ),
      ),
    );
    final oldCtx = t.element(find.byKey(const ValueKey<String>('host-2003')));
    final oldPick = AppJoinUi(() => oldCtx, iconOf: (_) => '').choose('Quake 3 Arena', rows);
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
    await t.pump();
    expect(await oldPick, isNull);
  });
}
