import 'package:flutter/material.dart';

import '../../data/ledger_controller.dart';
import '../../models/ledger_models.dart';
import '../../theme/app_theme.dart';
import 'wallet_review_page.dart';

Future<void> showEntryDetailSheet({
  required BuildContext context,
  required LedgerController controller,
  required LedgerEntry entry,
  required VoidCallback onEdit,
  VoidCallback? onRepeat,
}) async {
  List<EntryHistory> history = const <EntryHistory>[];
  try {
    history = await controller.entryHistory(entry);
  } on Object {
    // Detail remains available if history storage is temporarily unavailable.
  }
  if (!context.mounted) return;
  final LedgerAccount? account = _account(controller, entry.accountId);
  final LedgerAccount? target = _account(controller, entry.toAccountId);
  final List<String> members = controller.members
      .where((member) => entry.memberIds.contains(member.id))
      .map((member) => member.name)
      .toList();
  final bool expense =
      entry.type == EntryType.expense ||
      (entry.type == EntryType.adjustment && entry.adjustmentDelta < 0);
  final double amount = entry.type == EntryType.adjustment
      ? entry.adjustmentDelta.abs()
      : entry.amount;
  final String sign = expense
      ? '-'
      : entry.type == EntryType.transfer
      ? ''
      : '+';
  final String accountText = entry.type == EntryType.transfer
      ? '${account?.name ?? '未知账户'} → ${target?.name ?? '未知账户'}'
      : _fundingText(controller, entry, account?.name ?? '未知账户');
  final bool editable = entry.type != EntryType.adjustment;
  final List<int> recorderIds = entry.recorderIds.isNotEmpty
      ? entry.recorderIds
      : <int>[?entry.recordedByMemberId];
  final String recorder = recorderIds.isEmpty
      ? '未记录'
      : recorderIds
            .map(
              (int id) =>
                  controller.members
                      .where((LedgerMember member) => member.id == id)
                      .map((LedgerMember member) => member.name)
                      .firstOrNull ??
                  '已删除成员',
            )
            .join('、');
  final String initiator = entry.initiatedByMemberId == null
      ? '未设置'
      : controller.members
                .where(
                  (LedgerMember member) =>
                      member.id == entry.initiatedByMemberId,
                )
                .map((LedgerMember member) => member.name)
                .firstOrNull ??
            '已删除成员';
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(height: 8),
          const Text(
            '账目详情',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          _DetailRow(label: '类别', value: _typeName(entry)),
          _DetailRow(
            label: '金额',
            value: '$sign¥${amount.toStringAsFixed(2)}',
            valueColor: expense
                ? AppTheme.ledgerOf(context).expense
                : entry.type == EntryType.income || entry.adjustmentDelta > 0
                ? AppTheme.ledgerOf(context).income
                : null,
          ),
          _DetailRow(
            label:
                entry.type == EntryType.transfer ||
                    entry.type == EntryType.adjustment
                ? '账户'
                : entry.type == EntryType.income
                ? '收款账户'
                : '付款账户',
            value: accountText,
          ),
          if (entry.type != EntryType.transfer &&
              entry.type != EntryType.adjustment)
            _DetailRow(
              label: entry.type == EntryType.income ? '收入归属' : '支出归属',
              value: members.isEmpty
                  ? entry.type == EntryType.income
                        ? '公共资金'
                        : '未指定'
                  : members.join('、'),
            ),
          if (entry.walletSources.isNotEmpty)
            _DetailRow(
              label: entry.type == EntryType.income ? '入账荷包' : '扣款荷包',
              value: _walletSourceText(controller, entry.walletSources),
            ),
          if (entry.initiatedByMemberId != null)
            _DetailRow(label: '发起者', value: initiator),
          if (recorderIds.isNotEmpty) _DetailRow(label: '记录者', value: recorder),
          _DetailRow(label: '时间', value: _dateTime(entry.occurredAt)),
          if (entry.enteredAt != null &&
              !DateUtils.isSameDay(entry.enteredAt, entry.occurredAt))
            _DetailRow(label: '录入时间', value: _dateTime(entry.enteredAt!)),
          _DetailRow(label: '备注', value: entry.note.isEmpty ? '无' : entry.note),
          if (entry.type == EntryType.expense && entry.outsideBudget)
            _DetailRow(
              label: '预算',
              value: '预算外花销',
              valueColor: AppTheme.ledgerOf(context).expense,
            ),
          if (entry.type == EntryType.expense && entry.entryUuid != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('退款与报销'),
              subtitle: Text(
                '已到账 ¥${(entry.recoveredMinor / 100).toStringAsFixed(2)} · 实付 ¥${entry.netAmount.toStringAsFixed(2)}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.pop(sheetContext);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _RecoveryPage(controller, entry),
                  ),
                );
              },
            ),
          if (entry.recoveryFor != null)
            Builder(
              builder: (_) {
                final original = controller.visibleEntries
                    .where((e) => e.entryUuid == entry.recoveryFor)
                    .firstOrNull;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${entry.recoveryKind}到账 · 不计收入'),
                  subtitle: Text(
                    original == null
                        ? '原支出不可用'
                        : '原支出：${original.category} ¥${original.amount.toStringAsFixed(2)} ${original.note}',
                  ),
                  onTap: original == null
                      ? null
                      : () {
                          Navigator.pop(sheetContext);
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  _RecoveryPage(controller, original),
                            ),
                          );
                        },
                );
              },
            ),
          if (history.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('修改历史'),
              children: history
                  .map(
                    (EntryHistory item) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.summary),
                      subtitle: Text(_dateTime(item.occurredAt)),
                    ),
                  )
                  .toList(),
            ),
          const SizedBox(height: 14),
          if (editable)
            Row(
              children: <Widget>[
                if (onRepeat != null) ...<Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => onRepeat(),
                        );
                      },
                      icon: const Icon(Icons.replay_outlined),
                      label: const Text('再记一笔'),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => onEdit(),
                      );
                    },
                    child: const Text('编辑'),
                  ),
                ),
              ],
            )
          else
            const Text(
              '余额调整记录的是当时的差额，不向成员荷包入账。余额有误可到账户中更正，原记录会保留。',
              style: TextStyle(fontSize: 12, color: Color(0xFF8A9099)),
            ),
          if (entry.type == EntryType.adjustment ||
              (entry.type == EntryType.income &&
                  entry.walletSources.any((s) => !s.common)))
            TextButton.icon(
              icon: const Icon(Icons.account_balance_wallet_outlined),
              label: Text(editable ? '转回公共资金并核对相关支出' : '核对本账户的入账荷包'),
              onPressed: () {
                Navigator.pop(sheetContext);
                WalletReviewPage.open(
                  context,
                  controller,
                  accountId: entry.accountId,
                  income: editable ? entry : null,
                );
              },
            ),
        ],
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 54,
          child: Text(label, style: const TextStyle(color: Color(0xFF8A9099))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(fontWeight: FontWeight.w600, color: valueColor),
          ),
        ),
      ],
    ),
  );
}

