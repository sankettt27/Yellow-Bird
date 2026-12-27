import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as fb_auth;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';

import '../config/app_constants.dart';
import '../models/domain_models.dart';
import 'firebase_auth_repository.dart';
import 'service_contracts.dart';

/// Platform bridge connecting Flutter [OperatorController] to Android's native
/// `BackgroundLocationService` foreground location service & SQLite offline queue.
class MethodChannelBackgroundGpsBridge implements BackgroundGpsBridge {
  MethodChannelBackgroundGpsBridge({
    fb_auth.FirebaseAuth? firebaseAuth,
  }) : _authOverride = firebaseAuth;

  static const MethodChannel _methodChannel =
      MethodChannel('com.yellowbird.app/background_tracking');
  static const EventChannel _eventChannel =
      EventChannel('com.yellowbird.app/background_tracking_events');

  final fb_auth.FirebaseAuth? _authOverride;

  fb_auth.FirebaseAuth? get _auth {
    if (_authOverride != null) return _authOverride;
    if (Firebase.apps.isEmpty) return null;
    return fb_auth.FirebaseAuth.instance;
  }

  Stream<NativeTrackingServiceStatus>? _broadcastStream;

  @override
  Stream<NativeTrackingServiceStatus> get statusStream {
    _broadcastStream ??= _eventChannel
        .receiveBroadcastStream()
        .map((event) => parseStatusMap((event as Map?)?.cast<Object?, Object?>() ?? const {}))
        .handleError((_) {});
    return _broadcastStream!;
  }

  @override
  Future<TrackingPermissionsStatus> checkPermissionsStatus() async {
    try {
      final raw = await _methodChannel.invokeMapMethod<Object?, Object?>('checkPermissionsStatus');
      return parsePermissionsMap(raw ?? const {});
    } on MissingPluginException {
      return const TrackingPermissionsStatus(
        fineLocation: true,
        coarseLocation: true,
        backgroundLocation: true,
        notifications: true,
        batteryOptimizationIgnored: true,
        locationServicesEnabled: true,
        gpsProviderEnabled: true,
      );
    }
  }

  @override
  Future<TrackingPermissionsStatus> requestStartupPermissions() async {
    try {
      final raw =
          await _methodChannel.invokeMapMethod<Object?, Object?>('requestStartupPermissions');
      return parsePermissionsMap(raw ?? const {});
    } on MissingPluginException {
      return checkPermissionsStatus();
    }
  }

  @override
  Future<TrackingPermissionsStatus> requestForegroundPermissions() async {
    try {
      final raw =
          await _methodChannel.invokeMapMethod<Object?, Object?>('requestForegroundPermissions');
      return parsePermissionsMap(raw ?? const {});
    } on MissingPluginException {
      return checkPermissionsStatus();
    }
  }

  @override
  Future<TrackingPermissionsStatus> requestBackgroundPermission() async {
    try {
      final raw =
          await _methodChannel.invokeMapMethod<Object?, Object?>('requestBackgroundPermission');
      return parsePermissionsMap(raw ?? const {});
    } on MissingPluginException {
      return checkPermissionsStatus();
    }
  }

  @override
  Future<TrackingPermissionsStatus> ensureDeviceLocationEnabled() async {
    try {
      final raw =
          await _methodChannel.invokeMapMethod<Object?, Object?>('ensureDeviceLocationEnabled');
      return parsePermissionsMap(raw ?? const {});
    } on MissingPluginException {
      return checkPermissionsStatus();
    }
  }

