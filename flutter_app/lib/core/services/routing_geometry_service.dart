import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/domain_models.dart';

/// Fetches direction-specific OSRM road geometry for a configured route
/// (`HOME_TO_COLLEGE` or `COLLEGE_TO_HOME`), caches per `(routeId, version, direction)`,
/// and provides shared Haversine + Google/OSRM polyline codecs (§10).
class RoutingGeometryService {
  RoutingGeometryService({
    http.Client? httpClient,
    String? osrmBaseUrl,
  })  : _http = httpClient ?? http.Client(),
        _osrmBaseUrl =
            (osrmBaseUrl ?? 'https://router.project-osrm.org/route/v1/driving')
                .replaceAll(RegExp(r'/+$'), '');

  final http.Client _http;
  final String _osrmBaseUrl;
  final Map<String, DirectionRouteGeometry> _cache = {};

  /// Straight-line Haversine distance in kilometers (`backend/app/core/routing.py` parity).
  static double haversineDistanceKm(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const earthRadiusKm = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);
    final a = pow(sin(dLat / 2), 2) +
        cos(_degToRad(lat1)) * cos(_degToRad(lat2)) * pow(sin(dLng / 2), 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadiusKm * c;
  }

  static double haversineDistanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    return haversineDistanceKm(lat1, lng1, lat2, lng2) * 1000.0;
  }

  static double _degToRad(double degrees) => degrees * (pi / 180.0);

  /// Decodes precision-5 OSRM/Google polyline strings into ordered coordinates.
  static List<GeoPointCoord> decodePolyline(String? encoded) {
    if (encoded == null || encoded.isEmpty) return const [];
    final coords = <GeoPointCoord>[];
    var index = 0;
    var lat = 0;
    var lng = 0;

    while (index < encoded.length) {
      var shift = 0;
      var result = 0;
      int byte;
      do {
        if (index >= encoded.length) return coords;
        byte = encoded.codeUnitAt(index++) - 63;
        result |= (byte & 0x1f) << shift;
        shift += 5;
      } while (byte >= 0x20);
      final dLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lat += dLat;

      shift = 0;
      result = 0;
      do {
        if (index >= encoded.length) return coords;
        byte = encoded.codeUnitAt(index++) - 63;
        result |= (byte & 0x1f) << shift;
        shift += 5;
      } while (byte >= 0x20);
      final dLng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lng += dLng;

      coords.add(
        GeoPointCoord(
          latitude: lat / 1e5,
          longitude: lng / 1e5,
        ),
      );
    }

    return List.unmodifiable(coords);
  }

  /// Encodes ordered coordinates into a precision-5 polyline string.
  static String encodePolyline(List<GeoPointCoord> points) {
    if (points.isEmpty) return '';
    final buffer = StringBuffer();
    var prevLat = 0;
    var prevLng = 0;

    for (final p in points) {
      final latE5 = (p.latitude * 1e5).round();
      final lngE5 = (p.longitude * 1e5).round();
      _writeEncodedValue(latE5 - prevLat, buffer);
      _writeEncodedValue(lngE5 - prevLng, buffer);
      prevLat = latE5;
      prevLng = lngE5;
    }
    return buffer.toString();
  }

  static void _writeEncodedValue(int value, StringBuffer buffer) {
    var shifted = value < 0 ? ~(value << 1) : (value << 1);
    while (shifted >= 0x20) {
      buffer.writeCharCode((0x20 | (shifted & 0x1f)) + 63);
      shifted >>= 5;
    }
    buffer.writeCharCode(shifted + 63);
  }

  /// Resolves directional road geometry for [route] in [direction].
  /// Queries OSRM using directional waypoints rather than reversing forward geometry,
  /// ensuring one-way streets and split carriageways render accurately (§10).
  Future<DirectionRouteGeometry> fetchDirectionalGeometry({
    required RouteSummary route,
    required TripDirection direction,
    bool forceRefresh = false,
  }) async {
    final cacheKey = '${route.id}:v${route.version}:${direction.wireValue}';
    if (!forceRefresh && _cache.containsKey(cacheKey)) {
      return _cache[cacheKey]!;
    }

    final orderedStops = route.orderedStopsFor(direction);
    final stopPoints = orderedStops
        .map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude))
        .toList(growable: false);

    if (stopPoints.length < 2) {
      final single = DirectionRouteGeometry(
        routeId: route.id,
        routeVersion: route.version,
        direction: direction,
        points: stopPoints,
        encodedPolyline: encodePolyline(stopPoints),
      );
      _cache[cacheKey] = single;
      return single;
    }

    try {
      final coordsStr = orderedStops.map((s) => '${s.longitude},${s.latitude}').join(';');
      final uri = Uri.parse(
        '$_osrmBaseUrl/$coordsStr?overview=full&geometries=polyline&steps=false&alternatives=false',
      );
      final response = await _http.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        final routes = json['routes'] as List?;
        if (json['code'] == 'Ok' && routes != null && routes.isNotEmpty) {
          final firstRoute = (routes.first as Map).cast<String, dynamic>();
          final encoded = firstRoute['geometry'] as String?;
          final decoded = decodePolyline(encoded);
          if (decoded.isNotEmpty) {
            final distanceKm =
                ((firstRoute['distance'] as num?)?.toDouble() ?? 0.0) / 1000.0;
            final durationMins =
                ((firstRoute['duration'] as num?)?.toDouble() ?? 0.0) / 60.0;
            final resolved = DirectionRouteGeometry(
              routeId: route.id,
              routeVersion: route.version,
              direction: direction,
              points: decoded,
              encodedPolyline: encoded,
              totalDistanceKm: double.parse(distanceKm.toStringAsFixed(2)),
              totalDurationMinutes: double.parse(durationMins.toStringAsFixed(1)),
              isRoadGeometry: true,
            );
            _cache[cacheKey] = resolved;
            return resolved;
          }
        }
      }
    } catch (_) {
      // Fall back to straight-line stop segments cleanly when offline or OSRM unavailable.
    }

    var fallbackKm = 0.0;
    for (var i = 0; i < stopPoints.length - 1; i++) {
      fallbackKm += haversineDistanceKm(
        stopPoints[i].latitude,
        stopPoints[i].longitude,
        stopPoints[i + 1].latitude,
        stopPoints[i + 1].longitude,
      );
    }

    final fallback = DirectionRouteGeometry(
      routeId: route.id,
      routeVersion: route.version,
      direction: direction,
      points: stopPoints,
      encodedPolyline: encodePolyline(stopPoints),
      totalDistanceKm: double.parse(fallbackKm.toStringAsFixed(2)),
      totalDurationMinutes: double.parse(((fallbackKm / 25.0) * 60.0).toStringAsFixed(1)),
      isRoadGeometry: false,
    );
    _cache[cacheKey] = fallback;
    return fallback;
  }

  void clearCache() => _cache.clear();
}
