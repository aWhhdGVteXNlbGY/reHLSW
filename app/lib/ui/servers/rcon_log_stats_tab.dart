import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import 'rcon_console_tab.dart';
import 'rcon_table.dart';

/// Live-log tab body: compact LAN/Internet, bind port, UPnP, re-log, start-on-connect, and disk-saving strip + selectable log lines.
class RconLogView extends StatelessWidget {
  const RconLogView({
    super.key,
    required this.controller,
    required this.bindPortController,
    required this.onClear,
  });

  final RconController controller;
  final TextEditingController bindPortController;
  final VoidCallback onClear;

  static const String _saveLogTooltip =
      'Saves daily logs under logs\\<server> (up to 30 days, 250 MB max). Raw server logs include player IPs.';

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final on = controller.connected;
    if (on && !controller.canLog) {
      return Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: PText(rconLogOnly, style: t.body.copyWith(color: c.textMuted)),
      );
    }

    final isInternet = controller.logMode == RconLogAddressMode.internet;
    final canEditSetup = !controller.logging && !controller.startingLog;
    final hasOverlay = Overlay.maybeOf(context) != null;

    Widget modeChip(String label, bool active, String keyName, VoidCallback? onTap) => Interactive(
      key: ValueKey<String>(keyName),
      onTap: onTap,
      builder: (ctx, s) => Container(
        height: m.px(18),
        padding: EdgeInsets.symmetric(horizontal: m.px(6)),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? c.accent : (s == Pointer.hover ? c.hover : c.secondaryButton),
          borderRadius: BorderRadius.circular(m.px(2)),
        ),
        child: Label(label, style: t.secondary, color: active ? c.onAccent : c.textSecondary),
      ),
    );

    Widget saveToggle = CheckLabel(
      'Save log to disk',
      key: const ValueKey<String>('rcon:log-archive'),
      checked: controller.archiveLogs,
      onChanged: controller.setArchiveLogs,
    );
    if (hasOverlay) {
      saveToggle = HoverTip(message: () => _saveLogTooltip, child: saveToggle);
    }

    final controlStrip = !controller.canLog
        ? null
        : Container(
            height: m.px(24),
            padding: EdgeInsets.symmetric(horizontal: m.px(6)),
            decoration: BoxDecoration(
              color: c.sidebar,
              border: Border(bottom: BorderSide(color: c.separator)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  modeChip('LAN', !isInternet, 'rcon:log-mode-lan', canEditSetup ? () => controller.setLogMode(RconLogAddressMode.lan) : null),
                  SizedBox(width: m.px(2)),
                  modeChip('Internet', isInternet, 'rcon:log-mode-internet', canEditSetup ? () => controller.setLogMode(RconLogAddressMode.internet) : null),
                  SizedBox(width: m.px(8)),
                  Label('Port:', style: t.secondary, color: c.textMuted),
                  SizedBox(width: m.px(4)),
                  SkinField(
                    key: const ValueKey<String>('rcon:log-port'),
                    controller: bindPortController,
                    width: 48,
                    heightPx: m.px(18),
                    maxLength: 5,
                    placeholder: 'auto',
                    enabled: canEditSetup,
                    onChanged: (v) {
                      final trimmed = v.trim();
                      if (trimmed.isEmpty || trimmed == '0') {
                        controller.setLogBindPort(0);
                      } else {
                        final p = rconPortOf(trimmed);
                        if (p != null) {
                          controller.setLogBindPort(p);
                        }
                      }
                    },
                  ),
                  SizedBox(width: m.px(8)),
                  CheckLabel(
                    'UPnP',
                    key: const ValueKey<String>('rcon:log-upnp'),
                    checked: controller.upnpEnabled,
                    onChanged: canEditSetup && isInternet ? controller.setUpnpEnabled : null,
                  ),
                  SizedBox(width: m.px(8)),
                  CheckLabel(
                    'Start on connect',
                    key: const ValueKey<String>('rcon:log-start-on-connect'),
                    checked: controller.startLogOnConnect,
                    onChanged: controller.setStartLogOnConnect,
                  ),
                  SizedBox(width: m.px(8)),
                  CheckLabel(
                    'Re-log on map change',
                    key: const ValueKey<String>('rcon:log-relog'),
                    checked: controller.relogOnMapChange,
                    onChanged: controller.setRelogOnMapChange,
                  ),
                  SizedBox(width: m.px(8)),
                  saveToggle,
                  SizedBox(width: m.px(8)),
                  RconTabActionButton(
                    key: const ValueKey<String>('rcon:log-open-folder'),
                    label: 'Open logs folder',
                    onTap: controller.logsFolderExists ? controller.openLogsFolder : null,
                  ),
                  if (controller.isHttpLogTarget) ...<Widget>[
                    SizedBox(width: m.px(8)),
                    Label('HTTP (CS2)', key: const ValueKey<String>('rcon:log-http-badge'), style: t.secondary, color: c.textSecondary),
                  ],
                ],
              ),
            ),
          );

    Widget? inlineHintStrip;
    if (controller.logPortInUseError != null) {
      inlineHintStrip = Container(
        padding: EdgeInsets.symmetric(horizontal: m.px(8), vertical: m.px(3)),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.separator)),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Label(
                'Log port ${controller.logPortInUseError} is already in use by another RCON session.',
                style: t.secondary,
                color: c.pingBad,
                ellipsis: true,
              ),
            ),
            SizedBox(width: m.px(8)),
            RconTabActionButton(
              key: const ValueKey<String>('rcon:log-use-auto-port'),
              label: 'Use auto port',
              onTap: () => unawaited(controller.useAutoLogPort()),
            ),
          ],
        ),
      );
    } else if (controller.logDroppedPackets > 0) {
      inlineHintStrip = Container(
        padding: EdgeInsets.symmetric(horizontal: m.px(8), vertical: m.px(3)),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.separator)),
        ),
        child: Label(
          controller.logCompactStatus,
          key: const ValueKey<String>('rcon:log-dropped-hint'),
          style: t.secondary,
          color: c.pingBad,
          ellipsis: true,
        ),
      );
    } else if (controller.logAutoSkipHint.isNotEmpty && !controller.logging) {
      inlineHintStrip = Container(
        padding: EdgeInsets.symmetric(horizontal: m.px(8), vertical: m.px(3)),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.separator)),
        ),
        child: Label(
          controller.logAutoSkipHint,
          key: const ValueKey<String>('rcon:log-skip-hint'),
          style: t.secondary,
          color: c.textMuted,
          ellipsis: true,
        ),
      );
    }

    final Widget body;
    if (controller.log.isEmpty) {
      body = Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: PText(
          on
              ? (controller.startingLog ? 'Starting live log ...' : 'Press Start log to see the server log here.')
              : 'Connect and press Start log to see the server log here.',
          style: t.body.copyWith(color: c.textMuted),
        ),
      );
    } else {
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
          MenuEntry(
            'Copy all',
            enabled: controller.log.isNotEmpty,
            onTap: () => unawaited(Clipboard.setData(ClipboardData(text: controller.log.map(Q3Text.strip).join('\n')))),
          ),
          MenuEntry('Clear', enabled: controller.log.isNotEmpty, onTap: onClear),
        ]),
        child: RconText(
          key: const ValueKey<String>('rcon:log-text'),
          lines: controller.log,
          count: controller.log.length,
          revision: controller.logRevision,
          onClear: onClear,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ?controlStrip,
        ?inlineHintStrip,
        Expanded(child: body),
      ],
    );
  }
}

