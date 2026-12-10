import 'task_store.dart';

class DatabaseService {
  static Future<TaskStore> connect(String dbPath) async {
    return InMemoryTaskStore();
  }
}

