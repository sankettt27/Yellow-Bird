import 'package:flutter/services.dart';

/// Signals Android's native `LaunchImageView` overlay to fade out smoothly (250ms)
/// once Flutter draws its first frame, preserving LaunchScreenPlugin parity.
class LaunchScreenChannel {
  const LaunchScreenChannel._();

  static const MethodChannel _channel = MethodChannel('com.yellowbird.app/launch_screen');

  static Future<void> notifyReady() async {
    try {
      await _channel.invokeMethod<void>('ready');
    } on MissingPluginException {
      // Ignored in widget tests or non-Android hosts.
    } catch (_) {
      // Never block UI startup if splash overlay already dismissed.
    }
  }
}