/// Bottom action bar for the Log tab: Start/Stop log, external IP field, and compact live-log status.
class RconLogBottomBar extends StatelessWidget {
  const RconLogBottomBar({
    super.key,
    required this.controller,
    required this.logAddrController,
    required this.onToggleLog,
  });

  final RconController controller;
  final TextEditingController logAddrController;
  final VoidCallback onToggleLog;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final String statusNote;
    if (controller.startingLog) {
      statusNote = 'Starting ...';
    } else if (!controller.logging) {
      statusNote = controller.connected && controller.canLog ? 'Log off' : '';
    } else if (controller.logDroppedPackets > 0) {
      statusNote = controller.logCompactStatus;
    } else if (controller.logCompactStatus == 'No log data received') {
      statusNote = 'No log data received';
    } else if (controller.logCompactStatus == 'Live') {
      statusNote = controller.loggingHttp ? 'Live HTTP on ${controller.logWhere}' : 'Live on ${controller.logWhere}';
    } else {
      statusNote = controller.loggingHttp ? 'Listening HTTP on ${controller.logWhere}' : 'Listening on ${controller.logWhere}';
    }

    return ClipRow(
      children: <Widget>[
        SkinButton(
          key: const ValueKey<String>('rcon:log'),
          label: controller.logging || controller.startingLog ? 'Stop log' : 'Start log',
          onTap: controller.connected && controller.canLog ? onToggleLog : null,
        ),
        if (controller.canLog) ...<Widget>[
          SizedBox(width: m.px(8)),
          Label('IP Address:', style: t.secondary, color: c.textMuted),
          SizedBox(width: m.px(6)),
          SkinField(
            key: const ValueKey<String>('rcon:log-addr'),
            controller: logAddrController,
            width: 140,
            maxLength: 21,
            enabled: !controller.logging && !controller.startingLog,
            onChanged: controller.setLogAddress,
            onSubmitted: (_) {
              if (controller.connected && controller.canLog && !controller.logging && !controller.startingLog) {
                onToggleLog();
              }
            },
          ),
        ],
        if (statusNote.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: m.px(8)),
            child: Label(
              statusNote,
              key: const ValueKey<String>('rcon:log-status'),
              style: t.secondary,
              color: controller.logDroppedPackets > 0 ? c.pingBad : c.textMuted,
            ),
          ),
      ],
    );
  }
}

