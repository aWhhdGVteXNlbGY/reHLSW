import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/rcon.dart';
import '../../core/rows.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../window/dialog_window.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart' show FloatingPanel, TitleBar;
import '../window/window_views.dart';
import 'rcon_band_header.dart';
import 'rcon_workspace.dart';

/// Active single-window/overlay undocked popouts keyed by server identity (`rcon-undocked:<serverKey>`).
final Map<String, ({OverlayEntry entry, VoidCallback close})> _openUndockedOverlays =
    <String, ({OverlayEntry entry, VoidCallback close})>{};

/// Tracks every popout key spawned from a parent [RconController] so closing the parent window cleans up all popouts.
final Map<RconController, Set<String>> _popoutKeysByParent = <RconController, Set<String>>{};

String _undockedKey(RconController controller) {
  final row = controller.row;
  return row != null ? 'rcon-undocked:${row.key}' : 'rcon-undocked:${identityHashCode(controller)}';
}

String _undockedTitle(RconController controller) {
  final row = controller.row;
  return row == null ? 'RCON' : 'RCON - ${row.address}';
}

void _closeKey(String keyId) {
  final open = _openUndockedOverlays.remove(keyId);
  open?.close();
  final kind = WindowViews.instance.optionsOf(keyId);
  if (kind != null) {
    final viewId = WindowViews.instance.optionsView(kind);
    if (viewId != null) {
      unawaited(NativeWindow.view(viewId).close());
    }
    WindowViews.instance.dialogGone(kind);
  }
}

/// Closes all open undocked RCON popout overlays or native windows spawned from [controller].
void closeUndockedConsoleWindow(RconController controller) {
  final keys = _popoutKeysByParent.remove(controller);
  if (keys != null) {
    for (final keyId in keys.toList()) {
      _closeKey(keyId);
    }
  }
  _closeKey(_undockedKey(controller));
}

/// Opens a non-modal resizable full 7-tab RCON popout window for [controller]'s current server.
/// Each distinct server gets its own independent popout window and dedicated pinned [RconController]
/// so multiple servers can be administered simultaneously without interfering with one another.
Future<void> openUndockedConsoleWindow(
  BuildContext context, {
  required RconController controller,
  void Function(ListRow row)? onConnectServer,
}) async {
  final boundRow = controller.row;
  if (boundRow == null) {
    return;
  }
  final keyId = _undockedKey(controller);
  final title = _undockedTitle(controller);

  // Deduplicate before spawning a controller: focus an existing native window or skip an open overlay.
  if (_openUndockedOverlays.containsKey(keyId)) {
    return;
  }
  final existingKind = WindowViews.instance.optionsOf(keyId);
  if (existingKind != null) {
    final existingView = WindowViews.instance.optionsView(existingKind);
    if (existingView != null) {
      await NativeWindow.view(existingView).activate();
    }
    return;
  }

  final tracked = _popoutKeysByParent.putIfAbsent(controller, () => <String>{});
  tracked.add(keyId);

  void untrack() {
    final set = _popoutKeysByParent[controller];
    set?.remove(keyId);
    if (set != null && set.isEmpty) {
      _popoutKeysByParent.remove(controller);
    }
  }

  final handoffLog = controller.logging || controller.startingLog;
  final popoutController = controller.spawnPopout(boundRow);
  if (handoffLog) {
    popoutController.markLogWanted();
  }
  final autoConnect = controller.connected && popoutController.password.isNotEmpty;
  // Suspend docked live log on same-server undock and wait for stopLog() to finish releasing
  // listeners/fixed ports before the popout connects, without permanently setting user pause.
  final stopFuture = controller.suspendLogForPopout();
  var controllerDisposed = false;
  var adopted = false;

  if (autoConnect) {
    unawaited(
      stopFuture.whenComplete(() {
        if (!controllerDisposed && !popoutController.isDisposed) {
          unawaited(popoutController.connect());
        }
      }),
    );
  }

  void disposePopoutController() {
    if (controllerDisposed) {
      return;
    }
    controllerDisposed = true;
    untrack();
    popoutController.dispose();
    if (!controller.isDisposed && controller.row?.key == boundRow.key) {
      controller.resumeLogAfterPopout();
    }
  }

  try {
    await runInDialogWindow(
      context,
      title: title,
      size: const Size(860, 560),
      minSize: const Size(520, 360),
      // Non-modal window keyed per server so multiple servers can be undocked side by side.
      optionsOf: keyId,
      run: (hostCtx) {
        if (_openUndockedOverlays.containsKey(keyId)) {
          return Future<void>.value();
        }
        final staggerIdx = _openUndockedOverlays.length % 8;
        final shift = Offset(staggerIdx * 24.0, staggerIdx * 24.0);
        final done = Completer<void>();
        final overlay = Overlay.of(hostCtx);
        late OverlayEntry entry;
        var open = true;
        var inserted = false;
        var removed = false;

        void removeEntry() {
          if (!inserted || removed) {
            return;
          }
          removed = true;
          try {
            entry.remove();
          } on Object {
            // Host overlay already disposed.
          }
          try {
            entry.dispose();
          } on Object {
            // Entry already disposed or detached.
          }
        }

        void close() {
          if (!open) {
            return;
          }
          open = false;
          if (identical(_openUndockedOverlays[keyId]?.entry, entry)) {
            _openUndockedOverlays.remove(keyId);
          }
          removeEntry();
          disposePopoutController();
          if (!done.isCompleted) {
            done.complete();
          }
        }

        void onDisposed() {
          if (!open) {
            return;
          }
          open = false;
          if (identical(_openUndockedOverlays[keyId]?.entry, entry)) {
            _openUndockedOverlays.remove(keyId);
          }
          disposePopoutController();
          if (!done.isCompleted) {
            done.complete();
          }
          scheduleMicrotask(removeEntry);
        }

        entry = OverlayEntry(
          builder: (_) => OpenerTheme(
            from: hostCtx,
            listExtra: false,
            child: _UndockedRconShell(
              controller: popoutController,
              serverKey: boundRow.key,
              initialTitle: title,
              hosted: DialogHost.of(hostCtx),
              shift: shift,
              onConnectServer: onConnectServer,
              onClose: close,
              onDisposed: onDisposed,
            ),
          ),
        );
        _openUndockedOverlays[keyId] = (entry: entry, close: close);
        overlay.insert(entry);
        inserted = true;
        adopted = true;
        return done.future;
      },
    );
  } finally {
    if (!adopted) {
      disposePopoutController();
    }
  }
}

