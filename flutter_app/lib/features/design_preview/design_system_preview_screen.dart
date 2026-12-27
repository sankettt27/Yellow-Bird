import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';

/// Phase 2 Design System & Architecture Verification Surface.
/// Exercises reusable YellowBird Material 3 components, state views, badges,
/// and shell navigation prior to Phase 3 (preserved Splash & Login integration).
class DesignSystemPreviewScreen extends StatefulWidget {
  const DesignSystemPreviewScreen({super.key});

  @override
  State<DesignSystemPreviewScreen> createState() => _DesignSystemPreviewScreenState();
}

class _DesignSystemPreviewScreenState extends State<DesignSystemPreviewScreen> {
  int _tabIndex = 0;
  final TextEditingController _searchController = TextEditingController();
  YbViewStateKind _activeStateKind = YbViewStateKind.loading;

  static const _previewUser = AppUser(
    id: 'preview-user',
    email: 'coordinator@sapkal.edu.in',
    fullName: 'Sapkal Operator',
    role: UserRole.busCoordinator,
  );

  static const _destinations = [
    YbNavDestination(label: 'Components', icon: Icons.palette_outlined),
    YbNavDestination(label: 'Badges', icon: Icons.route_outlined),
    YbNavDestination(label: 'States', icon: Icons.layers_outlined),
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const YbAppBar(
        workspaceTitle: 'Design system preview',
        user: _previewUser,
      ),
      body: SafeArea(
        child: ListView(
          padding: YbSpacing.screenPadding,
          children: [
            if (_tabIndex == 0) _buildComponentsTab(),
            if (_tabIndex == 1) _buildBadgesTab(),
            if (_tabIndex == 2) _buildStatesTab(),
          ],
        ),
      ),
      bottomNavigationBar: YbBottomNavBar(
        destinations: _destinations,
        currentIndex: _tabIndex,
        onSelect: (index) => setState(() => _tabIndex = index),
      ),
    );
  }

  Widget _buildComponentsTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const YbSectionHeader(
          title: 'SKH Transit UI Tokens',
          subtitle: 'Sapkal Knowledge Hub · Phase 2 verification',
        ),
        const SizedBox(height: YbSpacing.md),
        YbSearchField(
          controller: _searchController,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: YbSpacing.md),
        const YbCard(
          child: Column(
            children: [
              YbInfoRow(label: 'Campus', value: 'Sapkal Knowledge Hub', icon: Icons.school_outlined),
              YbInfoRow(label: 'Primary Surface', value: '#FFF9ED', icon: Icons.color_lens_outlined),
              YbInfoRow(label: 'Accent Gold', value: '#F7C948', icon: Icons.circle, showDivider: false),
            ],
          ),
        ),
        const SizedBox(height: YbSpacing.lg),
        YbPrimaryButton(label: 'Primary Action', icon: Icons.play_arrow_rounded, onPressed: () {}),
        const SizedBox(height: YbSpacing.sm),
        YbSecondaryButton(label: 'Secondary Action', icon: Icons.map_outlined, onPressed: () {}),
        const SizedBox(height: YbSpacing.sm),
        YbDestructiveButton(label: 'End Active Trip', icon: Icons.stop_rounded, onPressed: () {}),
      ],
    );
  }

  Widget _buildBadgesTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const YbSectionHeader(title: 'Directions & Telemetry', subtitle: 'Shared operator and rider pills'),
        const SizedBox(height: YbSpacing.md),
        const YbCard(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              YbDirectionBadge(direction: TripDirection.homeToCollege),
              YbDirectionBadge(direction: TripDirection.collegeToHome),
              YbTelemetryBadge(health: TelemetryHealth.live),
              YbTelemetryBadge(health: TelemetryHealth.gpsLost),
              YbTelemetryBadge(health: TelemetryHealth.offline),
              YbTelemetryBadge(health: TelemetryHealth.interrupted),
              YbTelemetryBadge(health: TelemetryHealth.ended),
            ],
          ),
        ),
        const SizedBox(height: YbSpacing.lg),
        const YbSectionHeader(title: 'Stop Timeline Statuses'),
        const SizedBox(height: YbSpacing.md),
        YbCard(
          backgroundColor: YbColors.surfaceCreamElevated,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: StopStatus.values.map((s) => YbStopStatusBadge(status: s)).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildStatesTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const YbSectionHeader(title: 'Reusable State Views', subtitle: 'Loading, Empty, Error & Offline'),
        const SizedBox(height: YbSpacing.md),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: YbViewStateKind.values.map((kind) {
            return ChoiceChip(
              label: Text(kind.name.toUpperCase()),
              selected: _activeStateKind == kind,
              onSelected: (_) => setState(() => _activeStateKind = kind),
            );
          }).toList(),
        ),
        const SizedBox(height: YbSpacing.lg),
        YbStateView(
          kind: _activeStateKind,
          title: 'State: ${_activeStateKind.name}',
          message: 'Consistent ${_activeStateKind.name} presentation across SKH Transit portals.',
          actionLabel: _activeStateKind == YbViewStateKind.error ? 'Retry' : null,
          onAction: _activeStateKind == YbViewStateKind.error ? () {} : null,
        ),
      ],
    );
  }
}
