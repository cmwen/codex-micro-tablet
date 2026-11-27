import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bridge_client.dart';
import 'openrouter_credits.dart';
import 'services/tablet_presence.dart';
import 'usage_panel.dart';

/// Read-only, bridge-scoped observations. A connected transport is not complete
/// coverage of every agent application on the desktop.
class MonitorObservation {
  const MonitorObservation({
    required this.running,
    required this.attention,
    required this.fresh,
    required this.unknown,
  });
  final int running, attention;
  final bool fresh, unknown;
  bool get quiet => fresh && !unknown && running == 0 && attention == 0;

  factory MonitorObservation.fromBridge(BridgeClient bridge, DateTime now) {
    final agents = (bridge.snapshot?['agents'] as List? ?? []).whereType<Map>();
    final age = bridge.lastUpdated == null
        ? null
        : now.difference(bridge.lastUpdated!);
    final sources = bridge.snapshot?['activity_observations'] as Map?;
    final nowSeconds = now.millisecondsSinceEpoch / 1000;
    // The bridge can cache quiet Codex activity for up to five minutes.
    final complete =
        !bridge.readOnly ||
        ['codex', 't3code'].every((source) {
          final observed = sources?[source];
          return observed is num &&
              observed >= nowSeconds - 300 &&
              observed <= nowSeconds + 5;
        });
    const known = {
      'running',
      'working',
      'needs_attention',
      'error',
      'idle',
      'completed',
      'stopped',
    };
    return MonitorObservation(
      running: agents
          .where((a) => a['status'] == 'running' || a['status'] == 'working')
          .length,
      attention: agents
          .where(
            (a) => a['status'] == 'needs_attention' || a['status'] == 'error',
          )
          .length,
      fresh:
          bridge.connected &&
          bridge.snapshot != null &&
          age != null &&
          age >= const Duration(seconds: -5) &&
          age <= const Duration(seconds: 15),
      unknown:
          bridge.snapshot == null ||
          !complete ||
          agents.any((a) => !known.contains(a['status'])),
    );
  }
}

enum _AmbientPage { clock, quota, credits }

/// Read-only monitor with separately controlled front-camera presence.
class StandaloneDisplay extends StatefulWidget {
  const StandaloneDisplay({
    super.key,
    required this.bridge,
    required this.onSettings,
    required this.onExit,
  });
  final BridgeClient bridge;
  final VoidCallback onSettings, onExit;

  @override
  State<StandaloneDisplay> createState() => _StandaloneDisplayState();
}

