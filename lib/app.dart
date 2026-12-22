import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/ledger_controller.dart';
import 'features/accounts/accounts_page.dart';
import 'features/budget/budget_page.dart';
import 'features/entry/entry_sheet.dart';
import 'features/home/home_page.dart';
import 'features/members/members_page.dart';
import 'features/recurring/recurring_rules_page.dart';
import 'features/settings/settings_page.dart';
import 'features/statistics/statistics_page.dart';
import 'models/ledger_models.dart';
import 'services/diagnostic_log.dart';
import 'services/notification_service.dart';
import 'services/quick_entry_bar.dart';
import 'theme/app_theme.dart';

class OneEntryApp extends StatefulWidget {
  const OneEntryApp({required this.controller, super.key});

  final LedgerController controller;

  @override
  State<OneEntryApp> createState() => _OneEntryAppState();
}

class _OneEntryAppState extends State<OneEntryApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<NotificationLaunchAction>? _notificationSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.bind(widget.controller);
    QuickEntryBar.instance.bind(widget.controller);
    _notificationSubscription = NotificationService.launchEvents.listen(
      _handleNotificationLaunch,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final NotificationLaunchAction? action =
            await NotificationService.takeLaunchAction();
        if (action != null) await _handleNotificationLaunch(action);
      } on Object {
        // Notification launch actions are optional on unsupported platforms.
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      DiagnosticLog.record(DiagnosticEvent.pause);
    }
    if (state == AppLifecycleState.resumed) {
      DiagnosticLog.record(DiagnosticEvent.resume);
      unawaited(QuickEntryBar.instance.refresh());
      unawaited(NotificationService.scheduleRecurringCheck());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    QuickEntryBar.instance.unbind(widget.controller);
    NotificationService.unbind(widget.controller);
    _notificationSubscription?.cancel();
    widget.controller.dispose();
    super.dispose();
  }

  Future<void> _push(Widget page) async {
    await _navigatorKey.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  bool _adding = false;

  Future<void> _addEntry() async {
    if (_adding) return;
    _adding = true;
    try {
      final LedgerEntry? result = await _navigatorKey.currentState!
          .push<LedgerEntry>(
            MaterialPageRoute<LedgerEntry>(
              builder: (_) => EntrySheet(controller: widget.controller),
            ),
          );
      if (result != null) {
        await _saveNewEntry(result);
      }
    } finally {
      _adding = false;
    }
  }

  Future<void> _handleRecurringNotification(LedgerEntry entry) async {
    if (!entry.recurring) return;
    try {
      await NotificationService.scheduleRecurringCheck();
      if (await NotificationService.requestPermission()) return;
    } on Object {
      // Saving an entry must not fail because a device notification API failed.
    }
    final BuildContext? notificationContext = _navigatorKey.currentContext;
    if (!mounted || notificationContext == null) return;
    ScaffoldMessenger.of(notificationContext).showSnackBar(
      const SnackBar(
        content: Text('周期账目已保存，但系统通知尚未开启'),
        action: SnackBarAction(
          label: '打开设置',
          onPressed: NotificationService.openSettings,
        ),
      ),
    );
  }

  Future<void> _editEntry(LedgerEntry entry) async {
    if (entry.type == EntryType.adjustment) return;
    final LedgerEntry? result = await _navigatorKey.currentState!
        .push<LedgerEntry>(
          MaterialPageRoute<LedgerEntry>(
            builder: (_) =>
                EntrySheet(controller: widget.controller, initial: entry),
          ),
        );
    if (result != null) {
      await _saveEditedEntry(entry, result);
    }
  }

  Future<void> _repeatEntry(LedgerEntry entry) async {
    if (entry.type == EntryType.adjustment) return;
    final LedgerEntry draft = LedgerEntry(
      id: 0,
      type: entry.type,
      amount: entry.amount,
      category: entry.category,
      occurredAt: DateTime.now(),
      note: entry.note,
      accountId: entry.accountId,
      toAccountId: entry.toAccountId,
      memberIds: List<int>.from(entry.memberIds),
      memberShares: List<MemberShare>.from(entry.memberShares),
      customSplit: entry.customSplit,
      fundings: List<EntryFunding>.from(entry.fundings),
      outsideBudget: entry.outsideBudget,
      initiatedByMemberId: entry.initiatedByMemberId,
      visibility: entry.visibility,
      visibleMemberIds: List<int>.from(entry.visibleMemberIds),
    );
    final LedgerEntry? result = await _navigatorKey.currentState!
        .push<LedgerEntry>(
          MaterialPageRoute<LedgerEntry>(
            builder: (_) =>
                EntrySheet(controller: widget.controller, draft: draft),
          ),
        );
    if (result != null) await _saveNewEntry(result);
  }

  Future<void> _handleNotificationLaunch(
    NotificationLaunchAction action,
  ) async {
    if (!mounted || _navigatorKey.currentState == null) return;
    if (action.type == 'new_entry') {
      await _addEntry();
      return;
    }
    if (action.type == 'wallet_allowances') {
      await _navigatorKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => RecurringRulesPage(controller: widget.controller),
        ),
      );
      return;
    }
    if (action.type != 'recurring_rule' || action.recurringRuleId == null) {
      return;
    }
    final List<RecurringRule> rules = widget.controller.recurringRules
        .where(
          (RecurringRule rule) =>
              rule.enabled && rule.id == action.recurringRuleId,
        )
        .toList();
    if (rules.isEmpty) return;
    final List<LedgerAccount> accounts = widget.controller.accounts
        .where((LedgerAccount account) => !account.archived)
        .toList();
    if (accounts.isEmpty) return;
    final RecurringRule rule = rules.first;
    final int accountId =
        accounts.any((LedgerAccount account) => account.id == rule.accountId)
        ? rule.accountId!
        : accounts.first.id;
    final LedgerEntry draft = LedgerEntry(
      id: 0,
      type: rule.type,
      amount: rule.amount,
      category: rule.category,
      occurredAt: DateTime.now(),
      note: rule.name,
      accountId: accountId,
    );
    final LedgerEntry? result = await _navigatorKey.currentState!
        .push<LedgerEntry>(
          MaterialPageRoute<LedgerEntry>(
            builder: (_) =>
                EntrySheet(controller: widget.controller, draft: draft),
          ),
        );
    if (result != null) await _saveNewEntry(result);
  }

  Future<void> _saveNewEntry(LedgerEntry draft) async {
    LedgerEntry? pending = draft;
    while (pending != null) {
      try {
        await widget.controller.addEntry(pending);
        await _handleRecurringNotification(pending);
        return;
      } on StateError catch (error) {
        _showEntrySaveError(error);
        pending = await _navigatorKey.currentState!.push<LedgerEntry>(
          MaterialPageRoute<LedgerEntry>(
            builder: (_) =>
                EntrySheet(controller: widget.controller, draft: pending),
          ),
        );
      }
    }
  }

  Future<void> _saveEditedEntry(LedgerEntry previous, LedgerEntry draft) async {
    LedgerEntry? pending = draft;
    while (pending != null) {
      try {
        await widget.controller.updateEntry(previous, pending);
        return;
      } on StateError catch (error) {
        _showEntrySaveError(error);
        pending = await _navigatorKey.currentState!.push<LedgerEntry>(
          MaterialPageRoute<LedgerEntry>(
            builder: (_) =>
                EntrySheet(controller: widget.controller, initial: pending),
          ),
        );
      }
    }
  }

  void _showEntrySaveError(StateError error) {
    final BuildContext? context = _navigatorKey.currentContext;
    if (context == null) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('账目未保存：${error.message}，请调整后重试')));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (BuildContext context, Widget? child) => MaterialApp(
        navigatorKey: _navigatorKey,
        title: '一笔',
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const <Locale>[Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppTheme.light(
          highContrast: widget.controller.highContrast,
          accentKey: widget.controller.themeColor,
          colorVisionMode: widget.controller.colorVisionMode,
        ),
        darkTheme: AppTheme.dark(
          highContrast: widget.controller.highContrast,
          accentKey: widget.controller.themeColor,
          colorVisionMode: widget.controller.colorVisionMode,
        ),
        themeMode: switch (widget.controller.themeMode) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        builder: (BuildContext context, Widget? child) {
          final MediaQueryData media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(widget.controller.textScale),
            ),
            child: child!,
          );
        },
        home: HomePage(
          controller: widget.controller,
          onAddEntry: _addEntry,
          onEditEntry: _editEntry,
          onDeleteEntry: widget.controller.deleteEntry,
          onRepeatEntry: _repeatEntry,
          onOpenStatistics: () =>
              _push(StatisticsPage(controller: widget.controller)),
          onOpenSettings: () =>
              _push(SettingsPage(controller: widget.controller)),
          onOpenAccounts: () =>
              _push(AccountsPage(controller: widget.controller)),
          onOpenMembers: () =>
              _push(MembersPage(controller: widget.controller)),
          onOpenBudget: (DateTime month) =>
              _push(BudgetPage(controller: widget.controller, month: month)),
        ),
      ),
    );
  }
}
