import 'package:flutter/material.dart';

import '../../data/ledger_controller.dart';
import '../../data/ledger_repository.dart';
import '../../models/ledger_models.dart';
import '../../services/snapshot_service.dart';

String _money(int cents) => '¥${(cents / 100).toStringAsFixed(2)}';
String _date(DateTime date) => date.toIso8601String().split('T').first;
String _member(LedgerController c, int id) =>
    c.members.where((m) => m.id == id).firstOrNull?.name ?? '已移除成员';
String _account(LedgerController c, LedgerEntry e) =>
    c.accounts.where((a) => a.id == e.accountId).firstOrNull?.name ?? '未知账户';
String _title(LedgerEntry e) =>
    '${e.note.isEmpty ? e.category : e.note}  ${_money((e.amount * 100).round())}';
String _dates(LedgerEntry e) {
  final entered = e.enteredAt;
  final date = _date(e.occurredAt);
  return entered == null || date == _date(entered)
      ? date
      : '$date · ${_date(entered)} 补记';
}

class WalletReviewPage extends StatelessWidget {
  const WalletReviewPage({super.key, required this.controller, this.accountId});
  final LedgerController controller;
  final int? accountId;

  static Future<bool?> open(
    BuildContext context,
    LedgerController controller, {
    int? accountId,
    LedgerEntry? income,
  }) => Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => income == null
          ? WalletReviewPage(controller: controller, accountId: accountId)
          : _ReviewIncome(controller: controller, income: income),
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final legacy = controller.legacyWalletThrough;
      final entries = controller.entries
          .where(
            (e) =>
                WalletReview.hasMemberIncome(e) &&
                (accountId == null ||
                    e.accountId == accountId ||
                    e.fundings.any((f) => f.accountId == accountId)),
          )
          .toList();
      entries.sort((a, b) {
        if ((a.id <= legacy) != (b.id <= legacy))
          return a.id <= legacy ? -1 : 1;
        return (b.enteredAt ?? b.occurredAt).compareTo(
          a.enteredAt ?? a.occurredAt,
        );
      });
      return Scaffold(
        appBar: AppBar(
          title: Text(accountId == null ? '核对入账荷包' : '核对本账户的入账荷包'),
        ),
        body: ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          itemCount: entries.length + 1,
          itemBuilder: (context, i) {
            if (i == 0)
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '这里列出曾存入成员荷包的收入。旧版可能按归属自动分配，也可能是你自己选的。去向正确就保留，点开可预览转回公共资金。',
                  ),
                  if (accountId == null &&
                      controller.legacyWalletIncomes.isNotEmpty)
                    TextButton(
                      onPressed: () => controller.setPreference(
                        'legacy_wallet_through',
                        '0',
                      ),
                      child: const Text('保留现有分配，不再提示'),
                    ),
                  if (entries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: Text('没有存入成员荷包的收入'),
                    ),
                ],
              );
            final e = entries[i - 1];
            final amounts = <int, int>{};
            for (final s in e.walletSources) {
              final id = s.sourceMemberId;
              if (id != null)
                amounts[id] = (amounts[id] ?? 0) + (s.amount * 100).round();
            }
            final destinations = amounts.entries
                .map((a) => '${_member(controller, a.key)} ${_money(a.value)}')
                .join('、');
            return Card(
              child: ListTile(
                title: Text(_title(e)),
                subtitle: Text(
                  '${e.id <= legacy ? "旧账 · " : ""}${_dates(e)}\n${_account(controller, e)} → $destinations',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => open(context, controller, income: e),
              ),
            );
          },
        ),
      );
    },
  );
}

class _ReviewIncome extends StatefulWidget {
  const _ReviewIncome({required this.controller, required this.income});
  final LedgerController controller;
  final LedgerEntry income;
  @override
  State<_ReviewIncome> createState() => _ReviewIncomeState();
}

