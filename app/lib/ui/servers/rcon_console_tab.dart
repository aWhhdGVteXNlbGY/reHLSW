import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';
import 'server_list.dart';

/// Monospace lines of the console and the live log (R18): wrapped, Quake red in colour, free text selection,
/// high-contrast search highlighting, and follows new lines until scrolled up.
class RconText extends StatefulWidget {
  const RconText({
    super.key,
    required this.lines,
    required this.count,
    this.revision = 0,
    this.onClear,
    this.searchQuery = '',
    this.activeMatchIndex = -1,
    this.matchLineIndices = const <int>[],
  });

  final List<String> lines;

  /// The line count at build time (the list itself grows in place).
  final int count;

  /// Monotonic line revision counter so auto-follow still triggers after reaching the 3000-line cap.
  final int revision;
  final VoidCallback? onClear;
  final String searchQuery;
  final int activeMatchIndex;
  final List<int> matchLineIndices;

  @override
  State<RconText> createState() => _RconTextState();
}

class _RconTextState extends State<RconText> {
  final ScrollController _scroll = ScrollController();
  final FocusNode _selFocus = FocusNode(debugLabel: 'rcon text select');
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    if (widget.count > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && _follow) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void didUpdateWidget(RconText old) {
    super.didUpdateWidget(old);
    final oldActiveLine = old.activeMatchIndex >= 0 && old.activeMatchIndex < old.matchLineIndices.length
        ? old.matchLineIndices[old.activeMatchIndex]
        : -1;
    final activeLine = widget.activeMatchIndex >= 0 && widget.activeMatchIndex < widget.matchLineIndices.length
        ? widget.matchLineIndices[widget.activeMatchIndex]
        : -1;
    if (activeLine >= 0 &&
        (activeLine != oldActiveLine ||
            widget.activeMatchIndex != old.activeMatchIndex ||
            widget.searchQuery != old.searchQuery)) {
      _follow = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && widget.count > 0) {
          final frac = (activeLine / math.max(1, widget.count - 1)).clamp(0.0, 1.0);
          _scroll.jumpTo(frac * _scroll.position.maxScrollExtent);
        }
      });
      return;
    }
    if (old.searchQuery.isNotEmpty && widget.searchQuery.isEmpty) {
      if (_scroll.hasClients && _scroll.position.pixels >= _scroll.position.maxScrollExtent - 24) {
        _follow = true;
      }
    }
    if (_follow && (widget.count != old.count || widget.revision != old.revision)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _selFocus.dispose();
    super.dispose();
  }

  List<InlineSpan> _buildSpans(String line, RehlswColors c, String query, bool isActiveLine) {
    final q = query.trim();
    final rx = q.isEmpty ? null : RegExp(RegExp.escape(q), caseSensitive: false);
    final spans = <InlineSpan>[];
    for (final r in nameRuns(line)) {
      final seg = r.$1;
      final baseColor = r.$2 == '1' ? c.q3red : null;
      if (rx == null) {
        spans.add(TextSpan(text: seg, style: TextStyle(color: baseColor)));
        continue;
      }
      var start = 0;
      for (final m in rx.allMatches(seg)) {
        if (m.start > start) {
          spans.add(TextSpan(text: seg.substring(start, m.start), style: TextStyle(color: baseColor)));
        }
        // Neutral high-contrast inverted highlight for active match vs subtle muted tint for inactive matches.
        spans.add(
          TextSpan(
            text: seg.substring(m.start, m.end),
            style: isActiveLine
                ? TextStyle(
                    color: c.input,
                    backgroundColor: c.text,
                    fontWeight: FontWeight.w700,
                  )
                : TextStyle(
                    color: c.text,
                    backgroundColor: c.selection.withValues(alpha: 0.45),
                  ),
          ),
        );
        start = m.end;
      }
      if (start < seg.length) {
        spans.add(TextSpan(text: seg.substring(start), style: TextStyle(color: baseColor)));
      }
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final st = t.mono.copyWith(color: c.textSecondary);
    final n = math.min(widget.count, widget.lines.length);
    final activeLine =
        widget.activeMatchIndex >= 0 && widget.activeMatchIndex < widget.matchLineIndices.length
            ? widget.matchLineIndices[widget.activeMatchIndex]
            : -1;
    return NotificationListener<ScrollNotification>(
      onNotification: (e) {
        // Every move counts: wheel and scrollbar thumb drag send updates without dragDetails.
        if (e is UserScrollNotification || e is ScrollUpdateNotification) {
          _follow = e.metrics.pixels >= e.metrics.maxScrollExtent - 2;
        }
        return false;
      },
      child: Actions(
        actions: <Type, Action<Intent>>{DismissIntent: DoNothingAction(consumesKey: false)},
        child: DefaultSelectionStyle(
          selectionColor: c.selection,
          child: SelectableRegion(
            focusNode: _selFocus,
            selectionControls: emptyTextSelectionControls,
            contextMenuBuilder: null,
            child: ScrollLane(
              controller: _scroll,
              barKey: const ValueKey<String>('scroll:rcon-console'),
              builder: (context, ctl) => ListView.builder(
                controller: ctl,
                padding: EdgeInsets.fromLTRB(m.px(8), m.px(4), m.px(4), m.px(4)),
                itemCount: n,
                itemBuilder: (context, i) {
                  final l = widget.lines[i];
                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onSecondaryTapUp: (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
                      MenuEntry('Copy line', onTap: () => unawaited(Clipboard.setData(ClipboardData(text: Q3Text.plain(l))))),
                      MenuEntry(
                        'Copy all',
                        onTap: () => unawaited(
                          Clipboard.setData(ClipboardData(text: widget.lines.take(n).map(Q3Text.strip).join('\n'))),
                        ),
                      ),
                      if (widget.onClear != null) MenuEntry('Clear', enabled: n > 0, onTap: widget.onClear),
                    ]),
                    child: PText.rich(
                      TextSpan(children: _buildSpans(l, c, widget.searchQuery, i == activeLine)),
                      style: st,
                      softWrap: true,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Console tab body inside `rcon:console`: collapsible search bar (`Ctrl+Shift+F`, `F3`, `Shift+F3`),
/// and selectable always-masked [RconText]. Find and Clear live on the tab row above.
class RconConsoleView extends StatefulWidget {
  const RconConsoleView({
    super.key,
    required this.controller,
    this.searchOpen,
    this.onSearchOpenChanged,
    this.openSearchOnMount = false,
  });

  final RconController controller;

  /// Optional controlled search-bar visibility driven by the tab-row Find button.
  final bool? searchOpen;

  /// Called when shortcuts or the inline Close button open or close the search bar.
  final ValueChanged<bool>? onSearchOpenChanged;

  final bool openSearchOnMount;

  @override
  State<RconConsoleView> createState() => _RconConsoleViewState();
}

class _RconConsoleViewState extends State<RconConsoleView> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'rcon console search');
  bool _localSearchOpen = false;
  int _matchIdx = 0;
  int _seenSearchSeq = 0;

  bool get _searchOpen => widget.searchOpen ?? _localSearchOpen;

  @override
  void initState() {
    super.initState();
    _seenSearchSeq = widget.controller.consoleSearchSeq;
    widget.controller.consoleSearchTick.addListener(_onSearchRequest);
    if (widget.openSearchOnMount || (widget.searchOpen ?? false)) {
      _localSearchOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchFocus.requestFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(RconConsoleView old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.consoleSearchTick.removeListener(_onSearchRequest);
      _seenSearchSeq = widget.controller.consoleSearchSeq;
      widget.controller.consoleSearchTick.addListener(_onSearchRequest);
    }
    final wasOpen = old.searchOpen ?? _localSearchOpen;
    final nowOpen = widget.searchOpen ?? _localSearchOpen;
    if (!wasOpen && nowOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchFocus.requestFocus();
        }
      });
    } else if (wasOpen && !nowOpen) {
      _search.clear();
      _matchIdx = 0;
    }
  }

  @override
  void dispose() {
    widget.controller.consoleSearchTick.removeListener(_onSearchRequest);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onSearchRequest() {
    if (!mounted) {
      return;
    }
    final seq = widget.controller.consoleSearchSeq;
    if (seq == _seenSearchSeq) {
      return;
    }
    _seenSearchSeq = seq;
    final delta = widget.controller.consoleSearchDelta;
    if (delta == 0 || !_searchOpen) {
      _openSearch();
    } else {
      _stepMatch(_findMatches(widget.controller.console.lines, _search.text), delta);
    }
  }

  List<int> _findMatches(List<String> lines, String query) {
    final q = query.trim();
    if (q.isEmpty) {
      return const <int>[];
    }
    final rx = RegExp(RegExp.escape(q), caseSensitive: false);
    final out = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (rx.hasMatch(Q3Text.plain(lines[i]))) {
        out.add(i);
      }
    }
    return out;
  }

  void _openSearch() {
    if (widget.searchOpen == null) {
      setState(() => _localSearchOpen = true);
    } else {
      widget.onSearchOpenChanged?.call(true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _searchFocus.requestFocus();
      }
    });
  }

  void _closeSearch() {
    setState(() {
      _localSearchOpen = false;
      _search.clear();
      _matchIdx = 0;
    });
    widget.onSearchOpenChanged?.call(false);
  }

  void _stepMatch(List<int> matches, int delta) {
    if (matches.isEmpty) {
      return;
    }
    setState(() {
      _matchIdx = (_matchIdx + delta) % matches.length;
      if (_matchIdx < 0) {
        _matchIdx += matches.length;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final ctl = widget.controller;
    final lines = ctl.console.lines;
    final matches = _searchOpen ? _findMatches(lines, _search.text) : const <int>[];
    final safeIdx = matches.isEmpty ? -1 : _matchIdx.clamp(0, matches.length - 1);
    final isStockDark = c.isDark && c.input == const Color(0xFF1E1F22) && c.list == const Color(0xFF232428);
    final findBg = c.kit != null
        ? c.sidebar
        : (isStockDark
            ? const Color(0xFF1A1C20)
            : (c.isDark ? Color.lerp(c.input, c.list, 0.25)! : c.sidebar));
    final findBorder = c.kit != null
        ? c.separator
        : (isStockDark
            ? const Color(0xFF262930)
            : (c.isDark ? Color.lerp(c.separator, c.input, 0.5)! : c.separator));
    final findFieldFill = isStockDark ? const Color(0xFF111215) : null;
    final findFieldBorder = isStockDark ? const Color(0xFF3A3F47) : (c.inputBorder.a > 0 ? c.inputBorder : c.separator);
    final findFieldFocus = isStockDark ? const Color(0xFF626A78) : (c.inputBorderFocus.a > 0 ? c.inputBorderFocus : c.textMuted);

    final searchBar = Container(
      height: m.px(26),
      padding: EdgeInsets.symmetric(horizontal: m.px(8)),
      decoration: BoxDecoration(
        color: findBg,
        border: Border(bottom: BorderSide(color: findBorder)),
      ),
      child: Row(
        children: <Widget>[
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: m.px(190)),
              child: SkinField(
                key: const ValueKey<String>('rcon:console-search'),
                controller: _search,
                focusNode: _searchFocus,
                placeholder: 'Search console',
                placeholderEllipsis: true,
                heightPx: m.px(19),
                fillColor: findFieldFill,
                borderColor: c.kit == null ? findFieldBorder : null,
                focusBorderColor: c.kit == null ? findFieldFocus : null,
                onChanged: (_) => setState(() => _matchIdx = 0),
                onSubmitted: (_) => _stepMatch(matches, 1),
              ),
            ),
          ),
          SizedBox(width: m.px(6)),
          Label(
            matches.isEmpty ? (_search.text.trim().isEmpty ? '' : '0/0') : '${safeIdx + 1}/${matches.length}',
            key: const ValueKey<String>('rcon:console-search-count'),
            style: t.secondary,
            color: c.textMuted,
            raw: true,
          ),
          SizedBox(width: m.px(6)),
          Interactive(
            key: const ValueKey<String>('rcon:search-prev'),
            onTap: matches.isEmpty ? null : () => _stepMatch(matches, -1),
            cursor: SystemMouseCursors.click,
            builder: (context, s) => Padding(
              padding: EdgeInsets.symmetric(horizontal: m.px(4)),
              child: Label('Prev', style: t.secondary, color: matches.isEmpty ? c.textDisabled : (s == Pointer.rest ? c.textSecondary : c.text)),
            ),
          ),
          Interactive(
            key: const ValueKey<String>('rcon:search-next'),
            onTap: matches.isEmpty ? null : () => _stepMatch(matches, 1),
            cursor: SystemMouseCursors.click,
            builder: (context, s) => Padding(
              padding: EdgeInsets.symmetric(horizontal: m.px(4)),
              child: Label('Next', style: t.secondary, color: matches.isEmpty ? c.textDisabled : (s == Pointer.rest ? c.textSecondary : c.text)),
            ),
          ),
          const Spacer(),
          Interactive(
            key: const ValueKey<String>('rcon:search-close'),
            onTap: _closeSearch,
            cursor: SystemMouseCursors.click,
            builder: (context, s) => Padding(
              padding: EdgeInsets.symmetric(horizontal: m.px(4)),
              child: Label('Close', style: t.secondary, color: s == Pointer.rest ? c.textSecondary : c.text),
            ),
          ),
        ],
      ),
    );

    final Widget body;
    if (!ctl.connected && lines.isEmpty) {
      body = Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: PText('Connect to send commands.', style: t.body.copyWith(color: c.textMuted)),
      );
    } else {
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
          MenuEntry(
            'Copy all',
            enabled: lines.isNotEmpty,
            onTap: () => unawaited(Clipboard.setData(ClipboardData(text: lines.map(Q3Text.strip).join('\n')))),
          ),
          MenuEntry('Clear', enabled: lines.isNotEmpty, onTap: ctl.clearConsole),
        ]),
        child: RconText(
          key: const ValueKey<String>('rcon:console-text'),
          lines: lines,
          count: lines.length,
          revision: ctl.consoleRevision,
          onClear: ctl.clearConsole,
          searchQuery: _searchOpen ? _search.text : '',
          activeMatchIndex: safeIdx,
          matchLineIndices: matches,
        ),
      );
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true): _openSearch,
        const SingleActivator(LogicalKeyboardKey.f3): () {
          if (_searchOpen) {
            _stepMatch(matches, 1);
          } else {
            _openSearch();
          }
        },
        const SingleActivator(LogicalKeyboardKey.f3, shift: true): () {
          if (_searchOpen) {
            _stepMatch(matches, -1);
          }
        },
        if (_searchOpen) const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_searchOpen) searchBar,
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Skin-aware recessed container decoration for the RCON console/chat/log well and tabbed body.
BoxDecoration rconWellDecoration(RehlswColors c, RehlswMetrics m, {required bool recessed}) {
  final isStockDark = c.isDark && c.input == const Color(0xFF1E1F22) && c.list == const Color(0xFF232428);
  final Color fill;
  if (!recessed) {
    fill = c.sidebar;
  } else if (c.kit != null) {
    fill = c.input;
  } else if (isStockDark) {
    fill = const Color(0xFF121316);
  } else if (c.isDark) {
    fill = Color.lerp(c.input, const Color(0xFF000000), 0.36)!;
  } else {
    fill = Color.lerp(c.input, const Color(0xFFFFFFFF), 0.45)!;
  }
  if (c.isBevel3d) {
    return BoxDecoration(color: fill, border: c.bevelBorder(raised: false));
  }
  if (c.isWireframe1px) {
    return BoxDecoration(color: fill, border: Border.all(color: c.edge));
  }
  final Color border;
  if (isStockDark) {
    border = const Color(0xFF2A2D33);
  } else if (c.isDark) {
    border = Color.lerp(c.separator, c.input, 0.45)!;
  } else {
    border = c.inputBorder.a > 0 ? c.inputBorder : c.separator;
  }
  return BoxDecoration(
    color: fill,
    borderRadius: BorderRadius.circular(m.px(4)),
    border: Border.all(color: border),
  );
}

/// Flat/ghost compact action button for Find and Clear on the right side of the RCON tab strip.
class RconTabActionButton extends StatelessWidget {
  const RconTabActionButton({
    super.key,
    required this.label,
    this.active = false,
    this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final isStockDark = c.isDark && c.list == const Color(0xFF232428) && c.separator == const Color(0xFF3F4147);
    final enabled = onTap != null;
    return Interactive(
      onTap: onTap,
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      builder: (context, s) {
        final Color bg;
        final Color? border;
        final Color fg;
        if (active) {
          bg = c.accent;
          border = isStockDark ? const Color(0xFF5F636E) : c.accent;
          fg = c.onAccent;
        } else if (!enabled) {
          bg = c.fixedTransparent;
          border = null;
          fg = isStockDark ? const Color(0xFF555963) : c.textDisabled;
        } else if (s == Pointer.hover || s == Pointer.pressed) {
          bg = isStockDark ? const Color(0xFF2D3036) : (s == Pointer.pressed ? c.selection : c.hover);
          border = isStockDark ? const Color(0xFF3A3E47) : (c.controlBorder.a > 0 ? c.controlBorder : c.separator);
          fg = c.text;
        } else {
          bg = c.fixedTransparent;
          border = null;
          fg = c.textMuted;
        }
        final BoxDecoration deco;
        if (c.isBevel3d && (active || (enabled && s != Pointer.rest))) {
          deco = BoxDecoration(color: bg, border: c.bevelBorder(raised: !active && s != Pointer.pressed));
        } else if (c.isWireframe1px && (active || (enabled && s != Pointer.rest))) {
          deco = BoxDecoration(color: bg, border: Border.all(color: border ?? c.edge));
        } else {
          deco = BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(m.px(3)),
            border: border == null ? null : Border.all(color: border),
          );
        }
        return Container(
          height: m.px(20),
          padding: EdgeInsets.symmetric(horizontal: m.px(8)),
          alignment: Alignment.center,
          decoration: deco,
          child: Label(label, style: t.secondary, color: fg),
        );
      },
    );
  }
}

/// Crisp recessed RCON command input with a monospace `>` prompt and visible border across all skins and states.
class RconCommandInput extends StatelessWidget {
  const RconCommandInput({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.heightPx,
    required this.onSubmitted,
    this.promptKey,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final double heightPx;
  final ValueChanged<String> onSubmitted;
  final Key? promptKey;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final isStockDark = c.isDark && c.input == const Color(0xFF1E1F22) && c.list == const Color(0xFF232428);

    final Color fill;
    final Color focusFill;
    final Color restBorder;
    final Color hoverBorder;
    final Color focusBorder;
    final Color promptColor;
    final Color placeholderColor;

    if (isStockDark) {
      fill = enabled ? const Color(0xFF101114) : const Color(0xFF14161A);
      focusFill = const Color(0xFF0D0E11);
      restBorder = enabled ? const Color(0xFF3E434D) : const Color(0xFF31353E);
      hoverBorder = const Color(0xFF535966);
      focusBorder = const Color(0xFF687080);
      promptColor = enabled ? const Color(0xFF9BA3B2) : const Color(0xFF636874);
      placeholderColor = enabled ? const Color(0xFF848B99) : const Color(0xFF707582);
    } else if (c.isDark) {
      fill = enabled
          ? Color.lerp(c.input, const Color(0xFF000000), 0.45)!
          : Color.lerp(c.input, const Color(0xFF000000), 0.28)!;
      focusFill = Color.lerp(c.input, const Color(0xFF000000), 0.55)!;
      final baseBorder = c.inputBorder.a > 0 ? c.inputBorder : c.separator;
      restBorder = enabled ? baseBorder : Color.lerp(baseBorder, c.list, 0.35)!;
      hoverBorder = c.inputBorderHover.a > 0 ? c.inputBorderHover : Color.lerp(baseBorder, c.text, 0.2)!;
      focusBorder = c.inputBorderFocus.a > 0 ? c.inputBorderFocus : Color.lerp(baseBorder, c.text, 0.35)!;
      promptColor = enabled ? c.textSecondary : c.textMuted;
      placeholderColor = enabled ? c.textMuted : Color.lerp(c.textMuted, c.textDisabled, 0.45)!;
    } else {
      fill = enabled ? Color.lerp(c.input, const Color(0xFFFFFFFF), 0.55)! : c.input;
      focusFill = const Color(0xFFFFFFFF);
      final baseBorder = c.inputBorder.a > 0 ? c.inputBorder : c.separator;
      restBorder = enabled ? baseBorder : Color.lerp(baseBorder, c.list, 0.25)!;
      hoverBorder = c.inputBorderHover.a > 0 ? c.inputBorderHover : c.textMuted;
      focusBorder = c.inputBorderFocus.a > 0 ? c.inputBorderFocus : c.textSecondary;
      promptColor = enabled ? c.textSecondary : c.textMuted;
      placeholderColor = c.textMuted;
    }

    return SkinField(
      controller: controller,
      focusNode: focusNode,
      placeholder: enabled ? 'Command' : 'Connect to send commands.',
      placeholderEllipsis: true,
      enabled: enabled,
      maxLength: 500,
      heightPx: heightPx,
      monospace: true,
      fillColor: c.kit == null ? fill : null,
      focusFillColor: c.kit == null ? focusFill : null,
      borderColor: c.kit == null ? restBorder : null,
      hoverBorderColor: c.kit == null ? hoverBorder : null,
      focusBorderColor: c.kit == null ? focusBorder : null,
      placeholderColor: c.kit == null ? placeholderColor : null,
      disabledOpacity: 1.0,
      prefix: IgnorePointer(
        child: Text(
          '>',
          key: promptKey,
          style: t.mono.copyWith(color: promptColor, height: 1.0),
        ),
      ),
      onSubmitted: onSubmitted,
    );
  }
}

/// Applies tab completion on [input] via [controller]; lists ambiguous candidates directly in the console.
void applyRconCompletion(RconController controller, TextEditingController input) {
  final res = controller.completeCommand(input.text);
  if (res.isEmpty) {
    return;
  }
  final nextText = res.isUnique ? '${res.commonPrefix} ' : res.commonPrefix;
  if (nextText != input.text) {
    input.value = TextEditingValue(text: nextText, selection: TextSelection.collapsed(offset: nextText.length));
  }
  if (!res.isUnique) {
    final preview = res.candidates.take(24).join('  ');
    final more = res.candidates.length > 24 ? ' (+${res.candidates.length - 24} more)' : '';
    controller.addConsoleNote('Matches (${res.candidates.length}): $preview$more');
  }
}

/// Opens the persistent, secret-filtered command history dropdown menu anchored above [btnContext].
void showRconHistoryMenu(
  BuildContext btnContext,
  RconController controller,
  TextEditingController input,
  FocusNode inputFocus,
) {
  final box = btnContext.findRenderObject() as RenderBox?;
  final at = box == null ? Offset.zero : box.localToGlobal(Offset.zero);
  final entries = controller.persistentHistory.reversed.take(40).toList();
  showMenuAt(
    btnContext,
    at,
    above: true,
    minWidth: 240,
    anchorRect: box == null ? null : (at & box.size),
    openerToken: btnContext,
    <MenuEntry>[
      if (entries.isEmpty)
        const MenuEntry('No command history yet.', enabled: false)
      else
        for (final cmd in entries)
          MenuEntry(
            cmd,
            raw: true,
            onTap: () {
              input.value = TextEditingValue(text: cmd, selection: TextSelection.collapsed(offset: cmd.length));
              inputFocus.requestFocus();
            },
          ),
    ],
  );
}