/// Match stats tab body including optional Damage and Hits columns when attack log lines were recorded.
class RconStatsView extends StatelessWidget {
  const RconStatsView({super.key, required this.controller});

  final RconController controller;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final g = controller.match;
    if (g == null) {
      return Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: PText(controller.statsState, style: t.body.copyWith(color: c.textMuted)),
      );
    }
    final ps = List<MatchPlayer>.of(g.players)
      ..sort((a, b) => b.kills != a.kills ? b.kills.compareTo(a.kills) : a.deaths.compareTo(b.deaths));
    final showDamage = ps.any((p) => p.damage > 0 || p.hits > 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(m.px(8), m.px(4), m.px(8), m.px(2)),
          child: Label(
            MatchesFormat.summary(g, controller.matchSeconds, controller.logging),
            style: t.bodyBold,
            color: c.text,
            ellipsis: true,
          ),
        ),
        Expanded(
          child: RconTable(
            columns: <(String, double, bool)>[
              ('Name', 0.0, false),
              ('Team', m.px(70), false),
              ('Kills', m.px(46), true),
              ('Deaths', m.px(52), true),
              ('K/D', m.px(46), true),
              ('HS', m.px(40), true),
              if (showDamage) ('Dmg', m.px(54), true),
              if (showDamage) ('Hits', m.px(44), true),
              ('Time', m.px(60), true),
            ],
            rows: <List<String>>[
              for (final p in ps)
                <String>[
                  p.bot ? '${p.name} (bot)' : p.name,
                  MatchesFormat.team(p.team),
                  '${p.kills}',
                  '${p.deaths}',
                  MatchesFormat.ratio(p),
                  '${p.headshots}',
                  if (showDamage) '${p.damage}',
                  if (showDamage) '${p.hits}',
                  MatchesFormat.duration(controller.secondsOf(p)),
                ],
            ],
            selected: -1,
            onSelect: (_) {},
            hint: ps.isEmpty ? 'No players yet.' : null,
          ),
        ),
      ],
    );
  }
}
