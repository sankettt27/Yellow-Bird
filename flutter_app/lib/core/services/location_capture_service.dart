import 'package:flutter/services.dart';

class LocationFix {
  const LocationFix({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters = 0.0,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
}

class LocationCaptureException implements Exception {
  const LocationCaptureException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Captures a high-accuracy GPS coordinate fix on Android for route stop collection.
abstract class LocationCaptureService {
  Future<LocationFix> captureCurrentLocation();
}

class MethodChannelLocationCaptureService implements LocationCaptureService {
  const MethodChannelLocationCaptureService();

  static const MethodChannel _channel = MethodChannel('com.yellowbird.app/location');

  @override
  Future<LocationFix> captureCurrentLocation() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('captureCurrentLocation');
      if (raw == null) {
        throw const LocationCaptureException(
          'Could not get a GPS fix. Check precise location permission and try again.',
        );
      }
      final lat = (raw['latitude'] as num?)?.toDouble();
      final lng = (raw['longitude'] as num?)?.toDouble();
      final accuracy = (raw['accuracyMeters'] as num?)?.toDouble() ?? 0.0;
      if (lat == null || lng == null || (lat == 0.0 && lng == 0.0)) {
        throw const LocationCaptureException(
          'Received an invalid GPS coordinate. Move outdoors and try again.',
        );
      }
      return LocationFix(
        latitude: lat,
        longitude: lng,
        accuracyMeters: accuracy,
      );
    } on PlatformException catch (err) {
      throw LocationCaptureException(
        err.message ?? 'Could not get a GPS fix. Check precise location permission and try again.',
      );
    } on MissingPluginException {
      throw const LocationCaptureException(
        'Location capture is only available on Android devices.',
      );
    }
  }
}
