import 'package:material_ui/material_ui.dart';

import 'state/app_controller.dart';
import 'ui/app_shell.dart';
import 'ui/theme/sequencer_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController()..initialize();
  runApp(SequencerApp(controller: controller));
}

class SequencerApp extends StatelessWidget {
  final AppController controller;

  const SequencerApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sequencer',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: SequencerTheme.light(),
      darkTheme: SequencerTheme.dark(),
      home: AppShell(controller: controller),
    );
  }
}