LedgerAccount? _account(LedgerController controller, int? id) {
  for (final LedgerAccount account in controller.accounts) {
    if (account.id == id) return account;
  }
  return null;
}

String _fundingText(
  LedgerController controller,
  LedgerEntry entry,
  String fallback,
) {
  if (entry.fundings.isEmpty) return fallback;
  return entry.fundings
      .map((EntryFunding funding) {
        final String account =
            _account(controller, funding.accountId)?.name ?? '未知账户';
        return '$account ¥${funding.amount.toStringAsFixed(2)}';
      })
      .join(' + ');
}

String _walletSourceText(
  LedgerController controller,
  List<WalletSource> sources,
) => sources
    .map((WalletSource source) {
      final String owner = source.sourceMemberId == null
          ? '公共资金'
          : controller.members
                    .where(
                      (LedgerMember member) =>
                          member.id == source.sourceMemberId,
                    )
                    .map((LedgerMember member) => member.name)
                    .firstOrNull ??
                '已删除成员';
      final bool borrowed =
          source.sourceMemberId != null &&
          source.payerMemberId != null &&
          source.sourceMemberId != source.payerMemberId;
      return '$owner ¥${source.amount.toStringAsFixed(2)}${borrowed ? '（代付）' : ''}';
    })
    .join(' + ');

