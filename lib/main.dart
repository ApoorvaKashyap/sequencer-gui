import 'package:material_ui/material_ui.dart';

import 'state/app_controller.dart';
import 'ui/app_shell.dart';
import 'ui/theme/sequencer_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SequencerApp());
}

class SequencerApp extends StatefulWidget {
  final AppController? controller;

  const SequencerApp({super.key, this.controller});

  @override
  State<SequencerApp> createState() => _SequencerAppState();
}

class _SequencerAppState extends State<SequencerApp> {
  AppController? _ownedController;

  AppController get _effectiveController =>
      widget.controller ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = AppController()..initialize();
    }
  }

  @override
  void didUpdateWidget(covariant SequencerApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (widget.controller == null && _ownedController == null) {
        _ownedController = AppController()..initialize();
      } else if (widget.controller != null && _ownedController != null) {
        _ownedController!.dispose();
        _ownedController = null;
      }
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sequencer',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: SequencerTheme.light(),
      darkTheme: SequencerTheme.dark(),
      home: AppShell(controller: _effectiveController),
    );
  }
}
