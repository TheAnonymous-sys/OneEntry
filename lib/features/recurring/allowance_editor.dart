part of 'recurring_rules_page.dart';

const _periods = {'day': '每天', 'week': '每周', 'month': '每月', 'year': '每年'};

class _AllowanceEditor extends StatefulWidget {
  const _AllowanceEditor(this.members);
  final List<LedgerMember> members;

  @override
  State<_AllowanceEditor> createState() => _AllowanceEditorState();
}

class _AllowanceEditorState extends State<_AllowanceEditor> {
  final amount = TextEditingController();
  int? member;
  String frequency = 'month';
  DateTime start = DateUtils.dateOnly(DateTime.now());
  String? error;

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  void _submit() {
    final input = amount.text.trim();
    if (member == null) {
      setState(() => error = '请选择收款成员');
      return;
    }
    final valid = RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(input);
    final cents = valid ? (double.parse(input) * 100).round() : 0;
    if (cents <= 0) {
      setState(() => error = '请填写大于零的金额，最多两位小数');
      return;
    }
    Navigator.pop(context, (member!, cents, frequency, start));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      4,
      16,
      MediaQuery.viewInsetsOf(context).bottom + 16,
    ),
    child: SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '关闭',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
                Expanded(
                  child: Text(
                    '定期分配荷包',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: '保存',
                  icon: const Icon(Icons.check),
                  onPressed: _submit,
                ),
              ],
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.account_balance_wallet_outlined),
              title: Text('从公共资金划出'),
              subtitle: Text('到期提醒，确认后才分配。不增加收支或账户余额。'),
            ),
            DropdownButtonFormField<int>(
              isExpanded: true,
              decoration: const InputDecoration(labelText: '收款成员'),
              items: [
                for (final person in widget.members)
                  DropdownMenuItem(value: person.id, child: Text(person.name)),
              ],
              onChanged: (id) => setState(() => member = id),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '每次分配金额',
                prefixText: '¥ ',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: frequency,
              decoration: const InputDecoration(labelText: '周期'),
              items: [
                for (final item in _periods.entries)
                  DropdownMenuItem(value: item.key, child: Text(item.value)),
              ],
              onChanged: (value) =>
                  setState(() => frequency = value ?? frequency),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('首次分配日期'),
              subtitle: Text(start.toIso8601String().split('T').first),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: () async {
                final today = DateUtils.dateOnly(DateTime.now());
                final date = await showDatePicker(
                  context: context,
                  initialDate: start.isBefore(today) ? today : start,
                  firstDate: today,
                  lastDate: DateTime(today.year + 50, 12, 31),
                );
                if (mounted && date != null) setState(() => start = date);
              },
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
  );
}

class _AllowanceTile extends StatelessWidget {
  const _AllowanceTile(this.rule, this.controller, this.onEnabled, {super.key});
  final WalletAllowance rule;
  final LedgerController controller;
  final Future<void> Function(BuildContext) onEnabled;

  String get member =>
      controller.members
          .where((m) => m.id == rule.memberId)
          .firstOrNull
          ?.name ??
      '已移除成员';

  Future<void> _act(BuildContext context, String action) async {
    final paying = action == 'pay';
    if (paying || action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(paying ? '确认分配给$member？' : '删除定期分配计划？'),
          content: Text(
            paying
                ? '从公共资金划出 ${rule.amountLabel}，存入${member}的荷包。即使逾期多次，本次也只发一份。'
                : '停止向${member}定期分配 ${rule.amountLabel}。已分配的金额保持不变。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(paying ? '确认分配' : '删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (paying) {
        await controller.confirmAllowance(rule);
        messenger.showSnackBar(
          SnackBar(content: Text('已向${member}分配 ${rule.amountLabel}')),
        );
      } else if (action == 'delete') {
        await controller.deleteAllowance(rule);
      } else {
        await controller.toggleAllowance(rule);
        if (!rule.enabled && context.mounted) await onEnabled(context);
      }
    } on StateError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
        ListTile(
          leading: const Icon(Icons.account_balance_wallet_outlined),
          title: Text('公共资金 → $member'),
          subtitle: Text(
            '${_periods[rule.frequency]} ${rule.amountLabel} · ${rule.enabled
                ? rule.pending
                      ? "待确认"
                      : "下次"
                : "已暂停"}${rule.enabled ? " ${rule.dueLabel}" : ""}'
            '${rule.lastConfirmed == null ? "" : "\n上次分配 ${rule.lastConfirmed}"}',
          ),
          isThreeLine: rule.lastConfirmed != null,
          trailing: PopupMenuButton<String>(
            onSelected: (action) => _act(context, action),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'toggle',
                child: Text(rule.enabled ? '暂停' : '恢复'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('删除计划')),
            ],
          ),
        ),
        if (rule.pending)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: FilledButton.tonal(
                onPressed: () => _act(context, 'pay'),
                child: const Text('分配到荷包'),
              ),
            ),
          ),
      ],
    ),
  );
}
