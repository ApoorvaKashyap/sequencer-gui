import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sequencer/main.dart';
import 'package:sequencer/models/schedule.dart';
import 'package:sequencer/models/task.dart';
import 'package:sequencer/services/database_service.dart';
import 'package:sequencer/state/app_controller.dart';

class _InMemoryTaskStore implements TaskStore {
  final List<Task> _tasks = [];
  List<ScheduledSlot> _slots = [];

  @override
  Future<void> insertTask(Task task) async {
    _tasks.removeWhere((t) => t.id == task.id);
    _tasks.add(task);
  }

  @override
  Future<int> insertNewImportedTasks(List<Task> tasks) async {
    var count = 0;
    final existing = _tasks.where((t) => !t.completed).map((t) => t.rawTodoLine).toSet();
    for (final t in tasks) {
      if (existing.add(t.rawTodoLine)) {
        _tasks.add(t);
        count++;
      }
    }
    return count;
  }

  @override
  Future<List<Task>> listOpenTasks() async =>
      _tasks.where((t) => !t.completed).toList();

  @override
  Future<void> markTaskCompleted(String taskId) async {
    final idx = _tasks.indexWhere((t) => t.id == taskId);
    if (idx != -1) {
      _tasks[idx] = _tasks[idx].copyWith(completed: true);
    }
    _slots.removeWhere((s) => s.taskId == taskId);
  }

  @override
  Future<void> deleteTask(String taskId) async {
    _tasks.removeWhere((t) => t.id == taskId);
    _slots.removeWhere((s) => s.taskId == taskId);
  }

  @override
  Future<List<ScheduledSlot>> listScheduledSlots() async => List.of(_slots);

  @override
  Future<void> replaceScheduledSlots(List<ScheduledSlot> slots) async {
    _slots = List.of(slots);
  }

  @override
  Future<void> applyGcalSlotUpdates(
    List<(String, CivilDateTime, CivilDateTime)> updates,
  ) async {}

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('SequencerApp initializes, adds task, and navigates tabs', (
    WidgetTester tester,
  ) async {
    final store = _InMemoryTaskStore();
    final controller = AppController();

    await controller.initialize(storeOverride: store);

    await tester.pumpWidget(SequencerApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Sequencer'), findsOneWidget);

    // Navigate to Tasks tab
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    expect(find.text('No open tasks in queue.'), findsOneWidget);

    // Open Add Task dialog and add a task
    await tester.tap(find.widgetWithText(FilledButton, 'Add Task'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .first,
      '(A) Port Flutter GUI +work dur:1h',
    );
    await tester.pump();

    await tester.tap(find.widgetWithText(FilledButton, 'Add Task').last);
    await tester.pumpAndSettle();

    expect(find.text('Port Flutter GUI'), findsOneWidget);

    // Navigate to Settings tab
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('General Scheduling'), findsOneWidget);

    controller.dispose();
  });
}
