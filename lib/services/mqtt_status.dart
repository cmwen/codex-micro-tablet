import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mqttStatusTopic = 'agent-deck/v1/status';
const mqttStatusLifetime = Duration(seconds: 45);

Uri? parseMqttBroker(String address) {
  final value = address.trim();
  if (value.length > 256 || RegExp(r':0*/?$').hasMatch(value)) return null;
  final url = Uri.tryParse(value);
  if (url == null ||
      url.scheme != 'mqtt' ||
      url.host.isEmpty ||
      url.authority.contains('@') ||
      url.hasQuery ||
      url.hasFragment ||
      (url.path.isNotEmpty && url.path != '/') ||
      (url.hasPort && (url.port < 1 || url.port > 65535))) {
    return null;
  }
  return url.replace(path: '', port: url.hasPort ? url.port : 1883);
}

enum MqttHealth { connected, degraded, unavailable }

class MqttAgentStatus {
  const MqttAgentStatus(this.health, this.count);

  final MqttHealth health;
  final int? count;
}

class MqttStatusSnapshot {
  const MqttStatusSnapshot(this.observedAt, this.codex, this.t3Code);

  final DateTime observedAt;
  final MqttAgentStatus codex;
  final MqttAgentStatus t3Code;

  static MqttStatusSnapshot? parse(String payload, DateTime now) {
    if (payload.length > 4096) return null;
    try {
      final data = jsonDecode(payload);
      if (data is! Map || data['version'] != 1) return null;
      final timestamp = data['observed_at'];
      final sources = data['sources'];
      if (timestamp is! int || sources is! List) return null;
      if (timestamp < now.subtract(mqttStatusLifetime).millisecondsSinceEpoch ||
          timestamp >
              now.add(const Duration(seconds: 30)).millisecondsSinceEpoch) {
        return null;
      }
      final statuses = <String, MqttAgentStatus>{};
      for (final source in sources) {
        if (source is! Map) return null;
        final id = source['id'];
        if (id != 'codex' && id != 't3code') continue;
        if (statuses.containsKey(id)) return null;
        final health = switch (source['integration']) {
          'connected' => MqttHealth.connected,
          'degraded' => MqttHealth.degraded,
          'unavailable' => MqttHealth.unavailable,
          _ => null,
        };
        if (health == null) return null;
        final count = source['reported_agents'];
        if (count != null && (count is! int || count < 0)) return null;
        statuses[id as String] = MqttAgentStatus(
          health,
          health == MqttHealth.connected ? count as int? : null,
        );
      }
      final codex = statuses['codex'];
      final t3Code = statuses['t3code'];
      if (codex == null || t3Code == null) return null;
      return MqttStatusSnapshot(
        DateTime.fromMillisecondsSinceEpoch(timestamp),
        codex,
        t3Code,
      );
    } on FormatException {
      return null;
    }
  }
}

enum MqttFeedState { connecting, waiting, live, stale, disconnected }

/// Independent of the HTTP monitor and its credentials.
class MqttStatusController extends ChangeNotifier {
  static const _preference = 'mqtt_status_broker';
  static const _retryDelay = Duration(seconds: 5);

  final _clientId =
      'tablet-${Random.secure().nextInt(1 << 32).toRadixString(16)}';
  MqttServerClient? _client;
  StreamSubscription<List<MqttReceivedMessage<MqttMessage>>>? _updates;
  Timer? _retry, _expiry;
  bool _active = true;
  bool _disposed = false;
  Uri? _broker;
  MqttStatusSnapshot? _snapshot;
  MqttFeedState _state = MqttFeedState.disconnected;

  Uri? get broker => _broker;
  MqttFeedState get state => _state;
  MqttStatusSnapshot? get snapshot => _snapshot;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (_disposed || _broker != null) return;
    final saved = parseMqttBroker(prefs.getString(_preference) ?? '');
    if (saved != null) _setBroker(saved);
  }

  Future<void> configure(Uri? broker) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = broker == null
        ? await prefs.remove(_preference)
        : await prefs.setString(_preference, broker.toString());
    if (!saved) throw StateError('MQTT settings could not be saved.');
    if (!_disposed) _setBroker(broker);
  }

  void _setBroker(Uri? broker) {
    _stop();
    _broker = broker;
    _state = MqttFeedState.disconnected;
    notifyListeners();
    if (_active && broker != null) unawaited(_connect(broker));
  }

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    final broker = _broker;
    if (!active) {
      _stop();
      _state = MqttFeedState.disconnected;
      if (broker != null) notifyListeners();
    } else if (broker != null) {
      unawaited(_connect(broker));
    }
  }

  Future<void> _connect(Uri broker) async {
    final client =
        MqttServerClient.withPort(
            broker.host,
            _clientId,
            broker.port,
            maxConnectionAttempts: 1,
          )
          ..setProtocolV311()
          ..connectionTimeout = 4000
          ..connectTimeoutPeriod = 4000
          ..keepAlivePeriod = 20
          ..disconnectOnNoResponsePeriod = 10;
    _client = client;
    _state = MqttFeedState.connecting;
    notifyListeners();
    client.onDisconnected = () => _lostConnection(client, closed: true);
    try {
      final result = await client.connect();
      if (_client != client) {
        client.disconnect();
        return;
      }
      if (result?.state != MqttConnectionState.connected) {
        _lostConnection(client);
        return;
      }
      _updates = client.updates!.listen((messages) {
        if (_client != client) return;
        for (final message in messages) {
          final publish = message.payload;
          if (message.topic != mqttStatusTopic ||
              publish is! MqttPublishMessage) {
            continue;
          }
          final bytes = publish.payload.message;
          if (bytes.length > 4096) continue;
          _receive(utf8.decode(bytes, allowMalformed: true));
        }
      });
      client.onSubscribeFail = (_) => _lostConnection(client);
      if (client.subscribe(mqttStatusTopic, MqttQos.atMostOnce) == null) {
        _lostConnection(client);
        return;
      }
      _state = MqttFeedState.waiting;
      notifyListeners();
    } catch (_) {
      _lostConnection(client);
    }
  }

  void _receive(String payload) {
    final now = DateTime.now();
    final fresh = MqttStatusSnapshot.parse(payload, now);
    if (fresh == null ||
        _snapshot?.observedAt.isAfter(fresh.observedAt) == true) {
      return;
    }
    _snapshot = fresh;
    _state = MqttFeedState.live;
    _expiry?.cancel();
    _expiry = Timer(
      fresh.observedAt.add(mqttStatusLifetime).difference(now),
      () {
        _snapshot = null;
        _state = MqttFeedState.stale;
        notifyListeners();
      },
    );
    notifyListeners();
  }

  void _lostConnection(MqttServerClient client, {bool closed = false}) {
    if (_client != client) return;
    _stop(disconnect: !closed);
    _state = MqttFeedState.disconnected;
    notifyListeners();
    final broker = _broker;
    if (_active && broker != null) {
      _retry = Timer(_retryDelay, () => unawaited(_connect(broker)));
    }
  }

  void _stop({bool disconnect = true}) {
    _retry?.cancel();
    _expiry?.cancel();
    unawaited(_updates?.cancel());
    _updates = null;
    final client = _client;
    _client = null;
    if (disconnect) client?.disconnect();
    _snapshot = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    super.dispose();
  }
}
