import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../core/models/domain_models.dart';
import '../../core/services/service_contracts.dart';

enum AuthSessionStatus { checking, unauthenticated, authenticated }

/// Manages mobile authentication state, live Firestore profile/role guard,
/// lifecycle re-validation, and password resets behind the preserved Login UI.
class AuthController extends ChangeNotifier {
  AuthController({required AuthRepository repository}) : _authRepository = repository;

  final AuthRepository _authRepository;

  AuthSessionStatus _status = AuthSessionStatus.unauthenticated;
  AppUser? _user;
  bool _isBusy = false;
  String? _errorMessage;
  StreamSubscription<AppUser?>? _watchSub;

  AuthSessionStatus get status => _status;
  AppUser? get user => _user;
  bool get isBusy => _isBusy;
  String? get errorMessage => _errorMessage;

  Future<void> restoreSession() async {
    _status = AuthSessionStatus.checking;
    notifyListeners();
    try {
      final verified = await _authRepository.verifyActiveSession();
      if (verified != null && verified.isActive && verified.role.isMobileSupported) {
        _setAuthenticated(verified);
      } else {
        await _forceRevoke();
      }
    } catch (_) {
      await _forceRevoke();
    }
  }

  /// Re-validates the active session on app resume without flickering back to loading UI.
  Future<void> refreshSessionOnResume() async {
    if (_status != AuthSessionStatus.authenticated) return;
    try {
      final verified = await _authRepository.verifyActiveSession();
      if (verified == null || !verified.isActive || !verified.role.isMobileSupported) {
        await _forceRevoke('Your session has ended. Please sign in again.');
      } else {
        _user = verified;
        notifyListeners();
      }
    } catch (_) {
      // Keep current session on transient offline resume; live watcher/backend handles revocation.
    }
  }

  Future<bool> signIn({required String email, required String password}) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final authenticatedUser = await _authRepository.signIn(
        email: email.trim(),
        password: password,
      );
      _isBusy = false;
      _setAuthenticated(authenticatedUser);
      return true;
    } catch (err) {
      _isBusy = false;
      _stopWatcher();
      _errorMessage = err.toString().replaceFirst('Exception: ', '');
      _user = null;
      _status = AuthSessionStatus.unauthenticated;
      notifyListeners();
      return false;
    }
  }

  Future<String?> sendPasswordReset(String email) async {
    _isBusy = true;
    notifyListeners();
    try {
      await _authRepository.sendPasswordReset(email.trim());
      _isBusy = false;
      notifyListeners();
      return null;
    } catch (err) {
      _isBusy = false;
      notifyListeners();
      return err.toString().replaceFirst('Exception: ', '');
    }
  }

  Future<void> signOut({String? reason}) async {
    _user = null;
    _errorMessage = reason;
    _status = AuthSessionStatus.unauthenticated;
    notifyListeners();
    _stopWatcher();
    await _authRepository.signOut();
  }

  void clearError() {
    if (_errorMessage != null) {
      _errorMessage = null;
      notifyListeners();
    }
  }

  void _setAuthenticated(AppUser user) {
    _user = user;
    _status = AuthSessionStatus.authenticated;
    _errorMessage = null;
    _startWatcher(user.id);
    notifyListeners();
  }

  void _startWatcher(String uid) {
    _stopWatcher();
    _watchSub = _authRepository.watchUserSession(uid).listen(
      (updated) {
        if (updated == null || !updated.isActive || !updated.role.isMobileSupported) {
          void _ = signOut(reason: 'Account disabled or role changed. Please sign in again.');
          return;
        }
        _user = updated;
        notifyListeners();
      },
      onError: (_) {
        // Ignore transient offline snapshot listener errors.
      },
    );
  }

  Future<void> _forceRevoke([String? message]) async {
    _stopWatcher();
    _user = null;
    _errorMessage = message;
    _status = AuthSessionStatus.unauthenticated;
    notifyListeners();
  }

  void _stopWatcher() {
    final sub = _watchSub;
    _watchSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
  }

  @override
  void dispose() {
    _stopWatcher();
    super.dispose();
  }
}