class _StandaloneDisplayState extends State<StandaloneDisplay>
    with WidgetsBindingObserver {
  final _presence = TabletPresence();
  Timer? _shiftTimer, _clockTimer, _manualTimer;
  int _position = 0;
  int _ambientSeconds = 0;
  var _page = _AmbientPage.clock;
  bool _rotationPaused = false;
  bool _cameraEnabled = false;
  bool _savingCamera = false;
  bool? _manualAmbient;
  late bool _foreground;
  static const _cameraPreference = 'standalone_camera_presence';
  static const _pageSeconds = 15;
  static const _offsets = [
    Alignment(-1, -1),
    Alignment(1, -1),
    Alignment(1, 1),
    Alignment(-1, 1),
  ];
  static const cyan = Color(0xff31e8ec),
      muted = Color(0xffa8bce4),
      panel = Color(0xff091a35);

  BridgeClient get _bridge => widget.bridge;
  List<_AmbientPage> get _pages => [
    _AmbientPage.clock,
    _AmbientPage.quota,
    if (_bridge.readOnly && _bridge.baseUrl.isNotEmpty) _AmbientPage.credits,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed => true,
      _ => false,
    };
    _presence.addListener(_presenceChanged);
    if (_foreground) _startTimers();
    unawaited(_loadCameraPreference());
  }

  Future<void> _loadCameraPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || _savingCamera) return;
      setState(
        () => _cameraEnabled = prefs.getBool(_cameraPreference) ?? false,
      );
      _syncCamera();
    } catch (_) {
      // Manual display modes are available without saved preferences.
    }
  }

  void _syncCamera() {
    if (_foreground && _cameraEnabled) {
      unawaited(_presence.start());
    } else {
      _presence.stop();
    }
  }

  void _presenceChanged() {
    setState(() {
      _resetPage();
      if (_presence.present case final bool present
          when _manualAmbient == !present) {
        _clearManualMode();
      }
    });
  }

  Future<void> _cameraSettings() async {
    final enabled = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Camera switching'),
        content: Text(
          'The front camera checks for a nearby face while this display is open. '
          'Images stay on the tablet. The dashboard opens when someone sits down '
          'and returns to ambient after they leave.'
          '${_presence.error == null ? '' : '\n\n${_presence.error}'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, !_cameraEnabled),
            child: Text(
              _cameraEnabled ? 'Turn off' : 'Enable camera switching',
            ),
          ),
        ],
      ),
    );
    if (!mounted || enabled == null || _savingCamera) return;
    _savingCamera = true;
    try {
      if (enabled) {
        final error = await _presence.requestPermission();
        if (!mounted) return;
        if (error != null) {
          _showMessage(error);
          return;
        }
      }
      setState(() {
        _cameraEnabled = enabled;
        if (!enabled) _presence.error = null;
        _clearManualMode();
        _resetPage();
      });
      _syncCamera();
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_cameraPreference, enabled)) {
        throw StateError('Preference write failed');
      }
    } catch (_) {
      if (mounted) _showMessage('Camera preference could not be saved');
    } finally {
      _savingCamera = false;
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  bool _isAmbient(MonitorObservation observation) =>
      _manualAmbient ?? _automaticAmbient(observation);

  bool _automaticAmbient(MonitorObservation observation) {
    final present = _presence.present;
    if (_cameraEnabled && present != null) return !present;
    return _bridge.readOnly && _bridge.baseUrl.isNotEmpty && observation.quiet;
  }

  void _toggleDisplay(bool ambient) {
    final observation = MonitorObservation.fromBridge(_bridge, DateTime.now());
    final showAmbient = !ambient;
    setState(() {
      _clearManualMode();
      if (showAmbient != _automaticAmbient(observation)) {
        _manualAmbient = showAmbient;
      }
      _resetPage();
    });
    if (_manualAmbient != null && _cameraEnabled && _presence.present != null) {
      _manualTimer = Timer(const Duration(seconds: 30), () {
        setState(() {
          _clearManualMode();
          _resetPage();
        });
      });
    }
  }

  void _clearManualMode() {
    _manualTimer?.cancel();
    _manualAmbient = null;
  }

  void _startTimers() {
    _shiftTimer?.cancel();
    _clockTimer?.cancel();
    _shiftTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      setState(() => _position = (_position + 1) % _offsets.length);
    });
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _refreshCredits();
      setState(() {
        final observation = MonitorObservation.fromBridge(
          _bridge,
          DateTime.now(),
        );
        if (!_isAmbient(observation)) {
          _resetPage();
        } else if (!_rotationPaused &&
            ModalRoute.isCurrentOf(context) != false) {
          if (++_ambientSeconds >= _pageSeconds) _advancePage();
        }
      });
    });
    _refreshCredits();
  }

  void _refreshCredits() {
    if (_bridge.readOnly) unawaited(_bridge.refreshCredits());
  }

  void _advancePage() {
    final pages = _pages;
    _page = pages[(pages.indexOf(_page) + 1) % pages.length];
    _ambientSeconds = 0;
  }

  void _resetPage() {
    _page = _AmbientPage.clock;
    _ambientSeconds = 0;
  }

  @override
  void didUpdateWidget(covariant StandaloneDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bridge != _bridge ||
        !_pages.contains(_page) ||
        !_isAmbient(MonitorObservation.fromBridge(_bridge, DateTime.now()))) {
      _resetPage();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncCamera();
    if (_foreground) {
      setState(_resetPage);
      _startTimers();
    } else {
      _clearManualMode();
      _shiftTimer?.cancel();
      _clockTimer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _presence.removeListener(_presenceChanged);
    _presence.dispose();
    _shiftTimer?.cancel();
    _clockTimer?.cancel();
    _manualTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toLocal();
    final observation = MonitorObservation.fromBridge(_bridge, now);
    final ambient = _isAmbient(observation);
    final clock = MaterialLocalizations.of(
      context,
    ).formatTimeOfDay(TimeOfDay.fromDateTime(now), alwaysUse24HourFormat: true);
    final day = MaterialLocalizations.of(context).formatMediumDate(now);
    final usage = (_bridge.snapshot?['codex'] as Map?)?['usage'] as Map?;
    final status = !observation.fresh
        ? 'Activity stale or unavailable'
        : observation.unknown
        ? 'Some activity unknown'
        : observation.quiet
        ? 'No visible running chats'
        : '${observation.running} running · visible chats';
    final quota = UsagePanel(
      usage: usage,
      status: _bridge.status,
      readOnly: true,
    );
    return ColoredBox(
      color: const Color(0xff030d22),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Align(
          key: const ValueKey('display-shift'),
          alignment: _offsets[_position],
          child: FractionallySizedBox(
            widthFactor: .97,
            heightFactor: .97,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$clock · $day',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: muted,
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: ambient
                          ? 'Show dashboard'
                          : 'Show ambient display',
                      onPressed: () => _toggleDisplay(ambient),
                      icon: Icon(
                        ambient
                            ? Icons.dashboard_outlined
                            : Icons.bedtime_outlined,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Camera switching',
                      onPressed: _cameraSettings,
                      icon: Icon(
                        _presence.error != null
                            ? Icons.warning_amber
                            : _cameraEnabled
                            ? Icons.videocam_outlined
                            : Icons.videocam_off_outlined,
                        color: _cameraEnabled ? cyan : muted,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Monitor source',
                      onPressed: widget.onSettings,
                      icon: const Icon(Icons.settings_outlined, color: muted),
                    ),
                    IconButton(
                      tooltip: 'Exit standalone display',
                      onPressed: widget.onExit,
                      icon: const Icon(Icons.exit_to_app, color: muted),
                    ),
                  ],
                ),
                Expanded(
                  child: ambient
                      ? _ambientView(
                          clock,
                          day,
                          status,
                          observation,
                          quota,
                          now,
                        )
                      : _liveView(observation, status, quota),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _ambientView(
    String clock,
    String day,
    String status,
    MonitorObservation observation,
    Widget quota,
    DateTime now,
  ) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        child: _activitySummary(observation, status),
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, bounds) => SingleChildScrollView(
            key: ValueKey(_page),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: bounds.maxHeight),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: switch (_page) {
                      _AmbientPage.clock => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              clock,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 116,
                                height: 1,
                                fontWeight: FontWeight.w500,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          Text(
                            day,
                            style: const TextStyle(color: muted, fontSize: 20),
                          ),
                        ],
                      ),
                      _AmbientPage.quota => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Codex quota',
                            style: TextStyle(fontSize: 20),
                          ),
                          const SizedBox(height: 8),
                          if (!observation.fresh)
                            const Text(
                              'Quota may be out of date',
                              style: TextStyle(color: Colors.amber),
                            ),
                          quota,
                        ],
                      ),
                      _AmbientPage.credits => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'OpenRouter',
                            style: TextStyle(fontSize: 20),
                          ),
                          const SizedBox(height: 8),
                          _creditsCard(_bridge.credits, now),
                        ],
                      ),
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: _rotationPaused
                ? 'Resume ambient rotation'
                : 'Pause ambient rotation',
            onPressed: () => setState(() {
              _rotationPaused = !_rotationPaused;
              _ambientSeconds = 0;
            }),
            icon: Icon(
              _rotationPaused ? Icons.play_arrow : Icons.pause,
              color: muted,
            ),
          ),
          Text(
            '${_pages.indexOf(_page) + 1} / ${_pages.length}',
            semanticsLabel:
                'Ambient page ${_pages.indexOf(_page) + 1} of ${_pages.length}',
            style: const TextStyle(color: muted),
          ),
          IconButton(
            tooltip: 'Next ambient page',
            onPressed: () => setState(_advancePage),
            icon: const Icon(Icons.skip_next, color: muted),
          ),
        ],
      ),
    ],
  );

  Widget _activitySummary(
    MonitorObservation observation,
    String status,
  ) => Text(
    [
      if (observation.attention > 0)
        '${observation.attention} ${observation.fresh ? 'need attention' : 'last reported needing attention'}',
      if ((observation.unknown || !observation.fresh) &&
          observation.running > 0)
        '${observation.running} ${observation.fresh ? 'running' : 'last reported running'}',
      status,
    ].join('  ·  '),
    textAlign: TextAlign.center,
    style: TextStyle(
      color:
          observation.attention > 0 || !observation.fresh || observation.unknown
          ? Colors.amber
          : cyan,
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
  );

  Widget _liveView(
    MonitorObservation observation,
    String status,
    Widget quota,
  ) {
    final agents = (_bridge.snapshot?['agents'] as List? ?? [])
        .whereType<Map>();
    final attention = <Map>[];
    final running = <Map>[];
    final other = <Map>[];
    for (final agent in agents) {
      switch (agent['status']) {
        case 'needs_attention' || 'error':
          attention.add(agent);
        case 'running' || 'working':
          running.add(agent);
        default:
          other.add(agent);
      }
    }
    final activity = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Agent activity', style: Theme.of(context).textTheme.titleLarge),
        Align(
          alignment: Alignment.centerLeft,
          child: _activitySummary(observation, status),
        ),
        if (_bridge.baseUrl.isEmpty)
          const Text('Set up a monitor source', style: TextStyle(color: muted)),
        if (_bridge.error.isNotEmpty)
          Text(
            _bridge.error,
            style: const TextStyle(color: Colors.orangeAccent),
          ),
        const SizedBox(height: 10),
        for (final agent in [...attention, ...running])
          _agentCard(agent, observation.fresh),
        if (other.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Other visible chats (${other.length})'),
            children: [
              for (final agent in other) _agentCard(agent, observation.fresh),
            ],
          ),
        Text(
          '${_bridge.sourceLabel} · ${agents.length} visible chats',
          style: const TextStyle(color: muted, fontSize: 12),
        ),
      ],
    );
    final limits = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Codex quota', style: Theme.of(context).textTheme.titleLarge),
        if (!observation.fresh && _bridge.snapshot != null)
          const Text(
            'Quota may be out of date',
            style: TextStyle(color: Colors.amber),
          ),
        const SizedBox(height: 6),
        quota,
        if (_bridge.readOnly && _bridge.baseUrl.isNotEmpty) ...[
          const SizedBox(height: 16),
          _creditsCard(_bridge.credits, DateTime.now()),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        key: const ValueKey('live-dashboard'),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
        child: bounds.maxWidth >= 690
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: activity),
                  const SizedBox(width: 24),
                  Expanded(child: limits),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [activity, const SizedBox(height: 18), limits],
              ),
      ),
    );
  }

  Widget _creditsCard(OpenRouterCredits? credits, DateTime now) {
    final amount = credits?.remaining;
    final stale = credits?.isStale(now) ?? false;
    final status = stale
        ? 'Last known balance · updates delayed'
        : switch (credits?.status) {
            'connected' => null,
            'not_configured' => 'Credits are not configured in Agent Deck',
            'needs_management_key' ||
            'invalid_key' => 'Check the OpenRouter key in Agent Deck',
            null => 'Loading balance',
            _ => 'Balance unavailable',
          };
    final balance = amount == null
        ? '—'
        : '${amount < 0 ? '-' : ''}\$${amount.abs().toStringAsFixed(2)}';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: panel,
        border: Border.all(color: const Color(0xff355a91)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Remaining credits · USD',
            style: TextStyle(color: muted, fontSize: 14),
          ),
          const SizedBox(height: 6),
          Text(
            balance,
            style: TextStyle(
              color: amount != null && amount <= 0 ? Colors.amber : cyan,
              fontSize: 36,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (status != null)
            Text(status, style: TextStyle(color: stale ? Colors.amber : muted)),
        ],
      ),
    );
  }

  Widget _agentCard(Map agent, bool fresh) {
    final name =
        (agent['name'] ?? agent['title'] ?? agent['id'] ?? 'Untitled chat')
            .toString();
    final detail = agent['detail']?.toString().trim() ?? '';
    final attention =
        agent['status'] == 'needs_attention' || agent['status'] == 'error';
    final status = switch (agent['status']) {
      'running' || 'working' => 'Running',
      'needs_attention' => 'Needs attention',
      'error' => 'Error',
      'idle' => 'Idle',
      'completed' => 'Completed',
      'stopped' => 'Stopped',
      _ => 'Unknown',
    };
    final statusLabel = fresh ? status : 'Last seen: $status';
    final source = switch (agent['source']) {
      'codex' => 'Codex',
      't3code' => 'T3 Code',
      _ => widget.bridge.sourceLabel,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: panel,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: attention ? Colors.amber : const Color(0xff355a91),
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _showAgentDetails(name, source, statusLabel, detail),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(
                  attention
                      ? Icons.notification_important_outlined
                      : Icons.code,
                  color: attention ? Colors.amber : cyan,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (detail.isNotEmpty)
                        Text(
                          detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      color: fresh ? cyan : Colors.amber,
                      fontSize: 11,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right, color: muted, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showAgentDetails(
    String name,
    String source,
    String status,
    String detail,
  ) {
    final receivedAt = widget.bridge.lastUpdated?.toLocal();
    return showDialog<void>(
      context: context,
      builder: (context) {
        final locale = MaterialLocalizations.of(context);
        return AlertDialog(
          backgroundColor: panel,
          scrollable: true,
          title: Text(name),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$source · $status', style: const TextStyle(color: muted)),
              if (receivedAt != null)
                Text(
                  'Snapshot received ${locale.formatMediumDate(receivedAt)} · '
                  '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(receivedAt))}',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              const SizedBox(height: 12),
              Text(detail.isEmpty ? 'No additional details reported.' : detail),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }
}
