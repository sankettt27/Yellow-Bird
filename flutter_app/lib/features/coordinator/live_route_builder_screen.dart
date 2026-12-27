import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import 'map_stop_picker_screen.dart';
import 'route_builder_controller.dart';

enum _RouteBuilderPanel { details, capture, review }

/// Native Flutter Live Route Builder for `BUS_COORDINATOR` accounts (§6, §7).
/// Organizes route details, GPS/manual stop capture, and stop-sequence review
/// across one shared [RouteBuilderController].
class LiveRouteBuilderScreen extends StatefulWidget {
  const LiveRouteBuilderScreen({super.key, required this.controller});

  final RouteBuilderController controller;

  @override
  State<LiveRouteBuilderScreen> createState() => _LiveRouteBuilderScreenState();
}

class _LiveRouteBuilderScreenState extends State<LiveRouteBuilderScreen> {
  final TextEditingController _routeNameController = TextEditingController();
  final TextEditingController _editNameController = TextEditingController();
  _RouteBuilderPanel _panel = _RouteBuilderPanel.details;
  bool _showingPrompt = false;

  RouteBuilderController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _routeNameController.text = _controller.routeName;
    _editNameController.text = _controller.editingRouteName;
    _controller.addListener(_onControllerChanged);
    void _ = _controller.loadDraft();
    void _ = _controller.loadApprovedRoutes();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_routeNameController.text != _controller.routeName) {
      _routeNameController.value = TextEditingValue(
        text: _controller.routeName,
        selection: TextSelection.collapsed(offset: _controller.routeName.length),
      );
    }
    if (_editNameController.text != _controller.editingRouteName) {
      _editNameController.value = TextEditingValue(
        text: _controller.editingRouteName,
        selection: TextSelection.collapsed(offset: _controller.editingRouteName.length),
      );
    }

    final pending = _controller.pendingCapture;
    if (pending != null && !_showingPrompt) {
      _showingPrompt = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          void _ = _openStopNameDialog(pending);
        } else {
          _showingPrompt = false;
        }
      });
    }
  }

  Future<void> _openStopNameDialog(PendingStopCapture pending) async {
    try {
      final savedName = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _StopNameDialog(pending: pending),
      );
      if (savedName != null && savedName.isNotEmpty) {
        _controller.confirmPendingStop(savedName);
      } else {
        _controller.cancelPendingStop();
      }
    } finally {
      _showingPrompt = false;
    }
  }

  Future<void> _editExistingStopName(RouteDraftStop stop) async {
    final savedName = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _StopNameDialog(
        pending: PendingStopCapture(
          latitude: stop.latitude,
          longitude: stop.longitude,
          accuracyMeters: 0,
          suggestedName: stop.name,
        ),
        isEditingExisting: true,
      ),
    );
    if (savedName != null && savedName.isNotEmpty) {
      if (_controller.isEditMode) {
        _controller.editEditingStopName(stop.localId, savedName);
      } else {
        _controller.editStopName(stop.localId, savedName);
      }
    }
  }

  Future<void> _openMapStopPicker() async {
    final picked = await Navigator.of(context).push<PendingStopCapture>(
      MaterialPageRoute<PendingStopCapture>(
        builder: (_) => MapStopPickerScreen(
          existingStops: _controller.isEditMode ? _controller.editingStops : _controller.stops,
          operatorRepository: _controller.operatorRepository,
        ),
      ),
    );
    if (!mounted || picked == null) return;
    _controller.addManualStop(
      name: picked.suggestedName,
      latitude: picked.latitude,
      longitude: picked.longitude,
      suggestedLandmark: picked.suggestedName,
    );
  }

  Future<void> _handleSaveEditedRoute() async {
    final messenger = ScaffoldMessenger.of(context);
    final success = await _controller.saveEditedRoute();
    if (!mounted) return;
    if (success) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Route "${_controller.editingRouteName.trim()}" updated live for drivers and students.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else if (_controller.errorMessage != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(_controller.errorMessage!),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleSubmit() async {
    final messenger = ScaffoldMessenger.of(context);
    final success = await _controller.submitRoute();
    if (!mounted) return;
    if (success) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Route sent to the school admin for review.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else if (_controller.errorMessage != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(_controller.errorMessage!),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _routeNameController.dispose();
    _editNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final stops = _controller.stops;
        final receipt = _controller.lastReceipt;
        final isEditMode = _controller.isEditMode;

        return Scaffold(
          backgroundColor: YbColors.studioSurface,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: YbColors.studioSurface,
            foregroundColor: YbColors.studioInk,
            elevation: 0,
            scrolledUnderElevation: 0,
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(height: 1, color: YbColors.studioLine),
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isEditMode ? 'Edit Approved Route' : 'Live Route Builder',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                Text(
                  isEditMode
                      ? 'Bus ${_controller.bus.busNumber} • Direct update (no Admin approval)'
                      : 'Bus ${_controller.bus.busNumber} • Capture while parked',
                  style: const TextStyle(fontSize: 11.5, color: YbColors.studioSub),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: YbSpacing.screenPadding,
              children: [
                if (!isEditMode) ...[
                  YbSegmentedFilter<_RouteBuilderPanel>(
                    selected: _panel,
                    onChanged: (next) => setState(() => _panel = next),
                    options: const [
                      YbSegmentOption(value: _RouteBuilderPanel.details, label: 'Details'),
                      YbSegmentOption(value: _RouteBuilderPanel.capture, label: 'Stops'),
                      YbSegmentOption(value: _RouteBuilderPanel.review, label: 'Review'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  YbSecondaryButton(
                    key: const ValueKey<String>('edit_route_mode_btn'),
                    label: 'Edit Route',
                    icon: Icons.edit_road_rounded,
                    onPressed: (_controller.isCapturing || _controller.isSubmitting)
                        ? null
                        : () {
                            void _ = _controller.openEditRouteMode();
                          },
                  ),
                  const SizedBox(height: 14),
                  if (receipt != null) ...[
                    YbTrackingStatusBanner(
                      message:
                          'Submitted "${receipt.routeName}" (${receipt.stopCount} stops). Pending Admin approval before daily trips.',
                      icon: Icons.verified_outlined,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_controller.errorMessage != null) ...[
                    YbTrackingStatusBanner(
                      message: _controller.errorMessage!,
                      isWarning: true,
                      icon: Icons.error_outline_rounded,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_panel == _RouteBuilderPanel.details) _buildDetailsPanel(),
                  if (_panel == _RouteBuilderPanel.capture) _buildCapturePanel(stops),
                  if (_panel == _RouteBuilderPanel.review) _buildReviewPanel(stops),
                ] else ...[
                  _buildEditApprovedRoutePanel(),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEditApprovedRoutePanel() {
    final approvedRoutes = _controller.approvedRoutes;
    final selectedRoute = _controller.editingRoute;
    final editingStops = _controller.editingStops;
    final busy = _controller.isCapturing || _controller.isSavingEdit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: InkWell(
            key: const ValueKey<String>('back_to_new_route_btn'),
            onTap: busy ? null : _controller.exitEditRouteMode,
            borderRadius: BorderRadius.circular(8),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 6, horizontal: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.chevron_left_rounded, size: 22, color: YbColors.studioLiveText),
                  SizedBox(width: 2),
                  Text(
                    'Back to Live Route Builder',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: YbColors.studioLiveText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        const YbTrackingStatusBanner(
          message:
              'Admin approved at creation. Shift stops and save — live updates apply immediately.',
          icon: Icons.verified_outlined,
        ),
        const SizedBox(height: 12),
        if (_controller.editSuccessMessage != null) ...[
          YbTrackingStatusBanner(
            message: _controller.editSuccessMessage!,
            icon: Icons.check_circle_outline_rounded,
          ),
          const SizedBox(height: 12),
        ],
        if (_controller.errorMessage != null) ...[
          YbTrackingStatusBanner(
            message: _controller.errorMessage!,
            isWarning: true,
            icon: Icons.error_outline_rounded,
          ),
          const SizedBox(height: 12),
        ],
        if (_controller.isLoadingApprovedRoutes && approvedRoutes.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (approvedRoutes.isEmpty || selectedRoute == null)
          const YbStateView(
            kind: YbViewStateKind.empty,
            title: 'No approved routes found',
            message:
                'Submit a new route for first-time Admin approval first. Once approved, you can edit and reorder stops here directly.',
          )
        else ...[
          if (approvedRoutes.length > 1) ...[
            const Text(
              'Select route to edit',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: YbColors.studioInk,
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const ValueKey<String>('approved_route_selector'),
              initialValue: selectedRoute.id,
              isExpanded: true,
              decoration: InputDecoration(
                filled: true,
                fillColor: YbColors.studioField,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13),
                  borderSide: const BorderSide(color: YbColors.studioLine),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              ),
              items: [
                for (final route in approvedRoutes)
                  DropdownMenuItem<String>(
                    value: route.id,
                    child: Text(
                      '${route.name} (${route.stops.length} stops • v${route.version})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (routeId) {
                      if (routeId == null) return;
                      for (final route in approvedRoutes) {
                        if (route.id == routeId) {
                          _controller.selectRouteForEdit(route);
                          break;
                        }
                      }
                    },
            ),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Route name',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: YbColors.studioInk,
                  ),
                ),
              ),
              YbStatusPill(
                label: 'APPROVED • v${selectedRoute.version}',
                tone: YbBadgeTone.success,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: YbColors.studioField,
              borderRadius: BorderRadius.circular(13),
            ),
            child: TextField(
              key: const ValueKey<String>('edit_route_name_input'),
              controller: _editNameController,
              maxLength: 255,
              enabled: !busy,
              decoration: const InputDecoration(
                hintText: 'Route name',
                counterText: '',
                prefixIcon: Icon(Icons.edit_road_rounded, color: YbColors.studioInk, size: 20),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              ),
              onChanged: _controller.setEditingRouteName,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Stops (${editingStops.length})',
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: YbColors.studioInk,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Tap arrows to reorder or tap a stop to rename.',
            style: TextStyle(fontSize: 12.5, color: YbColors.studioSub),
          ),
          const SizedBox(height: 10),
          Column(
            children: [
              for (var index = 0; index < editingStops.length; index++)
                _ReviewStopRow(
                  index: index,
                  totalCount: editingStops.length,
                  stop: editingStops[index],
                  busy: busy,
                  allowRemove: editingStops.length > 1,
                  onEditTap: () => _editExistingStopName(editingStops[index]),
                  onMoveUp: () => _controller.moveEditingStop(index, -1),
                  onMoveDown: () => _controller.moveEditingStop(index, 1),
                  onRemove: () => _controller.removeEditingStop(editingStops[index].localId),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: YbSecondaryButton(
                  label: _controller.isCapturing ? 'GPS...' : 'Add GPS Stop',
                  icon: Icons.gps_fixed_rounded,
                  onPressed: busy ? null : _controller.dropStopHere,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: YbSecondaryButton(
                  label: 'Pick on Map',
                  icon: Icons.map_outlined,
                  onPressed: busy ? null : _openMapStopPicker,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          YbPrimaryButton(
            key: const ValueKey<String>('save_edited_route_btn'),
            label: 'Save Route Changes',
            icon: Icons.check_circle_outline_rounded,
            isLoading: _controller.isSavingEdit,
            onPressed: _controller.canSaveRouteEdit ? _handleSaveEditedRoute : null,
          ),
          const SizedBox(height: 8),
          const Text(
            'Updates go live immediately for drivers and students.',
            style: TextStyle(fontSize: 12.5, color: YbColors.studioSub),
          ),
        ],
      ],
    );
  }

  Widget _buildDetailsPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Official route name',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: YbColors.studioField,
            borderRadius: BorderRadius.circular(13),
          ),
          child: TextField(
            controller: _routeNameController,
            maxLength: 255,
            decoration: const InputDecoration(
              hintText: 'Enter official route name',
              counterText: '',
              prefixIcon: Icon(Icons.edit_road_rounded, color: YbColors.studioInk, size: 20),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            ),
            onChanged: _controller.setRouteName,
          ),
        ),
        const SizedBox(height: 12),
        const YbTrackingStatusBanner(
          message: 'Shown to drivers, students, and Admin.',
          icon: Icons.info_outline_rounded,
        ),
        const SizedBox(height: 14),
        YbPrimaryButton(
          label: 'Continue to stops',
          trailingIcon: Icons.arrow_forward_rounded,
          onPressed: () => setState(() => _panel = _RouteBuilderPanel.capture),
        ),
      ],
    );
  }

  Widget _buildCapturePanel(List<RouteDraftStop> stops) {
    final busy = _controller.isCapturing || _controller.isSubmitting;
    final recentStart = stops.length > 2 ? stops.length - 2 : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const YbTrackingStatusBanner(
          message: 'Capture GPS stops while parked.',
          icon: Icons.gps_fixed_rounded,
        ),
        const SizedBox(height: 14),
        YbPrimaryButton(
          label: _controller.isCapturing ? 'Acquiring GPS...' : 'Drop Stop Here',
          icon: Icons.gps_fixed_rounded,
          isLoading: _controller.isCapturing,
          onPressed: busy ? null : _controller.dropStopHere,
        ),
        const SizedBox(height: 10),
        YbSecondaryButton(
          key: const ValueKey<String>('select_stop_on_map_btn'),
          label: 'Select Stop on Map / Search Nashik',
          icon: Icons.map_outlined,
          onPressed: busy ? null : _openMapStopPicker,
        ),
        const SizedBox(height: 20),
        Text(
          'Captured stops · ${stops.length}',
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 6),
        if (stops.isEmpty)
          const YbStateView(
            kind: YbViewStateKind.empty,
            title: 'No stops dropped yet.',
            message: 'Capture pickup stops along the route using Drop Stop Here.',
          )
        else ...[
          for (var i = recentStart; i < stops.length; i++)
            YbDestinationRow(
              title: stops[i].name,
              subtitle:
                  'Stop ${i + 1} • ${stops[i].latitude.toStringAsFixed(5)}, ${stops[i].longitude.toStringAsFixed(5)}',
              icon: Icons.location_on_outlined,
              showDivider: i < stops.length - 1,
              onTap: busy ? null : () => _editExistingStopName(stops[i]),
            ),
        ],
        const SizedBox(height: 14),
        YbPrimaryButton(
          label: 'Review all stops',
          trailingIcon: Icons.arrow_forward_rounded,
          onPressed: () => setState(() => _panel = _RouteBuilderPanel.review),
        ),
      ],
    );
  }

  Widget _buildReviewPanel(List<RouteDraftStop> stops) {
    final routeTitle =
        _controller.routeName.trim().isEmpty ? 'Route name required' : _controller.routeName.trim();
    final busy = _controller.isCapturing || _controller.isSubmitting;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Dropped Stops (${stops.length})',
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '$routeTitle • ${stops.length} stops',
          style: const TextStyle(fontSize: 13, color: YbColors.studioSub),
        ),
        const SizedBox(height: 10),
        if (stops.isEmpty)
          const YbTrackingStatusBanner(
            message: 'No stops dropped yet. Add a stop in Stops before submitting.',
            isWarning: true,
            icon: Icons.location_off_outlined,
          )
        else
          Column(
            children: [
              for (var index = 0; index < stops.length; index++)
                _ReviewStopRow(
                  index: index,
                  totalCount: stops.length,
                  stop: stops[index],
                  busy: busy,
                  onEditTap: () => _editExistingStopName(stops[index]),
                  onMoveUp: () => _controller.moveStop(index, -1),
                  onMoveDown: () => _controller.moveStop(index, 1),
                  onRemove: () => _controller.removeStop(stops[index].localId),
                ),
            ],
          ),
        const SizedBox(height: 16),
        if (stops.isNotEmpty) ...[
          YbPrimaryButton(
            label: 'Submit Route (${stops.length} stops)',
            icon: Icons.check_circle_outline_rounded,
            isLoading: _controller.isSubmitting,
            onPressed: _controller.canSubmit ? _handleSubmit : null,
          ),
          const SizedBox(height: 8),
          const Text(
            'Requires Admin approval once before daily use.',
            style: TextStyle(fontSize: 12.5, color: YbColors.studioSub),
          ),
        ],
      ],
    );
  }
}

class _ReviewStopRow extends StatelessWidget {
  const _ReviewStopRow({
    required this.index,
    required this.totalCount,
    required this.stop,
    required this.busy,
    this.allowRemove = true,
    required this.onEditTap,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  final int index;
  final int totalCount;
  final RouteDraftStop stop;
  final bool busy;
  final bool allowRemove;
  final VoidCallback onEditTap;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final compactControls = textScale > 1.3 || MediaQuery.sizeOf(context).width < 350;

    final actionIcons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Move up',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: !busy && index > 0 ? onMoveUp : null,
          icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 22),
        ),
        IconButton(
          tooltip: 'Move down',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: !busy && index < totalCount - 1 ? onMoveDown : null,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
        ),
        IconButton(
          tooltip: 'Remove stop',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: !busy && allowRemove ? onRemove : null,
          icon: Icon(
            Icons.close_rounded,
            color: !busy && allowRemove ? YbColors.studioDangerText : YbColors.studioSub,
            size: 20,
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: YbColors.studioLine)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: YbColors.studioSub,
                  ),
                ),
              ),
              Expanded(
                child: InkWell(
                  onTap: busy ? null : onEditTap,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          stop.name,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: YbColors.studioInk,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${stop.latitude.toStringAsFixed(5)}, ${stop.longitude.toStringAsFixed(5)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                            color: YbColors.studioSub,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!compactControls) actionIcons,
            ],
          ),
          if (compactControls) Align(alignment: Alignment.centerRight, child: actionIcons),
        ],
      ),
    );
  }
}

