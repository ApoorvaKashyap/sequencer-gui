import 'package:flutter_test/flutter_test.dart';
import 'package:sequencer/models/task.dart';

void main() {
  group('Task.parseTodoLine', () {
    test('parses full extended todo.txt line', () {
      const line =
          '(A) Write report +work @office due:2026-12-31 dur:2h30m split:yes window:09:00-17:00';
      final task = Task.parseTodoLine(line, TaskSource.cli);

      expect(task.priority, 'A');
      expect(task.description, 'Write report');
      expect(task.projects, ['work']);
      expect(task.contexts, ['office']);
      expect(task.dueDate, const CivilDate(2026, 12, 31));
      expect(task.durationMinutes, 150);
      expect(task.isSplittable, isTrue);
      expect(
        task.preferredWindow,
        const TimeWindow(
          start: ClockTime(9, 0),
          end: ClockTime(17, 0),
        ),
      );
    });

    test('rejects invalid duration and overflow', () {
      expect(
        () => Task.parseTodoLine('Fix bug dur:abc', TaskSource.cli),
        throwsA(isA<TaskParseException>()),
      );
      expect(
        () => Task.parseTodoLine('Fix bug dur:100000000h', TaskSource.cli),
        throwsA(isA<TaskParseException>()),
      );
      expect(
        () => Task.parseTodoLine('Fix bug dur:1000h', TaskSource.cli),
        throwsA(isA<TaskParseException>()),
      );
    });

    test('rejects invalid calendar dates like Feb 30', () {
      expect(
        () => Task.parseTodoLine('Fix bug due:2026-02-30', TaskSource.cli),
        throwsA(isA<TaskParseException>()),
      );
    });

    test('strips control characters on parse', () {
      const line = '(A) Review\x1b[31m report\x07 +work\n';
      final task = Task.parseTodoLine(line, TaskSource.gcal);
      expect(task.description, 'Review[31m report');
      expect(task.rawTodoLine.contains('\x1b'), isFalse);
      expect(task.rawTodoLine.contains('\x07'), isFalse);
    });

    test('round-trips through toTodoLine', () {
      const line =
          '(B) Deep work +core @focus due:2026-12-20 dur:90m split:no minchunk:15m window:08:00-12:00';
      final task = Task.parseTodoLine(line, TaskSource.gui);
      final formatted = task.toTodoLine();
      final reparsed = Task.parseTodoLine(formatted, TaskSource.gui);

      expect(reparsed.priority, 'B');
      expect(reparsed.description, 'Deep work');
      expect(reparsed.durationMinutes, 90);
      expect(reparsed.isSplittable, isFalse);
      expect(reparsed.minChunkMinutes, 15);
      expect(reparsed.dueDate, const CivilDate(2026, 12, 20));
    });

    test('rejects completed marker when allowCompleted is false and equal window bounds', () {
      expect(
        () => Task.parseTodoLine(
          'x 2026-12-01 Finished work',
          TaskSource.gui,
          allowCompleted: false,
        ),
        throwsA(isA<TaskParseException>()),
      );
      expect(
        () => Task.parseTodoLine(
          'Task window:09:00-09:00',
          TaskSource.gui,
        ),
        throwsA(isA<TaskParseException>()),
      );
    });
  });
}

