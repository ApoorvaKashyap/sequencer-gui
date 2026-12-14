import 'package:flutter_test/flutter_test.dart';
import 'package:sequencer/models/schedule.dart';
import 'package:sequencer/models/task.dart';
import 'package:sequencer/services/database_service.dart';

void main() {
  group('DatabaseService (in-memory SQLite)', () {
    test('inserts, deduplicates imports, schedules, and completes tasks', () async {
      final db = await DatabaseService.connect(inMemory: true);
      try {
        final t1 = Task.parseTodoLine('(A) Task one dur:30m', TaskSource.gui);
        final t2 = Task.parseTodoLine('(B) Task two dur:1h', TaskSource.gcal);
        await db.insertTask(t1);

        final inserted = await db.insertNewImportedTasks([t1, t2]);
        expect(inserted, 1);

        final open = await db.listOpenTasks();
        expect(open.length, 2);

        final slot = ScheduledSlot(
          id: 's1',
          taskId: t1.id,
          startTime: CivilDateTime(2026, 12, 8, 9, 0),
          endTime: CivilDateTime(2026, 12, 8, 9, 30),
          chunkIndex: 0,
          hasSoftWarning: false,
        );
        await db.replaceScheduledSlots([slot]);
        expect((await db.listScheduledSlots()).length, 1);

        await db.markTaskCompleted(t1.id);
        expect((await db.listOpenTasks()).length, 1);
        expect((await db.listScheduledSlots()), isEmpty);

        // Completed GCal-imported task must not be re-imported on next sync.
        await db.markTaskCompleted(t2.id);
        final reimported = await db.insertNewImportedTasks([t2]);
        expect(reimported, 0);
      } finally {
        await db.close();
      }
    });
  });
}

