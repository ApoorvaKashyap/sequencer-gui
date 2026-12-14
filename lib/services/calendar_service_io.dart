import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/calendar_models.dart';
import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import 'file_utils_io.dart';
import 'google_account_auth.dart';
import 'google_sign_in_account_auth.dart';

export '../models/calendar_models.dart'
    show CalendarSyncException, detectGcalConflicts;

const String _gcalApiBase = 'https://www.googleapis.com/calendar/v3';
const String _oauthAuthUrl = 'https://accounts.google.com/o/oauth2/v2/auth';
const String _oauthTokenUrl = 'https://oauth2.googleapis.com/token';
// Least privilege: read calendars/events, write events. Unlike the full `calendar`
// scope this cannot create/delete calendars or change sharing and settings.
const List<String> _oauthScopes = [
  'https://www.googleapis.com/auth/calendar.readonly',
  'https://www.googleapis.com/auth/calendar.events',
];
// Account-based tokens don't report their expiry; refresh well inside the usual hour.
const Duration _accountTokenTtl = Duration(minutes: 45);
const Duration _oauthTimeout = Duration(minutes: 5);
const int _maxGcalPages = 100;
const int _maxHttpAttempts = 3;
const int _gcalConcurrency = 4;

Map<String, dynamic> _decodeJsonObject(String raw, String context) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    throw CalendarSyncException('$context returned invalid JSON.');
  }
  if (decoded is! Map<String, dynamic>) {
    throw CalendarSyncException('$context must return a JSON object.');
  }
  return decoded;
}

String _requireString(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val is String && val.isNotEmpty) return val;
  throw CalendarSyncException("$context missing valid '$key'.");
}

int _requireInt(Map<String, dynamic> map, String key, String context) {
  final val = map[key];
  if (val is num) return val.toInt();
  throw CalendarSyncException("$context missing valid '$key'.");
}

class _OAuthClientSecret {
  final String clientId;
  final String clientSecret;

  const _OAuthClientSecret({
    required this.clientId,
    required this.clientSecret,
  });
}

class _StoredToken {
  String accessToken;
  String? refreshToken;
  DateTime expiresAtUtc;

  _StoredToken({
    required this.accessToken,
    this.refreshToken,
    required this.expiresAtUtc,
  });

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at_utc': expiresAtUtc.toUtc().toIso8601String(),
      };

  factory _StoredToken.fromJson(Map<String, dynamic> json) {
    final accessToken = _requireString(json, 'access_token', 'Stored OAuth token');
    final rawExpiry = _requireString(json, 'expires_at_utc', 'Stored OAuth token');
    final expiresAt = DateTime.tryParse(rawExpiry);
    if (expiresAt == null) {
      throw const CalendarSyncException(
        'Stored OAuth token has invalid expires_at_utc.',
      );
    }
    return _StoredToken(
      accessToken: accessToken,
      refreshToken: json['refresh_token'] as String?,
      expiresAtUtc: expiresAt.toUtc(),
    );
  }
}

const String _credentialsStorageKey = 'sequencer.gcal.credentials';
const String _tokenStorageKey = 'sequencer.gcal.token';

abstract interface class _SecretStore {
  Future<bool> containsKey(String key);
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _FileSecretStore implements _SecretStore {
  final String dirPath;
  const _FileSecretStore(this.dirPath);

  String _fileName(String key) => switch (key) {
        _credentialsStorageKey => 'credentials.json',
        _tokenStorageKey => 'token.json',
        _ => throw ArgumentError.value(key, 'key', 'Unknown secret key'),
      };

  String _pathFor(String key) => p.join(dirPath, _fileName(key));

  @override
  Future<bool> containsKey(String key) => File(_pathFor(key)).exists();

  @override
  Future<String?> read(String key) async {
    final file = File(_pathFor(key));
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<void> write(String key, String value) async {
    await writeFileAtomic(
      _pathFor(key),
      utf8.encode(value),
      restrictPermissions: true,
    );
  }

  @override
  Future<void> delete(String key) async {
    final file = File(_pathFor(key));
    if (await file.exists()) {
      await file.delete();
    }
  }
}

class _KeychainSecretStore implements _SecretStore {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  const _KeychainSecretStore();

  Future<File?> _legacyFile(String key) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final name = switch (key) {
        _credentialsStorageKey => 'credentials.json',
        _tokenStorageKey => 'token.json',
        _ => null,
      };
      if (name == null) return null;
      final file = File(p.join(dir.path, name));
      return await file.exists() ? file : null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _migrateLegacyIfNeeded(String key) async {
    final legacy = await _legacyFile(key);
    if (legacy == null) return null;
    final raw = await legacy.readAsString();
    await _storage.write(key: key, value: raw);
    await legacy.delete().catchError((_) => legacy);
    return raw;
  }

  @override
  Future<bool> containsKey(String key) async {
    if (await _storage.containsKey(key: key)) {
      return true;
    }
    return await _legacyFile(key) != null;
  }

  @override
  Future<String?> read(String key) async {
    final existing = await _storage.read(key: key);
    if (existing != null) return existing;
    return _migrateLegacyIfNeeded(key);
  }

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) async {
    await _storage.delete(key: key);
    final legacy = await _legacyFile(key);
    if (legacy != null) {
      await legacy.delete().catchError((_) => legacy);
    }
  }
}

class GoogleCalendarService {
  final GoogleCalendarConfig config;
  final http.Client _http;
  final String _apiBase;
  final String tokenUrl;
  final String? storageDirOverride;
  late final _SecretStore _secrets;
  _StoredToken? _cachedToken;
  Future<String>? _refreshInFlight;
  int _tokenEpoch = 0;

