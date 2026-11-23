import 'dart:typed_data';

import 'package:codex_micro_tablet/services/broker_ble_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('decodes the C3 broker service data, including unsigned octets', () {
    final status = BrokerBleStatus.parse(
      Uint8List.fromList([1, 3, 2, 192, 168, 1, 65]),
    );
    expect(status?.wifiConnected, true);
    expect(status?.brokerListening, true);
    expect(status?.setupActive, false);
    expect(status?.clients, 2);
    expect(status?.address, '192.168.1.65');
  });

  test(
    'distinguishes setup from listening and rejects unsupported packets',
    () {
      final status = BrokerBleStatus.parse(
        Uint8List.fromList([1, 4, 0, 0, 0, 0, 0]),
      );
      expect(status?.wifiConnected, false);
      expect(status?.brokerListening, false);
      expect(status?.setupActive, true);
      expect(BrokerBleStatus.parse(Uint8List.fromList([1, 4])), isNull);
      expect(
        BrokerBleStatus.parse(Uint8List.fromList([2, 4, 0, 0, 0, 0, 0])),
        isNull,
      );
    },
  );
}
