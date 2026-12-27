import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_auth_repository.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/auth/login_screen.dart';
import 'package:yellowbird/main.dart';

class _FakeAuthRepository implements AuthRepository {

  AppUser? activeSessionUser;
  String? resetSentTo;
  bool signOutCalled = false;
  final StreamController<AppUser?> _controller = StreamController<AppUser?>.broadcast();
  final StreamController<AppUser?> watchController = StreamController<AppUser?>.broadcast();

  final Map<String, ({String password, AppUser? user, String? error})> accounts = {};

  @override
  Stream<AppUser?> get sessionStream => _controller.stream;

  @override
  Stream<AppUser?> watchUserSession(String uid) => watchController.stream;

  @override
  Future<AppUser> signIn({required String email, required String password}) async {
    final entry = accounts[email];
    if (entry == null || entry.password != password) {
      throw const AuthException('Invalid email or password.');
    }
    if (entry.error != null) {
      throw AuthException(entry.error!);
    }
    activeSessionUser = entry.user;
    _controller.add(activeSessionUser);
    return entry.user!;
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    resetSentTo = email;
  }

  @override
  Future<AppUser?> verifyActiveSession() async => activeSessionUser;

  @override
  Future<void> signOut() async {
    signOutCalled = true;
    activeSessionUser = null;
    _controller.add(null);
  }
  Future<void> close() async {
    await _controller.close();
    await watchController.close();
  }
}

void main() {
  testWidgets('Preserved LoginScreen renders exact brand/form layout with no role dropdown or signup', (tester) async {
    final repo = _FakeAuthRepository();
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.pump();

    expect(find.bySemanticsLabel('Sapkal Knowledge Hub'), findsOneWidget);
    expect(find.text('Email Address'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Forgot Password?'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);

    // §3 forbidden additions must not exist.
    expect(find.byType(DropdownButton<UserRole>), findsNothing);
    expect(find.textContaining('Register'), findsNothing);
    expect(find.textContaining('Sign Up'), findsNothing);
  });

  testWidgets('LoginScreen validates empty email and short password inline', (tester) async {
    final repo = _FakeAuthRepository();
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.tap(find.text('Login'));
    await tester.pump();

    expect(find.text('Please enter your email'), findsOneWidget);
    expect(find.text('Password must be at least 6 characters'), findsOneWidget);
  });

  testWidgets('Password visibility toggle switches obscureText', (tester) async {
    final repo = _FakeAuthRepository();
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    final passwordFinder = find.widgetWithText(TextField, 'Password');
    expect(tester.widget<TextField>(passwordFinder).obscureText, isTrue);

    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(tester.widget<TextField>(passwordFinder).obscureText, isFalse);

    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(tester.widget<TextField>(passwordFinder).obscureText, isTrue);
  });

  testWidgets('Admin login is blocked cleanly while Coordinator/Driver/Student/Staff authenticate and sign out', (tester) async {
    final repo = _FakeAuthRepository();
    repo.accounts['admin@sapkal.edu.in'] = (
      password: 'password123',
      user: null,
      error: 'This app is for Drivers, Coordinators, Students, and Staff only. Please use the Admin Portal.',
    );
    repo.accounts['student@sapkal.edu.in'] = (
      password: 'student123',
      user: const AppUser(
        id: 'stu-1',
        email: 'student@sapkal.edu.in',
        fullName: 'Riya Deshmukh',
        role: UserRole.student,
        schoolId: 'school-1',
      ),
      error: null,
    );

    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });
    await tester.pumpWidget(YellowBirdApp(authController: controller));

    await tester.enterText(find.widgetWithText(TextField, 'Email Address'), 'admin@sapkal.edu.in');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'password123');
    await tester.ensureVisible(find.text('Login'));
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();

    expect(
      find.text('This app is for Drivers, Coordinators, Students, and Staff only. Please use the Admin Portal.'),
      findsOneWidget,
    );
    expect(controller.status, AuthSessionStatus.unauthenticated);

    await tester.ensureVisible(find.widgetWithText(TextField, 'Email Address'));
    await tester.enterText(find.widgetWithText(TextField, 'Email Address'), 'student@sapkal.edu.in');
    await tester.ensureVisible(find.widgetWithText(TextField, 'Password'));
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'student123');
    await tester.ensureVisible(find.text('Login'));
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();

    expect(controller.status, AuthSessionStatus.authenticated);
    expect(find.text('Student workspace'), findsOneWidget);
    expect(find.text('STUDENT'), findsOneWidget);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Sign Out'));
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Sign Out')));
    await tester.pumpAndSettle();
    await tester.pump();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(repo.signOutCalled, isTrue);
  });

  testWidgets('ForgotPasswordScreen navigates from Login and completes reset flow', (tester) async {
    final repo = _FakeAuthRepository();
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.tap(find.text('Forgot Password?'));
    await tester.pumpAndSettle();

    expect(find.text('Reset Password'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'driver1@sapkal.edu.in');
    await tester.tap(find.text('Send Reset Link'));
    await tester.pumpAndSettle();

    expect(repo.resetSentTo, 'driver1@sapkal.edu.in');
    expect(find.text('Check Your Email'), findsOneWidget);
  });

  test('New Driver session remains authenticated while Firestore user doc catches up and revokes if disabled',
      () async {
    final repo = _FakeAuthRepository()
      ..accounts['newdrv@school.edu.in'] = (
        password: 'driver123',
        user: const AppUser(
          id: 'drv-new-1',
          email: 'newdrv@school.edu.in',
          fullName: 'New Driver',
          role: UserRole.driver,
          schoolId: 'school-2',
        ),
        error: null,
      );
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });

    final ok = await controller.signIn(email: 'newdrv@school.edu.in', password: 'driver123');
    expect(ok, isTrue);
    expect(controller.status, AuthSessionStatus.authenticated);
    expect(controller.user?.role, UserRole.driver);

    // Watcher updates without revoking when profile sync arrives
    repo.watchController.add(controller.user);
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, AuthSessionStatus.authenticated);

    // Disabled user in live watcher immediately revokes session
    repo.watchController.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, AuthSessionStatus.unauthenticated);
  });
}
