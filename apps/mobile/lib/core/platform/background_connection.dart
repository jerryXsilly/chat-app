import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Optional Android foreground service that keeps Vela's realtime connection
/// alive while the app is in the background, so messages and calls arrive
/// without a paid push service. Android shows a small permanent notification
/// while it runs. The preference is stored on the device (Android side).
class BackgroundConnection {
  const BackgroundConnection();
  static const _channel = MethodChannel('app.vela/background');

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<T?> _call<T>(String method, [Object? args]) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Whether "stay connected in the background" is switched on (default: on).
  Future<bool> isEnabled() async => await _call<bool>('isEnabled') ?? false;

  /// Switches the preference and starts/stops the service immediately.
  Future<void> setEnabled(bool enabled) => _call<void>('setEnabled', {'enabled': enabled});

  /// Starts the service if the user has it enabled (called after sign-in).
  Future<void> applySavedPreference() => _call<void>('apply');

  /// Stops the service without changing the preference (sign-out).
  Future<void> stop() => _call<void>('stop');

  /// Opens Android's battery-optimisation settings so Vela can be exempted.
  Future<void> openBatterySettings() => _call<void>('batterySettings');

  /// Whether Android currently exempts Vela from battery optimisation.
  Future<bool> isIgnoringBatteryOptimizations() async => await _call<bool>('isIgnoringBatteryOptimizations') ?? false;
}

final backgroundConnectionProvider = Provider<BackgroundConnection>((ref) => const BackgroundConnection());
