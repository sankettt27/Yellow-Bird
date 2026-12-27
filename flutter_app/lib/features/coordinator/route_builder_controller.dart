import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/domain_models.dart';
import '../../core/services/location_capture_service.dart';
import '../../core/services/service_contracts.dart';

class PendingStopCapture {
  const PendingStopCapture({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.suggestedName,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final String suggestedName;
}

class SubmittedRouteReceipt {
  const SubmittedRouteReceipt({
    required this.submissionId,
    required this.routeName,
    required this.stopCount,
    required this.submittedAt,
  });

  final String submissionId;
  final String routeName;
  final int stopCount;
  final DateTime submittedAt;
}

/// Manages scoped draft persistence, GPS stop capture, landmark lookup,
/// dynamic stop reordering, and idempotent Firestore Admin review submission
/// for `BUS_COORDINATOR` accounts (`routeBuilderStore.ts` parity).
class RouteBuilderController extends ChangeNotifier {
  RouteBuilderController({
    required this.coordinator,
    required this.bus,
    required this._operatorRepository,
    required this._locationService,
    List<RouteSummary> initialApprovedRoutes = const [],
    this.onApprovedRouteUpdated,
  })  : _submissionId = generateHex32Id(),
        _approvedRoutes = _normalizeApprovedRoutes(initialApprovedRoutes, bus.assignedRouteId);

  static const String draftPrefKey = 'yb_coordinator_route_draft';
  static const String receiptPrefKey = 'yb_coordinator_last_submission';

  final AppUser coordinator;
  final BusInfo bus;
  final OperatorRepository _operatorRepository;
  final LocationCaptureService _locationService;
  final ValueChanged<RouteSummary>? onApprovedRouteUpdated;

  String _submissionId;
  String _routeName = '';
  List<RouteDraftStop> _stops = const [];
  PendingStopCapture? _pendingCapture;
  SubmittedRouteReceipt? _lastReceipt;
  bool _isCapturing = false;
  bool _isSubmitting = false;
  bool _disposed = false;
  String? _errorMessage;

  List<RouteSummary> _approvedRoutes;
  bool _isLoadingApprovedRoutes = false;
  bool _isEditMode = false;
  RouteSummary? _editingRoute;
  String _editingRouteName = '';
  List<RouteDraftStop> _editingStops = const [];
  bool _isSavingEdit = false;
  String? _editSuccessMessage;

  String get scope => '${coordinator.id}:${bus.id}';
  OperatorRepository get operatorRepository => _operatorRepository;
  String get submissionId => _submissionId;
  String get routeName => _routeName;
  List<RouteDraftStop> get stops => _stops;
  PendingStopCapture? get pendingCapture => _pendingCapture;
  SubmittedRouteReceipt? get lastReceipt => _lastReceipt;
  bool get isCapturing => _isCapturing;
  bool get isSubmitting => _isSubmitting;
  String? get errorMessage => _errorMessage;

  List<RouteSummary> get approvedRoutes => _approvedRoutes;
  bool get isLoadingApprovedRoutes => _isLoadingApprovedRoutes;
  bool get isEditMode => _isEditMode;
  RouteSummary? get editingRoute => _editingRoute;
  String get editingRouteName => _editingRouteName;
  List<RouteDraftStop> get editingStops => _editingStops;
  bool get isSavingEdit => _isSavingEdit;
  String? get editSuccessMessage => _editSuccessMessage;

  bool get canSubmit =>
      coordinator.role == UserRole.busCoordinator &&
      !_isCapturing &&
      !_isSubmitting &&
      _routeName.trim().isNotEmpty &&
      _stops.isNotEmpty &&
      _stops.every((s) => s.name.trim().isNotEmpty);

  bool get canSaveRouteEdit =>
      coordinator.role == UserRole.busCoordinator &&
      _editingRoute != null &&
      !_isCapturing &&
      !_isSavingEdit &&
      _editingRouteName.trim().isNotEmpty &&
      _editingStops.isNotEmpty &&
      _editingStops.every((s) => s.name.trim().isNotEmpty);

  static List<RouteSummary> _normalizeApprovedRoutes(
    List<RouteSummary> routes,
    String? preferredRouteId,
  ) {
    final active = <String, RouteSummary>{
      for (final route in routes)
        if (route.isActive && route.id.isNotEmpty) route.id: route,
    }.values.toList(growable: false);
    if (preferredRouteId == null || preferredRouteId.isEmpty) {
      return List.unmodifiable(active);
    }
    final ordered = [...active]..sort((a, b) {
        if (a.id == preferredRouteId && b.id != preferredRouteId) return -1;
        if (b.id == preferredRouteId && a.id != preferredRouteId) return 1;
        return 0;
      });
    return List.unmodifiable(ordered);
  }

  /// Generates a 32-character lowercase hex identifier required by
  /// `firestore.rules` (`id.matches('[0-9a-f]{32}')`) and Python `UUID`.
  static String generateHex32Id() {
    final rng = Random.secure();
    return List<int>.generate(16, (_) => rng.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Future<void> loadDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(draftPrefKey);
      if (raw != null && raw.isNotEmpty) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        if (map['scope'] == scope) {
          final savedId = (map['submissionId'] as String?) ?? '';
          _submissionId =
              RegExp(r'^[0-9a-f]{32}$').hasMatch(savedId) ? savedId : generateHex32Id();
          _routeName = (map['name'] as String?) ?? '';
          final rawStops = (map['liveStops'] as List?) ?? const [];
          _stops = rawStops
              .whereType<Map>()
              .map((m) => m.cast<String, dynamic>())
              .map(
                (m) => RouteDraftStop(
                  localId: (m['id'] as String?) ?? generateHex32Id(),
                  name: (m['name'] as String?) ?? '',
                  latitude: (m['lat'] as num?)?.toDouble() ?? 0.0,
                  longitude: (m['lng'] as num?)?.toDouble() ?? 0.0,
                  suggestedLandmark: m['landmark'] as String?,
                ),
              )
              .toList(growable: false);
        }
      }

      final rawReceipt = prefs.getString('${receiptPrefKey}_$scope');
      if (rawReceipt != null && rawReceipt.isNotEmpty) {
        final receiptMap = jsonDecode(rawReceipt) as Map<String, dynamic>;
        final parsedAt = DateTime.tryParse((receiptMap['submittedAt'] as String?) ?? '');
        if (parsedAt != null) {
          _lastReceipt = SubmittedRouteReceipt(
            submissionId: (receiptMap['submissionId'] as String?) ?? '',
            routeName: (receiptMap['routeName'] as String?) ?? '',
            stopCount: (receiptMap['stopCount'] as num?)?.toInt() ?? 0,
            submittedAt: parsedAt,
          );
        }
      }
      _notify();
    } catch (_) {
      // Ignore corrupt cached draft and continue with empty state.
    }
  }

  void setRouteName(String value) {
    final trimmedMax = value.length > 255 ? value.substring(0, 255) : value;
    _routeName = trimmedMax;
    _errorMessage = null;
    _notify();
    unawaited(_persistDraft());
  }

  Future<bool> dropStopHere() async {
    if (coordinator.role != UserRole.busCoordinator) {
      _errorMessage = 'Only Bus Coordinators can configure routes.';
      _notify();
      return false;
    }
    if (_isCapturing || _isSubmitting) return false;

    _isCapturing = true;
    _errorMessage = null;
    _notify();

    try {
      final fix = await _locationService.captureCurrentLocation();
      String? landmark;
      try {
        landmark = await _operatorRepository.suggestLandmark(
          latitude: fix.latitude,
          longitude: fix.longitude,
        );
      } catch (_) {
        landmark = null;
      }

      if (_disposed) return false;
      final cleanSuggestion =
          landmark != null && landmark.trim().isNotEmpty ? landmark.trim() : 'New Stop';
      _pendingCapture = PendingStopCapture(
        latitude: fix.latitude,
        longitude: fix.longitude,
        accuracyMeters: fix.accuracyMeters,
        suggestedName: cleanSuggestion,
      );
      _isCapturing = false;
      _notify();
      return true;
    } catch (err) {
      if (_disposed) return false;
      _isCapturing = false;
      _errorMessage = err.toString().replaceFirst('Exception: ', '');
      _notify();
      return false;
    }
  }

  void confirmPendingStop(String editedName) {
    final pending = _pendingCapture;
    final cleanName = editedName.trim();
    if (pending == null || cleanName.isEmpty) return;

    final clampedName = cleanName.length > 255 ? cleanName.substring(0, 255) : cleanName;
    final addedStop = RouteDraftStop(
      localId: generateHex32Id(),
      name: clampedName,
      latitude: pending.latitude,
      longitude: pending.longitude,
      suggestedLandmark: pending.suggestedName,
    );
    _pendingCapture = null;
    _errorMessage = null;
    if (_isEditMode) {
      _editingStops = [..._editingStops, addedStop];
      _editSuccessMessage = null;
      _notify();
      return;
    }
    _stops = [..._stops, addedStop];
    _notify();
    unawaited(_persistDraft());
  }

  void cancelPendingStop() {
    if (_pendingCapture != null) {
      _pendingCapture = null;
      _notify();
    }
  }

  /// Adds a manually selected map or searched Nashik landmark stop into the
  /// dynamic ordered route draft submitted for Admin review.
  bool addManualStop({
    required String name,
    required double latitude,
    required double longitude,
    String? suggestedLandmark,
  }) {
    if (coordinator.role != UserRole.busCoordinator) {
      _errorMessage = 'Only Bus Coordinators can configure routes.';
      _notify();
      return false;
    }
    final cleanName = name.trim();
    if (cleanName.isEmpty || (latitude == 0.0 && longitude == 0.0)) {
      _errorMessage = 'Select a valid map location and stop name.';
      _notify();
      return false;
    }

    final clampedName = cleanName.length > 255 ? cleanName.substring(0, 255) : cleanName;
    final addedStop = RouteDraftStop(
      localId: generateHex32Id(),
      name: clampedName,
      latitude: latitude,
      longitude: longitude,
      suggestedLandmark: suggestedLandmark ?? clampedName,
    );
    _errorMessage = null;
    if (_isEditMode) {
      _editingStops = [..._editingStops, addedStop];
      _editSuccessMessage = null;
      _notify();
      return true;
    }
    _stops = [..._stops, addedStop];
    _notify();
    unawaited(_persistDraft());
    return true;
  }

  void editStopName(String localId, String nextName) {
    final clamped = nextName.length > 255 ? nextName.substring(0, 255) : nextName;
    _stops = _stops
        .map(
          (stop) => stop.localId == localId
              ? RouteDraftStop(
                  localId: stop.localId,
                  name: clamped,
                  latitude: stop.latitude,
                  longitude: stop.longitude,
                  suggestedLandmark: stop.suggestedLandmark,
                )
              : stop,
        )
        .toList(growable: false);
    _errorMessage = null;
    _notify();
    unawaited(_persistDraft());
  }

  void moveStop(int index, int delta) {
    final target = index + delta;
    if (index < 0 || index >= _stops.length || target < 0 || target >= _stops.length) {
      return;
    }
    final next = [..._stops];
    final current = next[index];
    next[index] = next[target];
    next[target] = current;
    _stops = List.unmodifiable(next);
    _notify();
    unawaited(_persistDraft());
  }

  void removeStop(String localId) {
    _stops = _stops.where((stop) => stop.localId != localId).toList(growable: false);
    _notify();
    unawaited(_persistDraft());
  }

  Future<void> loadApprovedRoutes() async {
    if (_isLoadingApprovedRoutes) return;
    _isLoadingApprovedRoutes = true;
    _notify();
    try {
      final fetched = await _operatorRepository.fetchAuthorizedRoutes(coordinator.id);
      if (_disposed) return;
      if (fetched.isNotEmpty || _approvedRoutes.isEmpty) {
        _approvedRoutes = _normalizeApprovedRoutes(fetched, bus.assignedRouteId);
      }
      if (_isEditMode && _editingRoute == null && _approvedRoutes.isNotEmpty) {
        _applySelectedApprovedRoute(_approvedRoutes.first);
      }
    } catch (_) {
      // Keep any preloaded routes visible offline.
    } finally {
      if (!_disposed) {
        _isLoadingApprovedRoutes = false;
        _notify();
      }
    }
  }

  Future<void> openEditRouteMode([RouteSummary? initialRoute]) async {
    _isEditMode = true;
    _errorMessage = null;
    _editSuccessMessage = null;
    final target = initialRoute ?? _editingRoute ?? (_approvedRoutes.isNotEmpty ? _approvedRoutes.first : null);
    if (target != null) {
      _applySelectedApprovedRoute(target);
    } else {
      _editingRoute = null;
      _editingRouteName = '';
      _editingStops = const [];
    }
    _notify();
    await loadApprovedRoutes();
  }

  void exitEditRouteMode() {
    if (!_isEditMode) return;
    _isEditMode = false;
    _errorMessage = null;
    _editSuccessMessage = null;
    _notify();
  }

  void selectRouteForEdit(RouteSummary route) {
    _applySelectedApprovedRoute(route);
    _errorMessage = null;
    _editSuccessMessage = null;
    _notify();
  }

  void _applySelectedApprovedRoute(RouteSummary route) {
    _editingRoute = route;
    _editingRouteName = route.name;
    final sorted = [...route.stops]..sort((a, b) => a.sequenceOrder.compareTo(b.sequenceOrder));
    _editingStops = sorted
        .map(
          (stop) => RouteDraftStop(
            localId: stop.stopId.isNotEmpty ? stop.stopId : generateHex32Id(),
            stopId: stop.stopId.isNotEmpty ? stop.stopId : null,
            name: stop.name,
            latitude: stop.latitude,
            longitude: stop.longitude,
            suggestedLandmark: stop.landmark,
          ),
        )
        .toList(growable: false);
  }

  void setEditingRouteName(String value) {
    final clamped = value.length > 255 ? value.substring(0, 255) : value;
    _editingRouteName = clamped;
    _errorMessage = null;
    _editSuccessMessage = null;
    _notify();
  }

  void moveEditingStop(int index, int delta) {
    final target = index + delta;
    if (index < 0 || index >= _editingStops.length || target < 0 || target >= _editingStops.length) {
      return;
    }
    final next = [..._editingStops];
    final current = next[index];
    next[index] = next[target];
    next[target] = current;
    _editingStops = List.unmodifiable(next);
    _errorMessage = null;
    _editSuccessMessage = null;
    _notify();
  }

  void editEditingStopName(String localId, String nextName) {
    final clamped = nextName.length > 255 ? nextName.substring(0, 255) : nextName;
    _editingStops = _editingStops
        .map(
          (stop) => stop.localId == localId
              ? RouteDraftStop(
                  localId: stop.localId,
                  stopId: stop.stopId,
                  name: clamped,
                  latitude: stop.latitude,
                  longitude: stop.longitude,
                  suggestedLandmark: stop.suggestedLandmark,
                )
              : stop,
        )
        .toList(growable: false);
    _errorMessage = null;
    _editSuccessMessage = null;
    _notify();
  }

  void removeEditingStop(String localId) {
    if (_editingStops.length <= 1) {
      _errorMessage = 'A route must keep at least 1 stop.';
      _notify();
      return;
    }
    _editingStops = _editingStops.where((stop) => stop.localId != localId).toList(growable: false);
    _errorMessage = null;
    _editSuccessMessage = null;
    _notify();
  }

  Future<bool> saveEditedRoute() async {
    final targetRoute = _editingRoute;
    if (targetRoute == null || !canSaveRouteEdit) {
      _errorMessage = 'Select an approved route and ensure every stop has a name.';
      _notify();
      return false;
    }

    final cleanName = _editingRouteName.trim();
    final cleanStops = _editingStops
        .map(
          (s) => RouteDraftStop(
            localId: s.localId,
            stopId: s.stopId,
            name: s.name.trim(),
            latitude: s.latitude,
            longitude: s.longitude,
            suggestedLandmark: s.suggestedLandmark,
          ),
        )
        .toList(growable: false);

    _isSavingEdit = true;
    _errorMessage = null;
    _editSuccessMessage = null;
    _notify();

    try {
      final updated = await _operatorRepository.updateCoordinatorApprovedRoute(
        routeId: targetRoute.id,
        routeName: cleanName,
        stops: cleanStops,
      );
      if (_disposed) return false;

      final mergedList = [
        updated,
        for (final r in _approvedRoutes)
          if (r.id != updated.id) r,
      ];
      _approvedRoutes = _normalizeApprovedRoutes(mergedList, bus.assignedRouteId);
      _applySelectedApprovedRoute(updated);
      _isSavingEdit = false;
      _editSuccessMessage =
          'Updated "${updated.name}" (${updated.stops.length} stops, v${updated.version}). Live now for drivers and students.';
      _notify();
      onApprovedRouteUpdated?.call(updated);
      return true;
    } on RouteSubmissionException catch (e) {
      if (_disposed) return false;
      _isSavingEdit = false;
      _errorMessage = e.message;
      _notify();
      return false;
    } catch (_) {
      if (_disposed) return false;
      _isSavingEdit = false;
      _errorMessage = 'Could not update route. Check internet and try again.';
      _notify();
      return false;
    }
  }

  Future<bool> submitRoute() async {
    if (!canSubmit) {
      _errorMessage = 'Enter a route name and capture at least one named stop.';
      _notify();
      return false;
    }

    final cleanName = _routeName.trim();
    final activeSubmissionId = _submissionId;
    final submittedStops = _stops
        .map(
          (s) => RouteDraftStop(
            localId: s.localId,
            name: s.name.trim(),
            latitude: s.latitude,
            longitude: s.longitude,
            suggestedLandmark: s.suggestedLandmark,
          ),
        )
        .toList(growable: false);

    _isSubmitting = true;
    _errorMessage = null;
    _notify();

    try {
      await _operatorRepository.submitCoordinatorRoute(
        coordinatorUid: coordinator.id,
        busId: bus.id,
        submissionId: activeSubmissionId,
        routeName: cleanName,
        stops: submittedStops,
      );
      if (_disposed) return false;

      final receipt = SubmittedRouteReceipt(
        submissionId: activeSubmissionId,
        routeName: cleanName,
        stopCount: submittedStops.length,
        submittedAt: DateTime.now().toUtc(),
      );
      _lastReceipt = receipt;
      if (_submissionId == activeSubmissionId) {
        _submissionId = generateHex32Id();
        _routeName = '';
        _stops = const [];
      }
      _isSubmitting = false;
      _notify();

      await _persistDraft();
      await _persistReceipt(receipt);
      return true;
    } on RouteSubmissionException catch (e) {
      if (_disposed) return false;
      _isSubmitting = false;
      _errorMessage = '${e.message} Your draft is saved on this device.';
      _notify();
      return false;
    } catch (_) {
      if (_disposed) return false;
      _isSubmitting = false;
      _errorMessage = 'Could not submit. Your draft is saved on this device.';
      _notify();
      return false;
    }
  }

  void clearError() {
    if (_errorMessage != null) {
      _errorMessage = null;
      _notify();
    }
  }

  Future<void> _persistDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        draftPrefKey,
        jsonEncode({
          'scope': scope,
          'submissionId': _submissionId,
          'name': _routeName,
          'liveStops': _stops
              .map(
                (s) => {
                  'id': s.localId,
                  'name': s.name,
                  'lat': s.latitude,
                  'lng': s.longitude,
                  'landmark': s.suggestedLandmark,
                },
              )
              .toList(growable: false),
        }),
      );
    } catch (_) {
      // Ignore storage failures so UI stays responsive offline.
    }
  }

  Future<void> _persistReceipt(SubmittedRouteReceipt receipt) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '${receiptPrefKey}_$scope',
        jsonEncode({
          'submissionId': receipt.submissionId,
          'routeName': receipt.routeName,
          'stopCount': receipt.stopCount,
          'submittedAt': receipt.submittedAt.toIso8601String(),
        }),
      );
    } catch (_) {
      // Ignore non-critical local receipt persistence errors.
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
