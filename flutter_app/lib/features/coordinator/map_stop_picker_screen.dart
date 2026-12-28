import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/domain_models.dart';
import '../../core/services/nashik_landmark_search_service.dart';
import '../../core/services/service_contracts.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import 'route_builder_controller.dart';

/// Interactive map stop picker for `BUS_COORDINATOR` accounts.
/// Supports searching prioritized Nashik City & District landmarks or tapping
/// directly on the map to capture a manual stop for Admin verification.
class MapStopPickerScreen extends StatefulWidget {
  const MapStopPickerScreen({
    super.key,
    required this.existingStops,
    required this.operatorRepository,
    this.searchService,
    this.initialCenter,
    this.schoolLatitude,
    this.schoolLongitude,
    this.tileProvider,
  });

  final List<RouteDraftStop> existingStops;
  final OperatorRepository operatorRepository;
  final NashikLandmarkSearchService? searchService;
  final LatLng? initialCenter;
  final double? schoolLatitude;
  final double? schoolLongitude;
  final TileProvider? tileProvider;

  @override
  State<MapStopPickerScreen> createState() => _MapStopPickerScreenState();
}

enum _MapLayerMode {
  detailedStreets('Streets', 'https://mt1.google.com/vt/lyrs=m&x={x}&y={y}&z={z}'),
  satellite('Satellite', 'https://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}'),
  osm('OSM', 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');

  const _MapLayerMode(this.label, this.urlTemplate);

  final String label;
  final String urlTemplate;
}

class _MapStopPickerScreenState extends State<MapStopPickerScreen> {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _stopNameController = TextEditingController();
  late final NashikLandmarkSearchService _searchService;

  late LatLng _selectedPoint;
  _MapLayerMode _layerMode = _MapLayerMode.detailedStreets;
  String? _selectedLandmarkHint;
  bool _isSearching = false;
  bool _isReverseGeocoding = false;
  bool _showSuggestions = false;
  List<LandmarkSearchSuggestion> _suggestions = const [];
  List<LandmarkSearchSuggestion> _nearbyLandmarks = const [];
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _searchService = widget.searchService ?? NashikLandmarkSearchService();
    _selectedPoint = widget.initialCenter ??
        (widget.existingStops.isNotEmpty
            ? LatLng(widget.existingStops.last.latitude, widget.existingStops.last.longitude)
            : const LatLng(
                NashikLandmarkSearchService.defaultLatitude,
                NashikLandmarkSearchService.defaultLongitude,
              ));
    _suggestions = NashikLandmarkSearchService.curatedLandmarks.take(10).toList(growable: false);
    _nearbyLandmarks = NashikLandmarkSearchService.nearbyCuratedLandmarks(
      latitude: _selectedPoint.latitude,
      longitude: _selectedPoint.longitude,
      limit: 10,
    );
    void _ = _refreshNearbyLandmarks(_selectedPoint.latitude, _selectedPoint.longitude);
  }

  Future<void> _refreshNearbyLandmarks(double lat, double lng) async {
    final items = await _searchService.searchNearby(
      latitude: lat,
      longitude: lng,
      limit: 10,
    );
    if (!mounted) return;
    setState(() {
      _nearbyLandmarks = items;
    });
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    setState(() {
      _showSuggestions = true;
      _isSearching = true;
    });
    _debounce = Timer(const Duration(milliseconds: 260), () async {
      final results = await _searchService.search(value);
      if (!mounted) return;
      setState(() {
        _suggestions = results;
        _isSearching = false;
      });
    });
  }

  void _selectSuggestion(LandmarkSearchSuggestion item) {
    final target = LatLng(item.latitude, item.longitude);
    setState(() {
      _selectedPoint = target;
      _selectedLandmarkHint = item.name;
      _stopNameController.text = item.name;
      _searchController.text = item.name;
      _showSuggestions = false;
      _isReverseGeocoding = false;
    });
    FocusScope.of(context).unfocus();
    try {
      _mapController.move(target, 15.5);
    } catch (_) {
      // Safe no-op in headless widget tests before tile layout.
    }
    void _ = _refreshNearbyLandmarks(target.latitude, target.longitude);
  }

