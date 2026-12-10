import 'dart:io';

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
        final cfg = GoogleCalendarConfig.defaults(credentialsPath: credPath);
        final svc = GoogleCalendarService(cfg);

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
  });
}