class _UndockedRconShell extends StatefulWidget {
  const _UndockedRconShell({
    required this.controller,
    required this.serverKey,
    required this.initialTitle,
    required this.hosted,
    required this.shift,
    required this.onClose,
    required this.onDisposed,
    this.onConnectServer,
  });

  final RconController controller;
  final String serverKey;
  final String initialTitle;
  final bool hosted;
  final Offset shift;
  final VoidCallback onClose;
  final VoidCallback onDisposed;
  final void Function(ListRow row)? onConnectServer;

  @override
  State<_UndockedRconShell> createState() => _UndockedRconShellState();
}

class _UndockedRconShellState extends State<_UndockedRconShell> {
  Size _overlaySize = const Size(860, 540);
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _port = TextEditingController();
  late String _lastNativeTitle = widget.initialTitle;
  bool _renameScheduled = false;
  String _shownKey = '';
  int _pwSyncSeq = 0;

  RconController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _pwSyncSeq = _c.passwordSyncSeq;
    _syncFields();
    _c.addListener(_syncFields);
  }

  void _syncFields() {
    final k = _c.row?.key ?? '';
    if (k != _shownKey) {
      _shownKey = k;
      _pw.text = _c.password;
      _user.text = _c.user;
      _port.text = _c.rconPort;
    }
    if (_c.passwordSyncSeq != _pwSyncSeq) {
      _pwSyncSeq = _c.passwordSyncSeq;
      _pw.text = _c.password;
    }
  }

  void _connect() {
    if (_c.state != RconState.off) {
      _c.disconnect();
      return;
    }
    if (_c.row == null) {
      return;
    }
    _c.password = _pw.text;
    _c.user = _user.text;
    _c.rconPort = _port.text;
    unawaited(_c.connect());
  }

  void _syncNativeTitle(BuildContext context, RconController ctl) {
    if (!widget.hosted) {
      return;
    }
    final next = _undockedTitle(ctl);
    if (next == _lastNativeTitle || _renameScheduled) {
      return;
    }
    _renameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _renameScheduled = false;
      if (!mounted) {
        return;
      }
      final row = widget.controller.row;
      final latest = _undockedTitle(widget.controller);
      if (latest == _lastNativeTitle) {
        return;
      }
      _lastNativeTitle = latest;
      if (row == null) {
        unawaited(NativeWindow.of(context).rename('RCON'));
      } else {
        unawaited(
          NativeWindow.of(context).rename(
            'RCON - {server}',
            fill: <String, String>{'server': row.address},
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _c.removeListener(_syncFields);
    widget.onDisposed();
    _pw.dispose();
    _user.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final ctl = widget.controller;

    final content = ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final title = _undockedTitle(ctl);
        _syncNativeTitle(context, ctl);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TitleBar(
              title: title,
              draggable: true,
              onClose: widget.onClose,
            ),
            Container(
              padding: EdgeInsets.symmetric(horizontal: m.px(8), vertical: m.px(5)),
              decoration: BoxDecoration(
                color: c.sidebar,
                border: Border(
                  top: BorderSide(color: c.separator),
                  bottom: BorderSide(color: c.separator),
                ),
              ),
              child: RconBandHeader(
                controller: ctl,
                pwController: _pw,
                userController: _user,
                portController: _port,
                omitStatus: false,
                onCollapse: widget.onClose,
                onConnect: _connect,
                onRememberChanged: ctl.setRemember,
                keyPrefix: 'rcon-undocked',
                showCollapseToggle: false,
                showPin: false,
                showDisconnectedStatus: true,
                trailing: SkinButton(
                  key: const ValueKey<String>('rcon-undocked:close'),
                  label: 'Close',
                  heightPx: m.px(22),
                  onTap: widget.onClose,
                ),
              ),
            ),
            Expanded(
              child: RconWorkspace(
                controller: ctl,
                onConnectServer: widget.onConnectServer,
                keyPrefix: 'rcon-undocked',
                bandChrome: false,
              ),
            ),
          ],
        );
      },
    );

    final inner = CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true): () => ctl.requestConsoleSearch(delta: 0),
        const SingleActivator(LogicalKeyboardKey.f3): () => ctl.requestConsoleSearch(delta: 1),
        const SingleActivator(LogicalKeyboardKey.f3, shift: true): () => ctl.requestConsoleSearch(delta: -1),
      },
      child: widget.serverKey.isEmpty
          ? content
          : KeyedSubtree(
              key: ValueKey<String>('rcon-undocked-server:${widget.serverKey}'),
              child: content,
            ),
    );

    if (widget.hosted) {
      return DefaultTextStyle(
        style: t.body.copyWith(color: c.text),
        child: ModalKeys(
          onKey: (e) {
            if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
              widget.onClose();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: ColoredBox(key: const ValueKey<String>('rcon-undocked-window'), color: c.list, child: inner),
        ),
      );
    }

    // Non-modal draggable and resizable floating panel in single-window/test mode.
    return DefaultTextStyle(
      style: t.body.copyWith(color: c.text),
      child: LayoutBuilder(
        builder: (context, screen) {
          final maxW = math.max(520.0, screen.maxWidth - 24);
          final maxH = math.max(340.0, screen.maxHeight - 24);
          final w = _overlaySize.width.clamp(520.0, maxW).toDouble();
          final h = _overlaySize.height.clamp(340.0, maxH).toDouble();
          return FloatingPanel(
            width: w,
            height: h,
            shift: widget.shift,
            child: ModalKeys(
              onKey: (e) {
                if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                  widget.onClose();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Container(
                key: const ValueKey<String>('rcon-undocked-window'),
                decoration: BoxDecoration(
                  color: c.list,
                  borderRadius: BorderRadius.circular(m.px(6)),
                  border: Border.all(color: c.separator),
                  boxShadow: dialogShadows(c),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(child: inner),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeUpLeftDownRight,
                        child: GestureDetector(
                          key: const ValueKey<String>('rcon-undocked:resize'),
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (d) {
                            setState(() {
                              _overlaySize = Size(
                                (_overlaySize.width + d.delta.dx).clamp(520.0, maxW),
                                (_overlaySize.height + d.delta.dy).clamp(340.0, maxH),
                              );
                            });
                          },
                          child: const SizedBox(width: 14, height: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