  @override
  Future<PreTripLocationFix?> acquireInitialGpsFix() async {
    try {
      final raw = await _methodChannel.invokeMapMethod<Object?, Object?>('acquireInitialGpsFix');
      if (raw == null) return null;
      final lat = (raw['latitude'] as num?)?.toDouble() ?? 0.0;
      final lng = (raw['longitude'] as num?)?.toDouble() ?? 0.0;
      if (lat == 0.0 && lng == 0.0) return null;
      final acc = (raw['accuracyMeters'] as num?)?.toDouble() ?? 0.0;
      final capMs = (raw['capturedAtMs'] as num?)?.toInt() ?? DateTime.now().toUtc().millisecondsSinceEpoch;
      return PreTripLocationFix(
        latitude: lat,
        longitude: lng,
        accuracyMeters: acc,
        capturedAt: DateTime.fromMillisecondsSinceEpoch(capMs, isUtc: true),
        speedKmh: (raw['speedKmh'] as num?)?.toDouble() ?? 0.0,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (err) {
      throw Exception(err.message ?? 'Live GPS fix could not be acquired. Enable device Location.');
    }
  }

  @override
  Future<void> openLocationSettings() async {
    try {
      await _methodChannel.invokeMethod<void>('openLocationSettings');
    } on MissingPluginException {
      // Ignored in non-Android hosts/tests.
    }
  }

  @override
  Future<void> openDeviceLocationSettings() async {
    try {
      await _methodChannel.invokeMethod<void>('openDeviceLocationSettings');
    } on MissingPluginException {
      // Ignored in non-Android hosts/tests.
    }
  }

  @override
  Future<void> openBatteryOptimizationSettings() async {
    try {
      await _methodChannel.invokeMethod<void>('openBatteryOptimizationSettings');
    } on MissingPluginException {
      // Ignored in non-Android hosts/tests.
    }
  }

  @override
  Future<NativeTrackingServiceStatus> startService({
    required String busId,
    required String tripId,
    required String driverId,
    required String driverUserId,
  }) async {
    var idToken = '';
    const refreshToken = '';
    var apiKey = '';
    final auth = _auth;
    if (auth?.currentUser != null) {
      try {
        idToken = await auth!.currentUser!
                .getIdToken(false)
                .timeout(const Duration(seconds: 3)) ??
            '';
      } catch (_) {
        // Non-fatal: startService still launches foreground GPS with cached/empty token
        // and updates token asynchronously once network recovers.
      }
    }
    if (Firebase.apps.isNotEmpty) {
      apiKey = Firebase.app().options.apiKey;
    }

    try {
      final raw = await _methodChannel.invokeMapMethod<Object?, Object?>(
        'startTrackingService',
        {
          'busId': busId,
          'tripId': tripId,
          'driverId': driverId,
          'driverUserId': driverUserId,
          'rtdbUrl': AppConstants.firebaseRtdbUrl,
          'idToken': idToken,
          'refreshToken': refreshToken,
          'apiKey': apiKey,
        },
      );
      return parseStatusMap(raw ?? const {});
    } on MissingPluginException {
      return NativeTrackingServiceStatus(
        isRunning: true,
        isTracking: true,
        busId: busId,
        tripId: tripId,
        gpsStatus: 'active',
      );
    }
  }

  @override
  Future<NativeTrackingServiceStatus> stopService() async {
    try {
      final raw = await _methodChannel.invokeMapMethod<Object?, Object?>('stopTrackingService');
      return parseStatusMap(raw ?? const {});
    } on MissingPluginException {
      return const NativeTrackingServiceStatus(isRunning: false, isTracking: false);
    }
  }

  @override
  Future<void> updateAuthTokens() async {
    final auth = _auth;
    if (auth?.currentUser == null) return;
    try {
      String idToken;
      try {
        idToken = await auth!.currentUser!.getIdToken() ?? '';
      } on fb_auth.FirebaseAuthException catch (err) {
        if (err.code == 'user-token-expired' ||
            err.code == 'invalid-user-token' ||
            err.code == 'requires-recent-login') {
          final refreshed = await FirebaseAuthRepository.refreshSessionWithBridge(
            firebaseAuth: auth!,
          );
          if (!refreshed || auth.currentUser == null) return;
          idToken = await auth.currentUser!.getIdToken() ?? '';
        } else {
          return;
        }
      }
      await _methodChannel.invokeMethod<void>('updateAuthTokens', {
        'idToken': idToken,
        'refreshToken': '',
      });
    } catch (_) {
      // Non-fatal token sync.
    }
  }

  @override
  Future<NativeTrackingServiceStatus> getServiceStatus() async {
    try {
      final raw = await _methodChannel.invokeMapMethod<Object?, Object?>('getServiceStatus');
      return parseStatusMap(raw ?? const {});
    } on MissingPluginException {
      return const NativeTrackingServiceStatus();
    }
  }

  static TrackingPermissionsStatus parsePermissionsMap(Map<Object?, Object?> raw) {
    return TrackingPermissionsStatus(
      fineLocation: raw['fineLocation'] == true,
      coarseLocation: raw['coarseLocation'] == true,
      backgroundLocation: raw['backgroundLocation'] == true,
      notifications: raw['notifications'] == true,
      batteryOptimizationIgnored: raw['batteryOptimizationIgnored'] == true,
      locationServicesEnabled: raw.containsKey('locationServicesEnabled')
          ? raw['locationServicesEnabled'] == true
          : true,
      gpsProviderEnabled: raw.containsKey('gpsProviderEnabled')
          ? raw['gpsProviderEnabled'] == true
          : true,
      sdkInt: (raw['sdkInt'] as num?)?.toInt() ?? 0,
    );
  }

  static NativeTrackingServiceStatus parseStatusMap(Map<Object?, Object?> raw) {
    return NativeTrackingServiceStatus(
      isRunning: raw['isRunning'] == true,
      isTracking: raw['isTracking'] == true,
      interruptedWasActive: raw['interruptedWasActive'] == true,
      busId: (raw['busId'] as String?) ?? '',
      tripId: (raw['tripId'] as String?) ?? '',
      queuedCount: (raw['queuedCount'] as num?)?.toInt() ?? 0,
      gpsStatus: (raw['gpsStatus'] as String?) ?? 'idle',
      internetOnline: raw['internetOnline'] != false,
      locationEnabled: raw.containsKey('locationEnabled') ? raw['locationEnabled'] == true : true,
      latitude: (raw['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (raw['longitude'] as num?)?.toDouble() ?? 0.0,
      speedKmh: (raw['speedKmh'] as num?)?.toDouble() ?? 0.0,
      accuracyMeters: (raw['accuracyMeters'] as num?)?.toDouble() ?? 0.0,
      heading: (raw['heading'] as num?)?.toDouble() ?? 0.0,
      lastGpsAtMs: (raw['lastGpsAtMs'] as num?)?.toInt() ?? 0,
      lastHeartbeatAtMs: (raw['lastHeartbeatAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}