class _StopNameDialog extends StatefulWidget {
  const _StopNameDialog({
    required this.pending,
    this.isEditingExisting = false,
  });

  final PendingStopCapture pending;
  final bool isEditingExisting;

  @override
  State<_StopNameDialog> createState() => _StopNameDialogState();
}

class _StopNameDialogState extends State<_StopNameDialog> {
  late final TextEditingController _nameController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.pending.suggestedName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canSave = _nameController.text.trim().isNotEmpty;
    final pending = widget.pending;
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(
        widget.isEditingExisting ? 'Edit Stop Name' : 'Name this Stop',
        style: const TextStyle(fontWeight: FontWeight.w800, color: YbColors.studioInk),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Review the landmark suggestion or type an official stop name.',
              style: TextStyle(fontSize: 13, color: YbColors.studioSub),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: YbColors.studioField,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${pending.latitude.toStringAsFixed(5)}, ${pending.longitude.toStringAsFixed(5)}'
                '${pending.accuracyMeters > 0 ? ' • ±${pending.accuracyMeters.round()} m' : ''}',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                  color: YbColors.studioInk,
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameController,
              autofocus: true,
              maxLength: 255,
              decoration: InputDecoration(
                labelText: 'Stop Name',
                counterText: '',
                filled: true,
                fillColor: YbColors.studioField,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13),
                  borderSide: const BorderSide(color: YbColors.studioLine),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel', style: TextStyle(color: YbColors.studioSub)),
        ),
        TextButton(
          onPressed: canSave ? () => Navigator.of(context).pop(_nameController.text.trim()) : null,
          child: const Text(
            'Save Stop',
            style: TextStyle(
              color: YbColors.studioInk,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}
