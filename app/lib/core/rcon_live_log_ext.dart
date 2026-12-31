part of 'rcon.dart';

/// Live-log lifecycle, lazy auto-start, UPnP port mapping, quiet 15-second firewall diagnosis, chat parsing, and match export for [RconController].
extension RconControllerLiveLog on RconController {
  /// Updates whether the Log tab is currently visible (`null` = headless/no UI attached).
  /// When switching onto the Log tab after a quiet 15-second timeout, runs the firewall check once.
  void setLogTabActive(bool? active) {
    if (_logTabActive == active) {
      return;
    }
    _logTabActive = active;
    if (active == true && logging && _noLogTimedOut && !_diagnosisShownForLog && _logLinesReceived == 0) {
      unawaited(
        _runNoLogDiagnosis(
          session: _session,
          logSession: _logSession,
          port: _listeningPort,
          protocol: _listeningProtocol,
          where: logWhere,
          isHttp: loggingHttp,
          mode: logMode,
        ),
      );
    }
  }

  /// Tracks tab changes from RCON UI workspaces: lazily starts live log on Chat (1), Log (5), or Stats (6).
  void onWorkspaceTabSelected(int tabIndex) {
    _activeWorkspaceTab = tabIndex;
    setLogTabActive(tabIndex == 5);
    if (tabIndex == 1) {
      clearAdminAlerts();
    }
    if (tabIndex == 1 || tabIndex == 5 || tabIndex == 6) {
      _logWanted = true;
      if (connected) {
        unawaited(ensureLog(fromTab: true));
      }
    }
  }

  /// Suspends docked live-log ownership while an undocked popout manages the same server.
  Future<void> suspendLogForPopout() async {
    _logSuspendedByPopout = true;
    await stopLog(byUser: false);
  }

  /// Releases popout suspension when the undocked window closes so docked auto-log can resume if needed.
  void resumeLogAfterPopout() {
    if (_disposed) {
      return;
    }
    _logSuspendedByPopout = false;
    _notify();
  }

  /// Lazily starts live log when connected, supported, wanted (or `startLogOnConnect`), and not paused/skipped.
  Future<void> ensureLog({bool fromTab = false}) async {
    if (fromTab) {
      _logWanted = true;
    }
    if (_disposed || !connected || !canLog || logging || _startingLog) {
      return;
    }
    if (_logPausedByUser || _logSuspendedByPopout || _logAutoFailed) {
      return;
    }
    if (!_logWanted && !startLogOnConnect) {
      return;
    }
    final adv = logAddress.trim();
    if (logMode == RconLogAddressMode.lan && adv.isEmpty && !isTargetLanOrLocal) {
      logAutoSkipHint = 'Public server in LAN mode: switch to Internet mode or enter your external IP to start live log.';
      _notify();
      return;
    }
    if (logMode == RconLogAddressMode.internet && adv.isEmpty && !upnpEnabled) {
      logAutoSkipHint = 'Internet mode needs an external IP address or UPnP enabled to start live log.';
      _notify();
      return;
    }
    logAutoSkipHint = '';
    await startLog(auto: true);
  }

  /// Clears a fixed bind port conflict, switches to automatic port 0, and retries starting live log.
  Future<void> useAutoLogPort() async {
    logPortInUseError = null;
    setLogBindPort(0);
    await startLog();
  }

  Future<(UpnpLeaseManager, String)> _createUpnpLease(String localIp, int localPort, String proto) async {
    final ep = await _upnpClient.discover();
    if (ep == null) {
      throw const RconError('UPnP gateway not found on the local router.');
    }
    final extIp = await _upnpClient.getExternalIp(ep);
    if (extIp == null || extIp.isEmpty) {
      throw const RconError('UPnP gateway did not return an external IP address.');
    }
    final lease = UpnpLeaseManager(_upnpClient, ep);
    final ok = await lease.mapPort(
      externalPort: localPort,
      internalPort: localPort,
      internalClient: localIp,
      protocol: proto,
    );
    if (!ok) {
      await lease.close();
      throw RconError('UPnP port mapping failed for $proto $localPort.');
    }
    return (lease, extIp);
  }

