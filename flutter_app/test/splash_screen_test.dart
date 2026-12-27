import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_auth_repository.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/auth/login_screen.dart';
import 'package:yellowbird/features/splash/splash_screen.dart';
import 'package:yellowbird/main.dart';

class _TestAuthRepository implements AuthRepository {
  AppUser? activeUser;
  final StreamController<AppUser?> _sessionController = StreamController<AppUser?>.broadcast();

  @override
  Stream<AppUser?> get sessionStream => _sessionController.stream;

  @override
  Stream<AppUser?> watchUserSession(String uid) => const Stream<AppUser?>.empty();

  @override
  Future<AppUser?> verifyActiveSession() async => activeUser;

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<AppUser> signIn({required String email, required String password}) {
    throw const AuthException('Not configured for test.');
  }

  @override
  Future<void> signOut() async {
    activeUser = null;
    _sessionController.add(null);
  }

  Future<void> close() async {
    await _sessionController.close();
  }
}

void main() {
  testWidgets('SplashScreen renders immediately while bootstrapper is pending and transitions cleanly', (
    tester,
  ) async {
    final repo = _TestAuthRepository();
    final completer = Completer<YellowBirdBootstrapResult>();

    addTearDown(() async {
      await repo.close();
    });

    await tester.pumpWidget(
      YellowBirdApp(
        showSplash: true,
        splashDuration: const Duration(milliseconds: 200),
        bootstrapper: () => completer.future,
      ),
    );
    await tester.pump();

    // Even before bootstrap resolves, SplashScreen is visible on frame 0/1.
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    // Minimum splash timer elapses while bootstrap is still pending: Splash stays visible.
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    // Complete bootstrap with unauthenticated session (`YellowBirdApp` disposes
    // the bootstrapped controller when unmounted).
    final authController = AuthController(repository: repo);
    completer.complete(YellowBirdBootstrapResult(authController: authController));

    await tester.pumpAndSettle();

    expect(find.byType(SplashScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('SplashScreen recovers cleanly to LoginScreen if bootstrapper throws', (tester) async {
    await tester.pumpWidget(
      YellowBirdApp(
        showSplash: true,
        splashDuration: const Duration(milliseconds: 100),
        bootstrapper: () async => throw StateError('Simulated bootstrap failure'),
      ),
    );

    await tester.pump();
    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
