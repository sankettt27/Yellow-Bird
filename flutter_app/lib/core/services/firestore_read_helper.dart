import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

/// Shared Firestore read helpers using bounded server timeouts with automatic
/// local-cache fallback so screens open in ~100–400 ms online and never hang
/// on flaky mobile networks.
class FirestoreReadHelper {
  const FirestoreReadHelper._();

  static const Duration defaultTimeout = Duration(seconds: 4);

  static Future<DocumentSnapshot<Map<String, dynamic>>?> getDocFast(
    DocumentReference<Map<String, dynamic>> ref, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      return await ref.get().timeout(timeout);
    } on TimeoutException {
      try {
        return await ref.get(const GetOptions(source: Source.cache));
      } catch (_) {
        return null;
      }
    } on FirebaseException catch (e) {
      if (e.code == 'unavailable' || e.code == 'deadline-exceeded') {
        try {
          return await ref.get(const GetOptions(source: Source.cache));
        } catch (_) {
          return null;
        }
      }
      rethrow;
    }
  }

  static Future<QuerySnapshot<Map<String, dynamic>>?> getQueryFast(
    Query<Map<String, dynamic>> query, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      return await query.get().timeout(timeout);
    } on TimeoutException {
      try {
        return await query.get(const GetOptions(source: Source.cache));
      } catch (_) {
        return null;
      }
    } on FirebaseException catch (e) {
      if (e.code == 'unavailable' || e.code == 'deadline-exceeded') {
        try {
          return await query.get(const GetOptions(source: Source.cache));
        } catch (_) {
          return null;
        }
      }
      rethrow;
    }
  }
}
