import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

/// A searchable landmark or transit stop result, with Nashik City & District
/// locations prioritized first for Sapkal Knowledge Hub route building.
class LandmarkSearchSuggestion {
  const LandmarkSearchSuggestion({
    required this.name,
    required this.subtitle,
    required this.latitude,
    required this.longitude,
    this.isNashikPriority = true,
  });

  final String name;
  final String subtitle;
  final double latitude;
  final double longitude;
  final bool isNashikPriority;
}

/// Provides instant curated Nashik City & District landmark suggestions plus
/// live Nominatim + Photon search bounded/prioritized to Nashik, Maharashtra.
class NashikLandmarkSearchService {
  NashikLandmarkSearchService({
    http.Client? httpClient,
    String? googleMapsApiKey,
  })  : _http = httpClient ?? http.Client(),
        _googleApiKey = (googleMapsApiKey ?? _defaultGoogleApiKey).trim();

  static const String _defaultGoogleApiKey =
      String.fromEnvironment('GOOGLE_MAPS_API_KEY');

  final http.Client _http;
  final String _googleApiKey;

  /// Default map center (Nashik CBS / City center).
  static const double defaultLatitude = 19.9975;
  static const double defaultLongitude = 73.7898;

  /// Expanded curated catalog of 75+ Nashik City, Campus Corridors, Chowks,
  /// Colleges, Markets, MIDC Gates, and Nashik District towns & stops.
  static const List<LandmarkSearchSuggestion> curatedLandmarks = [
    // ── Campus & Trimbakeshwar Road Corridor ──
    LandmarkSearchSuggestion(name: 'Sapkal Knowledge Hub (Anjaneri Campus)', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9355, longitude: 73.5750),
    LandmarkSearchSuggestion(name: 'Anjaneri Phata', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9328, longitude: 73.5680),
    LandmarkSearchSuggestion(name: 'Mahiravani', subtitle: 'Trimbakeshwar Rd • Nashik', latitude: 19.9610, longitude: 73.6335),
    LandmarkSearchSuggestion(name: 'Talegaon Anjaneri', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9410, longitude: 73.5955),
    LandmarkSearchSuggestion(name: 'Pegalwadi', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9378, longitude: 73.5490),
    LandmarkSearchSuggestion(name: 'Trimbakeshwar Bus Stand', subtitle: 'Trimbakeshwar • Nashik District', latitude: 19.9322, longitude: 73.5307),
    LandmarkSearchSuggestion(name: 'Gangapur Dam', subtitle: 'Gangapur • Nashik', latitude: 20.0255, longitude: 73.6815),
    LandmarkSearchSuggestion(name: 'Sadhna Misal (Chunchale)', subtitle: 'Gangapur-Anjaneri Corridor • Nashik', latitude: 20.0058, longitude: 73.7190),
    LandmarkSearchSuggestion(name: 'Chunchale Phata', subtitle: 'Ambad-Satpur Link • Nashik City', latitude: 19.9922, longitude: 73.7185),

    // ── Gangapur Rd, College Rd & Satpur Corridor ──
    LandmarkSearchSuggestion(name: 'Bardan Phata', subtitle: 'Gangapur-Satpur Link • Nashik City', latitude: 20.0085, longitude: 73.7530),
    LandmarkSearchSuggestion(name: 'Amrut Garden', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0118, longitude: 73.7555),
    LandmarkSearchSuggestion(name: 'R.K. Stop / Papaya Nursery', subtitle: 'Trimbak Naka / Gangapur • Nashik City', latitude: 19.9958, longitude: 73.7652),
    LandmarkSearchSuggestion(name: 'Dhruv Nagar', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0110, longitude: 73.7495),
    LandmarkSearchSuggestion(name: 'Shivaji Nagar', subtitle: 'Satpur • Nashik City', latitude: 20.0040, longitude: 73.7480),
    LandmarkSearchSuggestion(name: 'Shramik Nagar', subtitle: 'Satpur • Nashik City', latitude: 20.0005, longitude: 73.7455),
    LandmarkSearchSuggestion(name: 'Ashok Nagar (Satpur)', subtitle: 'Satpur MIDC • Nashik City', latitude: 20.0020, longitude: 73.7435),
    LandmarkSearchSuggestion(name: 'Ashok Police Chowk', subtitle: 'Satpur • Nashik City', latitude: 19.9985, longitude: 73.7405),
    LandmarkSearchSuggestion(name: 'Satpur Colony', subtitle: 'Satpur • Nashik City', latitude: 19.9965, longitude: 73.7365),
    LandmarkSearchSuggestion(name: 'Satpur MIDC (ABB Circle)', subtitle: 'Trimbak Rd / Satpur • Nashik City', latitude: 19.9942, longitude: 73.7330),
    LandmarkSearchSuggestion(name: 'Pappaya Stop (Trimbak Rd)', subtitle: 'Satpur Link • Nashik City', latitude: 19.9908, longitude: 73.7440),
    LandmarkSearchSuggestion(name: 'ITI Signal (Trimbak Rd)', subtitle: 'Satpur-CIDCO Rd • Nashik City', latitude: 19.9852, longitude: 73.7485),
    LandmarkSearchSuggestion(name: 'Gangapur Road (Jehan Circle)', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0145, longitude: 73.7580),
    LandmarkSearchSuggestion(name: 'Pumping Station Road', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0168, longitude: 73.7455),
    LandmarkSearchSuggestion(name: 'Serene Meadows', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0175, longitude: 73.7365),
    LandmarkSearchSuggestion(name: 'College Road (BYK / HPT)', subtitle: 'Canada Corner • Nashik City', latitude: 20.0062, longitude: 73.7664),
    LandmarkSearchSuggestion(name: 'Canada Corner', subtitle: 'Sharanpur Road • Nashik City', latitude: 20.0022, longitude: 73.7712),
    LandmarkSearchSuggestion(name: 'MVP Campus (Gangapur Rd)', subtitle: 'Adgaon / Gangapur • Nashik City', latitude: 20.0102, longitude: 73.7735),

    // ── Central Nashik ──
    LandmarkSearchSuggestion(name: 'CBS (Central Bus Stand)', subtitle: 'Shalimar • Nashik City', latitude: 19.9975, longitude: 73.7898),
    LandmarkSearchSuggestion(name: 'Shalimar Chowk', subtitle: 'Central Nashik • Nashik City', latitude: 19.9998, longitude: 73.7905),
    LandmarkSearchSuggestion(name: 'Ashok Stambh', subtitle: 'Raviwar Karanja • Nashik City', latitude: 20.0063, longitude: 73.7878),
    LandmarkSearchSuggestion(name: 'Raviwar Karanja', subtitle: 'Old Nashik • Nashik City', latitude: 20.0052, longitude: 73.7908),
    LandmarkSearchSuggestion(name: 'Mahamarg Bus Stand', subtitle: 'Mumbai Naka • Nashik City', latitude: 19.9918, longitude: 73.7848),
    LandmarkSearchSuggestion(name: 'Mumbai Naka', subtitle: 'Central Nashik • Nashik City', latitude: 19.9892, longitude: 73.7852),
    LandmarkSearchSuggestion(name: 'Dwarka Circle', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 19.9905, longitude: 73.7995),
    LandmarkSearchSuggestion(name: 'Kalika Mandir', subtitle: 'Mumbai Naka • Nashik City', latitude: 19.9858, longitude: 73.7875),
    LandmarkSearchSuggestion(name: 'Tidke Colony', subtitle: 'Central Nashik • Nashik City', latitude: 19.9920, longitude: 73.7775),
    LandmarkSearchSuggestion(name: 'Govind Nagar', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 19.9845, longitude: 73.7755),
    LandmarkSearchSuggestion(name: 'Sharanpur Road', subtitle: 'Police Parade Ground • Nashik City', latitude: 19.9995, longitude: 73.7778),
    LandmarkSearchSuggestion(name: 'Pandit Colony', subtitle: 'Gangapur Rd • Nashik City', latitude: 20.0050, longitude: 73.7755),

    // ── CIDCO, Ambad & Indira Nagar ──
    LandmarkSearchSuggestion(name: 'CIDCO (Trimurti Chowk)', subtitle: 'CIDCO • Nashik City', latitude: 19.9675, longitude: 73.7535),
    LandmarkSearchSuggestion(name: 'Pawan Nagar', subtitle: 'CIDCO • Nashik City', latitude: 19.9628, longitude: 73.7510),
    LandmarkSearchSuggestion(name: 'Uttam Nagar', subtitle: 'CIDCO • Nashik City', latitude: 19.9585, longitude: 73.7565),
    LandmarkSearchSuggestion(name: 'Kamatwade', subtitle: 'CIDCO North • Nashik City', latitude: 19.9742, longitude: 73.7455),
    LandmarkSearchSuggestion(name: 'Morwadi', subtitle: 'Ambad Link • Nashik City', latitude: 19.9620, longitude: 73.7605),
    LandmarkSearchSuggestion(name: 'Lekha Nagar', subtitle: 'CIDCO • Nashik City', latitude: 19.9690, longitude: 73.7662),
    LandmarkSearchSuggestion(name: 'Ambad MIDC (Garware Point)', subtitle: 'Ambad • Nashik City', latitude: 19.9462, longitude: 73.7445),
    LandmarkSearchSuggestion(name: 'XLO Point (Ambad MIDC)', subtitle: 'Ambad • Nashik City', latitude: 19.9420, longitude: 73.7365),
    LandmarkSearchSuggestion(name: 'Pathardi Phata (Ambad)', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 19.9455, longitude: 73.7615),
    LandmarkSearchSuggestion(name: 'Indira Nagar', subtitle: 'South Nashik • Nashik City', latitude: 19.9698, longitude: 73.7795),
    LandmarkSearchSuggestion(name: 'Rajiv Nagar', subtitle: 'Indira Nagar • Nashik City', latitude: 19.9648, longitude: 73.7825),
    LandmarkSearchSuggestion(name: 'Rane Nagar', subtitle: 'Indira Nagar Link • Nashik City', latitude: 19.9722, longitude: 73.7695),

    // ── Panchavati, Makhmalabad & Adgaon ──
    LandmarkSearchSuggestion(name: 'Panchavati (Nimani Bus Stand)', subtitle: 'Panchavati • Nashik City', latitude: 20.0110, longitude: 73.7960),
    LandmarkSearchSuggestion(name: 'Ramkund (Panchavati)', subtitle: 'Godavari Ghat • Nashik City', latitude: 20.0085, longitude: 73.7920),
    LandmarkSearchSuggestion(name: 'Panchavati Karanja', subtitle: 'Panchavati • Nashik City', latitude: 20.0122, longitude: 73.7918),
    LandmarkSearchSuggestion(name: 'KK Wagh College (Amrutdham)', subtitle: 'Panchavati / Adgaon • Nashik City', latitude: 20.0138, longitude: 73.8222),
    LandmarkSearchSuggestion(name: 'Adgaon Naka', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 20.0255, longitude: 73.8330),
    LandmarkSearchSuggestion(name: 'Mhasrul', subtitle: 'Dindori Rd • Nashik City', latitude: 20.0365, longitude: 73.8050),
    LandmarkSearchSuggestion(name: 'Meri Colony', subtitle: 'Dindori Rd • Nashik City', latitude: 20.0245, longitude: 73.8005),
    LandmarkSearchSuggestion(name: 'Makhmalabad', subtitle: 'Panchavati North • Nashik City', latitude: 20.0308, longitude: 73.7815),
    LandmarkSearchSuggestion(name: 'Takli Phata', subtitle: 'Pune Rd • Nashik City', latitude: 19.9795, longitude: 73.8165),

    // ── Nashik Road, Upnagar & Deolali ──
    LandmarkSearchSuggestion(name: 'Nashik Road Railway Station', subtitle: 'Nashik Road • Nashik City', latitude: 19.9482, longitude: 73.8421),
    LandmarkSearchSuggestion(name: 'Bytco Point (Nashik Road)', subtitle: 'Nashik-Pune Hwy • Nashik City', latitude: 19.9554, longitude: 73.8355),
    LandmarkSearchSuggestion(name: 'Muktidham Mandir', subtitle: 'Nashik Road • Nashik City', latitude: 19.9522, longitude: 73.8408),
    LandmarkSearchSuggestion(name: 'Upnagar', subtitle: 'Nashik-Pune Rd • Nashik City', latitude: 19.9688, longitude: 73.8240),
    LandmarkSearchSuggestion(name: 'Jail Road', subtitle: 'Nashik Road • Nashik City', latitude: 19.9625, longitude: 73.8370),
    LandmarkSearchSuggestion(name: 'Sinnar Phata (Nashik Rd)', subtitle: 'Nashik Road • Nashik City', latitude: 19.9395, longitude: 73.8542),
    LandmarkSearchSuggestion(name: 'Deolali Camp', subtitle: 'Deolali • Nashik District', latitude: 19.9278, longitude: 73.8270),
    LandmarkSearchSuggestion(name: 'Bhagur', subtitle: 'Deolali South • Nashik District', latitude: 19.8950, longitude: 73.8295),

    // ── Nashik District Towns & Major Highways ──
    LandmarkSearchSuggestion(name: 'Ozar Airport (HAL Township)', subtitle: 'Ozar • Nashik District', latitude: 20.1194, longitude: 73.9136),
    LandmarkSearchSuggestion(name: 'Sinnar Bus Stand', subtitle: 'Sinnar • Nashik District', latitude: 19.8456, longitude: 73.9986),
    LandmarkSearchSuggestion(name: 'Niphad', subtitle: 'Niphad Taluka • Nashik District', latitude: 20.0725, longitude: 74.1068),
    LandmarkSearchSuggestion(name: 'Dindori', subtitle: 'Dindori Taluka • Nashik District', latitude: 20.2035, longitude: 73.8380),
    LandmarkSearchSuggestion(name: 'Vani', subtitle: 'Dindori-Kalwan Rd • Nashik District', latitude: 20.3302, longitude: 73.8890),
    LandmarkSearchSuggestion(name: 'Pimpalgaon Baswant', subtitle: 'NH-3 Corridor • Nashik District', latitude: 20.1680, longitude: 73.9920),
    LandmarkSearchSuggestion(name: 'Ghoti', subtitle: 'Mumbai-Nashik Hwy • Nashik District', latitude: 19.7205, longitude: 73.6195),
    LandmarkSearchSuggestion(name: 'Igatpuri Railway Station', subtitle: 'Igatpuri • Nashik District', latitude: 19.6967, longitude: 73.5625),
    LandmarkSearchSuggestion(name: 'Lasalgaon', subtitle: 'Lasalgaon • Nashik District', latitude: 20.1419, longitude: 74.2297),
    LandmarkSearchSuggestion(name: 'Chandwad', subtitle: 'NH-3 • Nashik District', latitude: 20.3260, longitude: 74.2442),
    LandmarkSearchSuggestion(name: 'Kalwan', subtitle: 'Kalwan Taluka • Nashik District', latitude: 20.4910, longitude: 74.0270),
    LandmarkSearchSuggestion(name: 'Satana', subtitle: 'Baglan • Nashik District', latitude: 20.5945, longitude: 74.2055),
    LandmarkSearchSuggestion(name: 'Yeola', subtitle: 'Yeola Taluka • Nashik District', latitude: 20.0422, longitude: 74.4892),
    LandmarkSearchSuggestion(name: 'Manmad Junction', subtitle: 'Manmad • Nashik District', latitude: 20.2551, longitude: 74.4384),
    LandmarkSearchSuggestion(name: 'Malegaon Camp', subtitle: 'Malegaon • Nashik District', latitude: 20.5579, longitude: 74.5089),
  ];

