import 'package:flutter/material.dart';

import '../../data/ledger_controller.dart';
import '../../data/ledger_repository.dart';
import '../../models/ledger_models.dart';
import '../../services/notification_service.dart';
import '../../theme/app_theme.dart';

part 'allowance_editor.dart';

class RecurringRulesPage extends StatelessWidget {
  const RecurringRulesPage({required this.controller, super.key});
  final LedgerController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (BuildContext context, Widget? child) => Scaffold(
      appBar: AppBar(
        title: const Text('周期账目'),
        centerTitle: true,
        actions: <Widget>[
          IconButton(
            onPressed: () => _edit(context),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body:
          controller.recurringRules.isEmpty &&
              controller.walletAllowances.isEmpty
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: .10),
                      child: Icon(
                        Icons.event_repeat_outlined,
                        size: 30,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      '还没有周期账目',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '房租、订阅等固定收支可以在到期时提醒你确认记账。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: () => _edit(context),
                      icon: const Icon(Icons.add),
                      label: const Text('新增周期账目'),
                    ),
                    _allowanceButton(context),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
              children: <Widget>[
                _allowanceButton(context),
                for (final rule in controller.walletAllowances)
                  _AllowanceTile(
                    rule,
                    controller,
                    _scheduleAllowance,
                    key: ValueKey(rule.uuid),
                  ),
                if (controller.recurringRules.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      '到期时发送提醒，确认后仍由你手动记账',
                      style: TextStyle(fontSize: 12, color: Color(0xFF8A9099)),
                    ),
                  ),
                ...controller.recurringRules.map(
                  (rule) => _RuleTile(
                    rule: rule,
                    onTap: () => _edit(context, rule),
                    onDelete: () => _delete(context, rule),
                    onToggle: (value) => _toggle(context, rule, value),
                  ),
                ),
              ],
            ),
    ),
  );

  Widget _allowanceButton(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.account_balance_wallet_outlined),
    label: const Text('定期分配荷包'),
    onPressed: () async {
      final members = controller.members.where((m) => !m.archived).toList();
      if (members.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先添加成员')));
        return;
      }
      final result = await showModalBottomSheet<(int, int, String, DateTime)>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _AllowanceEditor(members),
      );
      if (result == null || !context.mounted) return;
      try {
        await controller.addAllowance(
          memberId: result.$1,
          cents: result.$2,
          frequency: result.$3,
          start: result.$4,
        );
      } on StateError catch (e) {
        if (context.mounted)
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(e.message)));
        return;
      }
      if (context.mounted) await _scheduleAllowance(context);
    },
  );

  Future<void> _scheduleAllowance(BuildContext context) async {
    try {
      await NotificationService.scheduleRecurringCheck();
      if (context.mounted) await _ensureNotificationAccess(context);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('计划已保存，通知设置失败，请在周期账目中查看待分配计划')),
        );
      }
    }
  }

  Future<void> _edit(BuildContext context, [RecurringRule? rule]) async {
    final TextEditingController name = TextEditingController(
      text: rule?.name ?? '',
    );
    final TextEditingController amount = TextEditingController(
      text: rule == null ? '' : rule.amount.toStringAsFixed(2),
    );
    EntryType type = rule?.type ?? EntryType.expense;
    String frequency = rule?.frequency ?? 'month';
    String category =
        rule?.category ??
        (controller.categoriesFor(type).isEmpty
            ? '其他'
            : controller.categoriesFor(type).first.name);
    final bool? save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(
                    height: 52,
                    child: Row(
                      children: <Widget>[
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消'),
                        ),
                        Expanded(
                          child: Text(
                            rule == null ? '新增周期账目' : '编辑周期账目',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 22),
                    child: Column(
                      children: <Widget>[
                        TextField(
                          controller: name,
                          autofocus: false,
                          decoration: const InputDecoration(labelText: '名称'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: amount,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: '金额',
                            prefixText: '¥ ',
                          ),
                        ),
                        const SizedBox(height: 12),
                        SegmentedButton<EntryType>(
                          segments: const <ButtonSegment<EntryType>>[
                            ButtonSegment(
                              value: EntryType.expense,
                              label: Text('支出'),
                            ),
                            ButtonSegment(
                              value: EntryType.income,
                              label: Text('收入'),
                            ),
                          ],
                          selected: <EntryType>{type},
                          onSelectionChanged: (value) => setDialogState(() {
                            type = value.first;
                            final available = controller.categoriesFor(type);
                            if (!available.any(
                                  (item) => item.name == category,
                                ) &&
                                available.isNotEmpty) {
                              category = available.first.name;
                            }
                          }),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: frequency,
                          decoration: const InputDecoration(labelText: '周期'),
                          items:
                              const <MapEntry<String, String>>[
                                    MapEntry('day', '每天'),
                                    MapEntry('week', '每周'),
                                    MapEntry('month', '每月'),
                                    MapEntry('year', '每年'),
                                  ]
                                  .map(
                                    (item) => DropdownMenuItem(
                                      value: item.key,
                                      child: Text(item.value),
                                    ),
                                  )
                                  .toList(),
                          onChanged: (value) => setDialogState(
                            () => frequency = value ?? frequency,
                          ),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: category,
                          decoration: const InputDecoration(labelText: '分类'),
                          items: controller
                              .categoriesFor(type)
                              .map(
                                (item) => DropdownMenuItem(
                                  value: item.name,
                                  child: Text(item.name),
                                ),
                              )
                              .toList(),
                          onChanged: (value) => setDialogState(
                            () => category = value ?? category,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final String title = name.text.trim();
    final double value = double.tryParse(amount.text) ?? 0;
    if (save != true || title.isEmpty || value <= 0) return;
    final RecurringRule next = RecurringRule(
      id: rule?.id ?? 0,
      name: title,
      type: type,
      amount: value,
      frequency: frequency,
      anchorDate: rule?.anchorDate ?? DateTime.now(),
      accountId: null,
      category: category,
      enabled: rule?.enabled ?? true,
    );
    await controller.saveRecurringRule(next);
    await NotificationService.scheduleRecurringCheck();
    if (next.enabled && context.mounted) {
      await _ensureNotificationAccess(context);
    }
  }

  Future<void> _toggle(
    BuildContext context,
    RecurringRule rule,
    bool enabled,
  ) async {
    await controller.saveRecurringRule(_copy(rule, enabled: enabled));
    await NotificationService.scheduleRecurringCheck();
    if (enabled && context.mounted) {
      await _ensureNotificationAccess(context);
    }
  }

  Future<bool> _ensureNotificationAccess(BuildContext context) async {
    if (await NotificationService.requestPermission()) return true;
    if (!context.mounted) return false;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('周期账目已保存，但系统通知尚未开启'),
        action: SnackBarAction(
          label: '打开设置',
          onPressed: () {
            NotificationService.openSettings();
          },
        ),
      ),
    );
    return false;
  }

  Future<void> _delete(BuildContext context, RecurringRule rule) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除「${rule.name}」？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteRecurringRule(rule.id);
      await NotificationService.scheduleRecurringCheck();
    }
  }

  RecurringRule _copy(RecurringRule rule, {required bool enabled}) =>
      RecurringRule(
        id: rule.id,
        name: rule.name,
        type: rule.type,
        amount: rule.amount,
        frequency: rule.frequency,
        anchorDate: rule.anchorDate,
        accountId: rule.accountId,
        category: rule.category,
        enabled: enabled,
      );
}

class _RuleTile extends StatelessWidget {
  const _RuleTile({
    required this.rule,
    required this.onTap,
    required this.onDelete,
    required this.onToggle,
  });
  final RecurringRule rule;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 9),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(14),
    ),
    child: ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        child: Icon(
          rule.type == EntryType.expense
              ? Icons.arrow_upward
              : Icons.arrow_downward,
        ),
      ),
      title: Text(rule.name),
      subtitle: Text('${_frequencyName(rule.frequency)}（${rule.category}）'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '¥${rule.amount.toStringAsFixed(2)}',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: rule.type == EntryType.expense
                  ? AppTheme.ledgerOf(context).expense
                  : AppTheme.ledgerOf(context).income,
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (value) =>
                value == 'toggle' ? onToggle(!rule.enabled) : onDelete(),
            itemBuilder: (context) => <PopupMenuEntry<String>>[
              PopupMenuItem(
                value: 'toggle',
                child: Text(rule.enabled ? '停用' : '启用'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('删除')),
            ],
          ),
        ],
      ),
    ),
  );

  String _frequencyName(String value) => switch (value) {
    'day' => '每天',
    'week' => '每周',
    'year' => '每年',
    _ => '每月',
  };
}