String _typeName(LedgerEntry entry) => switch (entry.type) {
  EntryType.transfer => '转账',
  EntryType.adjustment => '余额调整',
  _ => entry.category,
};

String _dateTime(DateTime value) =>
    '${value.year}年${value.month}月${value.day}日'
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';

class _RecoveryPage extends StatefulWidget {
  const _RecoveryPage(this.controller, this.original);
  final LedgerController controller;
  final LedgerEntry original;
  @override
  State<_RecoveryPage> createState() => _RecoveryState();
}

class _RecoveryState extends State<_RecoveryPage> {
  String kind = '退款';
  bool busy = false;
  late final amount = TextEditingController(
    text: widget.original.netAmount.toStringAsFixed(2),
  );
  final note = TextEditingController();
  late int? account = accounts.any((a) => a.id == widget.original.accountId)
      ? widget.original.accountId
      : accounts.firstOrNull?.id;
  late int wallet =
      widget.original.walletSources.length == 1 &&
          members.any(
            (m) => m.id == widget.original.walletSources.first.sourceMemberId,
          )
      ? widget.original.walletSources.first.sourceMemberId!
      : 0;
  DateTime when = DateTime.now();
  LedgerController get ledger => widget.controller;
  List<LedgerAccount> get accounts =>
      ledger.accounts.where((a) => !a.archived).toList();
  List<LedgerMember> get members =>
      ledger.members.where((m) => !m.archived).toList();
  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> save(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is StateError ? e.message : '操作未完成，请核对账目和账户'),
          ),
        );
      }
    }
  }

  Future<void> existing([LedgerEntry? linked]) async {
    final unlink = linked != null;
    final original = widget.original;
    final candidates = ledger.visibleEntries
        .where(
          (e) =>
              e.type == EntryType.income &&
              e.recoveryFor == null &&
              e.amount <= original.netAmount,
        )
        .toList();
    String query = '';
    final selected =
        linked ??
        await showModalBottomSheet<LedgerEntry>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, refresh) {
              final list = candidates
                  .where(
                    (e) =>
                        '${e.note} ${e.category} ${e.amount.toStringAsFixed(2)} ${_dateTime(e.occurredAt)}'
                            .contains(query),
                  )
                  .toList();
              return FractionallySizedBox(
                heightFactor: .85,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    MediaQuery.viewInsetsOf(ctx).bottom,
                  ),
                  child: Column(
                    children: [
                      TextField(
                        decoration: const InputDecoration(
                          hintText: '搜索收入备注、金额、日期',
                        ),
                        onChanged: (s) => refresh(() => query = s.trim()),
                      ),
                      if (list.isEmpty) const Text('没有未关联且不超过实付金额的收入'),
                      Expanded(
                        child: ListView.builder(
                          itemCount: list.length,
                          itemBuilder: (_, i) {
                            final e = list[i];
                            return ListTile(
                              title: Text(
                                '${e.category} ¥${e.amount.toStringAsFixed(2)} ${e.note}',
                              ),
                              subtitle: Text(
                                '${_dateTime(e.occurredAt)} · ${_account(ledger, e.accountId)?.name ?? ''}',
                              ),
                              onTap: () => Navigator.pop(ctx, e),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
    if (selected == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(unlink ? '解除关联？' : '将这笔收入关联为$kind？'),
        content: Text(
          '¥${selected.amount.toStringAsFixed(2)} ${selected.note}\n${unlink ? '保留到账流水并重新计入收入。' : '原支出将按实付统计。'}账户余额不变。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (ok == true && mounted)
      await save(
        () => ledger.linkRecovery(original, selected, kind, unlink: unlink),
      );
  }

  @override
  Widget build(BuildContext context) {
    final original = widget.original;
    return Scaffold(
      appBar: AppBar(title: const Text('退款与报销')),
      body: SafeArea(
        child: AbsorbPointer(
          absorbing: busy,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                '${original.category} · ${original.note}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                '原支出 ¥${original.amount.toStringAsFixed(2)}　实付 ¥${original.netAmount.toStringAsFixed(2)}',
              ),
              const SizedBox(height: 8),
              const Text('只记录已经到账的钱。到账按实际日期入账，冲减原支出当期的消费和预算，不重复计入收入。'),
              for (final e in ledger.visibleEntries.where(
                (e) => e.recoveryFor == original.entryUuid,
              ))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${e.recoveryKind} ¥${e.amount.toStringAsFixed(2)}',
                  ),
                  subtitle: Text(
                    '${_dateTime(e.occurredAt)} · ${_account(ledger, e.accountId)?.name ?? ''}',
                  ),
                  trailing: TextButton(
                    onPressed: () => existing(e),
                    child: const Text('解除关联'),
                  ),
                ),
              if (original.netAmount > 0) ...[
                const Divider(height: 32),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: '退款', label: Text('退款')),
                    ButtonSegment(value: '报销', label: Text('报销')),
                  ],
                  selected: {kind},
                  onSelectionChanged: (s) => setState(() => kind = s.first),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.link),
                  label: const Text('已经记过了，关联已有收入'),
                  onPressed: () => existing(),
                ),
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '本次到账金额',
                    prefixText: '¥ ',
                  ),
                ),
                DropdownButtonFormField<int>(
                  initialValue: account,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '到账账户'),
                  items: [
                    for (final a in accounts)
                      DropdownMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  onChanged: (v) => account = v,
                ),
                DropdownButtonFormField<int>(
                  initialValue: wallet,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '入账荷包'),
                  items: [
                    const DropdownMenuItem(value: 0, child: Text('公共资金')),
                    for (final m in members)
                      DropdownMenuItem(value: m.id, child: Text(m.name)),
                  ],
                  onChanged: (v) => wallet = v ?? 0,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('到账时间'),
                  subtitle: Text(_dateTime(when)),
                  trailing: const Icon(Icons.calendar_month_outlined),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: when,
                      firstDate: DateTime(1900),
                      lastDate: DateTime.now(),
                    );
                    if (d == null || !context.mounted) return;
                    final t = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay.fromDateTime(when),
                    );
                    if (t != null && mounted)
                      setState(
                        () => when = DateTime(
                          d.year,
                          d.month,
                          d.day,
                          t.hour,
                          t.minute,
                        ),
                      );
                  },
                ),
                TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: '备注（选填）'),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => save(() async {
                          final raw = amount.text.trim();
                          final value = double.tryParse(raw);
                          if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(raw) ||
                              value == null ||
                              value <= 0 ||
                              value > original.netAmount)
                            throw StateError('金额须大于零且不超过实付金额，最多两位小数');
                          if (account == null) throw StateError('请选择到账账户');
                          if (when.isAfter(DateTime.now()))
                            throw StateError('到账时间不能在未来');
                          await ledger.addEntry(
                            LedgerEntry(
                              id: 0,
                              type: EntryType.income,
                              amount: value,
                              category: kind,
                              occurredAt: when,
                              note: note.text.trim().isEmpty
                                  ? original.note
                                  : note.text.trim(),
                              accountId: account!,
                              memberIds: original.memberIds,
                              visibility: original.visibility,
                              visibleMemberIds: original.visibleMemberIds,
                              walletSources: [
                                WalletSource(
                                  sourceMemberId: wallet == 0 ? null : wallet,
                                  amount: value,
                                ),
                              ],
                              recoveryFor: original.entryUuid,
                              recoveryKind: kind,
                            ),
                          );
                        }),
                  child: Text('新增$kind到账'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
