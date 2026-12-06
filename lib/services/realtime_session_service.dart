import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/security/auth_service.dart';
import 'cloud_auth_service.dart';
import 'supabase_service.dart';

/// Live WebSocket (Supabase Realtime) session & data guard.
/// 1. Listens on `public.users` DELETE events + fast heartbeat -> logs out & wipes
///    local session IMMEDIATELY if account is deleted in Supabase database.
/// 2. Listens on `parties`, `documents`, `catalog_items`, `workers`, `transactions` ->
///    automatically pulls backend edits/deletions & notifies UI to refresh live!
class RealtimeSessionService {
  RealtimeSessionService._();
  static final RealtimeSessionService instance = RealtimeSessionService._();

  final ValueNotifier<int> cloudDataVersionNotifier = ValueNotifier<int>(0);

  /// Trigger UI refresh across all open screens after any local DB write/delete.
  void notifyLocalMutation() {
    cloudDataVersionNotifier.value++;
  }

  RealtimeClient? _socketClient;
  RealtimeChannel? _usersChannel;
  RealtimeChannel? _dataChannel;
  Timer? _heartbeatTimer;
  String? _watchingEmail;
  String? _watchingUserKey;
  VoidCallback? _onRevokedCallback;
  bool _isRevoking = false;
  bool _isPulling = false;

  bool get isWatching => _watchingEmail != null;

  /// Start live Supabase Realtime WebSocket watcher for the currently logged-in user.
  Future<void> startWatchingForCurrentUser({VoidCallback? onSessionRevoked}) async {
    if (onSessionRevoked != null) {
      _onRevokedCallback = onSessionRevoked;
    }

    final loggedIn = await AuthService.isLoggedIn();
    if (!loggedIn) {
      await stopWatching();
      return;
    }

    final user = await AuthService.getCurrentUser();
    final email = (user?['email'] as String?)?.toLowerCase().trim() ?? '';
    if (email.isEmpty) return;

    // Already watching this exact user
    if (_watchingEmail == email && _socketClient != null) {
      return;
    }

    await stopWatching();
    AuthService.onSessionEnded = () => stopWatching();
    _watchingEmail = email;
    _watchingUserKey = CloudAuthService.sanitizeEmail(email);
    _isRevoking = false;

    try {
      final supabase = SupabaseService();
      final supabaseUrl = await supabase.getSupabaseUrl();
      final anonKey = await supabase.getAnonKey();
      final wsBase = '${supabaseUrl.replaceFirst('https://', 'wss://').replaceFirst('http://', 'ws://')}/realtime/v1';

      _socketClient = RealtimeClient(
        wsBase,
        params: {'apikey': anonKey},
        headers: {'apikey': anonKey},
      );

      // 1. Account deletion socket -> immediate kick-out to login screen
      _usersChannel = _socketClient!.channel('public:users_session_$_watchingUserKey')
        ..onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'users',
          callback: (payload) {
            handleRemoteDeletePayload(payload.oldRecord);
          },
        )
        ..subscribe();

      // 2. Backend data changes socket -> auto-refresh Home & tabs without manual tap
      void onAnyDataChange(PostgresChangePayload payload) {
        final rec = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
        final recUser = rec['user_id']?.toString();
        if (recUser == null || recUser == _watchingUserKey) {
          pullLatestDataSilently();
        }
      }

      _dataChannel = _socketClient!.channel('public:data_sync_$_watchingUserKey')
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'parties', callback: onAnyDataChange)
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'documents', callback: onAnyDataChange)
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'catalog_items', callback: onAnyDataChange)
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'workers', callback: onAnyDataChange)
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'worker_attendance', callback: onAnyDataChange)
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'worker_payments', callback: onAnyDataChange)
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'machine_katai', callback: onAnyDataChange)
        ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'transactions', callback: onAnyDataChange)
        ..subscribe();
    } catch (e) {
      if (kDebugMode) print('RealtimeSessionService socket setup info: $e');
    }

    // Immediate verification, initial live cloud pull, + 5s fast heartbeat check
    unawaited(verifyNow());
    unawaited(pullLatestDataSilently());
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      verifyNow();
    });
  }

  /// Processes a WebSocket DELETE payload (also exposed for unit tests).
  @visibleForTesting
  Future<void> handleRemoteDeletePayload(Map<String, dynamic> oldRecord) async {
    if (_watchingEmail == null || _isRevoking) return;
    final deletedKey = oldRecord['user_key']?.toString();
    final deletedEmail = oldRecord['email']?.toString().toLowerCase().trim();

    if ((deletedKey != null && deletedKey == _watchingUserKey) ||
        (deletedEmail != null && deletedEmail == _watchingEmail)) {
      await _triggerRevocation();
    }
  }

  /// Pulls latest backend edits/deletions from Supabase and triggers UI reload.
  Future<SupabaseSyncResult?> pullLatestDataSilently() async {
    if (_isPulling || _watchingEmail == null || _isRevoking) return null;
    _isPulling = true;
    try {
      await verifyNow();
      if (_isRevoking) return null;
      final res = await SupabaseService().pullFromCloud();
      cloudDataVersionNotifier.value++;
      return res;
    } catch (_) {
      return null;
    } finally {
      _isPulling = false;
    }
  }

  /// Verifies immediately via REST if the current user still exists in Supabase `users`.
  /// If confirmed deleted (`onlineChecked: true, exists: false`), logs out instantaneously.
  Future<void> verifyNow() async {
    final email = _watchingEmail;
    if (email == null || email.isEmpty || _isRevoking) return;

    try {
      final status = await CloudAuthService.checkUserStatusOnline(email);
      if (status.onlineChecked && !status.exists) {
        await _triggerRevocation();
      }
    } catch (_) {}
  }

  Future<void> _triggerRevocation() async {
    if (_isRevoking) return;
    _isRevoking = true;
    final email = _watchingEmail ?? '';
    await stopWatching();
    await AuthService.forceRevokeDeletedUser(email);
    _onRevokedCallback?.call();
  }

  Future<void> stopWatching() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    try {
      await _usersChannel?.unsubscribe();
    } catch (_) {}
    _usersChannel = null;
    try {
      await _dataChannel?.unsubscribe();
    } catch (_) {}
    _dataChannel = null;
    try {
      await _socketClient?.disconnect();
    } catch (_) {}
    _socketClient = null;
    _watchingEmail = null;
    _watchingUserKey = null;
  }
}
