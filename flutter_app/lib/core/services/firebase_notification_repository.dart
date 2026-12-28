import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb_auth;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_constants.dart';
import '../models/domain_models.dart';
import 'service_contracts.dart';

/// Reads trip/operational alerts from both Firestore (`notifications`) and FastAPI
/// (`/api/v1/notifications`) and registers Android FCM tokens for push delivery (§16).
class FirebaseNotificationRepository implements NotificationRepository {
  FirebaseNotificationRepository({
    FirebaseFirestore? firestore,
    FirebaseMessaging? messaging,
    http.Client? httpClient,
    String? apiBaseUrl,
  })  : _firestoreOverride = firestore,
        _messagingOverride = messaging,
        _http = httpClient ?? http.Client(),
        _apiBaseUrl = (apiBaseUrl ?? AppConstants.defaultApiBaseUrl).replaceAll(RegExp(r'/+$'), '');

  static const String _prefTokenKey = 'yb_access_token';
  static const MethodChannel _notifChannel = MethodChannel('com.yellowbird.app/notifications');

  final FirebaseFirestore? _firestoreOverride;
  final FirebaseMessaging? _messagingOverride;
  final http.Client _http;
  final String _apiBaseUrl;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _onMessageSub;

  /// Ensures Android's high-importance `yellowbird_alerts` notification channel exists.
  static Future<void> ensureNativeChannel() async {
    try {
      await _notifChannel.invokeMethod<bool>('ensureChannel');
    } on MissingPluginException {
      // Ignored in non-Android test environments.
    } catch (_) {}
  }

  /// Displays a deduplicated native Android heads-up/lockscreen notification pop-up.
  static Future<void> showNativeNotification({
    required String id,
    required String title,
    required String body,
    String? dedupKey,
  }) async {
    try {
      await _notifChannel.invokeMethod<bool>('showAlert', {
        'id': id,
        'title': title,
        'body': body,
        'dedupKey': dedupKey,
      });
    } on MissingPluginException {
      // Ignored in widget/unit tests without Android platform channels.
    } catch (_) {}
  }

  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;
  FirebaseMessaging get _messaging => _messagingOverride ?? FirebaseMessaging.instance;