  static bool _hasExplicitAdvertisePort(String adv) {
    final c = adv.lastIndexOf(':');
    return c > 0 && rconPortOf(adv.substring(c + 1)) != null;
  }

  /// Start live log (UDP for GoldSrc/Source, HTTP for CS2) with optional fixed bind port, UPnP, and quiet 15s diagnosis.
  Future<void> startLog({bool auto = false}) async {
    if (logging || _startingLog) {
      return;
    }
    if (!auto) {
      _logPausedByUser = false;
      _logSuspendedByPopout = false;
      _logAutoFailed = false;
      _logWanted = true;
    }
    logAutoSkipHint = '';
    logPortInUseError = null;
    final startAdv = logAddress.trim();
    final startBindPort = logBindPort;
    final startMode = logMode;
    final startUpnp = upnpEnabled;
    final hasExplicitAdvPort = _hasExplicitAdvertisePort(startAdv);
    final advErr = rconAdvertiseError(startAdv);
    if (advErr != null) {
      if (auto) {
        _logAutoFailed = true;
      }
      _say(advErr, bad: true);
      return;
    }
    final initialLink = _link;
    final logSession = ++_logSession;
    _startingLog = true;
    _startingLogSession = logSession;
    _pendingStartLogLines.clear();
    _noLogTimedOut = false;
    _diagnosisShownForLog = false;
    logDroppedPackets = 0;
    logLastDroppedHost = '';
    _notify();
    UpnpLeaseManager? attemptLease;
    Future<void> closeAttemptLease() async {
      final lease = attemptLease;
      attemptLease = null;
      if (lease != null) {
        try {
          await lease.close();
        } on Object {
          // router unreachable
        }
      }
    }

    var retryAfterReconnect = false;
    try {
      if (startAdv.isNotEmpty || passwords.logAddress().isNotEmpty) {
        passwords.setLogAddress(startAdv);
      }
      final ml = MatchLog()
        ..server = row?.row.name ?? ''
        ..defaultMap = row?.row.map ?? '';
      ml.onFinished = _saved;
      final at = log.length;
      var isHttp = false;
      var port = startBindPort;
      var proto = 'udp';
      var fallbackFromPort = 0;
      var startedOnLink = false;
      String? pendingNote;
      final ok = await _guard((l) async {
        if (_disposed || logSession != _logSession) {
          return;
        }
        if (l is RconLogAdvertise) {
          (l as RconLogAdvertise).advertiseAddress = startAdv;
        }
        if (l is RconLogServerIp) {
          (l as RconLogServerIp).serverReportedIp = _serverReportedIp;
        }
        if (l is RconLogTelemetry) {
          final tel = l as RconLogTelemetry;
          tel
            ..onLogDropped = (count, host) {
              if (_disposed || logSession != _logSession) {
                return;
              }
              logDroppedPackets = count;
              logLastDroppedHost = host;
              _scheduleLogNotify();
            }
            ..onLogNote = (note) {
              if (_disposed || logSession != _logSession) {
                return;
              }
              if (logging) {
                status = note;
                statusBad = false;
                _consoleAdd(note);
                _notify();
              } else {
                pendingNote = note;
              }
            };
        }

        Future<String> attemptStart(int bindP) async {
          if (attemptLease != null) {
            await closeAttemptLease();
          }
          if (l is RconLogConfig) {
            final cfg = l as RconLogConfig;
            cfg
              ..bindPort = bindP
              ..addressMode = startMode
              ..gameId = _gameIdOf(row)
              ..appId = row?.rec.appId ?? 0
              ..beforeLogRegister = (startMode == RconLogAddressMode.internet && startUpnp)
                  ? (localIp, localPort, p) async {
                      if (_disposed || logSession != _logSession) {
                        throw const RconError(rconLostMessage);
                      }
                      final (lease, extIp) = await _createUpnpLease(localIp, localPort, p);
                      if (_disposed || logSession != _logSession) {
                        await lease.close();
                        throw const RconError(rconLostMessage);
                      }
                      attemptLease = lease;
                      return '$extIp:$localPort';
                    }
                  : null;
          }
          return l.startLog((line) => _logLine(line, logSession), ml);
        }

        String where;
        try {
          where = await attemptStart(startBindPort);
        } on RconLogPortInUseError catch (e) {
          final canAutoFallback = startBindPort > 0 &&
              ((startMode == RconLogAddressMode.lan && !hasExplicitAdvPort) ||
                  (startMode == RconLogAddressMode.internet && startUpnp));
          if (canAutoFallback) {
            fallbackFromPort = e.port;
            where = await attemptStart(0);
          } else {
            if (logSession == _logSession) {
              logPortInUseError = e.port;
            }
            rethrow;
          }
        }

        final token = extractHttpLogToken(where);
        if (token != null) {
          _secretLog.hide(token);
        }
        if (_disposed || !identical(_link, l) || logSession != _logSession) {
          try {
            await l.stopLog();
          } on Object {
            // link already closed
          }
          await closeAttemptLease();
          return;
        }
        startedOnLink = true;
        logWhere = _redactLine(where);
        if (l is RconLogConfig) {
          final cfg = l as RconLogConfig;
          isHttp = cfg.isHttpLog;
          port = cfg.listeningPort;
          proto = cfg.listeningProtocol;
        } else {
          port = _portFromWhere(where);
        }
      });
      if (ok && startedOnLink && !_disposed && logSession == _logSession) {
        _closeUpnp();
        _upnpLease = attemptLease;
        attemptLease = null;
        _matchLog = ml;
        logging = true;
        loggingHttp = isHttp;
        _listeningPort = port;
        _listeningProtocol = proto;
        _logLinesReceived = 0;
        _lastRelogAt = null;
        _lastChatProbeAt = null;
        _cancelPendingMapRelog();
        if (DebugLog.enabled) {
          DebugLog.log(
            'rcon',
            'event=log_start $_connHost:$_connPort game=$_connGameKey proto=$proto port=$port mode=${startMode.name}',
          );
        }
        final note = isHttp
            ? 'Listening HTTP on $logWhere. CS2 posts log batches to this HTTP endpoint.'
            : 'Listening on $logWhere. The server sends its log here as long as it can reach this computer (LAN, or a forwarded UDP port).';
        log.insert(at.clamp(0, log.length), note);
        if (fallbackFromPort > 0) {
          final fbNote = 'Port $fallbackFromPort in use, using $port';
          status = fbNote;
          statusBad = false;
          _consoleAdd(fbNote);
        }
        if (pendingNote != null) {
          status = pendingNote!;
          statusBad = false;
          _consoleAdd(pendingNote!);
        }
        final early = List<String>.of(_pendingStartLogLines);
        _pendingStartLogLines.clear();
        for (final line in early) {
          _logLine(line, logSession);
        }
        if (_logLinesReceived == 0) {
          _scheduleNoLogDiagnosis(logSession, startMode);
        }
        _notify();
      } else {
        await closeAttemptLease();
        if (logSession == _logSession) {
          _pendingStartLogLines.clear();
          _logSession++;
          final reconnectedDuringStart =
              !_disposed && connected && initialLink != null && !identical(_link, initialLink);
          if (reconnectedDuringStart) {
            if (_logWanted || startLogOnConnect) {
              retryAfterReconnect = true;
            }
          } else if (auto) {
            _logAutoFailed = true;
          }
        }
      }
    } finally {
      await closeAttemptLease();
      if (_startingLogSession == logSession) {
        _startingLog = false;
        _startingLogSession = 0;
        _notify();
      }
    }
    if (retryAfterReconnect && !_disposed && connected) {
      unawaited(ensureLog());
    }
  }