class _ReviewIncomeState extends State<_ReviewIncome> {
  final selected = <LedgerEntry>{};
  bool saving = false;
  LedgerController get c => widget.controller;
  LedgerEntry get income => widget.income;
  late final candidates = c.entries
      .where((e) => WalletReview.canInclude(income, e))
      .toList();
  late final balances = {
    for (final m in c.members)
      if (!m.archived) m.id: ((c.memberWallets[m.id] ?? 0) * 100).round(),
  };
  late final common = (c.commonFund * 100).round();

  Future<void> _apply(WalletReview preview) async {
    if (saving || !preview.valid) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认改为公共资金？'),
        content: Text(
          '将这笔收入和所选 ${preview.expenses.length} 笔支出的成员荷包明细改为公共资金。\n公共资金 ${_money(preview.common)} → ${_money(preview.nextCommon)}。\n修改前保存本地快照，银行卡余额、统计归属和余额调整保持不变。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认修改'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || saving) return;
    setState(() => saving = true);
    try {
      await SnapshotService.create(c, reason: 'before_wallet_review');
      await c.moveIncomeToCommon(preview);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已改为公共资金，修改前的快照已保存')));
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError ? error.message : '操作未完成，请检查本地快照并刷新账本',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final WalletReview preview;
    try {
      preview = WalletReview(income, selected, balances, common);
    } on StateError catch (e) {
      return Scaffold(
        appBar: AppBar(title: const Text('核对入账荷包')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(e.message),
        ),
      );
    }
    final related = c.entries
        .where(
          (e) =>
              e.type == EntryType.adjustment &&
              e.accountId == income.accountId &&
              (e.adjustmentDelta * 100).round() ==
                  -(income.amount * 100).round() &&
              _date(e.occurredAt) ==
                  _date(income.enteredAt ?? income.occurredAt),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('转回公共资金')),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
        itemCount: candidates.length + 1,
        itemBuilder: (context, i) {
          if (i == 0)
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_title(income)),
                  subtitle: Text('${_dates(income)}\n${_account(c, income)}'),
                ),
                if (related.isNotEmpty)
                  Text(
                    '同一账户在录入当天还调减了 ${_money((income.amount * 100).round())}。金额相同不代表两笔关联，余额调整不向成员入账。',
                  ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '修改预览',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        for (final id in preview.deltas.keys)
                          Text(
                            '${_member(c, id)}  ${_money(balances[id]!)} → ${_money(preview.after(id))}${preview.after(id) < 0 ? "（还差 ${_money(-preview.after(id))}）" : ""}',
                          ),
                        Text(
                          '公共资金  ${_money(common)} → ${_money(preview.nextCommon)}',
                        ),
                      ],
                    ),
                  ),
                ),
                if (!preview.valid)
                  Text(
                    preview.nextCommon < 0
                        ? '公共资金不足，请减少所选支出。'
                        : '成员荷包不足。可以勾选本应走公共资金的支出，或先到「荷包与往来」调整分配。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  '可一起改用公共资金的支出',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Text(
                  '按荷包、账目日期和录入时间筛选。无法确定具体花的是哪笔收入，请只勾选确实要改的支出。代付及涉及其他成员荷包的支出不在这里处理。',
                ),
                if (candidates.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Text('没有可一起修改的支出'),
                  ),
              ],
            );
          final e = candidates[i - 1];
          final parts = e.walletSources
              .where((s) => !s.common)
              .map(
                (s) =>
                    '${_member(c, s.sourceMemberId!)} ${_money((s.amount * 100).round())}',
              )
              .join('、');
          return CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_title(e)),
            subtitle: Text('${_dates(e)}\n$parts'),
            value: selected.contains(e),
            onChanged: saving
                ? null
                : (checked) => setState(() {
                    if (checked == true) {
                      selected.add(e);
                    } else {
                      selected.remove(e);
                    }
                  }),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(
            onPressed: saving || !preview.valid ? null : () => _apply(preview),
            child: Text(
              saving ? '正在保存…' : '核对并改为公共资金（${selected.length + 1} 笔）',
            ),
          ),
        ),
      ),
    );
  }
}
