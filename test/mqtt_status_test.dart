import 'dart:convert';

import 'package:codex_micro_tablet/services/mqtt_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'broker URL accepts an explicit LAN endpoint and defaults to port 1883',
    () {
      final broker = parseMqttBroker(' mqtt://c3-mqtt-9018e0.local ');
      expect(broker?.host, 'c3-mqtt-9018e0.local');
      expect(broker?.port, 1883);
      expect(parseMqttBroker('mqtt://192.168.1.65:1884')?.port, 1884);
      for (final address in [
        'https://broker',
        'mqtt://key@broker',
        'mqtt://broker:0',
        'mqtt://broker:99999',
        'mqtt://broker/topic',
        'mqtt://broker?option=1',
      ]) {
        expect(parseMqttBroker(address), isNull, reason: address);
      }
    },
  );

  final now = DateTime.utc(2026, 11, 23, 12);
  String payload(DateTime time, {int version = 1, Object? count}) => jsonEncode(
    {
      'version': version,
      'integration': 'degraded',
      'observed_at': time.millisecondsSinceEpoch,
      'sources': [
        {'id': 'codex', 'integration': 'degraded', 'reported_agents': null},
        {'id': 't3code', 'integration': 'connected', 'reported_agents': count},
      ],
    },
  );

  test('fresh aggregate keeps an unknown count distinct from zero', () {
    final aggregate = MqttStatusSnapshot.parse(payload(now, count: 0), now);
    expect(aggregate?.codex.health, MqttHealth.degraded);
    expect(aggregate?.codex.count, isNull);
    expect(aggregate?.t3Code.health, MqttHealth.connected);
    expect(aggregate?.t3Code.count, 0);
  });

  test('rejects stale snapshots, unknown versions, and invalid counts', () {
    expect(
      MqttStatusSnapshot.parse(
        payload(now.subtract(const Duration(minutes: 1))),
        now,
      ),
      isNull,
    );
    expect(MqttStatusSnapshot.parse(payload(now, version: 2), now), isNull);
    expect(MqttStatusSnapshot.parse(payload(now, count: -1), now), isNull);
  });
}