  static int _portFromWhere(String where) {
    final uri = Uri.tryParse(where);
    if (uri != null && uri.hasPort) {
      return uri.port;
    }
    final c = where.lastIndexOf(':');
    return c >= 0 ? (int.tryParse(where.substring(c + 1)) ?? 0) : 0;
  }

  void _scheduleNoLogDiagnosis(int logSession, RconLogAddressMode mode) {
    _cancelNoLogTimer();
    if (_disposed || _listeningPort <= 0) {
      return;
    }
    final session = _session;
    final port = _listeningPort;
    final proto = _listeningProtocol;
    final where = logWhere;
    final isHttp = loggingHttp;
    _noLogTimer = Timer(noLogTimeout, () {
      _noLogTimer = null;
      if (_disposed || !logging || _session != session || _logSession != logSession || _logLinesReceived > 0) {
        return;
      }
      _noLogTimedOut = true;
      _notify();
      if (_logTabActive != false && !_diagnosisShownForLog) {
        unawaited(
          _runNoLogDiagnosis(
            session: session,
            logSession: logSession,
            port: port,
            protocol: proto,
            where: where,
            isHttp: isHttp,
            mode: mode,
          ),
        );
      }
    });
  }

  Future<void> _runNoLogDiagnosis({
    required int session,
    required int logSession,
    required int port,
    required String protocol,
    required String where,
    required bool isHttp,
    required RconLogAddressMode mode,
  }) async {
    if (_diagnosisShownForLog) {
      return;
    }
    _diagnosisShownForLog = true;
    try {
      final diag = await _firewallChecker(port: port, protocol: protocol);
      if (_disposed || !logging || _session != session || _logSession != logSession || _logLinesReceived > 0) {
        return;
      }
      if (DebugLog.enabled) {
        DebugLog.log(
          'rcon',
          'event=log_no_data $_connHost:$_connPort game=$_connGameKey proto=$protocol port=$port err=timeout',
        );
      }
      for (final line in formatNoLogDiagnosis(
        diagnosis: diag,
        listeningWhere: where,
        isHttp: isHttp,
        mode: mode,
      )) {
        _logAdd(line);
      }
      _notify();
    } on Object {
      // diagnostic never throws
    }
  }

