import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../models/calendar_models.dart';
import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import 'config_service.dart';

const String _gcalApiBase = 'https://www.googleapis.com/calendar/v3';
const String _oauthAuthUrl = 'https://accounts.google.com/o/oauth2/v2/auth';
const String _oauthTokenUrl = 'https://oauth2.googleapis.com/token';
const String _oauthScope = 'https://www.googleapis.com/auth/calendar';
const Duration _oauthTimeout = Duration(minutes: 5);
const int _maxGcalPages = 100;
const int _maxHttpAttempts = 3;
const int _gcalConcurrency = 4;

class CalendarSyncException implements Exception {
  final String message;
  const CalendarSyncException(this.message);

  @override
  String toString() => message;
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
    return _StoredToken(
      accessToken: json['access_token'] as String,
      refreshToken: json['refresh_token'] as String?,
      expiresAtUtc: DateTime.parse(json['expires_at_utc'] as String).toUtc(),
    );
  }
}

/// Detects Sequencer-owned events moved in Google Calendar relative to local [localSlots].
List<CalendarConflict> detectGcalConflicts({
  required List<Task> tasks,
  required List<ScheduledSlot> localSlots,
  required Map<String, OwnedGcalEvent> ownedEvents,
}) {
  final taskMap = <String, String>{
    for (final t in tasks) t.id: t.description,
  };
  final conflicts = <CalendarConflict>[];

  for (final slot in localSlots) {
    final evId = slot.gcalEventId;
    if (evId == null) continue;
    final ev = ownedEvents[evId];
    if (ev == null) continue;
    if (ev.startTime != slot.startTime || ev.endTime != slot.endTime) {
      conflicts.add(CalendarConflict(
        slotId: slot.id,
        taskDescription: taskMap[slot.taskId] ?? '(unknown task)',
        localStart: slot.startTime,
        localEnd: slot.endTime,
        gcalStart: ev.startTime,
        gcalEnd: ev.endTime,
      ));
    }
  }
  return conflicts;
}

class GoogleCalendarService {
  final GoogleCalendarConfig config;
  final http.Client _http;
  final String _apiBase;
  final String _tokenUrl;
  _StoredToken? _cachedToken;
  Future<String>? _refreshInFlight;

  GoogleCalendarService(
    this.config, {
    http.Client? httpClient,
    String apiBase = _gcalApiBase,
    this._tokenUrl = _oauthTokenUrl,
  })  : _http = httpClient ?? http.Client(),
        _apiBase = apiBase.replaceAll(RegExp(r'/+$'), '');

  void dispose() {
    _http.close();
  }

  Future<bool> hasStoredToken() async {
    return File(config.tokenPath).exists();
  }

  Future<bool> hasClientCredentials() async {
    return File(config.credentialsPath).exists();
  }

  Future<String?> getClientIdPreview() async {
    try {
      final secret = await _loadClientSecret();
      final id = secret.clientId.trim();
      if (id.length <= 16) return id;
      return '${id.substring(0, 8)}…${id.substring(id.length - 8)}';
    } catch (_) {
      return null;
    }
  }

  /// Saves Google OAuth Desktop App credentials atomically with `0600` permissions on POSIX.
  Future<void> saveClientCredentials({
    required String clientId,
    required String clientSecret,
  }) async {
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
    await writeFileAtomic(
      config.credentialsPath,
      utf8.encode(payload),
      restrictPermissions: true,
    );
  }

  Future<void> clearToken() async {
    _cachedToken = null;
    final file = File(config.tokenPath);
    if (await file.exists()) {
      await file.delete();
    }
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
    final file = File(config.credentialsPath);
    if (!await file.exists()) {
      throw CalendarSyncException(
        "Could not read Google OAuth credentials at '${config.credentialsPath}'. "
        'Download Desktop App OAuth JSON from Google Cloud Console.',
      );
    }
    final content = await file.readAsString();
    final parsed = jsonDecode(content) as Map<String, dynamic>;
    final installed = parsed['installed'] as Map<String, dynamic>?;
    if (installed != null) {
      return _OAuthClientSecret(
        clientId: installed['client_id'] as String,
        clientSecret: installed['client_secret'] as String,
      );
    }
    if (parsed['web'] != null) {
      throw CalendarSyncException(
        "Credentials in '${config.credentialsPath}' are for a 'web' app; "
        "Desktop App ('installed') credentials are required for loopback OAuth.",
      );
    }
    throw const CalendarSyncException(
      "Credentials JSON must contain an 'installed' Desktop App object.",
    );
  }

