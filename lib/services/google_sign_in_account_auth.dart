import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models/calendar_models.dart';
import 'google_account_auth.dart';

const String _signedInEmailKey = 'sequencer.gcal.account_email';

/// [GoogleAccountAuth] backed by the google_sign_in plugin (Android).
class GoogleSignInAccountAuth implements GoogleAccountAuth {
  // GoogleSignIn is a process-wide singleton that must be initialized exactly once.
  static Future<void>? _initFuture;
  static GoogleSignInAccount? _account;
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  const GoogleSignInAccountAuth();

  @override
  bool get isConfigured => googleServerClientId.isNotEmpty;

  Future<void> _ensureInitialized() async {
    if (!isConfigured) {
      throw const CalendarSyncException(
        'This build has no Google OAuth web client ID. Rebuild with '
        '--dart-define=GOOGLE_SERVER_CLIENT_ID=<web client id>.',
      );
    }
    final pending = _initFuture ??=
        GoogleSignIn.instance.initialize(serverClientId: googleServerClientId);
    try {
      await pending;
    } catch (e) {
      _initFuture = null; // allow a retry
      throw CalendarSyncException('Could not initialize Google Sign-In: $e');
    }
  }

  @override
  Future<bool> isSignedIn() => _storage.containsKey(key: _signedInEmailKey);

  @override
  Future<String?> signedInEmail() => _storage.read(key: _signedInEmailKey);

  @override
  Future<void> signIn(List<String> scopes) async {
    await _ensureInitialized();
    try {
      final account =
          await GoogleSignIn.instance.authenticate(scopeHint: scopes);
      await account.authorizationClient.authorizeScopes(scopes);
      _account = account;
      await _storage.write(key: _signedInEmailKey, value: account.email);
    } on GoogleSignInException catch (e) {
      throw CalendarSyncException(_describe(e));
    }
  }

  @override
  Future<String?> accessToken(List<String> scopes) async {
    await _ensureInitialized();
    // Prefer the account signed in during this process. Otherwise ask without an
    // account: Play services returns a token silently when access was already
    // granted, and null (rather than showing UI) when it needs the user again.
    final client = _account?.authorizationClient ??
        GoogleSignIn.instance.authorizationClient;
    try {
      final authz = await client.authorizationForScopes(scopes);
      return authz?.accessToken;
    } on GoogleSignInException catch (e) {
      throw CalendarSyncException(_describe(e));
    }
  }

  @override
  Future<void> invalidate(String accessToken) async {
    await _ensureInitialized();
    await GoogleSignIn.instance.authorizationClient
        .clearAuthorizationToken(accessToken: accessToken);
  }

  @override
  Future<void> signOut() async {
    try {
      await _ensureInitialized();
      await GoogleSignIn.instance.disconnect();
    } on Exception {
      // Still forget the account locally if revoking fails (e.g. offline).
    } finally {
      _account = null;
      await _storage.delete(key: _signedInEmailKey);
    }
  }

  static String _describe(GoogleSignInException e) {
    final detail = e.description == null ? '' : ': ${e.description}';
    return switch (e.code) {
      GoogleSignInExceptionCode.canceled =>
        'Google sign-in was cancelled. If you did pick an account, check that '
            'the Android OAuth client matches package com.singularity.sequencer '
            "and this build's signing SHA-1.",
      GoogleSignInExceptionCode.clientConfigurationError =>
        'Google sign-in is misconfigured$detail',
      _ => 'Google sign-in failed (${e.code.name})$detail',
    };
  }
}
