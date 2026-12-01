import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/security/auth_service.dart';
import 'cloud_auth_service.dart';
import 'supabase_service.dart';

/// Live WebSocket (Supabase Realtime) session guard.
/// Keeps a persistent socket listener on `public.users` so that if the active user
/// is deleted from the Supabase database, they are logged out instantaneously.
class RealtimeSessionService {
  RealtimeSessionService._();
  static final RealtimeSessionService instance = RealtimeSessionService._();

  RealtimeClient? _socketClient;
  RealtimeChannel? _usersChannel;
  Timer? _heartbeatTimer;
  String? _watchingEmail;
  String? _watchingUserKey;
  VoidCallback? _onRevokedCallback;
  bool _isRevoking = false;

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
    } catch (e) {
      if (kDebugMode) print('RealtimeSessionService socket setup info: $e');
    }

    // Immediate startup verification + lightweight periodic heartbeat (every 20s)
    unawaited(verifyNow());
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 20), (_) {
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
      if (_usersChannel != null) {
        await _usersChannel!.unsubscribe();
      }
    } catch (_) {}
    _usersChannel = null;
    try {
      await _socketClient?.disconnect();
    } catch (_) {}
    _socketClient = null;
    _watchingEmail = null;
    _watchingUserKey = null;
  }
}
