import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/task.dart';
import '../state/app_controller.dart';
import 'theme/sequencer_theme.dart';
import 'views/preview_view.dart';
import 'views/settings_view.dart';
import 'views/tasks_view.dart';
import 'views/week_view.dart';
import 'widgets/add_task_dialog.dart';
import 'widgets/conflict_dialog.dart';

class AppShell extends StatefulWidget {
  final AppController controller;

  const AppShell({super.key, required this.controller});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _quickAddController = TextEditingController();
  bool _showingConflictDialog = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _quickAddController.dispose();
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (widget.controller.pendingConflicts.isNotEmpty &&
        !_showingConflictDialog) {
      _showingConflictDialog = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final choice = await showDialog<ConflictResolutionChoice>(
          context: context,
          barrierDismissible: false,
          builder: (_) => GcalConflictDialog(
            conflicts: widget.controller.pendingConflicts,
          ),
        );
        _showingConflictDialog = false;
        if (choice == ConflictResolutionChoice.acceptGcal) {
          await widget.controller.resolveConflictsAcceptGcal();
        } else {
          widget.controller.resolveConflictsKeepLocal();
        }
      });
    }
  }

  Future<void> _submitQuickAdd() async {
    final line = _quickAddController.text.trim();
    if (line.isEmpty) {
      await _openAddTaskDialog();
      return;
    }
    try {
      await widget.controller.addTaskFromLine(line);
      _quickAddController.clear();
    } on TaskParseException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Parse error: ${e.message}')),
        );
      }
    }
  }

  Future<void> _openAddTaskDialog() async {
    final line = await showDialog<String>(
      context: context,
      builder: (_) => const AddTaskDialog(),
    );
    if (line != null && line.trim().isNotEmpty) {
      try {
        await widget.controller.addTaskFromLine(line);
      } on TaskParseException catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Parse error: ${e.message}')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final proposalCount = ctrl.proposal?.diffs.length ?? 0;

        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.digit1, control: true):
                () => ctrl.setActiveTab(AppTab.week),
            const SingleActivator(LogicalKeyboardKey.digit2, control: true):
                () => ctrl.setActiveTab(AppTab.tasks),
            const SingleActivator(LogicalKeyboardKey.digit3, control: true):
                () => ctrl.setActiveTab(AppTab.settings),
            const SingleActivator(LogicalKeyboardKey.digit4, control: true):
                () => ctrl.setActiveTab(AppTab.preview),
            const SingleActivator(LogicalKeyboardKey.keyN, control: true):
                _openAddTaskDialog,
            const SingleActivator(LogicalKeyboardKey.keyR, control: true):
                ctrl.refreshData,
            const SingleActivator(LogicalKeyboardKey.keyG, control: true):
                ctrl.syncGoogleCalendar,
          },
          child: Focus(
            autofocus: true,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isDesktop = constraints.maxWidth >= 1024;
                return Scaffold(
                  body: !ctrl.initialized
                      ? const Center(child: CircularProgressIndicator())
                      : SafeArea(
                          child: Row(
                            children: [
                              if (isDesktop)
                                _DesktopSidebar(
                                  controller: ctrl,
                                  proposalCount: proposalCount,
                                ),
                              Expanded(
                                child: Column(
                                  children: [
                                    _TopCommandHeader(
                                      controller: ctrl,
                                      quickAddController: _quickAddController,
                                      onQuickAdd: _submitQuickAdd,
                                      onOpenDialog: _openAddTaskDialog,
                                      isCompact: !isDesktop,
                                    ),
                                    if (ctrl.isBusy)
                                      const LinearProgressIndicator(minHeight: 2),
                                    Expanded(
                                      child: switch (ctrl.activeTab) {
                                        AppTab.week => WeekView(
                                            controller: ctrl,
                                            onAddTask: _openAddTaskDialog,
                                          ),
                                        AppTab.tasks => TasksView(
                                            controller: ctrl,
                                            onAddTask: _openAddTaskDialog,
                                          ),
                                        AppTab.settings =>
                                          SettingsView(controller: ctrl),
                                        AppTab.preview =>
                                          PreviewView(controller: ctrl),
                                      },
                                    ),
                                    _StatusBar(
                                      message: ctrl.statusMessage,
                                      taskCount: ctrl.tasks.length,
                                      slotCount: ctrl.slots.length,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                  floatingActionButton: (!isDesktop &&
                          (ctrl.activeTab == AppTab.week ||
                              ctrl.activeTab == AppTab.tasks))
                      ? FloatingActionButton.extended(
                          onPressed: _openAddTaskDialog,
                          icon: const Icon(Icons.add),
                          label: const Text('Add Task'),
                        )
                      : null,
                  bottomNavigationBar: isDesktop
                      ? null
                      : NavigationBar(
                          selectedIndex: _navIndexForTab(ctrl.activeTab),
                          onDestinationSelected: (i) =>
                              ctrl.setActiveTab(_tabForNavIndex(i)),
                          destinations: [
                            const NavigationDestination(
                              icon: Icon(Icons.view_week_outlined),
                              selectedIcon: Icon(Icons.view_week),
                              label: 'Week',
                            ),
                            NavigationDestination(
                              icon: Badge.count(
                                count: ctrl.tasks.length,
                                isLabelVisible: ctrl.tasks.isNotEmpty,
                                child: const Icon(Icons.checklist_outlined),
                              ),
                              selectedIcon: const Icon(Icons.checklist),
                              label: 'Tasks',
                            ),
                            NavigationDestination(
                              icon: Badge.count(
                                count: proposalCount,
                                isLabelVisible: proposalCount > 0,
                                child: const Icon(Icons.compare_arrows_outlined),
                              ),
                              selectedIcon: const Icon(Icons.compare_arrows),
                              label: 'Reshuffle',
                            ),
                            const NavigationDestination(
                              icon: Icon(Icons.tune_outlined),
                              selectedIcon: Icon(Icons.tune),
                              label: 'Settings',
                            ),
                          ],
                        ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  static int _navIndexForTab(AppTab tab) => switch (tab) {
        AppTab.week => 0,
        AppTab.tasks => 1,
        AppTab.preview => 2,
        AppTab.settings => 3,
      };

  static AppTab _tabForNavIndex(int index) => switch (index) {
        0 => AppTab.week,
        1 => AppTab.tasks,
        2 => AppTab.preview,
        _ => AppTab.settings,
      };
}

class _DesktopSidebar extends StatelessWidget {
  final AppController controller;
  final int proposalCount;

  const _DesktopSidebar({
    required this.controller,
    required this.proposalCount,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = Theme.of(context).extension<SequencerColors>()!;

    return Container(
      width: 228,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(right: BorderSide(color: cs.outlineVariant)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.calendar_view_week,
                  color: cs.onPrimary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Sequencer',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(width: 6),
              Text(
                'v0.1',
                style: SequencerTheme.monoStyle.copyWith(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _SidebarNavItem(
            icon: Icons.view_week_outlined,
            label: 'Week',
            selected: controller.activeTab == AppTab.week,
            onTap: () => controller.setActiveTab(AppTab.week),
          ),
          const SizedBox(height: 4),
          _SidebarNavItem(
            icon: Icons.checklist_outlined,
            label: 'Tasks',
            badgeCount: controller.tasks.length,
            selected: controller.activeTab == AppTab.tasks,
            onTap: () => controller.setActiveTab(AppTab.tasks),
          ),
          const SizedBox(height: 4),
          _SidebarNavItem(
            icon: Icons.compare_arrows,
            label: 'Reshuffle',
            badgeCount: proposalCount,
            selected: controller.activeTab == AppTab.preview,
            onTap: () => controller.setActiveTab(AppTab.preview),
          ),
          const SizedBox(height: 4),
          _SidebarNavItem(
            icon: Icons.tune,
            label: 'Settings',
            selected: controller.activeTab == AppTab.settings,
            onTap: () => controller.setActiveTab(AppTab.settings),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Google Calendar',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: controller.config.googleCalendar.enabled
                            ? ext.successContainer
                            : cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        controller.config.googleCalendar.enabled
                            ? (controller.hasOAuthToken ? 'Synced' : 'Enabled')
                            : 'Off',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: controller.config.googleCalendar.enabled
                                  ? ext.onSuccessContainer
                                  : cs.onSurfaceVariant,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${controller.gcalState.protectedBlocks.length} protected events',
                  style: SequencerTheme.monoStyle.copyWith(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed:
                controller.isBusy ? null : controller.syncGoogleCalendar,
            icon: const Icon(Icons.sync, size: 16),
            label: const Text('Sync Calendar'),
          ),
        ],
      ),
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final int badgeCount;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.icon,
    required this.label,
    this.badgeCount = 0,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? cs.surfaceContainerLowest : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? cs.outlineVariant : Colors.transparent,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: selected ? cs.primary : cs.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              if (badgeCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: SequencerTheme.monoStyle.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: cs.onSecondaryContainer,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopCommandHeader extends StatelessWidget {
  final AppController controller;
  final TextEditingController quickAddController;
  final VoidCallback onQuickAdd;
  final VoidCallback onOpenDialog;
  final bool isCompact;

  const _TopCommandHeader({
    required this.controller,
    required this.quickAddController,
    required this.onQuickAdd,
    required this.onOpenDialog,
    required this.isCompact,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 12 : 20,
        vertical: 12,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        border: Border(bottom: BorderSide(color: cs.outlineVariant)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!isCompact)
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 260, maxWidth: 680),
              child: SizedBox(
                width: 480,
                child: TextField(
                  controller: quickAddController,
                  style: SequencerTheme.monoStyle.copyWith(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(
                      Icons.terminal,
                      size: 18,
                      color: cs.primary,
                    ),
                    hintText:
                        '(A) Write brief +work @office dur:2h due:2026-12-14',
                    hintStyle: SequencerTheme.monoStyle.copyWith(
                      fontSize: 12,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  onSubmitted: (_) => onQuickAdd(),
                ),
              ),
            )
          else
            Text(
              'Sequencer',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          if (!isCompact)
            OutlinedButton.icon(
              onPressed: onQuickAdd,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Queue Task'),
            ),
          IconButton(
            tooltip: 'Reload SQLite (Ctrl+R)',
            onPressed: controller.isBusy ? null : controller.refreshData,
            icon: const Icon(Icons.refresh, size: 20),
          ),
          if (isCompact)
            IconButton(
              tooltip: 'Sync Google Calendar',
              onPressed:
                  controller.isBusy ? null : controller.syncGoogleCalendar,
              icon: const Icon(Icons.sync, size: 20),
            ),
          FilledButton.icon(
            onPressed: controller.isBusy ? null : controller.generateProposal,
            icon: const Icon(Icons.auto_awesome, size: 18),
            label: const Text('Run Scheduler'),
          ),
        ],
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  final String message;
  final int taskCount;
  final int slotCount;

  const _StatusBar({
    required this.message,
    required this.taskCount,
    required this.slotCount,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '$taskCount open • $slotCount scheduled',
            style: SequencerTheme.monoStyle.copyWith(
              fontSize: 11,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
