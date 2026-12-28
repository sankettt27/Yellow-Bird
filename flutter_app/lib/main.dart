import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart';

import 'core/models/domain_models.dart';
import 'core/services/firebase_auth_repository.dart';
import 'core/services/firebase_notification_repository.dart';
import 'core/services/firebase_operator_repository.dart';
import 'core/services/firebase_rider_repository.dart';
import 'core/services/firebase_telemetry_repository.dart';
import 'core/services/firebase_trip_repository.dart';
import 'core/services/launch_screen_channel.dart';
import 'core/services/location_capture_service.dart';
import 'core/services/native_background_gps_bridge.dart';
import 'core/services/service_contracts.dart';
import 'core/theme/yb_theme.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/login_screen.dart';
import 'features/navigation/role_router_shell.dart';
import 'features/splash/splash_screen.dart';

/// Asynchronously initialized services produced during splash startup.
class YellowBirdBootstrapResult {
  const YellowBirdBootstrapResult({
    required this.authController,
    this.operatorRepository,
    this.tripRepository,
    this.riderRepository,
    this.telemetryRepository,
    this.notificationRepository,
    this.backgroundGpsBridge,
    this.locationCaptureService,
  });

  final AuthController authController;
  final OperatorRepository? operatorRepository;
  final TripRepository? tripRepository;
  final RiderRepository? riderRepository;
  final TelemetryRepository? telemetryRepository;
  final NotificationRepository? notificationRepository;
  final BackgroundGpsBridge? backgroundGpsBridge;
  final LocationCaptureService? locationCaptureService;
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {}
  await FirebaseNotificationRepository.ensureNativeChannel();
  // Data-only pushes while backgrounded need an explicit local notification; notification
  // pushes are displayed automatically on Android via the `yellowbird_alerts` channel.
  if (message.notification == null) {
    final data = message.data;
    final title = (data['title'] as String?) ?? '';
    final body = (data['body'] as String?) ?? (data['message'] as String?) ?? '';
    if (title.isNotEmpty || body.isNotEmpty) {
      final tripId = (data['trip_id'] as String?)?.trim() ?? '';
      await FirebaseNotificationRepository.showNativeNotification(
        id: message.messageId ?? (tripId.isNotEmpty ? '${tripId}_$title' : title),
        title: title.isNotEmpty ? title : 'SKH Transit',
        body: body,
        dedupKey: tripId.isNotEmpty ? '$tripId|$title' : '$title|$body',
      );
    }
  }
}

Future<YellowBirdBootstrapResult> _bootstrapYellowBird() async {
  try {
    await Firebase.initializeApp().timeout(const Duration(seconds: 8));
  } catch (_) {
    // Allow app to recover cleanly to LoginScreen if Firebase startup times out.
  }

  if (Firebase.apps.isEmpty) {
    final fallbackController = AuthController(
      repository: _UnavailableAuthRepository(),
    );
    return YellowBirdBootstrapResult(
      authController: fallbackController,
      backgroundGpsBridge: MethodChannelBackgroundGpsBridge(),
    );
  }

  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  await FirebaseNotificationRepository.ensureNativeChannel();

  final authRepository = FirebaseAuthRepository();
  final operatorRepository = FirebaseOperatorRepository();
  final tripRepository = FirebaseTripRepository();
  final riderRepository = FirebaseRiderRepository();
  final telemetryRepository = FirebaseTelemetryRepository();
  final notificationRepository = FirebaseNotificationRepository();
  final backgroundGpsBridge = MethodChannelBackgroundGpsBridge();
  final controller = AuthController(repository: authRepository);
  try {
    await controller.restoreSession().timeout(const Duration(seconds: 8));
  } catch (_) {
    // If session restoration stalls or fails, proceed cleanly to LoginScreen.
  }

  return YellowBirdBootstrapResult(
    authController: controller,
    operatorRepository: operatorRepository,
    tripRepository: tripRepository,
    riderRepository: riderRepository,
    telemetryRepository: telemetryRepository,
    notificationRepository: notificationRepository,
    backgroundGpsBridge: backgroundGpsBridge,
  );
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Render frame 0 immediately so YellowBird's SplashScreen shows before
  // Firebase initialization or session restoration begins.
  runApp(
    const YellowBirdApp(
      showSplash: true,
      bootstrapper: _bootstrapYellowBird,
    ),
  );
}

/// Root YellowBird Flutter application wiring preserved Splash handoff,
/// preserved Login UI, lifecycle session verification, and role routing.
class YellowBirdApp extends StatefulWidget {
  const YellowBirdApp({
    super.key,
    this.authController,
    this.operatorRepository,
    this.tripRepository,
    this.backgroundGpsBridge,
    this.locationCaptureService,
    this.riderRepository,
    this.telemetryRepository,
    this.notificationRepository,
    this.showSplash = false,
    this.splashDuration = const Duration(milliseconds: 1400),
    this.bootstrapper,
  });

  final AuthController? authController;
  final OperatorRepository? operatorRepository;
  final TripRepository? tripRepository;
  final BackgroundGpsBridge? backgroundGpsBridge;
  final LocationCaptureService? locationCaptureService;
  final RiderRepository? riderRepository;
  final TelemetryRepository? telemetryRepository;
  final NotificationRepository? notificationRepository;
  final bool showSplash;
  final Duration splashDuration;
  final Future<YellowBirdBootstrapResult> Function()? bootstrapper;