  Future<void> _onMapTapped(TapPosition tapPosition, LatLng point) async {
    setState(() {
      _selectedPoint = point;
      _showSuggestions = false;
      _isReverseGeocoding = true;
    });
    FocusScope.of(context).unfocus();
    void _ = _refreshNearbyLandmarks(point.latitude, point.longitude);

    try {
      var suggestion = await _searchService.nearestPlaceLandmark(
        latitude: point.latitude,
        longitude: point.longitude,
      );
      suggestion ??= await widget.operatorRepository.suggestLandmark(
        latitude: point.latitude,
        longitude: point.longitude,
      );
      if (!mounted) return;
      setState(() {
        _isReverseGeocoding = false;
        if (suggestion != null && suggestion.trim().isNotEmpty) {
          _selectedLandmarkHint = suggestion.trim();
          _stopNameController.text = suggestion.trim();
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isReverseGeocoding = false);
      }
    }
  }

  void _confirmSelection() {
    final cleanName = _stopNameController.text.trim();
    if (cleanName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Search a Nashik landmark or enter a stop name before adding.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    Navigator.of(context).pop(
      PendingStopCapture(
        latitude: _selectedPoint.latitude,
        longitude: _selectedPoint.longitude,
        accuracyMeters: 0.0,
        suggestedName: _selectedLandmarkHint ?? cleanName,
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _stopNameController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final existingLatLngs = widget.existingStops
        .map((s) => LatLng(s.latitude, s.longitude))
        .toList(growable: false);
    final nearbyLandmarks = _nearbyLandmarks.isNotEmpty
        ? _nearbyLandmarks
        : NashikLandmarkSearchService.nearbyCuratedLandmarks(
            latitude: _selectedPoint.latitude,
            longitude: _selectedPoint.longitude,
            limit: 10,
          );

    final collegeCoords = resolveCollegeCoordinates(
      schoolLatitude: widget.schoolLatitude,
      schoolLongitude: widget.schoolLongitude,
      stops: widget.existingStops.map(
        (s) => (name: s.name, latitude: s.latitude, longitude: s.longitude),
      ),
    );
    return Scaffold(
      backgroundColor: YbColors.surfaceWarm,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: YbColors.inkPrimary,
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Select Stop on Map',
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
            ),
            Text(
              'Search Nashik landmarks or tap any spot on the map',
              style: TextStyle(fontSize: 11.5, color: YbColors.inkMuted),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: PopupMenuButton<_MapLayerMode>(
              tooltip: 'Switch Map Style',
              initialValue: _layerMode,
              onSelected: (mode) => setState(() => _layerMode = mode),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: YbColors.brand50,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: YbColors.brand300),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.layers_outlined, size: 15, color: YbColors.brand700),
                    const SizedBox(width: 4),
                    Text(
                      _layerMode.label,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: YbColors.inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              itemBuilder: (_) => _MapLayerMode.values
                  .map(
                    (mode) => PopupMenuItem<_MapLayerMode>(
                      value: mode,
                      child: Text(mode.label),
                    ),
                  )
                  .toList(growable: false),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _selectedPoint,
                    initialZoom: 14.2,
                    onTap: _onMapTapped,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: _layerMode.urlTemplate,
                      userAgentPackageName: 'com.yellowbird.app',
                      tileProvider: widget.tileProvider,
                    ),
                    if (existingLatLngs.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: existingLatLngs,
                            color: YbColors.brand600.withValues(alpha: 0.75),
                            strokeWidth: 4.0,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        for (final spot in nearbyLandmarks)
                          Marker(
                            point: LatLng(spot.latitude, spot.longitude),
                            width: 110,
                            height: 30,
                            child: GestureDetector(
                              onTap: () => _selectSuggestion(spot),
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.94),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: YbColors.brand400),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.14),
                                        blurRadius: 4,
                                      ),
                                    ],
                                  ),
                                  child: Text(
                                    spot.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: YbColors.inkPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        for (var i = 0; i < widget.existingStops.length; i++)
                          Marker(
                            point: LatLng(
                              widget.existingStops[i].latitude,
                              widget.existingStops[i].longitude,
                            ),
                            width: 30,
                            height: 30,
                            child: Container(
                              decoration: BoxDecoration(
                                color: YbColors.inkPrimary,
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 2),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '${i + 1}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        Marker(
                          point: LatLng(collegeCoords.latitude, collegeCoords.longitude),
                          width: 42,
                          height: 42,
                          child: GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedPoint = LatLng(
                                  collegeCoords.latitude,
                                  collegeCoords.longitude,
                                );
                                _selectedLandmarkHint = 'Sapkal Knowledge Hub Campus';
                                if (_stopNameController.text.trim().isEmpty) {
                                  _stopNameController.text = 'College Campus';
                                }
                              });
                            },
                            child: const YbCollegeLogoMarker(
                              key: ValueKey<String>('coordinator_college_logo_marker'),
                              size: 40,
                            ),
                          ),
                        ),
                        Marker(
                          point: _selectedPoint,
                          width: 44,
                          height: 44,
                          alignment: Alignment.topCenter,
                          child: const Icon(
                            Icons.location_on_rounded,
                            key: ValueKey<String>('selected_manual_pin'),
                            size: 42,
                            color: YbColors.brand700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  right: 12,
                  child: Column(
                    children: [
                      Material(
                        elevation: 4,
                        borderRadius: BorderRadius.circular(14),
                        color: Colors.white,
                        child: TextField(
                          key: const ValueKey<String>('map_stop_search_input'),
                          controller: _searchController,
                          onTap: () => setState(() => _showSuggestions = true),
                          onChanged: _onSearchChanged,
                          decoration: InputDecoration(
                            hintText: 'Search Nashik city / district landmark or stop...',
                            prefixIcon: const Icon(Icons.search_rounded, color: YbColors.brand700),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_isSearching)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 8),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    ),
                                  ),
                                if (_searchController.text.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                    onPressed: () {
                                      _searchController.clear();
                                      _onSearchChanged('');
                                    },
                                  ),
                              ],
                            ),
                            border: InputBorder.none,
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                          ),
                        ),
                      ),
                      if (_showSuggestions && _suggestions.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          constraints: const BoxConstraints(maxHeight: 240),
                          child: Material(
                            elevation: 6,
                            color: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: YbColors.borderWarm),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListView.separated(
                              shrinkWrap: true,
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              itemCount: _suggestions.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1, color: YbColors.borderWarm),
                              itemBuilder: (context, idx) {
                                final item = _suggestions[idx];
                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    Icons.place_outlined,
                                    color: item.isNashikPriority
                                        ? YbColors.brand700
                                        : YbColors.inkMuted,
                                  ),
                                  title: Text(
                                    item.name,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: YbColors.inkPrimary,
                                    ),
                                  ),
                                  subtitle: Text(
                                    item.subtitle,
                                    style: const TextStyle(fontSize: 11.5, color: YbColors.inkMuted),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: item.isNashikPriority
                                      ? const YbStatusPill(label: 'Nashik', tone: YbBadgeTone.gold)
                                      : null,
                                  onTap: () => _selectSuggestion(item),
                                );
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: YbColors.borderWarm)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.my_location_rounded, size: 15, color: YbColors.brand700),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Pin: ${_selectedPoint.latitude.toStringAsFixed(5)}, ${_selectedPoint.longitude.toStringAsFixed(5)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            color: YbColors.inkMuted,
                          ),
                        ),
                      ),
                      if (_isReverseGeocoding)
                        const Text(
                          'Finding landmark...',
                          style: TextStyle(fontSize: 11.5, color: YbColors.brand700),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey<String>('manual_stop_name_input'),
                    controller: _stopNameController,
                    maxLength: 255,
                    decoration: InputDecoration(
                      labelText: 'Manual Stop Name',
                      hintText: 'e.g. Bardan Phata, CBS Nashik, Sinnar Stand',
                      counterText: '',
                      filled: true,
                      fillColor: YbColors.surfaceWarm,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
                        borderSide: const BorderSide(color: YbColors.borderWarm),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  YbPrimaryButton(
                    key: const ValueKey<String>('confirm_manual_stop_btn'),
                    label: 'Add Stop to Route',
                    icon: Icons.add_location_alt_outlined,
                    onPressed: _confirmSelection,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
