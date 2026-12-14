import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sequencer/main.dart';
import 'package:sequencer/services/task_store.dart';
import 'package:sequencer/state/app_controller.dart';

void main() {
  testWidgets('SequencerApp initializes, adds task, and navigates tabs', (
    WidgetTester tester,
  ) async {
    final store = InMemoryTaskStore();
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

    // Structured Form keeps literal todo-like tokens in description untouched
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add Task'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Structured Form'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Description *'),
      '2026-12-20 Fix dur:invalid @home',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add Task').last);
    await tester.pumpAndSettle();
    expect(find.text('2026-12-20 Fix dur:invalid @home'), findsOneWidget);

    controller.dispose();
  });
}