  /// Runs an interactive OAuth2 loopback flow with PKCE & CSRF state,
  /// opens the authorization URL in the user's browser, and caches `token.json` with `0600` permissions.
  Future<void> authenticateInteractive({
    void Function(Uri authUri)? onAuthUrlReady,
  }) async {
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
        'scope': _oauthScope,
        'access_type': 'offline',
        'prompt': 'consent',
        'state': oauthState,
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
      });

      if (onAuthUrlReady != null) {
        onAuthUrlReady(authUri);
      } else {
        await launchUrl(authUri, mode: LaunchMode.externalApplication);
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
            )
            ..close();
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
            )
            ..close();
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
            )
            ..close();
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
        Uri.parse(_tokenUrl),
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
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final expiresIn = (json['expires_in'] as num).toInt();
    final stored = _StoredToken(
      accessToken: json['access_token'] as String,
      refreshToken: json['refresh_token'] as String?,
      expiresAtUtc:
          DateTime.now().toUtc().add(Duration(seconds: max(expiresIn - 60, 0))),
    );
    final encoded = const JsonEncoder.withIndent('  ').convert(stored.toJson());
    await writeFileAtomic(
      config.tokenPath,
      utf8.encode(encoded),
      restrictPermissions: true,
    );
    _cachedToken = stored;
  }

  Future<String> _validAccessToken() async {
    var token = _cachedToken;
    if (token == null) {
      final file = File(config.tokenPath);
      if (!await file.exists()) {
        throw CalendarSyncException(
          "No OAuth token found at '${config.tokenPath}'. Please sign in to Google Calendar in Settings.",
        );
      }
      final raw = await file.readAsString();
      token = _StoredToken.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      _cachedToken = token;
    }

    if (DateTime.now().toUtc().isBefore(token.expiresAtUtc)) {
      return token.accessToken;
    }

    final inFlight = _refreshInFlight;
    if (inFlight != null) {
      return inFlight;
    }

    final refreshFuture = _refreshAccessToken(token);
    _refreshInFlight = refreshFuture;
    try {
      return await refreshFuture;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<String> _refreshAccessToken(_StoredToken token) async {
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
        Uri.parse(_tokenUrl),
        body: {
          'client_id': secret.clientId,
          'client_secret': secret.clientSecret,
          'refresh_token': refreshToken,
          'grant_type': 'refresh_token',
        },
      ),
    );
    _ensureSuccess(resp, 'OAuth token refresh');
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final expiresIn = (json['expires_in'] as num).toInt();
    token.accessToken = json['access_token'] as String;
    token.expiresAtUtc =
        DateTime.now().toUtc().add(Duration(seconds: max(expiresIn - 60, 0)));
    if (json['refresh_token'] is String) {
      token.refreshToken = json['refresh_token'] as String;
    }

    final encoded = const JsonEncoder.withIndent('  ').convert(token.toJson());
    await writeFileAtomic(
      config.tokenPath,
      utf8.encode(encoded),
      restrictPermissions: true,
    );
    _cachedToken = token;
    return token.accessToken;
  }

  /// Pulls events over the next [horizonDays] across configured (or all) calendars.
  Future<CalendarSyncState> pullCalendarState({int horizonDays = 14}) async {
    final accessToken = await _validAccessToken();
    final calendars = <(String id, bool isTarget)>[];

    if (config.readCalendarIds.isEmpty) {
      final all = await _listAllCalendars(accessToken);
      for (final c in all) {
        final id = c['id'] as String;
        final isPrimary = (c['primary'] as bool?) ?? false;
        final isTarget = id == config.targetCalendarId ||
            (config.targetCalendarId == 'primary' && isPrimary);
        calendars.add((id, isTarget));
      }
    } else {
      for (final id in config.readCalendarIds) {
        calendars.add((id, id == config.targetCalendarId));
      }
    }

    final nowUtc = DateTime.now().toUtc();
    final timeMin = nowUtc.toIso8601String();
    final timeMax =
        nowUtc.add(Duration(hours: horizonDays * 24)).toIso8601String();

    final protectedBlocks = <ProtectedBlock>[];
    final importedTasks = <Task>[];
    final ownedEvents = <String, OwnedGcalEvent>{};

    // Process calendars with bounded concurrency.
    for (var i = 0; i < calendars.length; i += _gcalConcurrency) {
      final batch = calendars.skip(i).take(_gcalConcurrency);
      final results = await Future.wait(
        batch.map((entry) async {
          final items = await _fetchCalendarEvents(
            accessToken: accessToken,
            calendarId: entry.$1,
            timeMin: timeMin,
            timeMax: timeMax,
          );
          return (entry.$2, items);
        }),
      );

      for (final (isTarget, items) in results) {
        for (final ev in items) {
          classifyEvent(
            config: config,
            isTargetCalendar: isTarget,
            eventJson: ev,
            protectedBlocks: protectedBlocks,
            importedTasks: importedTasks,
            ownedEvents: ownedEvents,
          );
        }
      }
    }

    return CalendarSyncState(
      protectedBlocks: protectedBlocks,
      importedTasks: importedTasks,
      ownedEvents: ownedEvents,
    );
  }

  /// Reconciles scheduled slots against `target_calendar_id`, reusing unchanged events,
  /// creating missing ones concurrently, rolling back on failure, and deleting stale ones.
  Future<List<ScheduledSlot>> pushSchedule({
    required List<Task> tasks,
    required List<ScheduledSlot> slots,
    required Map<String, OwnedGcalEvent> existingOwned,
  }) async {
    final accessToken = await _validAccessToken();
    final encodedCal = Uri.encodeComponent(config.targetCalendarId);
    final createUri = Uri.parse('$_apiBase/calendars/$encodedCal/events');

    final taskMap = <String, Task>{for (final t in tasks) t.id: t};
    final remainingOwned = Map<String, OwnedGcalEvent>.from(existingOwned);
    final updatedSlots = List<ScheduledSlot>.from(slots);
    final toCreate = <(int idx, Map<String, dynamic> body)>[];

    for (var idx = 0; idx < slots.length; idx++) {
      final slot = slots[idx];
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
      } else {
        toCreate.add((
          idx,
          _buildEventBody(slot, taskMap[slot.taskId]),
        ));
      }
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
              accessToken: accessToken,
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
          accessToken: accessToken,
        ).catchError((_) {});
      }
      throw CalendarSyncException(
        'Failed to create scheduled event in Google Calendar: $firstErr',
      );
    }

    final staleIds = remainingOwned.keys.toList();
    for (var i = 0; i < staleIds.length; i += _gcalConcurrency) {
      final batch = staleIds.skip(i).take(_gcalConcurrency);
      await Future.wait(
        batch.map(
          (eventId) => _deleteEvent(
            encodedCal: encodedCal,
            eventId: eventId,
            accessToken: accessToken,
          ),
        ),
      );
    }

    return updatedSlots;
  }

  Future<List<Map<String, dynamic>>> _listAllCalendars(
    String accessToken,
  ) async {
    final entries = <Map<String, dynamic>>[];
    String? pageToken;

    for (var page = 0; page < _maxGcalPages; page++) {
      final uri = Uri.parse('$_apiBase/users/me/calendarList').replace(
        queryParameters: {
          'pageToken': ?pageToken,
        },
      );
      final resp = await _sendWithRetry(
        idempotent: true,
        makeRequest: () => _http.get(
          uri,
          headers: {'Authorization': 'Bearer $accessToken'},
        ),
      );
      _ensureSuccess(resp, 'List calendars');
      final json = jsonDecode(resp.body) as Map<String, dynamic>;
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
    required String accessToken,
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
      final resp = await _sendWithRetry(
        idempotent: true,
        makeRequest: () => _http.get(
          uri,
          headers: {'Authorization': 'Bearer $accessToken'},
        ),
      );
      _ensureSuccess(resp, 'Fetch calendar events');
      final json = jsonDecode(resp.body) as Map<String, dynamic>;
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
    required String accessToken,
    required Map<String, dynamic> body,
  }) async {
    final resp = await _sendWithRetry(
      idempotent: false,
      makeRequest: () => _http.post(
        createUri,
        headers: {
          'Authorization': 'Bearer $accessToken',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(body),
      ),
    );
    _ensureSuccess(resp, 'Create GCal event');
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<void> _deleteEvent({
    required String encodedCal,
    required String eventId,
    required String accessToken,
  }) async {
    final encodedEvent = Uri.encodeComponent(eventId);
    final uri =
        Uri.parse('$_apiBase/calendars/$encodedCal/events/$encodedEvent');
    final resp = await _sendWithRetry(
      idempotent: true,
      makeRequest: () => _http.delete(
        uri,
        headers: {'Authorization': 'Bearer $accessToken'},
      ),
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
    required Map<String, dynamic> eventJson,
    required List<ProtectedBlock> protectedBlocks,
    required List<Task> importedTasks,
    required Map<String, OwnedGcalEvent> ownedEvents,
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
        );
      }
      return;
    }

    if (config.importCalendarTasks &&
        isTargetCalendar &&
        looksLikeTodoTxt(summary, desc)) {
      final candidateLine = looksLikeTodoTxtLine(desc)
          ? desc.split('\n').first.trim()
          : summary.trim();
      try {
        var task = Task.parseTodoLine(candidateLine, TaskSource.gcal);
        if (!candidateLine.contains('dur:')) {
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
    if (startStr == null || endStr == null) return null;

    final startUtc = DateTime.tryParse(startStr);
    final endUtc = DateTime.tryParse(endStr);
    if (startUtc == null || endUtc == null) return null;

    final elapsedMinutes = endUtc.difference(startUtc).inMinutes;
    final startLocal = startUtc.toLocal();
    final endLocal = endUtc.toLocal();

    return (
      CivilDateTime(
        startLocal.year,
        startLocal.month,
        startLocal.day,
        startLocal.hour,
        startLocal.minute,
        startLocal.second,
      ),
      CivilDateTime(
        endLocal.year,
        endLocal.month,
        endLocal.day,
        endLocal.hour,
        endLocal.minute,
        endLocal.second,
      ),
      elapsedMinutes,
    );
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
        tok.startsWith('window:') ||
        (tok.startsWith('+') && tok.length > 1) ||
        (tok.startsWith('@') && tok.length > 1));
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