  void _scheduleLogNotify() {
    if (_disposed || _logNotifyTimer != null) {
      return;
    }
    _logNotifyTimer = Timer(const Duration(milliseconds: 50), () {
      _logNotifyTimer = null;
      _notify();
    });
  }

  void _cancelLogNotify() {
    _logNotifyTimer?.cancel();
    _logNotifyTimer = null;
  }

  bool _allowAdminAlert(RconChatMessage chat) {
    final now = monoNow();
    final key = chat.steamId.isNotEmpty ? chat.steamId : chat.sender.toLowerCase();
    final last = _adminAlertTimes[key];
    if (last != null && now - last < adminAlertCooldown) {
      return false;
    }
    if (_adminAlertTimes.length >= 128) {
      _adminAlertTimes.clear();
    }
    _adminAlertTimes[key] = now;
    return true;
  }

  void _logLine(String raw, int logSession) {
    if (_disposed || logSession != _logSession) {
      return;
    }
    if (!logging) {
      if (_startingLog && logSession == _startingLogSession && _pendingStartLogLines.length < 500) {
        _pendingStartLogLines.add(raw);
      }
      return;
    }
    final s = _redactLine(raw);
    _logLinesReceived++;
    if (_noLogTimer != null) {
      _cancelNoLogTimer();
    }
    if (_noLogTimedOut || _diagnosisShownForLog) {
      _noLogTimedOut = false;
      _diagnosisShownForLog = false;
      log.removeWhere((line) => line.startsWith('[Diagnosis] '));
    }
    final serverKey = row?.key ?? _connKey;
    if (archiveLogs && serverKey.isNotEmpty) {
      _archiver.appendLog(serverKey, s);
    }
    final chat = parseRconChatLine(s);
    if (chat != null) {
      chatMessages.add(chat);
      chatRevision++;
      if (chatMessages.length > RconController._maxChatMessages) {
        chatMessages.removeRange(0, chatMessages.length - RconController._maxChatMessages);
      }
      if (archiveLogs && serverKey.isNotEmpty) {
        _archiver.appendChat(serverKey, chat);
      }
      if (chat.isAdminAlert && !chat.isServer && _allowAdminAlert(chat)) {
        lastAdminAlert = chat;
        unreadAdminAlerts++;
        status = 'Admin alert from ${chat.sender}: ${chat.text}';
        statusBad = false;
        onAdminAlert?.call(chat);
      }
    }
    final nextMap = chat == null ? parseLogStartedMap(s) : null;
    if (nextMap != null && nextMap.isNotEmpty) {
      _triggerMapStartRelog(logSession);
    }
    _logAdd(s);
  }