  /// Set on Android: Google Sign-In replaces the desktop loopback flow, and
  /// tokens come from Play services instead of a stored refresh token.
  final GoogleAccountAuth? _accountAuth;
  String? _accountToken;
  DateTime? _accountTokenExpiresAt;

  GoogleCalendarService(
    this.config, {
    http.Client? httpClient,
    String apiBase = _gcalApiBase,
    this.tokenUrl = _oauthTokenUrl,
    this.storageDirOverride,
    GoogleAccountAuth? accountAuth,
  })  : _http = httpClient ?? http.Client(),
        _apiBase = apiBase.replaceAll(RegExp(r'/+$'), ''),
        _secrets = storageDirOverride != null
            ? _FileSecretStore(storageDirOverride)
            : const _KeychainSecretStore(),
        _accountAuth = accountAuth ??
            (Platform.isAndroid && storageDirOverride == null
                ? const GoogleSignInAccountAuth()
                : null);

  /// True where sign-in uses the platform Google account (Android) rather than
  /// user-entered Desktop OAuth credentials and a browser loopback flow.
  static bool get usesAccountSignIn => Platform.isAndroid;

  /// Whether account-based sign-in is configured in this build (Android only).
  bool get accountSignInConfigured => _accountAuth?.isConfigured ?? false;

  void dispose() {
    _http.close();
  }

  Future<bool> hasStoredToken() =>
      _accountAuth?.isSignedIn() ?? _secrets.containsKey(_tokenStorageKey);

  Future<bool> hasClientCredentials() async =>
      _accountAuth?.isConfigured ??
      await _secrets.containsKey(_credentialsStorageKey);

  /// Desktop: a shortened OAuth client ID. Android: the signed-in account email.
  Future<String?> getClientIdPreview() async {
    final account = _accountAuth;
    if (account != null) return account.signedInEmail();
    try {
      final secret = await _loadClientSecret();
      final id = secret.clientId.trim();
      if (id.length <= 16) return id;
      return '${id.substring(0, 8)}…${id.substring(id.length - 8)}';
    } catch (_) {
      return null;
    }
  }

  /// Saves Google OAuth Desktop App credentials to secure keychain/keystore storage
  /// (or a `0600` file when [storageDirOverride] is set).
  Future<void> saveClientCredentials({
    required String clientId,
    required String clientSecret,
  }) async {
    if (_accountAuth != null) {
      throw const CalendarSyncException(
        'OAuth client credentials are not used on Android; sign in with Google instead.',
      );
    }
    final cleanId = sanitizeText(clientId).trim();
    final cleanSecret = sanitizeText(clientSecret).trim();
    if (cleanId.isEmpty || cleanSecret.isEmpty) {
      throw const CalendarSyncException(
        'Both Client ID and Client Secret are required.',
      );
    }
    final payload = const JsonEncoder.withIndent('  ').convert({
      'installed': {
        'client_id': cleanId,
        'client_secret': cleanSecret,
      },
    });
    await _secrets.write(_credentialsStorageKey, payload);
  }

  Future<void> clearToken() async {
    _tokenEpoch++;
    _cachedToken = null;
    _accountToken = null;
    final account = _accountAuth;
    if (account != null) {
      await account.signOut();
      return;
    }
    await _secrets.delete(_tokenStorageKey);
  }

