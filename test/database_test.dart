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

    test('deleted GCal-imported task is not re-imported on next sync', () async {
      final db = await DatabaseService.connect(inMemory: true);
      try {
        final imported =
            Task.parseTodoLine('(B) From calendar dur:1h', TaskSource.gcal);
        final manual = Task.parseTodoLine('(B) Manual dur:1h', TaskSource.gui);
        expect(await db.insertNewImportedTasks([imported]), 1);
        await db.insertTask(manual);

        await db.deleteTask(imported.id);
        await db.deleteTask(manual.id);

        final again =
            Task.parseTodoLine('(B) From calendar dur:1h', TaskSource.gcal);
        expect(await db.insertNewImportedTasks([again]), 0);
        expect(await db.listOpenTasks(), isEmpty);

        // Deleting a GUI task must not block a later import with the same text.
        final sameAsManual =
            Task.parseTodoLine('(B) Manual dur:1h', TaskSource.gcal);
        expect(await db.insertNewImportedTasks([sameAsManual]), 1);
      } finally {
        await db.close();
      }
    });
  });

  group('import keys and slot history', () {
    Future<void> runImportKeyChecks(TaskStore db) async {
      Task instance(String id) => Task.parseTodoLine(
            '(B) Workout dur:1h',
            TaskSource.gcal,
          ).copyWith(importKey: 'gcal:$id');

      // Recurring instances share text but import separately.
      expect(await db.insertNewImportedTasks([instance('a'), instance('b')]), 2);
      expect(await db.insertNewImportedTasks([instance('a')]), 0);

      final open = await db.listOpenTasks();
      await db.markTaskCompleted(open.firstWhere((t) => t.importKey == 'gcal:a').id);
      expect(await db.insertNewImportedTasks([instance('a')]), 0);
      await db.deleteTask(open.firstWhere((t) => t.importKey == 'gcal:b').id);
      expect(await db.insertNewImportedTasks([instance('b')]), 0);
      expect(await db.insertNewImportedTasks([instance('c')]), 1);

      // An open manually-typed task with identical text still blocks a keyed import.
      await db.insertTask(
        Task.parseTodoLine('(C) Typed by hand', TaskSource.gui),
      );
      final keyed = Task.parseTodoLine('(C) Typed by hand', TaskSource.gcal)
          .copyWith(importKey: 'gcal:z');
      expect(await db.insertNewImportedTasks([keyed]), 0);
    }

    Future<void> runHistoryChecks(TaskStore db) async {
      final t = Task.parseTodoLine('(A) History dur:1h', TaskSource.gui);
      await db.insertTask(t);
      ScheduledSlot slot(String id, int hour) => ScheduledSlot(
            id: id,
            taskId: t.id,
            startTime: CivilDateTime(2026, 12, 8, hour),
            endTime: CivilDateTime(2026, 12, 8, hour + 1),
            chunkIndex: 0,
            hasSoftWarning: false,
          );
      await db.replaceScheduledSlots([slot('past', 8), slot('future', 14)]);
      await db.replaceScheduledSlots(
        [slot('new', 15)],
        keepEndedBefore: CivilDateTime(2026, 12, 8, 12),
      );
      final ids = (await db.listScheduledSlots()).map((s) => s.id).toList();
      expect(ids, ['past', 'new']);
    }

    test('SQLite store', () async {
      final db = await DatabaseService.connect(inMemory: true);
      try {
        await runImportKeyChecks(db);
        await runHistoryChecks(db);
      } finally {
        await db.close();
      }
    });

    test('SQLite store keeps tags that contain commas', () async {
      final db = await DatabaseService.connect(inMemory: true);
      try {
        final t = Task.parseTodoLine(
          '(A) Tagged +q4,planning +ops @home,office',
          TaskSource.gui,
        );
        await db.insertTask(t);
        final loaded = (await db.listOpenTasks()).single;
        expect(loaded.projects, ['q4,planning', 'ops']);
        expect(loaded.contexts, ['home,office']);
      } finally {
        await db.close();
      }
    });

    test('InMemoryTaskStore', () async {
      await runImportKeyChecks(InMemoryTaskStore());
      await runHistoryChecks(InMemoryTaskStore());
    });
  });

  test('InMemoryTaskStore does not re-import deleted GCal tasks', () async {
    final store = InMemoryTaskStore();
    final imported =
        Task.parseTodoLine('(B) From calendar dur:1h', TaskSource.gcal);
    expect(await store.insertNewImportedTasks([imported]), 1);
    await store.deleteTask(imported.id);
    expect(store.rawDismissedImports, contains(imported.rawTodoLine));
    final again =
        Task.parseTodoLine('(B) From calendar dur:1h', TaskSource.gcal);
    expect(await store.insertNewImportedTasks([again]), 0);
  });
}

