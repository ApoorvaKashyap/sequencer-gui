import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sequencer/models/calendar_models.dart';
import 'package:sequencer/models/config.dart';
import 'package:sequencer/models/schedule.dart';
import 'package:sequencer/models/task.dart';
import 'package:sequencer/services/calendar_service.dart';

void main() {
  group('GoogleCalendarService classification & conflicts', () {
    test('classifies owned, imported todo.txt, and protected events', () {
      final cfg = GoogleCalendarConfig.defaults().copyWith(
        enabled: true,
        importCalendarTasks: true,
      );
      final protectedBlocks = <ProtectedBlock>[];
      final importedTasks = <Task>[];
      final ownedEvents = <String, OwnedGcalEvent>{};

      // 1. Sequencer-owned event
      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'ev1',
          'status': 'confirmed',
          'summary': '(A) My Task',
          'start': {'dateTime': '2026-12-08T10:00:00Z'},
          'end': {'dateTime': '2026-12-08T11:00:00Z'},
          'extendedProperties': {
            'private': {
              'sequencer_owned': 'true',
              'sequencer_task_id': 'task-1',
            },
          },
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      // 2. Imported todo.txt event
      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'ev2',
          'status': 'confirmed',
          'summary': '(B) Review PR +eng @work',
          'start': {'dateTime': '2026-12-08T12:00:00Z'},
          'end': {'dateTime': '2026-12-08T12:45:00Z'},
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      // 3. External protected event
      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'ev3',
          'status': 'confirmed',
          'summary': 'Dentist Appointment',
          'start': {'dateTime': '2026-12-08T15:00:00Z'},
          'end': {'dateTime': '2026-12-08T16:00:00Z'},
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      expect(ownedEvents.containsKey('ev1'), isTrue);
      expect(ownedEvents['ev1']!.taskId, 'task-1');
      expect(importedTasks.length, 1);
      expect(importedTasks.first.description, 'Review PR');
      expect(importedTasks.first.durationMinutes, 45);
      expect(protectedBlocks.length, 1);
      expect(protectedBlocks.first.title, 'Dentist Appointment');
    });

    test('detects moved owned GCal events as conflicts', () {
      final task = Task.parseTodoLine('(A) Write docs dur:1h', TaskSource.gui);
      final slot = ScheduledSlot(
        id: 'slot-1',
        taskId: task.id,
        startTime: CivilDateTime(2026, 12, 8, 9, 0),
        endTime: CivilDateTime(2026, 12, 8, 10, 0),
        chunkIndex: 0,
        gcalEventId: 'gcal-1',
        hasSoftWarning: false,
      );
      final owned = {
        'gcal-1': OwnedGcalEvent(
          eventId: 'gcal-1',
          taskId: task.id,
          startTime: CivilDateTime(2026, 12, 8, 11, 0),
          endTime: CivilDateTime(2026, 12, 8, 12, 0),
        ),
      };

      final conflicts = detectGcalConflicts(
        tasks: [task],
        localSlots: [slot],
        ownedEvents: owned,
      );
      expect(conflicts.length, 1);
      expect(conflicts.first.slotId, 'slot-1');
      expect(conflicts.first.gcalStart, CivilDateTime(2026, 12, 8, 11, 0));
    });

    test('saves and parses Desktop App OAuth credentials with 0600 permissions', () async {
      final dir = await Directory.systemTemp.createTemp('seq_cred_test_');
      try {
        final credPath = p.join(dir.path, 'credentials.json');
        final cfg = GoogleCalendarConfig.defaults();
        final svc = GoogleCalendarService(cfg, storageDirOverride: dir.path);

        expect(await svc.hasClientCredentials(), isFalse);
        await svc.saveClientCredentials(
          clientId: '1234567890-test.apps.googleusercontent.com',
          clientSecret: 'GOCSPX-secret-value',
        );
        expect(await svc.hasClientCredentials(), isTrue);

        final preview = await svc.getClientIdPreview();
        expect(preview, contains('12345678'));

        if (Platform.isLinux || Platform.isMacOS) {
          final stat = await FileStat.stat(credPath);
          expect(stat.mode & 0x1FF, 0x180); // 0600
        }

        final (id, secret) = GoogleCalendarService.parseCredentialsJson(
          await File(credPath).readAsString(),
        );
        expect(id, '1234567890-test.apps.googleusercontent.com');
        expect(secret, 'GOCSPX-secret-value');
        svc.dispose();
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('handles all-day blocks and ignores transparent or declined events', () {
      final cfg = GoogleCalendarConfig.defaults().copyWith(enabled: true);
      final protectedBlocks = <ProtectedBlock>[];
      final importedTasks = <Task>[];
      final ownedEvents = <String, OwnedGcalEvent>{};

      // All-day PTO event
      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'allday-1',
          'status': 'confirmed',
          'summary': 'Out of Office',
          'start': {'date': '2026-12-10'},
          'end': {'date': '2026-12-11'},
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      // Transparent (Free) event
      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'free-1',
          'status': 'confirmed',
          'transparency': 'transparent',
          'summary': 'Optional Info Session',
          'start': {'dateTime': '2026-12-10T10:00:00Z'},
          'end': {'dateTime': '2026-12-10T11:00:00Z'},
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      // Declined event
      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'declined-1',
          'status': 'confirmed',
          'summary': 'Declined Meeting',
          'start': {'dateTime': '2026-12-10T12:00:00Z'},
          'end': {'dateTime': '2026-12-10T13:00:00Z'},
          'attendees': [
            {'self': true, 'responseStatus': 'declined'},
          ],
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      expect(protectedBlocks.length, 1);
      expect(protectedBlocks.single.title, 'Out of Office');
      expect(protectedBlocks.single.startTime, CivilDateTime(2026, 12, 10, 0, 0));
      expect(protectedBlocks.single.endTime, CivilDateTime(2026, 12, 11, 0, 0));
    });

    test('rejects spoofed marker without private extended property and keeps @/+ meetings protected', () {
      final cfg = GoogleCalendarConfig.defaults().copyWith(
        enabled: true,
        importCalendarTasks: true,
      );
      final protectedBlocks = <ProtectedBlock>[];
      final importedTasks = <Task>[];
      final ownedEvents = <String, OwnedGcalEvent>{};

      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'spoof-1',
          'status': 'confirmed',
          'summary': 'External Invite',
          'description': 'Details\n[sequencer]\ntask_id:fake-id',
          'start': {'dateTime': '2026-12-08T10:00:00Z'},
          'end': {'dateTime': '2026-12-08T11:00:00Z'},
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      GoogleCalendarService.classifyEvent(
        config: cfg,
        isTargetCalendar: true,
        eventJson: {
          'id': 'lunch-1',
          'status': 'confirmed',
          'summary': 'Lunch @cafe',
          'description': 'Team catchup +Q4',
          'start': {'dateTime': '2026-12-08T12:00:00Z'},
          'end': {'dateTime': '2026-12-08T13:00:00Z'},
        },
        protectedBlocks: protectedBlocks,
        importedTasks: importedTasks,
        ownedEvents: ownedEvents,
      );

      expect(ownedEvents, isEmpty);
      expect(importedTasks, isEmpty);
      expect(protectedBlocks.length, 2);
    });

    test('pullCalendarState paginates, retries 429, and rejects malformed JSON with CalendarSyncException', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dir = await Directory.systemTemp.createTemp('seq_pull_test_');
      try {
        var eventReqStep = 0;
        server.listen((req) async {
          if (req.uri.path == '/calendars/primary') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'id': 'primary'}));
            await req.response.close();
            return;
          }

          eventReqStep++;
          if (eventReqStep == 1) {
            req.response
              ..statusCode = HttpStatus.tooManyRequests
              ..headers.set('retry-after', '0');
            await req.response.close();
          } else if (eventReqStep == 2) {
            expect(req.uri.queryParameters['pageToken'], isNull);
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'items': [
                  {
                    'id': 'm1',
                    'status': 'confirmed',
                    'summary': 'Meeting 1',
                    'start': {'dateTime': '2026-12-08T10:00:00Z'},
                    'end': {'dateTime': '2026-12-08T11:00:00Z'},
                  }
                ],
                'nextPageToken': 'p2',
              }));
            await req.response.close();
          } else if (eventReqStep == 3) {
            expect(req.uri.queryParameters['pageToken'], 'p2');
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'items': [
                  {
                    'id': 'm2',
                    'status': 'confirmed',
                    'summary': 'Meeting 2',
                    'start': {'dateTime': '2026-12-08T12:00:00Z'},
                    'end': {'dateTime': '2026-12-08T13:00:00Z'},
                  }
                ],
              }));
            await req.response.close();
          } else {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write('not-valid-json');
            await req.response.close();
          }
        });

        final tokenFile = File(p.join(dir.path, 'token.json'));
        await tokenFile.writeAsString(jsonEncode({
          'access_token': 'test-access',
          'refresh_token': null,
          'expires_at_utc':
              DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
        }));

        final baseUrl = 'http://127.0.0.1:${server.port}';
        final svc = GoogleCalendarService(
          GoogleCalendarConfig.defaults().copyWith(enabled: true),
          apiBase: baseUrl,
          tokenUrl: baseUrl,
          storageDirOverride: dir.path,
        );

        final state = await svc.pullCalendarState(horizonDays: 7);
        expect(state.protectedBlocks.map((b) => b.title).toList(), [
          'Meeting 1',
          'Meeting 2',
        ]);

        await expectLater(
          () => svc.pullCalendarState(horizonDays: 7),
          throwsA(isA<CalendarSyncException>()),
        );
        svc.dispose();
      } finally {
        await server.close(force: true);
        await dir.delete(recursive: true);
      }
    });

    test('pushSchedule reuses unchanged events, creates missing, and deletes stale', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dir = await Directory.systemTemp.createTemp('seq_push_test_');
      final ops = <String>[];
      try {
        server.listen((req) async {
          ops.add('${req.method} ${req.uri.path}');
          if (req.method == 'POST') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'id': 'new_ev_2', 'status': 'confirmed'}));
            await req.response.close();
          } else if (req.method == 'DELETE') {
            req.response.statusCode = HttpStatus.noContent;
            await req.response.close();
          } else {
            req.response.statusCode = HttpStatus.badRequest;
            await req.response.close();
          }
        });

        final tokenFile = File(p.join(dir.path, 'token.json'));
        await tokenFile.writeAsString(jsonEncode({
          'access_token': 'test-access',
          'refresh_token': null,
          'expires_at_utc':
              DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
        }));

        final baseUrl = 'http://127.0.0.1:${server.port}';
        final svc = GoogleCalendarService(
          GoogleCalendarConfig.defaults().copyWith(enabled: true),
          apiBase: baseUrl,
          tokenUrl: baseUrl,
          storageDirOverride: dir.path,
        );

        final t1 = Task.parseTodoLine('(A) Keep me dur:1h', TaskSource.gui);
        final t2 = Task.parseTodoLine('(B) Create me dur:1h', TaskSource.gui);
        final s1Start = CivilDateTime(2026, 12, 8, 9, 0);
        final s1End = CivilDateTime(2026, 12, 8, 10, 0);
        final s2Start = CivilDateTime(2026, 12, 8, 10, 0);
        final s2End = CivilDateTime(2026, 12, 8, 11, 0);

        final existingOwned = {
          'keep_ev_1': OwnedGcalEvent(
            eventId: 'keep_ev_1',
            taskId: t1.id,
            startTime: s1Start,
            endTime: s1End,
          ),
          'stale_ev_99': OwnedGcalEvent(
            eventId: 'stale_ev_99',
            taskId: 'old-task',
            startTime: s2Start,
            endTime: s2End,
          ),
        };

        final desired = [
          ScheduledSlot(
            id: 'slot-1',
            taskId: t1.id,
            startTime: s1Start,
            endTime: s1End,
            chunkIndex: 0,
            hasSoftWarning: false,
          ),
          ScheduledSlot(
            id: 'slot-2',
            taskId: t2.id,
            startTime: s2Start,
            endTime: s2End,
            chunkIndex: 0,
            hasSoftWarning: false,
          ),
        ];

        final updated = await svc.pushSchedule(
          tasks: [t1, t2],
          slots: desired,
          existingOwned: existingOwned,
        );
        expect(updated[0].gcalEventId, 'keep_ev_1');
        expect(updated[1].gcalEventId, 'new_ev_2');
        expect(ops, [
          'POST /calendars/primary/events',
          'DELETE /calendars/primary/events/stale_ev_99',
        ]);
        svc.dispose();
      } finally {
        await server.close(force: true);
        await dir.delete(recursive: true);
      }
    });

    test('stores OAuth credentials in FlutterSecureStorage when no dir override is given', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlutterSecureStorage.setMockInitialValues({});
      final svc = GoogleCalendarService(GoogleCalendarConfig.defaults());
      try {
        expect(await svc.hasClientCredentials(), isFalse);
        await svc.saveClientCredentials(
          clientId: '1234567890-secure.apps.googleusercontent.com',
          clientSecret: 'GOCSPX-secure-secret',
        );
        expect(await svc.hasClientCredentials(), isTrue);
        final preview = await svc.getClientIdPreview();
        expect(preview, contains('12345678'));
      } finally {
        svc.dispose();
      }
    });
  });
}

