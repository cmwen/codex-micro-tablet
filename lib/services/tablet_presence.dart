import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Stabilizes foreground camera samples before changing the visible page.
class TabletPresence extends ChangeNotifier {
  static const _channel = MethodChannel('codex_micro/presence');
  static const _arrival = Duration(seconds: 1);
  static const _departure = Duration(seconds: 12);
  static const _sampleTimeout = Duration(seconds: 5);
  static const _startupTimeout = Duration(seconds: 12);

  Timer? _transition, _watchdog;
  static int _nextGeneration = 0;
  int _generation = 0;
  bool _transitionReady = false;
  bool _awaitingFirstSample = true;
  bool _active = false;
  bool? _sample, present;
  String? error;

  Future<String?> requestPermission() async {
    try {
      return await _channel.invokeMethod<String>('requestPermission');
    } on PlatformException {
      return 'Could not request camera permission';
    } on MissingPluginException {
      return 'Camera detection is unavailable';
    }
  }

  Future<void> start() async {
    if (_active) return;
    _active = true;
    error = null;
    final generation = _generation = ++_nextGeneration;
    _channel.setMethodCallHandler(_receive);
    _watchdog = Timer(
      _startupTimeout,
      () => _fail('Front camera did not return a picture'),
    );
    try {
      final failure = await _channel.invokeMethod<String>('start', {
        'generation': generation,
      });
      if (generation == _generation && failure != null) _fail(failure);
    } on PlatformException {
      if (generation == _generation) _fail('Could not start the front camera');
    } on MissingPluginException {
      if (generation == _generation) _fail('Camera detection is unavailable');
    }
  }

  Future<void> _receive(MethodCall call) async {
    final args = call.arguments;
    if (!_active || args is! Map || args['generation'] != _generation) return;
    if (call.method == 'unavailable') {
      _fail(args['message'] as String? ?? 'Front camera unavailable');
      return;
    }
    final detected = args['present'];
    if (call.method != 'sample' || detected is! bool) return;
    _watchdog?.cancel();
    _watchdog = Timer(
      _sampleTimeout,
      () => _fail('Front camera stopped responding'),
    );
    if (_sample != detected) {
      _sample = detected;
      _transition?.cancel();
      _transitionReady = _awaitingFirstSample && !detected;
      if (!_transitionReady && detected != present) {
        _transition = Timer(detected ? _arrival : _departure, () {
          _transitionReady = true;
        });
      }
    }
    _awaitingFirstSample = false;
    if (_transitionReady && present != detected) {
      present = detected;
      notifyListeners();
    }
  }

  void _fail(String message) {
    stop();
    error = message;
    notifyListeners();
  }

  void stop() {
    _transition?.cancel();
    _watchdog?.cancel();
    _sample = present = null;
    _awaitingFirstSample = true;
    _transitionReady = false;
    if (!_active) return;
    _active = false;
    _generation = 0;
    _channel.setMethodCallHandler(null);
    unawaited(_stopCamera());
  }

  Future<void> _stopCamera() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Android also releases the camera when the activity pauses.
    } on MissingPluginException {
      // No camera implementation to release.
    }
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