  /// Returns closest curated Nashik landmarks near [latitude], [longitude]
  /// so basic local spots remain visible and tappable directly on the map.
  static List<LandmarkSearchSuggestion> nearbyCuratedLandmarks({
    required double latitude,
    required double longitude,
    int limit = 12,
  }) {
    final sorted = [...curatedLandmarks]..sort(
        (a, b) => _approxMeters(latitude, longitude, a.latitude, a.longitude)
            .compareTo(_approxMeters(latitude, longitude, b.latitude, b.longitude)),
      );
    return sorted.take(limit).toList(growable: false);
  }

  /// Returns closest curated + live Google Places Nashik landmarks near [latitude], [longitude].
  Future<List<LandmarkSearchSuggestion>> searchNearby({
    required double latitude,
    required double longitude,
    double radiusMeters = 900.0,
    int limit = 10,
  }) async {
    final combined = <LandmarkSearchSuggestion>[
      ...nearbyCuratedLandmarks(latitude: latitude, longitude: longitude, limit: 5),
    ];

    if (_googleApiKey.isNotEmpty) {
      final googleNearby = await _searchGooglePlacesNearby(
        latitude: latitude,
        longitude: longitude,
        radiusMeters: radiusMeters,
        maxResultCount: limit,
      );
      for (final item in googleNearby) {
        final dup = combined.any(
          (existing) =>
              existing.name.toLowerCase() == item.name.toLowerCase() ||
              _approxMeters(existing.latitude, existing.longitude, item.latitude, item.longitude) <
                  100,
        );
        if (!dup) combined.add(item);
      }
    }
    return combined.take(limit).toList(growable: false);
  }