  void _triggerMapStartRelog(int logSession) {
    if (_disposed || !logging || logSession != _logSession) {
      return;
    }
    final l = _link;
    final wantRelog = relogOnMapChange && l is RconLogConfig;
    final wantProbe = !wantRelog && protocol == 'HL' && l is RconLogTelemetry;
    if (!wantRelog && !wantProbe) {
      return;
    }
    final now = monoNow();
    final last = wantRelog ? _lastRelogAt : _lastChatProbeAt;
    if (last == null || now - last >= relogCooldown) {
      _cancelPendingMapRelog();
      _lastRelogAt = wantRelog ? now : _lastRelogAt;
      _lastChatProbeAt = now;
      if (wantRelog) {
        unawaited((l as RconLogConfig).relog().catchError((Object _) {}));
      } else {
        unawaited((l as RconLogTelemetry).ensureChatLogging().catchError((Object _) => false));
      }
      return;
    }
    // Schedule one trailing re-probe/relog when the cooldown expires so rapid map reloads are not lost.
    if (_pendingMapRelogTimer == null) {
      final wait = relogCooldown - (now - last);
      _pendingMapRelogTimer = Timer(wait, () {
        _pendingMapRelogTimer = null;
        _triggerMapStartRelog(logSession);
      });
    }
  }

  void _logAdd(String s, {bool immediate = false}) {
    log.add(s);
    logRevision++;
    if (log.length > 3000) {
      log.removeRange(0, log.length - 3000);
    }
    if (immediate) {
      _cancelLogNotify();
      _notify();
    } else {
      _scheduleLogNotify();
    }
  }

  void _saved(GameMatch m) {
    _last = m;
    if (m.players.any((p) => p.kills > 0) || m.rounds > 0) {
      matches?.save(m);
    }
  }

  void _endMatch() {
    final ml = _matchLog;
    _matchLog = null;
    if (ml == null) {
      return;
    }
    ml.stop();
  }

  /// Stop log (R31): ends the match, stops HTTP/UDP listener, flushes archive, and releases any active UPnP mapping.
  Future<void> stopLog({bool byUser = true}) async {
    if (!logging && !_startingLog) {
      return;
    }
    if (byUser) {
      _logPausedByUser = true;
    }
    if (DebugLog.enabled) {
      DebugLog.log('rcon', 'event=log_stop $_connHost:$_connPort game=$_connGameKey lines=$_logLinesReceived');
    }
    final l = _link;
    _logSession++;
    logging = false;
    loggingHttp = false;
    _startingLog = false;
    _startingLogSession = 0;
    _pendingStartLogLines.clear();
    _listeningPort = 0;
    _lastRelogAt = null;
    _lastChatProbeAt = null;
    _cancelPendingMapRelog();
    _noLogTimedOut = false;
    _diagnosisShownForLog = false;
    logDroppedPackets = 0;
    logLastDroppedHost = '';
    _cancelNoLogTimer();
    final lease = _upnpLease;
    _upnpLease = null;
    final ml = _matchLog;
    _matchLog = null;
    try {
      await l?.stopLog();
    } on Object {
      // the server is gone
    }
    try {
      await lease?.close();
    } on Object {
      // router unreachable
    }
    ml?.stop();
    unawaited(_archiver.flush());
    _logAdd('Log stopped.', immediate: true);
  }

  /// The CSV of the shown match next to its JSON (R33); the path or "".
  String exportCsv() {
    final m = match;
    final s = matches;
    if (m == null || s == null) {
      return '';
    }
    final p = s.exportCsv(m);
    status = p.isEmpty ? 'The CSV could not be written.' : 'Saved $p';
    statusBad = p.isEmpty;
    _notify();
    return p;
  }
}
