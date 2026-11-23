import 'package:flutter/services.dart';

class BrokerBleStatus {
  const BrokerBleStatus({
    required this.wifiConnected,
    required this.brokerListening,
    required this.setupActive,
    required this.clients,
    required this.address,
  });

  final bool wifiConnected;
  final bool brokerListening;
  final bool setupActive;
  final int clients;
  final String address;

  static BrokerBleStatus? parse(Uint8List bytes) {
    if (bytes.length != 7 || bytes[0] != 1) return null;
    final flags = bytes[1];
    return BrokerBleStatus(
      wifiConnected: flags & 1 != 0,
      brokerListening: flags & 2 != 0,
      setupActive: flags & 4 != 0,
      clients: bytes[2],
      address: bytes.skip(3).join('.'),
    );
  }

  static const _channel = MethodChannel('codex_micro/broker_ble');

  static Future<BrokerBleStatus?> check({String? ipv4}) async {
    final value = await _channel.invokeMethod<Uint8List>('check', {
      'ipv4': ipv4,
    });
    return value == null ? null : parse(value);
  }
}