  /// Resolves nearest Google Place (New) landmark within 180m for map tap hints.
  Future<String?> nearestPlaceLandmark({
    required double latitude,
    required double longitude,
  }) async {
    if (_googleApiKey.isEmpty) return null;
    final items = await _searchGooglePlacesNearby(
      latitude: latitude,
      longitude: longitude,
      radiusMeters: 180.0,
      maxResultCount: 3,
    );
    if (items.isEmpty) return null;
    final raw = items.first.name.trim();
    if (raw.isEmpty) return null;
    return raw.toLowerCase().startsWith('near ') ? raw : 'Near $raw';
  }

  /// Searches curated Nashik City & District landmarks first, then appends live
  /// Google Places (New) & Nominatim results biased inside Nashik District.
  Future<List<LandmarkSearchSuggestion>> search(String rawQuery) async {
    final q = rawQuery.trim();
    if (q.isEmpty) {
      return curatedLandmarks.take(10).toList(growable: false);
    }

    final lower = q.toLowerCase();
    final localMatches = <LandmarkSearchSuggestion>[];
    final prefixMatches = <LandmarkSearchSuggestion>[];
    for (final item in curatedLandmarks) {
      final hay = '${item.name} ${item.subtitle}'.toLowerCase();
      if (item.name.toLowerCase().startsWith(lower)) {
        prefixMatches.add(item);
      } else if (hay.contains(lower)) {
        localMatches.add(item);
      }
    }

    final combined = <LandmarkSearchSuggestion>[...prefixMatches, ...localMatches];

    if (_googleApiKey.isNotEmpty) {
      final googleHits = await _searchGooglePlacesText(q);
      for (final item in googleHits) {
        final duplicate = combined.any(
          (existing) =>
              existing.name.toLowerCase() == item.name.toLowerCase() ||
              _approxMeters(existing.latitude, existing.longitude, item.latitude, item.longitude) <
                  50,
        );
        if (!duplicate) {
          combined.add(item);
        }
      }
      if (googleHits.isNotEmpty) {
        combined.sort((a, b) {
          if (a.isNashikPriority != b.isNashikPriority) {
            return a.isNashikPriority ? -1 : 1;
          }
          return 0;
        });
        return combined.take(14).toList(growable: false);
      }
    }

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': '$q, Nashik, Maharashtra, India',
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '8',
        'countrycodes': 'in',
        'viewbox': '73.25,20.75,74.85,19.45',
        'bounded': '0',
        'accept-language': 'en',
      });
      final res = await _http
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': 'YellowBird-SchoolBusTracker/1.0',
            },
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is List) {
          for (final entry in decoded.whereType<Map>()) {
            final map = entry.cast<String, dynamic>();
            final lat = double.tryParse(map['lat']?.toString() ?? '');
            final lng = double.tryParse(map['lon']?.toString() ?? '');
            if (lat == null || lng == null || (lat == 0.0 && lng == 0.0)) continue;

            final display = (map['display_name'] as String?) ?? '';
            final rawName = (map['name'] as String?)?.trim();
            final title = (rawName != null && rawName.isNotEmpty)
                ? rawName
                : display.split(',').first.trim();
            if (title.isEmpty) continue;

            final isNashik = isWithinNashikDistrict(lat, lng) ||
                display.toLowerCase().contains('nashik');
            final parts = display
                .split(',')
                .map((p) => p.trim())
                .where((p) => p.isNotEmpty && p != title)
                .take(3)
                .join(', ');

            final duplicate = combined.any(
              (existing) =>
                  existing.name.toLowerCase() == title.toLowerCase() ||
                  _approxMeters(existing.latitude, existing.longitude, lat, lng) < 120,
            );
            if (!duplicate) {
              combined.add(
                LandmarkSearchSuggestion(
                  name: title,
                  subtitle: parts.isNotEmpty
                      ? parts
                      : (isNashik ? 'Nashik District, Maharashtra' : 'Maharashtra, India'),
                  latitude: lat,
                  longitude: lng,
                  isNashikPriority: isNashik,
                ),
              );
            }
          }
        }
      }
    } catch (_) {
      // Offline fallback: curated Nashik list remains immediately usable.
    }

    combined.sort((a, b) {
      if (a.isNashikPriority != b.isNashikPriority) {
        return a.isNashikPriority ? -1 : 1;
      }
      return 0;
    });
    return combined.take(14).toList(growable: false);
  }

  static bool isWithinNashikDistrict(double lat, double lng) {
    return lat >= 19.45 && lat <= 20.85 && lng >= 73.25 && lng <= 74.95;
  }

  static double _approxMeters(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  Future<List<LandmarkSearchSuggestion>> _searchGooglePlacesText(String query) async {
    try {
      final res = await _http
          .post(
            Uri.https('places.googleapis.com', '/v1/places:searchText'),
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': _googleApiKey,
              'X-Goog-FieldMask':
                  'places.id,places.displayName,places.formattedAddress,places.location',
            },
            body: jsonEncode({
              'textQuery': query,
              'locationBias': {
                'circle': {
                  'center': {'latitude': defaultLatitude, 'longitude': defaultLongitude},
                  'radius': 65000.0,
                },
              },
              'maxResultCount': 8,
              'regionCode': 'IN',
            }),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      return _parsePlacesResponse(jsonDecode(res.body));
    } catch (_) {
      return const [];
    }
  }

  Future<List<LandmarkSearchSuggestion>> _searchGooglePlacesNearby({
    required double latitude,
    required double longitude,
    required double radiusMeters,
    required int maxResultCount,
  }) async {
    try {
      final res = await _http
          .post(
            Uri.https('places.googleapis.com', '/v1/places:searchNearby'),
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': _googleApiKey,
              'X-Goog-FieldMask':
                  'places.id,places.displayName,places.formattedAddress,places.location',
            },
            body: jsonEncode({
              'locationRestriction': {
                'circle': {
                  'center': {'latitude': latitude, 'longitude': longitude},
                  'radius': radiusMeters,
                },
              },
              'maxResultCount': maxResultCount,
              'regionCode': 'IN',
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      return _parsePlacesResponse(jsonDecode(res.body));
    } catch (_) {
      return const [];
    }
  }

  static List<LandmarkSearchSuggestion> _parsePlacesResponse(Object? decoded) {
    if (decoded is! Map) return const [];
    final rawPlaces = decoded['places'];
    if (rawPlaces is! List) return const [];
    final out = <LandmarkSearchSuggestion>[];
    for (final item in rawPlaces.whereType<Map>()) {
      final map = item.cast<String, dynamic>();
      final display = (map['displayName'] as Map?)?['text'] as String?;
      final loc = (map['location'] as Map?)?.cast<String, dynamic>();
      final lat = (loc?['latitude'] as num?)?.toDouble();
      final lng = (loc?['longitude'] as num?)?.toDouble();
      if (display == null || display.trim().isEmpty || lat == null || lng == null) {
        continue;
      }
      final addr = (map['formattedAddress'] as String?)?.trim() ?? '';
      final isNashik = isWithinNashikDistrict(lat, lng) || addr.toLowerCase().contains('nashik');
      out.add(
        LandmarkSearchSuggestion(
          name: display.trim(),
          subtitle: addr.isNotEmpty
              ? addr
              : (isNashik ? 'Nashik District, Maharashtra' : 'Maharashtra, India'),
          latitude: lat,
          longitude: lng,
          isNashikPriority: isNashik,
        ),
      );
    }
    return out;
  }
}
