import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_constants.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';

/// Shared About YellowBird page accessible from Profile across all mobile roles.
/// Reads the installed Android package `versionName` dynamically so every new build
/// automatically displays its latest version without manual copy edits.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  static const MethodChannel _appInfoChannel = MethodChannel('com.yellowbird.app/app_info');

  static Future<String> resolveInstalledVersion() async {
    try {
      final raw = await _appInfoChannel.invokeMapMethod<Object?, Object?>('getAppVersion');
      final versionName = (raw?['versionName'] as String?)?.trim() ?? '';
      if (versionName.isNotEmpty) {
        return versionName;
      }
    } catch (_) {
      // Fallback for non-Android / unit test harnesses.
    }
    return AppConstants.appVersion;
  }

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _version = AppConstants.appVersion;

  @override
  void initState() {
    super.initState();
    void _ = _loadVersion();
  }

  Future<void> _loadVersion() async {
    final resolved = await AboutScreen.resolveInstalledVersion();
    if (mounted && resolved != _version) {
      setState(() => _version = resolved);
    }
  }

  Future<void> _openSupportEmail(String email) async {
    var opened = false;
    try {
      final res = await AboutScreen._appInfoChannel.invokeMethod<bool>(
        'openMailto',
        {'email': email},
      );
      opened = res == true;
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: email));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Copied $email to clipboard.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: YbColors.studioSurface,
      appBar: AppBar(
        backgroundColor: YbColors.studioSurface,
        foregroundColor: YbColors.studioInk,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: YbColors.studioLine),
        ),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'About SKH Transit',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
                color: YbColors.studioInk,
              ),
            ),
            Text(
              'Sapkal Knowledge Hub – College of Engineering',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: YbColors.studioSub,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: YbSpacing.screenPadding,
          children: [
            _buildBrandHeaderCard(),
            const SizedBox(height: 22),
            _buildOverviewSection(),
            const SizedBox(height: 24),
            _buildDevelopersSection(),
            const SizedBox(height: 24),
            _buildGuidanceSection(),
            const SizedBox(height: 24),
            _buildHelpAndSupportSection(),
            const SizedBox(height: 24),
            _buildCopyrightSection(),
            const SizedBox(height: 28),
            _buildFooterLockup(),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildBrandHeaderCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: YbColors.studioInk,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: YbColors.brand400,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Image.asset(
                  'assets/images/bus-icon.png',
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.directions_bus_rounded,
                    color: YbColors.studioInk,
                    size: 24,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'POWERED BY YELLOWBIRD',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.45,
                        color: YbColors.brand400,
                      ),
                    ),
                    const SizedBox(height: 4),
                    YbStatusPill(
                      label: 'Version $_version',
                      tone: YbBadgeTone.gold,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Smart School & College Transportation Management System',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              height: 1.22,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Powered by YellowBird',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFFD5E3DF),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Platform Overview',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'SKH Transit is an intelligent transportation management and real-time bus tracking platform designed to make educational transportation safer, smarter and more transparent.',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w400,
            height: 1.55,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'It connects students, staff, drivers, bus coordinators and administrators through a unified digital ecosystem, enabling real-time GPS tracking, intelligent route management, live trip monitoring and seamless communication.',
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w400,
            height: 1.55,
            color: YbColors.studioSub,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: YbColors.studioHintBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: YbColors.studioLine),
          ),
          child: const Text(
            'Our mission is to transform everyday transportation through innovation, reliability and technology.',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.45,
              color: YbColors.studioHintText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDevelopersSection() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Designed & Developed By',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: YbColors.studioInk,
          ),
        ),
        SizedBox(height: 10),
        _CreditRow(
          icon: Icons.person_outline_rounded,
          primary: 'Sanket D. Zinjurke',
          secondary: 'Developer',
        ),
        _CreditRow(
          icon: Icons.person_outline_rounded,
          primary: 'Vinod S. Wagh',
          secondary: 'Developer',
        ),
        _CreditRow(
          icon: Icons.school_outlined,
          primary: 'Bachelor of Engineering (B.E.)',
          secondary: 'Artificial Intelligence & Data Science (AI & DS)',
        ),
        _CreditRow(
          icon: Icons.calendar_today_outlined,
          primary: 'Academic Year 2026–27',
          secondary: 'Sapkal Knowledge Hub – College of Engineering',
          showDivider: false,
        ),
      ],
    );
  }

  Widget _buildGuidanceSection() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Under the Guidance of',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: YbColors.studioInk,
          ),
        ),
        SizedBox(height: 10),
        _CreditRow(
          icon: Icons.workspace_premium_outlined,
          primary: 'Prof. Seema R. Baji',
          secondary: 'Project Guide (Head of Dept. AI & Data Science)',
        ),
        _CreditRow(
          icon: Icons.supervisor_account_outlined,
          primary: 'Prof. Ramesh K. Admane',
          secondary: 'Project Co-ordinator',
          showDivider: false,
        ),
      ],
    );
  }

  Widget _buildHelpAndSupportSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Help & Support',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'For GitHub repository access, source code enquiries, technical assistance, queries, feedback or suggestions, please feel free to reach out to us.',
          style: TextStyle(
            fontSize: 14,
            height: 1.5,
            color: YbColors.studioSub,
          ),
        ),
        const SizedBox(height: 8),
        YbDestinationRow(
          title: 'Sanketzinjurke83@gmail.com',
          subtitle: 'Tap to send email or copy address',
          icon: Icons.mail_outline_rounded,
          onTap: () => _openSupportEmail('Sanketzinjurke83@gmail.com'),
        ),
        YbDestinationRow(
          title: 'waghv4339@gmail.com',
          subtitle: 'Tap to send email or copy address',
          icon: Icons.mail_outline_rounded,
          showDivider: false,
          onTap: () => _openSupportEmail('waghv4339@gmail.com'),
        ),
      ],
    );
  }

  Widget _buildCopyrightSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Copyright & Licensing',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: YbColors.studioField,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: YbColors.studioLine),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '© 2026 YellowBird. All Rights Reserved.',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: YbColors.studioInk,
                ),
              ),
              SizedBox(height: 6),
              Text(
                'This application, including its design, source code, branding and associated intellectual property, is protected under applicable copyright laws. Unauthorized reproduction, modification, distribution or commercial use is strictly prohibited, except as permitted by applicable law or licence.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: YbColors.studioSub,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFooterLockup() {
    return Column(
      children: [
        const Divider(height: 1, color: YbColors.studioLine),
        const SizedBox(height: 20),
        const Text(
          'SKH Transit',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Connecting People. Simplifying Journeys.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: YbColors.studioSub,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Version $_version',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Powered by YellowBird',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: YbColors.studioSub,
          ),
        ),
      ],
    );
  }
}

class _CreditRow extends StatelessWidget {
  const _CreditRow({
    required this.icon,
    required this.primary,
    required this.secondary,
    this.showDivider = true,
  });

  final IconData icon;
  final String primary;
  final String secondary;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: showDivider
            ? const Border(bottom: BorderSide(color: YbColors.studioLine))
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: YbColors.studioTile,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: YbColors.studioInk),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  primary,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: YbColors.studioInk,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  secondary,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: YbColors.studioSub,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