  Future<String> _resolveAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_prefTokenKey)?.trim() ?? '';
    if (stored.isNotEmpty) return stored;
    if (Firebase.apps.isNotEmpty) {
      try {
        return (await fb_auth.FirebaseAuth.instance.currentUser?.getIdToken())?.trim() ?? '';
      } catch (_) {}
    }
    return '';
  }

  @override
  Future<void> registerFcmToken(String userId) async {
    if (userId.isEmpty) return;
    await ensureNativeChannel();
    try {
      await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      await _onMessageSub?.cancel();
      _onMessageSub = FirebaseMessaging.onMessage.listen((message) {
        final data = message.data;
        final title = message.notification?.title ?? (data['title'] as String?) ?? 'SKH Transit';
        final body = message.notification?.body ?? (data['body'] as String?) ?? (data['message'] as String?) ?? '';
        if (title.isEmpty && body.isEmpty) return;
        final tripId = (data['trip_id'] as String?)?.trim() ?? '';
        final notifId = message.messageId ?? (tripId.isNotEmpty ? '${tripId}_$title' : title);
        final dedupKey = tripId.isNotEmpty ? '$tripId|$title' : '$title|$body';
        void _ = showLocalAlert(
          id: notifId,
          title: title,
          body: body,
          dedupKey: dedupKey,
        );
      });

      await _tokenRefreshSub?.cancel();
      // Use standard FCM token API when FID registration is disabled (default on Android).
      // ignore: deprecated_member_use
      _tokenRefreshSub = _messaging.onTokenRefresh.listen((newToken) {
        if (newToken.isNotEmpty) {
          void _ = _saveToken(userId, newToken);
        }
      });
      // ignore: deprecated_member_use
      final currentToken = await _messaging.getToken();
      if (currentToken != null && currentToken.isNotEmpty) {
        await _saveToken(userId, currentToken);
      }
    } catch (_) {
      // Fallback if FID registration mode was enabled instead of legacy token API.
      try {
        await _tokenRefreshSub?.cancel();
        _tokenRefreshSub = _messaging.onRegistered.listen((newToken) {
          if (newToken.isNotEmpty) {
            void _ = _saveToken(userId, newToken);
          }
        });
        await _messaging.register();
      } catch (_) {}
    }
  }

  @override
  Future<void> showLocalAlert({
    required String id,
    required String title,
    required String body,
    String? dedupKey,
  }) =>
      showNativeNotification(id: id, title: title, body: body, dedupKey: dedupKey);

  Future<void> _saveToken(String userId, String token) async {
    try {
      await _firestore.collection('fcm_tokens').doc('${userId}_android').set(
        {
          'user_id': userId,
          'token': token,
          'platform': 'android',
          'updated_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
        },
        SetOptions(merge: true),
      );
    } catch (_) {}

    final jwt = await _resolveAuthToken();
    if (jwt.isNotEmpty) {
      try {
        await _http
            .post(
              Uri.parse('$_apiBaseUrl/notifications/register-device'),
              headers: {
                'Authorization': 'Bearer $jwt',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'fcm_token': token,
                'platform': 'android',
              }),
            )
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  Future<List<RiderNotificationItem>> fetchNotificationsFromBackend() async {
    final token = await _resolveAuthToken();
    if (token.isEmpty) return const [];
    try {
      final response = await _http
          .get(
            Uri.parse('$_apiBaseUrl/notifications?limit=50'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final raw = jsonDecode(response.body);
        if (raw is List) {
          return raw
              .whereType<Map>()
              .map((m) => m.cast<String, dynamic>())
              .map((m) => parseNotificationDoc((m['id'] as String?) ?? '', m))
              .where((n) => n.id.isNotEmpty)
              .toList(growable: false)
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        }
      }
    } catch (_) {}
    return const [];
  }

  @override
  Stream<List<RiderNotificationItem>> watchNotifications(String userId) {
    final controller = StreamController<List<RiderNotificationItem>>.broadcast();
    List<RiderNotificationItem> firestoreItems = const [];
    List<RiderNotificationItem> backendItems = const [];
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? fsSub;

    void emitMerged() {
      if (controller.isClosed) return;
      final merged = <String, RiderNotificationItem>{};
      for (final item in backendItems) {
        merged[item.id] = item;
      }
      for (final item in firestoreItems) {
        merged[item.id] = item;
      }
      final list = merged.values.toList(growable: false)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      controller.add(list);
    }

    controller.onListen = () {
      fsSub = _firestore
          .collection('notifications')
          .where('user_id', isEqualTo: userId)
          .snapshots()
          .listen(
        (snap) {
          firestoreItems = snap.docs
              .map((d) => parseNotificationDoc(d.id, d.data()))
              .toList(growable: false);
          emitMerged();
        },
        onError: (_) {
          // If Firestore notifications rules deny client reads, backend fallback still populates alerts.
          emitMerged();
        },
      );

      unawaited(
        fetchNotificationsFromBackend().then((items) {
          backendItems = items;
          emitMerged();
        }),
      );
    };

    controller.onCancel = () async {
      await fsSub?.cancel();
      await controller.close();
    };

    return controller.stream;
  }

  @override
  Future<void> markAsRead(String notificationId) async {
    try {
      await _firestore.collection('notifications').doc(notificationId).set(
        {'is_read': true},
        SetOptions(merge: true),
      );
    } catch (_) {}

    final token = await _resolveAuthToken();
    if (token.isNotEmpty) {
      try {
        await _http
            .patch(
              Uri.parse('$_apiBaseUrl/notifications/$notificationId/read'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  @override
  Future<void> markAllAsRead(String userId) async {
    try {
      final snap = await _firestore
          .collection('notifications')
          .where('user_id', isEqualTo: userId)
          .get();
      final batch = _firestore.batch();
      var hasDirty = false;
      for (final doc in snap.docs) {
        if (doc.data()['is_read'] != true) {
          batch.update(doc.reference, {'is_read': true});
          hasDirty = true;
        }
      }
      if (hasDirty) {
        await batch.commit();
      }
    } catch (_) {}

    final token = await _resolveAuthToken();
    if (token.isNotEmpty) {
      try {
        await _http
            .patch(
              Uri.parse('$_apiBaseUrl/notifications/read-all'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  static RiderNotificationItem parseNotificationDoc(String docId, Map<String, dynamic> data) {
    final createdMs = (data['created_at_ms'] as num?)?.toInt();
    final createdIso = DateTime.tryParse((data['created_at'] as String?) ?? '');
    final createdAt = createdMs != null
        ? DateTime.fromMillisecondsSinceEpoch(createdMs, isUtc: true)
        : (createdIso ?? DateTime.now().toUtc());

    return RiderNotificationItem(
      id: (data['id'] as String?) ?? docId,
      userId: (data['user_id'] as String?) ?? '',
      title: (data['title'] as String?) ?? 'Bus Update',
      message: (data['message'] as String?) ?? '',
      type: (data['type'] as String?) ?? 'general',
      isRead: data['is_read'] == true,
      tripId: data['trip_id'] as String?,
      busId: data['bus_id'] as String?,
      createdAt: createdAt,
    );
  }

  Future<void> dispose() async {
    await _tokenRefreshSub?.cancel();
    await _onMessageSub?.cancel();
    _tokenRefreshSub = null;
    _onMessageSub = null;
  }
}
