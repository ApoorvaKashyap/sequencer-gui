import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sequencer/models/config.dart';
import 'package:sequencer/services/calendar_service.dart';
import 'package:sequencer/services/google_account_auth.dart';

/// Stands in for Google Sign-In / Play services in tests.
class _FakeAccountAuth implements GoogleAccountAuth {
  _FakeAccountAuth({this.isConfigured = true, this.signedIn = true});

  @override
  final bool isConfigured;
  bool signedIn;
  List<String> tokens = ['token-1', 'token-2'];
  final List<String> calls = [];
  List<String>? signInScopes;

  @override
  Future<bool> isSignedIn() async => signedIn;

  @override
  Future<String?> signedInEmail() async => signedIn ? 'me@example.com' : null;

  @override
  Future<void> signIn(List<String> scopes) async {
    calls.add('signIn');
    signInScopes = scopes;
    signedIn = true;
  }

  @override
  Future<String?> accessToken(List<String> scopes) async {
    calls.add('accessToken');
    return tokens.isEmpty ? null : tokens.first;
  }

  @override
  Future<void> invalidate(String accessToken) async {
    calls.add('invalidate:$accessToken');
    tokens.remove(accessToken);
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    signedIn = false;
  }
}

void main() {
  group('GoogleCalendarService with account sign-in (Android path)', () {
    late HttpServer server;
    late List<String> seenAuth;

    setUp(() async {
      seenAuth = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final auth = req.headers.value('authorization') ?? '';
        seenAuth.add(auth);
        if (auth == 'Bearer token-1') {
          req.response.statusCode = HttpStatus.unauthorized;
        } else {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'items': <Object>[]}));
        }
        await req.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    GoogleCalendarService service(_FakeAccountAuth auth) => GoogleCalendarService(
          GoogleCalendarConfig.defaults().copyWith(
            enabled: true,
            targetCalendarId: 'cal',
            readCalendarIds: ['cal'],
          ),
          apiBase: 'http://127.0.0.1:${server.port}',
          accountAuth: auth,
        );

    test('reports status from the account and needs no client secret', () async {
      final auth = _FakeAccountAuth();
      final svc = service(auth);
      expect(await svc.hasClientCredentials(), isTrue);
      expect(await svc.hasStoredToken(), isTrue);
      expect(await svc.getClientIdPreview(), 'me@example.com');
      expect(svc.accountSignInConfigured, isTrue);
      await expectLater(
        svc.saveClientCredentials(clientId: 'x', clientSecret: 'y'),
        throwsA(isA<CalendarSyncException>()),
      );
      expect(
        await service(_FakeAccountAuth(isConfigured: false)).hasClientCredentials(),
        isFalse,
      );
      svc.dispose();
    });

    test('signs in with the least-privilege calendar scopes', () async {
      final auth = _FakeAccountAuth(signedIn: false);
      final svc = service(auth);
      await svc.authenticateInteractive();
      expect(auth.signInScopes, [
        'https://www.googleapis.com/auth/calendar.readonly',
        'https://www.googleapis.com/auth/calendar.events',
      ]);
      expect(await svc.hasStoredToken(), isTrue);
      svc.dispose();
    });

    test('invalidates a rejected token and retries with a fresh one', () async {
      final auth = _FakeAccountAuth();
      final svc = service(auth);
      final state = await svc.pullCalendarState(horizonDays: 1);
      expect(state.protectedBlocks, isEmpty);
      expect(seenAuth, ['Bearer token-1', 'Bearer token-2']);
      expect(auth.calls, contains('invalidate:token-1'));

      // The fresh token is cached for later requests.
      auth.calls.clear();
      await svc.pullCalendarState(horizonDays: 1);
      expect(auth.calls, isEmpty);
      svc.dispose();
    });

    test('explains when the user must sign in or re-approve access', () async {
      final signedOut = _FakeAccountAuth(signedIn: false);
      await expectLater(
        service(signedOut).pullCalendarState(),
        throwsA(isA<CalendarSyncException>()
            .having((e) => e.message, 'message', contains('Not signed in'))),
      );

      final revoked = _FakeAccountAuth()..tokens = [];
      await expectLater(
        service(revoked).pullCalendarState(),
        throwsA(isA<CalendarSyncException>()
            .having((e) => e.message, 'message', contains('approved again'))),
      );
    });

    test('sign out goes through the account provider', () async {
      final auth = _FakeAccountAuth();
      final svc = service(auth);
      await svc.clearToken();
      expect(auth.calls, ['signOut']);
      expect(await svc.hasStoredToken(), isFalse);
      svc.dispose();
    });
  });
}
