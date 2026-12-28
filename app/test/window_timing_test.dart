// 13 S52d: only a window the runner made new is timed; one it only brought to the front writes no line.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/resize_watch.dart';
import 'package:rehlsw/ui/window/window_timing.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show DebugLog;

void main() {
  final lines = <String>[];
  var clock = 0;
  var next = 0;

  setUp(() {
    lines.clear();
    clock = 0;
    WindowTiming.reset();
    WindowTiming.log = lines.add;
    WindowTiming.now = () => clock;
    NativeWindow.debugEngineId = 1;
  });
  tearDown(() {
    WindowTiming.reset();
    WindowTiming.log = null;
    NativeWindow.debugEngineId = null;
  });

  void runner(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      return call.method == 'openWindow' ? next : null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
  }

  testWidgets('13 S52d an open window brought to the front again writes no Slow window line', (t) async {
    runner(t);
    next = 70901;
    expect(await NativeWindow.instance.openWindow('games', const Size(400, 500)), 70901);
    clock = 100000;
    WindowTiming.shown(70901);
    await t.pump(const Duration(seconds: 2));
    clock = 5000000;
    // a second click: the runner answers with the open window's view
    expect(await NativeWindow.instance.openWindow('games', const Size(400, 500)), 70901);
    clock = 8000000;
    await t.pump(const Duration(seconds: 3));
    expect(lines, isEmpty);
  });

  testWidgets('13 S52d a new window the app never shows is still told after 2 s', (t) async {
    runner(t);
    next = 70902;
    expect(await NativeWindow.instance.openWindow('settings', const Size(400, 500)), 70902);
    clock = 2000000;
    await t.pump(const Duration(seconds: 2));
    expect(lines.single, startsWith('Slow window: settings not shown by the app after 2000 ms'));
  });

  testWidgets('openWindow passes taskbarName-resolved title into WindowTiming.opened and debug log', (t) async {
    runner(t);
    final debugLines = <String>[];
    final prevSink = DebugLog.sink;
    final prevTrace = WindowTiming.trace;
    String? tracedTitle;
    DebugLog.sink = (tag, msg) => debugLines.add('[$tag] $msg');
    WindowTiming.trace = (kind, title, total, made, build, raster, shown) => tracedTitle = title;
    Lang.use('German', const <String, String>{'Server info - {server}': 'Serverinfo - {server}'});
    addTearDown(() {
      DebugLog.sink = prevSink;
      WindowTiming.trace = prevTrace;
      Lang.use('English', const <String, String>{});
    });

    next = 70903;
    expect(
      await NativeWindow.instance.openWindow(
        'info:1',
        const Size(460, 520),
        title: 'Server info - {server}',
        fill: const <String, String>{'server': '198.51.100.10:27015'},
      ),
      70903,
    );
    clock = 25000;
    WindowTiming.shown(70903);
    await t.pump(const Duration(seconds: 2));

    expect(tracedTitle, 'Serverinfo - 198.51.100.10:27015');
    expect(
      debugLines.any((l) => l.contains('[win] ready kind=info:1') && l.contains('Serverinfo - 198.51.100.10:27015')),
      isTrue,
    );
    expect(debugLines.any((l) => l.contains('{server}')), isFalse);
  });

  testWidgets('ResizeWatch logs a single debounced [win] resize line after dragging settles', (t) async {
    final debugLines = <String>[];
    final prevSink = DebugLog.sink;
    DebugLog.sink = (tag, msg) => debugLines.add('[$tag] $msg');
    ResizeWatch.instance.start();
    addTearDown(() {
      ResizeWatch.instance.stop();
      DebugLog.sink = prevSink;
    });

    for (var i = 1; i <= 5; i++) {
      t.view.physicalSize = Size(1000 + 20.0 * i, 700 + 10.0 * i);
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(debugLines.where((l) => l.startsWith('[win] resize')), isEmpty);

    await t.pump(const Duration(milliseconds: 120));
    final resizeLogs = debugLines.where((l) => l.startsWith('[win] resize')).toList();
    expect(resizeLogs, hasLength(1));
    expect(resizeLogs.single, '[win] resize w=1100 h=750');
  });
}
