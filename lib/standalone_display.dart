import 'dart:async';

import 'package:flutter/material.dart';

import 'bridge_client.dart';
import 'openrouter_credits.dart';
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

/// Read-only monitor. A bounded shift reduces static pixel wear.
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
  Timer? _shiftTimer, _clockTimer;
  int _position = 0;
  int _ambientSeconds = 0;
  bool _showCredits = false, _rotationPaused = false;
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startTimers();
  }

  void _startTimers() {
    _shiftTimer?.cancel();
    _clockTimer?.cancel();
    _shiftTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) {
        setState(() => _position = (_position + 1) % _offsets.length);
      }
    });
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (widget.bridge.readOnly) unawaited(widget.bridge.refreshCredits());
      setState(() {
        final observation = MonitorObservation.fromBridge(
          widget.bridge,
          DateTime.now(),
        );
        if (!_canRotate(observation)) {
          _resetPage();
        } else if (!_rotationPaused &&
            ModalRoute.isCurrentOf(context) != false) {
          if (++_ambientSeconds >= _pageSeconds) {
            _showCredits = !_showCredits;
            _ambientSeconds = 0;
          }
        }
      });
    });
    if (widget.bridge.readOnly) unawaited(widget.bridge.refreshCredits());
  }

  bool _canRotate(MonitorObservation observation) =>
      widget.bridge.readOnly &&
      widget.bridge.baseUrl.isNotEmpty &&
      observation.quiet;

  void _resetPage() {
    _showCredits = false;
    _ambientSeconds = 0;
  }

  @override
  void didUpdateWidget(covariant StandaloneDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bridge != widget.bridge ||
        !_canRotate(
          MonitorObservation.fromBridge(widget.bridge, DateTime.now()),
        )) {
      _resetPage();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ambientSeconds = 0;
      _startTimers();
    } else {
      _shiftTimer?.cancel();
      _clockTimer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shiftTimer?.cancel();
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bridge = widget.bridge, now = DateTime.now().toLocal();
    final observation = MonitorObservation.fromBridge(bridge, now);
    final usage = (bridge.snapshot?['codex'] as Map?)?['usage'] as Map?;
    final agents = (bridge.snapshot?['agents'] as List? ?? [])
        .whereType<Map>()
        .toList();
    int rank(Map a) => switch (a['status']) {
      'needs_attention' || 'error' => 0,
      'running' || 'working' => 1,
      _ => 2,
    };
    agents.sort((a, b) => rank(a).compareTo(rank(b)));
    final attention = observation.attention > 0;
    final active = observation.running > 0 || attention;
    final ambientPages = _canRotate(observation);
    final showCredits = ambientPages && _showCredits;
    final status = !observation.fresh
        ? 'Activity stale or unavailable'
        : observation.unknown
        ? 'Some activity unknown'
        : attention
        ? '${observation.attention} need attention'
        : observation.quiet
        ? 'No visible running chats'
        : '${observation.running} running · visible chats';
    final label = attention ? 'Needs attention' : 'Running chats';
    final clock =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final day = MaterialLocalizations.of(context).formatMediumDate(now);
    final source = bridge.sourceLabel;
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
                        semanticsLabel: 'Local time $clock, $day',
                        style: const TextStyle(
                          color: muted,
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (ambientPages)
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
                  child: SingleChildScrollView(
                    key: ValueKey(showCredits),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 10),
                        Text(
                          status,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: observation.fresh ? cyan : Colors.amber,
                            fontSize: 14,
                          ),
                        ),
                        if (bridge.baseUrl.isEmpty)
                          const Text(
                            'Set up a monitor source',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: muted),
                          ),
                        if (bridge.error.isNotEmpty)
                          Text(
                            bridge.error,
                            style: const TextStyle(color: Colors.orangeAccent),
                          ),
                        if (bridge.snapshot != null &&
                            bridge.lastUpdated != null)
                          Text(
                            'Last update: ${bridge.lastUpdated!.toLocal().toString().split('.').first}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: muted, fontSize: 11),
                          ),
                        if (active) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              image: const DecorationImage(
                                image: AssetImage('assets/monitor-horizon.png'),
                                fit: BoxFit.fill,
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  label,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: muted,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '${attention ? observation.attention : observation.running}'
                                      .padLeft(2, '0'),
                                  style: TextStyle(
                                    fontSize: 84,
                                    height: 1.2,
                                    color: attention
                                        ? Colors.amber
                                        : Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  observation.fresh
                                      ? '${observation.running} running · visible chats'
                                      : '${observation.running} last reported running',
                                  style: const TextStyle(color: cyan),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          for (final agent in agents)
                            _agentCard(agent, observation.fresh),
                        ],
                        if (!active && !observation.quiet)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'Waiting for fresh activity',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.amber),
                            ),
                          ),
                        const SizedBox(height: 16),
                        if (ambientPages) ...[
                          Align(
                            child: SegmentedButton<bool>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: false,
                                  label: Text('Codex quota'),
                                ),
                                ButtonSegment(
                                  value: true,
                                  label: Text('OpenRouter'),
                                ),
                              ],
                              selected: {showCredits},
                              onSelectionChanged: (selection) => setState(() {
                                _showCredits = selection.single;
                                _ambientSeconds = 0;
                              }),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (showCredits)
                          _creditsCard(bridge.credits, now)
                        else
                          UsagePanel(
                            usage: usage,
                            status: bridge.status,
                            readOnly: true,
                          ),
                        const SizedBox(height: 16),
                        Text(
                          '${source.toUpperCase()} CHATS · ${agents.length} visible',
                          style: const TextStyle(
                            color: muted,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1,
                          ),
                        ),
                        Text(
                          bridge.readOnly
                              ? 'Read-only Agent Deck snapshot of Codex and T3 Code.'
                              : 'Only chats visible to the bridge are shown.',
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                        if (!active && agents.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          for (final agent in agents)
                            _agentCard(agent, observation.fresh),
                        ],
                        if (agents.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              bridge.snapshot == null
                                  ? 'Chat status unavailable'
                                  : 'No visible chats',
                              style: const TextStyle(color: muted),
                            ),
                          ),
                        const SizedBox(height: 12),
                        Text(
                          bridge.readOnly
                              ? 'Read-only Agent Deck source · local clock'
                              : 'Codex account quota · local clock · read-only',
                          style: const TextStyle(color: muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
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
