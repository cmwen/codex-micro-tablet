import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'services/broker_ble_status.dart';
import 'services/local_discovery.dart';
import 'services/mqtt_status.dart';

class MqttStatusBar extends StatelessWidget {
  const MqttStatusBar({
    super.key,
    required this.feed,
    required this.onSettings,
  });

  final MqttStatusController feed;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: feed,
    builder: (context, _) {
      if (feed.broker == null) return const SizedBox.shrink();
      final snapshot = feed.snapshot;
      final label = snapshot == null
          ? switch (feed.state) {
              MqttFeedState.connecting => 'MQTT · Connecting',
              MqttFeedState.waiting => 'MQTT · Waiting for status',
              MqttFeedState.stale => 'MQTT · Status stale',
              _ => 'MQTT · Reconnecting',
            }
          : 'MQTT · ${_source('Codex', snapshot.codex)} · ${_source('T3 Code', snapshot.t3Code)}';
      return SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: TextButton.icon(
            onPressed: onSettings,
            icon: const Icon(Icons.sensors, size: 16),
            label: Text(label, overflow: TextOverflow.ellipsis),
          ),
        ),
      );
    },
  );

  static String _source(String name, MqttAgentStatus status) =>
      switch (status.health) {
        MqttHealth.connected => '$name ${status.count ?? '—'}',
        MqttHealth.degraded => '$name degraded',
        MqttHealth.unavailable => '$name unavailable',
      };
}

class MqttSettingsDialog extends StatefulWidget {
  const MqttSettingsDialog({super.key, required this.feed});

  final MqttStatusController feed;

  @override
  State<MqttSettingsDialog> createState() => _MqttSettingsDialogState();
}

class _MqttSettingsDialogState extends State<MqttSettingsDialog> {
  late final _address = TextEditingController(
    text: widget.feed.broker?.toString() ?? '',
  );
  bool _searching = false, _saving = false, _checkingBle = false;
  String? _bleResult;
  String? _note, _error;
  List<DiscoveredService> _brokers = [];

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _discover() async {
    setState(() {
      _searching = true;
      _brokers = [];
      _note = null;
    });
    try {
      final found = await const LocalServiceDiscovery().discover(
        serviceType: '_mqtt._tcp.',
      );
      if (!mounted) return;
      setState(() {
        _brokers = found
            .where((service) => service.type == '_mqtt._tcp.')
            .toList();
        if (_brokers.isEmpty) {
          _note = 'No brokers found. Enter the LAN address.';
        }
      });
    } on DiscoveryException catch (error) {
      if (mounted) setState(() => _note = error.message);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _checkBle() async {
    final host = parseMqttBroker(_address.text)?.host ?? '';
    final ip = InternetAddress.tryParse(host);
    final ipv4 = ip?.type == InternetAddressType.IPv4 ? ip?.address : null;
    setState(() {
      _checkingBle = true;
      _bleResult = null;
    });
    String result;
    try {
      final status = await BrokerBleStatus.check(ipv4: ipv4);
      final clients = status?.clients;
      result = status == null
          ? 'No matching C3 BLE broadcast received.'
          : 'BLE received · ${status.address} · '
                '${status.wifiConnected ? 'Wi-Fi connected' : 'Wi-Fi disconnected'} · '
                '${status.brokerListening ? 'MQTT listening' : 'MQTT stopped'} · '
                '$clients TCP ${clients == 1 ? 'client' : 'clients'}'
                '${status.setupActive ? ' · Setup hotspot on' : ''}';
    } on PlatformException catch (error) {
      result = error.message ?? 'Could not check the BLE broadcast.';
    } on MissingPluginException {
      result = 'BLE checks are unavailable on this device.';
    }
    if (!mounted) return;
    setState(() {
      _checkingBle = false;
      _bleResult = result;
    });
  }

  Future<void> _save({bool disable = false}) async {
    final broker = disable ? null : parseMqttBroker(_address.text);
    if (!disable && broker == null) {
      setState(
        () => _error = 'Enter an MQTT URL such as mqtt://192.168.1.20:1883.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.feed.configure(broker);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save MQTT settings.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('MQTT status'),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Show read-only agent counts from a broker on your trusted LAN.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _address,
            enabled: !_saving,
            autocorrect: false,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: 'MQTT broker address',
              hintText: 'mqtt://192.168.1.20:1883',
              errorText: _error,
            ),
          ),
          TextButton.icon(
            onPressed: _searching || _saving ? null : _discover,
            icon: const Icon(Icons.wifi_find),
            label: Text(_searching ? 'Searching…' : 'Find brokers'),
          ),
          if (_note != null) Text(_note!),
          TextButton.icon(
            onPressed: _checkingBle || _saving ? null : _checkBle,
            icon: const Icon(Icons.bluetooth_searching),
            label: Text(_checkingBle ? 'Scanning BLE…' : 'Check BLE broadcast'),
          ),
          if (_bleResult != null) Text(_bleResult!),
          for (final broker in _brokers)
            ListTile(
              title: Text(broker.name),
              subtitle: Text('${broker.host}:${broker.port}'),
              onTap: _saving
                  ? null
                  : () {
                      _address.text = Uri(
                        scheme: 'mqtt',
                        host: broker.host,
                        port: broker.port,
                      ).toString();
                      setState(() => _error = null);
                    },
            ),
        ],
      ),
    ),
    actions: [
      if (widget.feed.broker != null)
        TextButton(
          onPressed: _saving ? null : () => _save(disable: true),
          child: const Text('Disable'),
        ),
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saving ? null : () => _save(),
        child: const Text('Connect MQTT'),
      ),
    ],
  );
}