  @override
  State<YellowBirdApp> createState() => _YellowBirdAppState();
}

class _YellowBirdAppState extends State<YellowBirdApp> with WidgetsBindingObserver {
  AuthController? _ownedController;
  YellowBirdBootstrapResult? _bootstrapped;
  Timer? _splashTimer;
  Timer? _nativeReleaseFallbackTimer;
  bool _splashMinElapsed = false;
  bool _bootstrapReady = false;
  bool _nativeOverlayReleased = false;
  bool _startupPermissionsRequested = false;

  AuthController get _controller =>
      _bootstrapped?.authController ??
      widget.authController ??
      (_ownedController ??= AuthController(repository: FirebaseAuthRepository()));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _splashMinElapsed = !widget.showSplash;
    _bootstrapReady = widget.bootstrapper == null;

    if (widget.showSplash) {
      _splashTimer = Timer(widget.splashDuration, () {
        if (!mounted) return;
        setState(() {
          _splashMinElapsed = true;
        });
        _maybeRequestStartupPermissions();
      });
      _nativeReleaseFallbackTimer = Timer(const Duration(milliseconds: 450), _releaseNativeOverlay);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _releaseNativeOverlay();
        _maybeRequestStartupPermissions();
      });
    }

    final bootstrap = widget.bootstrapper;
    if (bootstrap != null) {
      _runBootstrap(bootstrap);
    }
  }

  Future<void> _runBootstrap(Future<YellowBirdBootstrapResult> Function() bootstrap) async {
    YellowBirdBootstrapResult? result;
    try {
      result = await bootstrap();
    } catch (_) {
      result = YellowBirdBootstrapResult(
        authController: AuthController(repository: _UnavailableAuthRepository()),
      );
    }
    if (!mounted) {
      result.authController.dispose();
      return;
    }
    setState(() {
      _bootstrapped = result;
      _bootstrapReady = true;
    });
    _maybeRequestStartupPermissions();
  }

  void _releaseNativeOverlay() {
    if (_nativeOverlayReleased) return;
    _nativeOverlayReleased = true;
    _nativeReleaseFallbackTimer?.cancel();
    LaunchScreenChannel.notifyReady();
  }

  void _maybeRequestStartupPermissions() {
    if (_startupPermissionsRequested || !_splashMinElapsed || !_bootstrapReady) {
      return;
    }
    _startupPermissionsRequested = true;
    final bridge = _bootstrapped?.backgroundGpsBridge ?? widget.backgroundGpsBridge;
    void _ = bridge?.requestStartupPermissions();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _bootstrapReady) {
      _controller.refreshSessionOnResume();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _splashTimer?.cancel();
    _nativeReleaseFallbackTimer?.cancel();
    _bootstrapped?.authController.dispose();
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isShowingSplash = widget.showSplash && (!_splashMinElapsed || !_bootstrapReady);

    return MaterialApp(
      title: 'SKH Transit',
      debugShowCheckedModeBanner: false,
      theme: YbTheme.lightTheme,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: isShowingSplash
            ? SplashScreen(
                key: const ValueKey<String>('yellowbird_splash_view'),
                onFirstFrameReady: _releaseNativeOverlay,
              )
            : KeyedSubtree(
                key: const ValueKey<String>('yellowbird_home_view'),
                child: ListenableBuilder(
                  listenable: _controller,
                  builder: (context, _) {
                    final user = _controller.user;
                    if (_controller.status == AuthSessionStatus.authenticated &&
                        user != null &&
                        user.isActive) {
                      return RoleRouterShell(
                        user: user,
                        authController: _controller,
                        operatorRepository:
                            _bootstrapped?.operatorRepository ?? widget.operatorRepository,
                        tripRepository: _bootstrapped?.tripRepository ?? widget.tripRepository,
                        backgroundGpsBridge:
                            _bootstrapped?.backgroundGpsBridge ?? widget.backgroundGpsBridge,
                        locationCaptureService:
                            _bootstrapped?.locationCaptureService ?? widget.locationCaptureService,
                        riderRepository: _bootstrapped?.riderRepository ?? widget.riderRepository,
                        telemetryRepository:
                            _bootstrapped?.telemetryRepository ?? widget.telemetryRepository,
                        notificationRepository:
                            _bootstrapped?.notificationRepository ?? widget.notificationRepository,
                      );
                    }
                    return LoginScreen(authController: _controller);
                  },
                ),
              ),
      ),
    );
  }
}

class _UnavailableAuthRepository implements AuthRepository {
  @override
  Stream<AppUser?> get sessionStream => const Stream<AppUser?>.empty();

  @override
  Stream<AppUser?> watchUserSession(String uid) => const Stream<AppUser?>.empty();

  @override
  Future<AppUser?> verifyActiveSession() async => null;

  @override
  Future<void> sendPasswordReset(String email) {
    throw const AuthException('Unable to connect right now. Check your internet connection.');
  }

  @override
  Future<AppUser> signIn({required String email, required String password}) {
    throw const AuthException('Unable to connect right now. Restart the app with internet access.');
  }

  @override
  Future<void> signOut() async {}
}