  /// Extracts `(clientId, clientSecret)` from a Google Cloud Console `credentials.json` string.
  static (String clientId, String clientSecret) parseCredentialsJson(
    String rawJson,
  ) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      throw const CalendarSyncException('Invalid JSON format.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const CalendarSyncException(
        'Credentials JSON must be a JSON object.',
      );
    }
    if (decoded['web'] != null && decoded['installed'] == null) {
      throw const CalendarSyncException(
        "This JSON is for a 'web' app; Desktop App ('installed') credentials are required.",
      );
    }
    final installed = decoded['installed'];
    if (installed is! Map<String, dynamic>) {
      throw const CalendarSyncException(
        "Credentials JSON must contain an 'installed' Desktop App object.",
      );
    }
    final clientId = (installed['client_id'] as String?)?.trim() ?? '';
    final clientSecret = (installed['client_secret'] as String?)?.trim() ?? '';
    if (clientId.isEmpty || clientSecret.isEmpty) {
      throw const CalendarSyncException(
        "Missing 'client_id' or 'client_secret' inside 'installed' object.",
      );
    }
    return (clientId, clientSecret);
  }

  Future<_OAuthClientSecret> _loadClientSecret() async {
    final content = await _secrets.read(_credentialsStorageKey);
    if (content == null) {
      throw const CalendarSyncException(
        'No Google OAuth credentials configured. '
        'Enter your Desktop App OAuth Client ID and Secret in Settings.',
      );
    }
    final (clientId, clientSecret) = parseCredentialsJson(content);
    return _OAuthClientSecret(clientId: clientId, clientSecret: clientSecret);
  }

  /// Runs an interactive OAuth2 loopback flow with PKCE & CSRF state,
  /// opens the authorization URL in the user's browser, and caches `token.json` with `0600` permissions.
  Future<void> authenticateInteractive({
    void Function(Uri authUri)? onAuthUrlReady,
  }) async {
    final account = _accountAuth;
    if (account != null) {
      _accountToken = null;
      await account.signIn(_oauthScopes);
      return;
    }
    final secret = await _loadClientSecret();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final redirectUri = 'http://127.0.0.1:${server.port}';
      final oauthState = _generateRandomToken();
      final codeVerifier = _generateRandomToken();
      final codeChallenge = _pkceS256Challenge(codeVerifier);

      final authUri = Uri.parse(_oauthAuthUrl).replace(queryParameters: {
        'client_id': secret.clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': _oauthScopes.join(' '),
        'access_type': 'offline',
        'prompt': 'consent',
        'state': oauthState,
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
      });

      if (onAuthUrlReady != null) {
        onAuthUrlReady(authUri);
      } else {
        final launched = await launchUrl(
          authUri,
          mode: LaunchMode.externalApplication,
        );
        if (!launched) {
          throw const CalendarSyncException(
            'Could not open a web browser for Google OAuth2 authorization.',
          );
        }
      }

      final code = await _receiveOAuthCallback(server, oauthState);
      await _exchangeCodeAndStoreToken(
        secret: secret,
        code: code,
        redirectUri: redirectUri,
        codeVerifier: codeVerifier,
      );
    } finally {
      await server.close(force: true);
    }
  }

  Future<String> _receiveOAuthCallback(
    HttpServer server,
    String expectedState,
  ) async {
    final completer = Completer<String>();
    late StreamSubscription<HttpRequest> sub;

    sub = server.listen((request) async {
      try {
        if (request.method != 'GET') {
          request.response.statusCode = HttpStatus.methodNotAllowed;
          await request.response.close();
          return;
        }
        if (request.uri.path != '/') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }

        final params = request.uri.queryParameters;
        final oauthError = params['error'];
        if (oauthError != null) {
          request.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.html
            ..write(
              '<html><body><h2>Authorization denied or failed.</h2>'
              '<p>You can close this tab and return to Sequencer.</p></body></html>',
            );
          await request.response.close();
          if (!completer.isCompleted) {
            completer.completeError(
              CalendarSyncException(
                'OAuth authorization failed: ${sanitizeText(oauthError)}',
              ),
            );
          }
          return;
        }

        final state = params['state'];
        if (state == null || !_constantTimeEquals(state, expectedState)) {
          request.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.html
            ..write(
              '<html><body><h2>Invalid or missing OAuth state parameter.</h2></body></html>',
            );
          await request.response.close();
          if (!completer.isCompleted) {
            completer.completeError(
              const CalendarSyncException(
                'OAuth state mismatch (possible CSRF attempt).',
              ),
            );
          }
          return;
        }

        final code = params['code'];
        if (code == null || code.isEmpty) {
          request.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.html
            ..write(
              '<html><body><h2>Authorization code missing from callback.</h2></body></html>',
            );
          await request.response.close();
          if (!completer.isCompleted) {
            completer.completeError(
              const CalendarSyncException(
                'Authorization code missing from OAuth callback.',
              ),
            );
          }
          return;
        }

        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(
            '<html><body><h2>Sequencer authorized!</h2>'
            '<p>You can close this tab and return to Sequencer.</p></body></html>',
          );
        await request.response.close();

        if (!completer.isCompleted) {
          completer.complete(code);
        }
      } catch (e) {
        if (!completer.isCompleted) {
          completer.completeError(e);
        }
      }
    });

    try {
      return await completer.future.timeout(
        _oauthTimeout,
        onTimeout: () => throw const CalendarSyncException(
          'Timed out waiting for OAuth callback.',
        ),
      );
    } finally {
      await sub.cancel();
    }
  }

  Future<void> _exchangeCodeAndStoreToken({
    required _OAuthClientSecret secret,
    required String code,
    required String redirectUri,
    required String codeVerifier,
  }) async {
    final resp = await _sendWithRetry(
      idempotent: false,
      makeRequest: () => _http.post(
        Uri.parse(tokenUrl),
        body: {
          'code': code,
          'client_id': secret.clientId,
          'client_secret': secret.clientSecret,
          'redirect_uri': redirectUri,
          'code_verifier': codeVerifier,
          'grant_type': 'authorization_code',
        },
      ),
    );
    _ensureSuccess(resp, 'OAuth token exchange');
    final json = _decodeJsonObject(resp.body, 'OAuth token exchange');
    final expiresIn = _requireInt(json, 'expires_in', 'OAuth token exchange');
    final stored = _StoredToken(
      accessToken: _requireString(json, 'access_token', 'OAuth token exchange'),
      refreshToken: json['refresh_token'] as String?,
      expiresAtUtc:
          DateTime.now().toUtc().add(Duration(seconds: max(expiresIn - 60, 0))),
    );
    final encoded = const JsonEncoder.withIndent('  ').convert(stored.toJson());
    await _secrets.write(_tokenStorageKey, encoded);
    _cachedToken = stored;
  }

  Future<String> _validAccessToken() async {
    final account = _accountAuth;
    if (account != null) return _validAccountToken(account);
    var token = _cachedToken;
    if (token == null) {
      final raw = await _secrets.read(_tokenStorageKey);
      if (raw == null) {
        throw const CalendarSyncException(
          'No OAuth token found. Please sign in to Google Calendar in Settings.',
        );
      }
      try {
        token = _StoredToken.fromJson(
          _decodeJsonObject(raw, 'Stored OAuth token'),
        );
      } catch (_) {
        throw const CalendarSyncException(
          'Stored OAuth token is invalid. Please sign in again.',
        );
      }
      _cachedToken = token;
    }

    if (DateTime.now().toUtc().isBefore(token.expiresAtUtc)) {
      return token.accessToken;
    }

    final inFlight = _refreshInFlight;
    if (inFlight != null) {
      return inFlight;
    }

    final epoch = _tokenEpoch;
    final refreshFuture = _refreshAccessToken(token, epoch);
    _refreshInFlight = refreshFuture;
    try {
      return await refreshFuture;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<String> _validAccountToken(GoogleAccountAuth account) async {
    final cached = _accountToken;
    final expiresAt = _accountTokenExpiresAt;
    if (cached != null &&
        expiresAt != null &&
        DateTime.now().toUtc().isBefore(expiresAt)) {
      return cached;
    }
    if (!await account.isSignedIn()) {
      throw const CalendarSyncException(
        'Not signed in. Please sign in to Google Calendar in Settings.',
      );
    }
    final token = await account.accessToken(_oauthScopes);
    if (token == null || token.isEmpty) {
      throw const CalendarSyncException(
        'Google Calendar access needs to be approved again. Sign in again in Settings.',
      );
    }
    _accountToken = token;
    _accountTokenExpiresAt = DateTime.now().toUtc().add(_accountTokenTtl);
    return token;
  }

  Future<String> _refreshAccessToken(_StoredToken token, int epoch) async {
    final refreshToken = token.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const CalendarSyncException(
        'OAuth token expired and no refresh_token is stored. Please sign in again.',
      );
    }

    final secret = await _loadClientSecret();
    final resp = await _sendWithRetry(
      idempotent: false,
      makeRequest: () => _http.post(
        Uri.parse(tokenUrl),
        body: {
          'client_id': secret.clientId,
          'client_secret': secret.clientSecret,
          'refresh_token': refreshToken,
          'grant_type': 'refresh_token',
        },
      ),
    );
    if (resp.statusCode == HttpStatus.badRequest ||
        resp.statusCode == HttpStatus.unauthorized) {
      // invalid_grant / invalid_client: the refresh token was revoked or expired.
      throw const CalendarSyncException(
        'Google sign-in has expired or was revoked. Sign in again in Settings.',
      );
    }
    _ensureSuccess(resp, 'OAuth token refresh');
    final json = _decodeJsonObject(resp.body, 'OAuth token refresh');
    final expiresIn = _requireInt(json, 'expires_in', 'OAuth token refresh');
    token.accessToken =
        _requireString(json, 'access_token', 'OAuth token refresh');
    token.expiresAtUtc =
        DateTime.now().toUtc().add(Duration(seconds: max(expiresIn - 60, 0)));
    if (json['refresh_token'] is String &&
        (json['refresh_token'] as String).isNotEmpty) {
      token.refreshToken = json['refresh_token'] as String;
    }

    if (_tokenEpoch != epoch) {
      throw const CalendarSyncException(
        'Signed out during OAuth token refresh.',
      );
    }

    final encoded = const JsonEncoder.withIndent('  ').convert(token.toJson());
    await _secrets.write(_tokenStorageKey, encoded);
    _cachedToken = token;
    return token.accessToken;
  }

  /// Pulls events over the next [horizonDays] across configured (or all) calendars.
  Future<CalendarSyncState> pullCalendarState({
    int horizonDays = defaultPlanningHorizonDays,
  }) async {
    await _validAccessToken();
    final calendars = <(String id, bool isTarget, bool includeNonOwned)>[];

    if (config.readCalendarIds.isEmpty) {
      final all = await _listAllCalendars();
      for (final c in all) {
        final id = c['id'];
        if (id is! String || id.isEmpty) continue;
        final isPrimary = (c['primary'] as bool?) ?? false;
        final isTarget = id == config.targetCalendarId ||
            (config.targetCalendarId == 'primary' && isPrimary);
        calendars.add((id, isTarget, true));
      }
    } else {
      String? primaryEmailId;
      final needsPrimaryResolution = config.targetCalendarId == 'primary' ||
          config.readCalendarIds.contains('primary');
      if (needsPrimaryResolution) {
        primaryEmailId = await _tryResolvePrimaryCalendarId();
      }

      bool isSameCalendar(String a, String b) {
        if (a == b) return true;
        if (primaryEmailId != null) {
          if (a == 'primary' && b == primaryEmailId) return true;
          if (b == 'primary' && a == primaryEmailId) return true;
        }
        return false;
      }

      final seenIds = <String>[];
      var targetIncluded = false;
      for (final id in config.readCalendarIds) {
        if (seenIds.any((existing) => isSameCalendar(existing, id))) {
          continue;
        }
        seenIds.add(id);
        final isTarget = isSameCalendar(id, config.targetCalendarId);
        if (isTarget) targetIncluded = true;
        calendars.add((id, isTarget, true));
      }
      if (!targetIncluded) {
        calendars.add((config.targetCalendarId, true, false));
      }
    }

    final nowUtc = DateTime.now().toUtc();
    final timeMin = nowUtc.toIso8601String();
    final timeMax =
        nowUtc.add(Duration(hours: horizonDays * 24)).toIso8601String();

    final protectedBlocks = <ProtectedBlock>[];
    final importedTasks = <Task>[];
    final ownedEvents = <String, OwnedGcalEvent>{};
    final importedEvents = <String, OwnedGcalEvent>{};

    // Process calendars with bounded concurrency.
    for (var i = 0; i < calendars.length; i += _gcalConcurrency) {
      final batch = calendars.skip(i).take(_gcalConcurrency);
      final results = await Future.wait(
        batch.map((entry) async {
          final items = await _fetchCalendarEvents(
            calendarId: entry.$1,
            timeMin: timeMin,
            timeMax: timeMax,
          );
          return (entry.$2, entry.$3, items);
        }),
      );

      for (final (isTarget, includeNonOwned, items) in results) {
        for (final ev in items) {
          classifyEvent(
            config: config,
            isTargetCalendar: isTarget,
            includeNonOwned: includeNonOwned,
            eventJson: ev,
            protectedBlocks: protectedBlocks,
            importedTasks: importedTasks,
            ownedEvents: ownedEvents,
            importedEvents: importedEvents,
          );
        }
      }
    }

    return CalendarSyncState(
      protectedBlocks: protectedBlocks,
      importedTasks: importedTasks,
      ownedEvents: ownedEvents,
      importedEvents: importedEvents,
    );
  }

  Future<String?> _tryResolvePrimaryCalendarId() async {
    try {
      final uri = Uri.parse('$_apiBase/calendars/primary');
      final resp = await _authed(
        idempotent: true,
        send: (auth) => _http.get(uri, headers: auth),
      );
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final json = _decodeJsonObject(resp.body, 'Resolve primary calendar');
        return json['id'] as String?;
      }
    } catch (_) {}
    return null;
  }

  /// Reconciles scheduled slots against `target_calendar_id`: reuses unchanged events
  /// (refreshing their title/description if the task changed), creates missing ones
  /// concurrently, rolls back on failure, and deletes stale ones.
  Future<List<ScheduledSlot>> pushSchedule({
    required List<Task> tasks,
    required List<ScheduledSlot> slots,
    required Map<String, OwnedGcalEvent> existingOwned,
  }) async {
    await _validAccessToken();
    final encodedCal = Uri.encodeComponent(config.targetCalendarId);
    final createUri = Uri.parse('$_apiBase/calendars/$encodedCal/events');

    final taskMap = <String, Task>{for (final t in tasks) t.id: t};
    final remainingOwned = Map<String, OwnedGcalEvent>.from(existingOwned);
    final updatedSlots = List<ScheduledSlot>.from(slots);
    final toCreate = <(int idx, Map<String, dynamic> body)>[];
    final toRetitle = <(String eventId, Map<String, dynamic> body)>[];

    for (var idx = 0; idx < slots.length; idx++) {
      final slot = slots[idx];
      final body = _buildEventBody(slot, taskMap[slot.taskId]);
      OwnedGcalEvent? matched;
      for (final ev in remainingOwned.values) {
        if (ev.taskId == slot.taskId &&
            ev.startTime == slot.startTime &&
            ev.endTime == slot.endTime) {
          matched = ev;
          break;
        }
      }
      if (matched != null) {
        remainingOwned.remove(matched.eventId);
        updatedSlots[idx] = slot.copyWith(gcalEventId: matched.eventId);
        final known = matched.summary != null || matched.description != null;
        if (known &&
            (matched.summary != body['summary'] ||
                matched.description != body['description'])) {
          toRetitle.add((
            matched.eventId,
            {'summary': body['summary'], 'description': body['description']},
          ));
        }
      } else {
        toCreate.add((idx, body));
      }
    }

    // Title updates first: nothing has been created yet, so a failure needs no rollback.
    try {
      for (var i = 0; i < toRetitle.length; i += _gcalConcurrency) {
        final batch = toRetitle.skip(i).take(_gcalConcurrency);
        await Future.wait(
          batch.map(
            (u) => _patchEvent(
              encodedCal: encodedCal,
              eventId: u.$1,
              body: u.$2,
              operation: 'Update GCal event title',
            ),
          ),
        );
      }
    } catch (e) {
      throw CalendarSyncException(
        'Failed to update scheduled event in Google Calendar: $e',
      );
    }

    final newlyCreatedIds = <String>[];
    Object? firstErr;

    for (var i = 0; i < toCreate.length; i += _gcalConcurrency) {
      final batch = toCreate.skip(i).take(_gcalConcurrency);
      await Future.wait(
        batch.map((item) async {
          try {
            final created = await _createEvent(
              createUri: createUri,
              body: item.$2,
            );
            final id = created['id'] as String?;
            if (id != null) {
              newlyCreatedIds.add(id);
              updatedSlots[item.$1] =
                  updatedSlots[item.$1].copyWith(gcalEventId: id);
            }
          } catch (e) {
            firstErr ??= e;
          }
        }),
      );
      if (firstErr != null) break;
    }

    if (firstErr != null) {
      for (final newId in newlyCreatedIds) {
        await _deleteEvent(
          encodedCal: encodedCal,
          eventId: newId,
        ).catchError((_) {});
      }
      throw CalendarSyncException(
        'Failed to create scheduled event in Google Calendar: $firstErr',
      );
    }

    final staleIds = remainingOwned.keys.toList();
    try {
      for (var i = 0; i < staleIds.length; i += _gcalConcurrency) {
        final batch = staleIds.skip(i).take(_gcalConcurrency);
        await Future.wait(
          batch.map(
            (eventId) => _deleteEvent(
              encodedCal: encodedCal,
              eventId: eventId,
            ),
          ),
        );
      }
    } catch (e) {
      for (final newId in newlyCreatedIds) {
        await _deleteEvent(
          encodedCal: encodedCal,
          eventId: newId,
        ).catchError((_) {});
      }
      throw CalendarSyncException(
        'Failed to remove stale scheduled event from Google Calendar: $e',
      );
    }

    return updatedSlots;
  }

  /// Deletes specific owned events by ID from `target_calendar_id`.
  Future<void> deleteEvents(List<String> eventIds) async {
    if (eventIds.isEmpty) return;
    await _validAccessToken();
    final encodedCal = Uri.encodeComponent(config.targetCalendarId);
    for (var i = 0; i < eventIds.length; i += _gcalConcurrency) {
      final batch = eventIds.skip(i).take(_gcalConcurrency);
      await Future.wait(
        batch.map(
          (eventId) => _deleteEvent(
            encodedCal: encodedCal,
            eventId: eventId,
          ),
        ),
      );
    }
  }

  /// Moves owned events on `target_calendar_id` back to the given local times
  /// (used when the user keeps the local schedule over a GCal-side move).
  Future<void> restoreEventTimes(
    List<(String eventId, CivilDateTime start, CivilDateTime end)> updates,
  ) async {
    if (updates.isEmpty) return;
    await _validAccessToken();
    final encodedCal = Uri.encodeComponent(config.targetCalendarId);
    for (var i = 0; i < updates.length; i += _gcalConcurrency) {
      final batch = updates.skip(i).take(_gcalConcurrency);
      await Future.wait(
        batch.map(
          (u) => _patchEvent(
            encodedCal: encodedCal,
            eventId: u.$1,
            body: {
              'start': {'dateTime': u.$2.toLocalRfc3339()},
              'end': {'dateTime': u.$3.toLocalRfc3339()},
            },
            operation: 'Restore GCal event time',
          ),
        ),
      );
    }
  }

  /// Marks the source event of an imported task as Sequencer-owned for [taskId],
  /// so the next push moves or replaces it instead of leaving a duplicate block.
  Future<void> adoptImportedEvent({
    required String eventId,
    required String taskId,
  }) async {
    await _validAccessToken();
    await _patchEvent(
      encodedCal: Uri.encodeComponent(config.targetCalendarId),
      eventId: eventId,
      body: {
        'extendedProperties': {
          'private': {
            'sequencer_owned': 'true',
            'sequencer_task_id': taskId,
          },
        },
      },
      operation: 'Adopt imported GCal event',
    );
  }

  /// Sends an authenticated request. On HTTP 401 (token revoked or expired early)
  /// it refreshes the access token once and retries.
  Future<http.Response> _authed({
    required bool idempotent,
    required Future<http.Response> Function(Map<String, String> authHeaders)
        send,
  }) async {
    var token = await _validAccessToken();
    var resp = await _sendWithRetry(
      idempotent: idempotent,
      makeRequest: () => send({'Authorization': 'Bearer $token'}),
    );
    if (resp.statusCode != HttpStatus.unauthorized) return resp;
    token = await _forceRefresh(token);
    // A 401 means the request was not processed, so retrying is safe even for POST.
    return _sendWithRetry(
      idempotent: idempotent,
      makeRequest: () => send({'Authorization': 'Bearer $token'}),
    );
  }

  /// Marks [rejected] as expired (unless another call already replaced it) and
  /// returns a freshly refreshed access token.
  Future<String> _forceRefresh(String rejected) async {
    final account = _accountAuth;
    if (account != null) {
      if (_accountToken == rejected) _accountToken = null;
      await account.invalidate(rejected);
      return _validAccessToken();
    }
    final cached = _cachedToken;
    if (cached != null && cached.accessToken == rejected) {
      cached.expiresAtUtc = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    }
    return _validAccessToken();
  }

  Future<List<Map<String, dynamic>>> _listAllCalendars() async {
    final entries = <Map<String, dynamic>>[];
    String? pageToken;

    for (var page = 0; page < _maxGcalPages; page++) {
      final uri = Uri.parse('$_apiBase/users/me/calendarList').replace(
        queryParameters: {
          'pageToken': ?pageToken,
        },
      );
      final resp = await _authed(
        idempotent: true,
        send: (auth) => _http.get(uri, headers: auth),
      );
      _ensureSuccess(resp, 'List calendars');
      final json = _decodeJsonObject(resp.body, 'List calendars');
      final items = (json['items'] as List?) ?? const [];
      for (final item in items) {
        if (item is Map<String, dynamic>) entries.add(item);
      }
      final next = json['nextPageToken'] as String?;
      if (next == null || next.isEmpty) break;
      pageToken = next;
    }
    return entries;
  }

  Future<List<Map<String, dynamic>>> _fetchCalendarEvents({
    required String calendarId,
    required String timeMin,
    required String timeMax,
  }) async {
    final encodedCal = Uri.encodeComponent(calendarId);
    final itemsOut = <Map<String, dynamic>>[];
    String? pageToken;

    for (var page = 0; page < _maxGcalPages; page++) {
      final uri = Uri.parse('$_apiBase/calendars/$encodedCal/events').replace(
        queryParameters: {
          'timeMin': timeMin,
          'timeMax': timeMax,
          'singleEvents': 'true',
          'orderBy': 'startTime',
          'pageToken': ?pageToken,
        },
      );
      final resp = await _authed(
        idempotent: true,
        send: (auth) => _http.get(uri, headers: auth),
      );
      _ensureSuccess(resp, 'Fetch calendar events');
      final json = _decodeJsonObject(resp.body, 'Fetch calendar events');
      final items = (json['items'] as List?) ?? const [];
      for (final item in items) {
        if (item is Map<String, dynamic>) itemsOut.add(item);
      }
      final next = json['nextPageToken'] as String?;
      if (next == null || next.isEmpty) break;
      pageToken = next;
    }
    return itemsOut;
  }

  Future<Map<String, dynamic>> _createEvent({
    required Uri createUri,
    required Map<String, dynamic> body,
  }) async {
    final resp = await _authed(
      idempotent: false,
      send: (auth) => _http.post(
        createUri,
        headers: {...auth, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
    );
    _ensureSuccess(resp, 'Create GCal event');
    return _decodeJsonObject(resp.body, 'Create GCal event');
  }

  Future<void> _patchEvent({
    required String encodedCal,
    required String eventId,
    required Map<String, dynamic> body,
    required String operation,
  }) async {
    final uri = Uri.parse(
      '$_apiBase/calendars/$encodedCal/events/${Uri.encodeComponent(eventId)}',
    );
    final resp = await _authed(
      idempotent: true,
      send: (auth) => _http.patch(
        uri,
        headers: {...auth, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
    );
    _ensureSuccess(resp, operation);
  }

  Future<void> _deleteEvent({
    required String encodedCal,
    required String eventId,
  }) async {
    final encodedEvent = Uri.encodeComponent(eventId);
    final uri =
        Uri.parse('$_apiBase/calendars/$encodedCal/events/$encodedEvent');
    final resp = await _authed(
      idempotent: true,
      send: (auth) => _http.delete(uri, headers: auth),
    );
    if (resp.statusCode == HttpStatus.notFound ||
        resp.statusCode == HttpStatus.gone) {
      return;
    }
    _ensureSuccess(resp, 'Delete GCal event');
  }

  Map<String, dynamic> _buildEventBody(ScheduledSlot slot, Task? task) {
    final summary = task != null
        ? '${task.priority != null ? '(${task.priority}) ' : ''}${task.description}'
        : 'Sequencer Task';
    final todoLine = task?.toTodoLine() ?? '';
    final description =
        '$todoLine\n${config.ownershipMarker}\ntask_id:${slot.taskId}';

    return {
      'summary': summary,
      'description': description,
      'start': {'dateTime': slot.startTime.toLocalRfc3339()},
      'end': {'dateTime': slot.endTime.toLocalRfc3339()},
      'extendedProperties': {
        'private': {
          'sequencer_owned': 'true',
          'sequencer_task_id': slot.taskId,
        },
      },
    };
  }

  static void classifyEvent({
    required GoogleCalendarConfig config,
    required bool isTargetCalendar,
    bool includeNonOwned = true,
    required Map<String, dynamic> eventJson,
    required List<ProtectedBlock> protectedBlocks,
    required List<Task> importedTasks,
    required Map<String, OwnedGcalEvent> ownedEvents,
    Map<String, OwnedGcalEvent>? importedEvents,
  }) {
    if (eventJson['status'] == 'cancelled') return;

    final parsedTimes = _parseEventTimes(eventJson);
    if (parsedTimes == null) return;
    final (startNaive, endNaive, elapsedMinutes) = parsedTimes;

    final desc = (eventJson['description'] as String?) ?? '';
    final summary = (eventJson['summary'] as String?) ?? '(No title)';
    final extProps = eventJson['extendedProperties'] as Map<String, dynamic>?;
    final privateProps = extProps?['private'] as Map<String, dynamic>?;

    final isOwnedByProp =
        isTargetCalendar && privateProps?['sequencer_owned'] == 'true';

    if (isOwnedByProp) {
      final eventId = eventJson['id'] as String?;
      if (eventId != null) {
        final taskId = (privateProps?['sequencer_task_id'] as String?) ??
            _extractTaskId(desc);
        ownedEvents[eventId] = OwnedGcalEvent(
          eventId: eventId,
          taskId: taskId,
          startTime: startNaive,
          endTime: endNaive,
          summary: eventJson['summary'] as String?,
          description: eventJson['description'] as String?,
        );
      }
      return;
    }

    if (!includeNonOwned) return;

    // Ignore events marked "Free" or explicitly declined by the current user.
    if (eventJson['transparency'] == 'transparent') return;
    final attendees = eventJson['attendees'];
    if (attendees is List) {
      for (final a in attendees) {
        if (a is Map<String, dynamic> &&
            a['self'] == true &&
            a['responseStatus'] == 'declined') {
          return;
        }
      }
    }

    if (config.importCalendarTasks &&
        isTargetCalendar &&
        looksLikeTodoTxt(summary, desc)) {
      final candidateLine = looksLikeTodoTxtLine(desc)
          ? desc.split('\n').first.trim()
          : summary.trim();
      try {
        var task = Task.parseTodoLine(candidateLine, TaskSource.gcal);
        // Each recurring instance has its own event id, so it imports separately.
        final eventId = eventJson['id'] as String?;
        if (eventId != null && eventId.isNotEmpty) {
          task = task.copyWith(importKey: 'gcal:$eventId');
          importedEvents?[eventId] = OwnedGcalEvent(
            eventId: eventId,
            startTime: startNaive,
            endTime: endNaive,
            summary: eventJson['summary'] as String?,
            description: eventJson['description'] as String?,
          );
        }
        if (!RegExp(r'(?:^|\s)dur:').hasMatch(candidateLine)) {
          task = task.copyWith(
            durationMinutes: elapsedMinutes.clamp(15, maxDurationMinutes),
          );
        }
        importedTasks.add(task);
        return;
      } on TaskParseException {
        // Fall through to protected block if todo.txt parsing fails.
      }
    }

    protectedBlocks.add(ProtectedBlock(
      title: sanitizeText(summary),
      startTime: startNaive,
      endTime: endNaive,
    ));
  }

  static (CivilDateTime, CivilDateTime, int)? _parseEventTimes(
    Map<String, dynamic> eventJson,
  ) {
    final startObj = eventJson['start'] as Map<String, dynamic>?;
    final endObj = eventJson['end'] as Map<String, dynamic>?;
    final startStr = startObj?['dateTime'] as String?;
    final endStr = endObj?['dateTime'] as String?;
    if (startStr != null && endStr != null) {
      final startUtc = DateTime.tryParse(startStr);
      final endUtc = DateTime.tryParse(endStr);
      if (startUtc == null || endUtc == null) return null;

      final elapsedMinutes = endUtc.difference(startUtc).inMinutes;
      final startLocal = startUtc.toLocal();
      final endLocal = endUtc.toLocal();

      final startCivil = CivilDateTime(
        startLocal.year,
        startLocal.month,
        startLocal.day,
        startLocal.hour,
        startLocal.minute,
        startLocal.second,
      );
      var endCivil = CivilDateTime(
        endLocal.year,
        endLocal.month,
        endLocal.day,
        endLocal.hour,
        endLocal.minute,
        endLocal.second,
      );
      // Guard against DST fall-back folds collapsing or inverting civil endpoints.
      if (endUtc.isAfter(startUtc) && endCivil <= startCivil) {
        endCivil = startCivil.addMinutes(max(elapsedMinutes, 1));
      }

      return (startCivil, endCivil, elapsedMinutes);
    }

    final startDateStr = startObj?['date'] as String?;
    final endDateStr = endObj?['date'] as String?;
    if (startDateStr != null && endDateStr != null) {
      try {
        final startDate = CivilDate.parseIso(startDateStr);
        final endDate = CivilDate.parseIso(endDateStr);
        final days = startDate.daysUntil(endDate);
        if (days <= 0) return null;
        return (
          CivilDateTime(startDate.year, startDate.month, startDate.day),
          CivilDateTime(endDate.year, endDate.month, endDate.day),
          days * 24 * 60,
        );
      } on TaskParseException {
        return null;
      }
    }

    return null;
  }

  static String? _extractTaskId(String desc) {
    for (final line in desc.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('task_id:')) {
        return trimmed.substring('task_id:'.length).trim();
      }
    }
    return null;
  }

  static bool looksLikeTodoTxt(String summary, String desc) =>
      looksLikeTodoTxtLine(summary) || looksLikeTodoTxtLine(desc);

  static bool looksLikeTodoTxtLine(String text) {
    final first = text.split('\n').first.trim();
    if (first.isEmpty) return false;
    final hasPriority = first.length >= 4 &&
        first.codeUnitAt(0) == 0x28 &&
        first.codeUnitAt(2) == 0x29 &&
        first.codeUnitAt(1) >= 0x41 &&
        first.codeUnitAt(1) <= 0x5A;
    final hasTags = first.split(RegExp(r'\s+')).any((tok) =>
        tok.startsWith('dur:') ||
        tok.startsWith('due:') ||
        tok.startsWith('split:') ||
        tok.startsWith('minchunk:') ||
        tok.startsWith('window:'));
    return hasPriority || hasTags;
  }

  Future<http.Response> _sendWithRetry({
    required bool idempotent,
    required Future<http.Response> Function() makeRequest,
  }) async {
    var backoffMs = 250;
    for (var attempt = 0; attempt < _maxHttpAttempts; attempt++) {
      final isLast = attempt + 1 >= _maxHttpAttempts;
      try {
        final resp = await makeRequest().timeout(const Duration(seconds: 30));
        final status = resp.statusCode;
        final shouldRetry = status == 429 ||
            (idempotent && status >= 500) ||
            (!idempotent && status == 503);
        if (!shouldRetry || isLast) {
          return resp;
        }
        final retryAfter = int.tryParse(resp.headers['retry-after'] ?? '');
        final wait = retryAfter != null
            ? Duration(seconds: min(retryAfter, 10))
            : Duration(milliseconds: backoffMs);
        await Future<void>.delayed(wait);
      } catch (e) {
        if (!idempotent || isLast) rethrow;
        await Future<void>.delayed(Duration(milliseconds: backoffMs));
      }
      backoffMs = min(backoffMs * 2, 4000);
    }
    throw const CalendarSyncException('HTTP retry loop exhausted');
  }

  static void _ensureSuccess(http.Response resp, String operation) {
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final sanitized = sanitizeText(resp.body);
      final snippet = sanitized.length > 500
          ? '${sanitized.substring(0, 500)}...'
          : sanitized;
      throw CalendarSyncException(
        '$operation failed with HTTP ${resp.statusCode}: $snippet',
      );
    }
  }

  static String _generateRandomToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static String _pkceS256Challenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  static bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }
}
