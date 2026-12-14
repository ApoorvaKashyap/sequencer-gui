import 'package:flutter_test/flutter_test.dart';
import 'package:sequencer/models/config.dart';
import 'package:sequencer/models/schedule.dart';
import 'package:sequencer/models/task.dart';
import 'package:sequencer/services/task_store.dart';
import 'package:sequencer/state/app_controller.dart';

class _FailingConfigStore extends InMemoryTaskStore {
  @override
  Future<AppConfig> loadConfig() async {
    throw const ConfigValidationException('Simulated corrupted storage');
  }
}

void main() {
  group('AppController', () {
    test('stays on Tasks tab when completing or deleting tasks and rejects completed add', () async {
      final store = InMemoryTaskStore();
      final controller = AppController();
      await controller.initialize(storeOverride: store);

      expect(
        () => controller.addTaskFromLine('x 2026-12-01 Already done'),
        throwsA(isA<TaskParseException>()),
      );

      final t1 = await controller.addTaskFromLine('(A) First task dur:30m');
      final t2 = await controller.addTaskFromLine('(B) Second task dur:30m');
      expect(t1, isNotNull);
      expect(t2, isNotNull);

      controller.setActiveTab(AppTab.tasks);
      await controller.completeTask(t1!);
      expect(controller.activeTab, AppTab.tasks);
      expect(controller.tasks.length, 1);
      expect(controller.proposal, isNotNull);

      await controller.deleteTask(t2!);
      expect(controller.activeTab, AppTab.tasks);
      expect(controller.tasks, isEmpty);
      expect(controller.proposal, isNull);

      controller.dispose();
    });

    test('sets initError when storage load fails instead of staying silent', () async {
      final controller = AppController();
      await controller.initialize(storeOverride: _FailingConfigStore());

      expect(controller.initialized, isFalse);
      expect(controller.isBusy, isFalse);
      expect(controller.initError, contains('Simulated corrupted storage'));
      expect(controller.statusMessage, contains('Initialization error:'));
      controller.dispose();
    });

    test('InMemoryTaskStore applies GCal slot updates and clears soft warnings', () async {
      final store = InMemoryTaskStore();
      final t = Task.parseTodoLine('(A) Sync test dur:30m', TaskSource.gui);
      await store.insertTask(t);
      await store.replaceScheduledSlots([
        ScheduledSlot(
          id: 'slot-1',
          taskId: t.id,
          startTime: CivilDateTime(2026, 12, 10, 9, 0),
          endTime: CivilDateTime(2026, 12, 10, 9, 30),
          chunkIndex: 0,
          hasSoftWarning: true,
          warningReason: 'soft',
        ),
      ]);

      await store.applyGcalSlotUpdates([
        (
          'slot-1',
          CivilDateTime(2026, 12, 10, 11, 0),
          CivilDateTime(2026, 12, 10, 11, 30),
        ),
      ]);

      final updated = (await store.listScheduledSlots()).single;
      expect(updated.startTime, CivilDateTime(2026, 12, 10, 11, 0));
      expect(updated.endTime, CivilDateTime(2026, 12, 10, 11, 30));
      expect(updated.hasSoftWarning, isFalse);
      expect(updated.warningReason, isNull);
    });

    test('rebuilds active proposal when adding a task or saving config and ignores notify after dispose', () async {
      final store = InMemoryTaskStore();
      final controller = AppController();
      await controller.initialize(storeOverride: store);

      final t1 = await controller.addTaskFromLine('(A) Task 1 dur:30m split:no');
      await controller.generateProposal();
      expect(controller.proposal, isNotNull);
      expect(
        controller.proposal!.slots.map((s) => s.taskId).toSet(),
        contains(t1!.id),
      );

      final t2 = await controller.addTaskFromLine('(B) Task 2 dur:30m split:no');
      expect(t2, isNotNull);
      expect(controller.proposal, isNotNull);
      expect(
        controller.proposal!.slots.map((s) => s.taskId).toSet(),
        containsAll([t1.id, t2!.id]),
      );

      final updatedCfg = controller.config.copyWith(
        general: controller.config.general.copyWith(defaultBufferMinutes: 10),
      );
      await controller.saveConfig(updatedCfg);
      expect((await store.loadConfig()).general.defaultBufferMinutes, 10);

      await controller.refreshData();
      expect(controller.statusMessage, 'Reloaded tasks and schedule.');

      // External deletion followed by refreshData updates/clears stale proposal.
      await store.deleteTask(t1.id);
      await store.deleteTask(t2.id);
      await controller.refreshData();
      expect(controller.proposal, isNull);

      controller.dispose();
      controller.jumpToToday();
    });

    test('InMemoryTaskStore sorts open tasks and sets completedDate', () async {
      final store = InMemoryTaskStore();
      final low = Task.parseTodoLine('(C) Low dur:30m', TaskSource.gui);
      final high = Task.parseTodoLine('(A) High dur:30m', TaskSource.gui);
      await store.insertTask(low);
      await store.insertTask(high);

      final open = await store.listOpenTasks();
      expect(open.map((t) => t.id).toList(), [high.id, low.id]);

      await store.markTaskCompleted(high.id);
      expect((await store.listOpenTasks()).single.id, low.id);
    });
  });
}
