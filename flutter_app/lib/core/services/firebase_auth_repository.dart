import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb_auth;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_constants.dart';
import '../models/domain_models.dart';
import 'firestore_read_helper.dart';
import 'service_contracts.dart';

class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _ProfileNotSyncedException extends AuthException {
  const _ProfileNotSyncedException()
      : super('Profile not synced yet. Ask your school admin to sync your account.');
}

/// Hybrid Firebase Auth + Firestore `users/{uid}` + FastAPI `/auth/login` repository.
/// Preserves existing Admin-provisioned account login, trusted role resolution,
/// coordinator custom-token bridge, and persisted session verification.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository({
    fb_auth.FirebaseAuth? firebaseAuth,
    FirebaseFirestore? firestore,
    http.Client? httpClient,
    String? apiBaseUrl,
  })  : _auth = firebaseAuth ?? fb_auth.FirebaseAuth.instance,
        _firestore = firestore ?? FirebaseFirestore.instance,
        _http = httpClient ?? http.Client(),
        _apiBaseUrl = (apiBaseUrl ?? AppConstants.defaultApiBaseUrl).replaceAll(RegExp(r'/+$'), '');

  static const String _prefTokenKey = 'yb_access_token';
  static const String _prefUserKey = 'yb_user_json';

  final fb_auth.FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  final http.Client _http;
  final String _apiBaseUrl;
  final StreamController<AppUser?> _sessionController = StreamController<AppUser?>.broadcast();

  @override
  Stream<AppUser?> get sessionStream => _sessionController.stream;

  @override
  Stream<AppUser?> watchUserSession(String uid) {
    var sawExistingDoc = false;
    return _firestore.collection('users').doc(uid).snapshots().transform(
      StreamTransformer<DocumentSnapshot<Map<String, dynamic>>, AppUser?>.fromHandlers(
        handleData: (snap, sink) {
          if (!snap.exists || snap.data() == null) {
            // Only revoke if the document previously existed and was deleted;
            // newly provisioned accounts logged in via backend bridge may not have
            // a Firestore users/{uid} mirror materialized immediately.
            if (sawExistingDoc) {
              sink.add(null);
            }
            return;
          }
          sawExistingDoc = true;
          final data = snap.data()!;
          if (data['is_active'] == false) {
            sink.add(null);
            return;
          }
          final role = UserRole.fromWire(data['role'] as String?);
          if (role == null || !role.isMobileSupported) {
            sink.add(null);
            return;
          }
          sink.add(
            AppUser(
              id: (data['id'] as String?) ?? uid,
              email: (data['email'] as String?) ?? '',
              fullName: (data['full_name'] as String?) ?? (data['email'] as String?) ?? 'User',
              role: role,
              schoolId: data['school_id'] as String?,
              phone: data['phone'] as String?,
              isActive: true,
            ),
          );
        },
      ),
    );
  }

  @override
  Future<AppUser> signIn({required String email, required String password}) async {
    final normalizedEmail = email.trim().toLowerCase();
    try {
      final cred = await _auth.signInWithEmailAndPassword(
        email: normalizedEmail,
        password: password,
      );
      final uid = cred.user?.uid;
      if (uid == null || uid.isEmpty) {
        throw const AuthException('Sign-in failed. Missing user identifier.');
      }

      late AppUser user;
      try {
        user = await _loadAndValidateUserProfile(uid);
      } on _ProfileNotSyncedException {
        return await _fallbackBackendBridge(
          email: normalizedEmail,
          password: password,
          fallbackMessage: 'Profile not synced yet. Ask your school admin to sync your account.',
        );
      } on fb_auth.FirebaseException {
        return await _fallbackBackendBridge(
          email: normalizedEmail,
          password: password,
          fallbackMessage: 'Unable to load profile right now. Please try again.',
        );
      } on AuthException catch (err) {
        final msg = err.message.toLowerCase();
        if (msg.contains('disabled') || msg.contains('admin portal') || msg.contains('not enabled')) {
          rethrow;
        }
        return await _fallbackBackendBridge(
          email: normalizedEmail,
          password: password,
          fallbackMessage: err.message,
        );
      }

      // Coordinator accounts need both a backend JWT (`/coordinators/me`) and
      // Firebase custom claims (`role == 'bus_coordinator'`, `school_id`) for Firestore submission rules.
      String token = '';
      if (user.role == UserRole.busCoordinator) {
        final backendResult = await _loginViaBackend(normalizedEmail, password);
        token = backendResult.accessToken;
        final idTokenResult = await cred.user!.getIdTokenResult();
        if (idTokenResult.claims?['role'] != 'bus_coordinator' &&
            backendResult.firebaseToken != null &&
            backendResult.firebaseToken!.isNotEmpty) {
          await _auth.signInWithCustomToken(backendResult.firebaseToken!);
        }
      } else {
        token = await cred.user!.getIdToken() ?? '';
        // Silently cache 365-day backend JWT so expired Firebase tokens can self-heal mid-trip.
        unawaited(_cacheBackendJwt(normalizedEmail, password));
      }

      await _persistSession(token: token, user: user);
      _sessionController.add(user);
      return user;
    } on AuthException {
      rethrow;
    } on fb_auth.FirebaseAuthException catch (firebaseErr) {
      // Fallback for newly provisioned accounts whose Firebase Auth mirror may lag behind PostgreSQL:
      // authenticate against FastAPI and bridge via custom token.
      return _fallbackBackendBridge(
        email: normalizedEmail,
        password: password,
        fallbackMessage: _mapFirebaseError(firebaseErr.code, firebaseErr.message),
      );
    } catch (err) {
      throw AuthException(err.toString());
    }
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on fb_auth.FirebaseAuthException catch (err) {
      if (err.code == 'user-not-found') {
        // Match backend non-enumeration behavior.
        return;
      }
      throw AuthException(_mapFirebaseError(err.code, err.message));
    }
  }

  @override
  Future<AppUser?> verifyActiveSession() async {
    var current = _auth.currentUser;
    if (current == null) {
      final recovered = await refreshExpiredFirebaseSession();
      current = _auth.currentUser;
      if (!recovered || current == null) {
        final backendUser = await _verifyViaBackendMe();
        if (backendUser != null) {
          _sessionController.add(backendUser);
          return backendUser;
        }
        await _clearPersistedSession();
        _sessionController.add(null);
        return null;
      }
    }

    try {
      final user = await _loadAndValidateUserProfile(current.uid);
      final prefs = await SharedPreferences.getInstance();
      final existingToken = prefs.getString(_prefTokenKey) ?? (await current.getIdToken() ?? '');
      await _persistSession(token: existingToken, user: user);
      _sessionController.add(user);
      return user;
    } on _ProfileNotSyncedException {
      final backendUser = await _verifyViaBackendMe();
      if (backendUser != null) {
        _sessionController.add(backendUser);
        return backendUser;
      }
      await signOut();
      return null;
    } on fb_auth.FirebaseAuthException catch (err) {
      if (err.code == 'user-token-expired' ||
          err.code == 'invalid-user-token' ||
          err.code == 'requires-recent-login') {
        final recovered = await refreshExpiredFirebaseSession();
        final refreshedUser = _auth.currentUser;
        if (recovered && refreshedUser != null) {
          try {
            final user = await _loadAndValidateUserProfile(refreshedUser.uid);
            final prefs = await SharedPreferences.getInstance();
            final tok = prefs.getString(_prefTokenKey) ?? (await refreshedUser.getIdToken() ?? '');
            await _persistSession(token: tok, user: user);
            _sessionController.add(user);
            return user;
          } catch (_) {
            // Keep cached profile if transient network/Firestore check lags right after refresh.
          }
        }
      }
      if (err.code == 'network-request-failed') {
        return loadCachedUser();
      }
      await signOut();
      return null;
    } catch (err) {
      final msg = err.toString().toLowerCase();
      if (msg.contains('user-token-expired') || msg.contains('credential is no longer valid')) {
        final recovered = await refreshExpiredFirebaseSession();
        final refreshedUser = _auth.currentUser;
        if (recovered && refreshedUser != null) {
          final cached = await loadCachedUser();
          if (cached != null) {
            _sessionController.add(cached);
            return cached;
          }
        }
      }
      await signOut();
      return null;
    }
  }

  /// Silently exchanges the stored 365-day backend JWT for a fresh Firebase Custom Auth token
  /// so an expired/rotated Firebase token never logs out a Driver mid-trip.
  Future<bool> refreshExpiredFirebaseSession() async {
    return refreshSessionWithBridge(
      firebaseAuth: _auth,
      httpClient: _http,
      apiBaseUrl: _apiBaseUrl,
    );
  }

  static Future<bool> refreshSessionWithBridge({
    required fb_auth.FirebaseAuth firebaseAuth,
    http.Client? httpClient,
    String? apiBaseUrl,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jwt = prefs.getString(_prefTokenKey)?.trim() ?? '';
      if (jwt.isEmpty || !jwt.contains('.')) {
        return false;
      }
      final baseUrl = (apiBaseUrl ?? AppConstants.defaultApiBaseUrl).replaceAll(RegExp(r'/+$'), '');
      final client = httpClient ?? http.Client();
      final closeClient = httpClient == null;
      try {
        final response = await client
            .post(
              Uri.parse('$baseUrl/auth/firebase-token'),
              headers: {
                'Authorization': 'Bearer $jwt',
                'Content-Type': 'application/json',
              },
            )
            .timeout(const Duration(seconds: 8));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return false;
        }
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final customToken = decoded['firebase_token'] as String? ?? '';
        if (customToken.isEmpty) {
          return false;
        }
        await firebaseAuth.signInWithCustomToken(customToken);
        return true;
      } finally {
        if (closeClient) {
          client.close();
        }
      }
    } catch (_) {
      return false;
    }
  }

  Future<void> _cacheBackendJwt(String email, String password) async {
    try {
      final backendResult = await _loginViaBackend(email, password);
      if (backendResult.accessToken.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefTokenKey, backendResult.accessToken);
      }
    } catch (_) {
      // Non-fatal offline cache enrichment.
    }
  }

  @override
  Future<void> signOut() async {
    await _auth.signOut().catchError((_) {});
    await _clearPersistedSession();
    _sessionController.add(null);
  }

  Future<AppUser?> _verifyViaBackendMe() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jwt = prefs.getString(_prefTokenKey)?.trim() ?? '';
      if (jwt.isEmpty || !jwt.contains('.')) {
        return null;
      }
      final response = await _http
          .get(
            Uri.parse('$_apiBaseUrl/auth/me'),
            headers: {'Authorization': 'Bearer $jwt'},
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        return null;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return await loadCachedUser();
      }
      final userMap = jsonDecode(response.body) as Map<String, dynamic>;
      final role = UserRole.fromWire(userMap['role'] as String?);
      final isActive = userMap['is_active'] != false;
      if (role == null || !role.isMobileSupported || !isActive) {
        return null;
      }
      final user = AppUser(
        id: userMap['id'] as String? ?? '',
        email: userMap['email'] as String? ?? '',
        fullName: userMap['full_name'] as String? ?? 'User',
        role: role,
        schoolId: userMap['school_id'] as String?,
        phone: userMap['phone'] as String?,
        isActive: isActive,
      );
      await _persistSession(token: jwt, user: user);
      return user;
    } catch (_) {
      return loadCachedUser();
    }
  }

  Future<AppUser?> loadCachedUser() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefUserKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final role = UserRole.fromWire(map['role'] as String?);
      if (role == null || !role.isMobileSupported) return null;
      return AppUser(
        id: map['id'] as String? ?? '',
        email: map['email'] as String? ?? '',
        fullName: map['full_name'] as String? ?? 'User',
        role: role,
        schoolId: map['school_id'] as String?,
        phone: map['phone'] as String?,
        isActive: map['is_active'] != false,
      );
    } catch (_) {
      return null;
    }
  }

  Future<AppUser> _loadAndValidateUserProfile(String uid) async {
    final snap = await FirestoreReadHelper.getDocFast(_firestore.collection('users').doc(uid));
    if (snap == null) {
      final cached = await loadCachedUser();
      if (cached != null && cached.id == uid && cached.isActive) {
        return cached;
      }
      throw const AuthException('Unable to load profile right now. Check your internet connection.');
    }
    if (!snap.exists || snap.data() == null) {
      throw const _ProfileNotSyncedException();
    }

    final data = snap.data()!;
    final isActive = data['is_active'] != false;
    if (!isActive) {
      await _auth.signOut().catchError((_) {});
      throw const AuthException('Account is disabled. Please contact your school admin.');
    }

    final rawRole = data['role'] as String?;
    final role = UserRole.fromWire(rawRole);
    if (role == UserRole.admin) {
      await _auth.signOut().catchError((_) {});
      throw const AuthException(
        'This app is for Drivers, Coordinators, Students, and Staff only. Please use the Admin Portal.',
      );
    }
    if (role == null || !role.isMobileSupported) {
      await _auth.signOut().catchError((_) {});
      throw const AuthException(
        'Your account role is not enabled for the mobile app. Contact your school admin.',
      );
    }

    return AppUser(
      id: (data['id'] as String?) ?? uid,
      email: (data['email'] as String?) ?? '',
      fullName: (data['full_name'] as String?) ?? (data['email'] as String?) ?? 'User',
      role: role,
      schoolId: data['school_id'] as String?,
      phone: data['phone'] as String?,
      isActive: isActive,
    );
  }

  Future<AppUser> _fallbackBackendBridge({
    required String email,
    required String password,
    required String fallbackMessage,
  }) async {
    try {
      final res = await _loginViaBackend(email, password);
      if (!res.user.isActive) {
        throw const AuthException('Account is disabled. Please contact your school admin.');
      }
      if (!res.user.role.isMobileSupported) {
        throw const AuthException(
          'Your account role is not enabled for the mobile app. Contact your school admin.',
        );
      }

      var resolvedUser = res.user;
      if (res.firebaseToken != null && res.firebaseToken!.isNotEmpty) {
        try {
          await _auth.signOut().catchError((_) {});
          final bridged = await _auth.signInWithCustomToken(res.firebaseToken!);
          final uid = bridged.user?.uid ?? res.user.id;
          try {
            resolvedUser = await _loadAndValidateUserProfile(uid);
          } on _ProfileNotSyncedException {
            resolvedUser = res.user;
          } on fb_auth.FirebaseException {
            resolvedUser = res.user;
          } on AuthException catch (err) {
            final msg = err.message.toLowerCase();
            if (msg.contains('disabled') || msg.contains('admin portal') || msg.contains('not enabled')) {
              rethrow;
            }
            resolvedUser = res.user;
          }
        } on AuthException {
          rethrow;
        } catch (_) {
          // Backend already authenticated credentials; keep res.user while Firebase catches up.
          resolvedUser = res.user;
        }
      }

      await _persistSession(token: res.accessToken, user: resolvedUser);
      _sessionController.add(resolvedUser);
      return resolvedUser;
    } on AuthException {
      rethrow;
    } catch (_) {
      throw AuthException(fallbackMessage);
    }
  }

  Future<_BackendLoginResult> _loginViaBackend(String email, String password) async {
    final uri = Uri.parse('$_apiBaseUrl/auth/login');
    final response = await _http
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'email': email, 'password': password}),
        )
        .timeout(const Duration(seconds: 15));

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AuthException((decoded['detail'] as String?) ?? 'Invalid email or password.');
    }

    final userMap = decoded['user'] as Map<String, dynamic>? ?? const {};
    final role = UserRole.fromWire(userMap['role'] as String?);
    if (role == UserRole.admin) {
      throw const AuthException(
        'This app is for Drivers, Coordinators, Students, and Staff only. Please use the Admin Portal.',
      );
    }
    if (role == null) {
      throw const AuthException(
        'Your account role is not enabled for the mobile app. Contact your school admin.',
      );
    }

    return _BackendLoginResult(
      accessToken: decoded['access_token'] as String? ?? '',
      firebaseToken: decoded['firebase_token'] as String?,
      user: AppUser(
        id: userMap['id'] as String? ?? '',
        email: userMap['email'] as String? ?? email,
        fullName: userMap['full_name'] as String? ?? email,
        role: role,
        schoolId: userMap['school_id'] as String?,
        phone: userMap['phone'] as String?,
        isActive: userMap['is_active'] != false,
      ),
    );
  }

  Future<void> _persistSession({required String token, required AppUser user}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefTokenKey, token);
    await prefs.setString(
      _prefUserKey,
      jsonEncode({
        'id': user.id,
        'email': user.email,
        'full_name': user.fullName,
        'role': user.role.wireValue,
        'school_id': user.schoolId,
        'phone': user.phone,
        'is_active': user.isActive,
      }),
    );
  }

  Future<void> _clearPersistedSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefTokenKey);
    await prefs.remove(_prefUserKey);
  }

  String _mapFirebaseError(String code, String? message) {
    switch (code) {
      case 'invalid-credential':
      case 'wrong-password':
      case 'user-not-found':
      case 'invalid-email':
        return 'Invalid email or password.';
      case 'user-disabled':
        return 'Account is disabled. Please contact your school admin.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a few minutes and try again.';
      case 'network-request-failed':
        return 'Network error. Please check your internet connection.';
      default:
        return message ?? 'Sign-in failed.';
    }
  }
}

class _BackendLoginResult {
  const _BackendLoginResult({
    required this.accessToken,
    required this.firebaseToken,
    required this.user,
  });

  final String accessToken;
  final String? firebaseToken;
  final AppUser user;
}
