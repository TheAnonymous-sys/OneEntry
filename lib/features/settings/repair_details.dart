import 'dart:convert';
import 'balance_review_page.dart';
import 'package:flutter/material.dart';
import '../../data/ledger_controller.dart';
import '../../data/ledger_repository.dart';
import '../accounts/accounts_page.dart';
import '../budget/budget_page.dart';
import '../entry/entry_detail_sheet.dart';
import '../entry/entry_sheet.dart';
import '../entry/wallet_review_page.dart';

Map<String, dynamic> _values(String? raw) {
  if (raw == null) return {};
  try {
    final data = jsonDecode(raw);
    if (data is Map<String, dynamic>) return data;
  } on FormatException {
    return {};
  }
  return {};
}

String _money(int cents) => '¥${(cents / 100).toStringAsFixed(2)}';

String repairTitle(DataRepairRecord r, LedgerController controller) {
  if (r.entityType == 'account') {
    final name =
        controller.accounts
            .where((a) => a.id.toString() == r.entityId)
            .firstOrNull
            ?.name ??
        '历史账户';
    return '$name · 余额差异';
  }
  return switch (r.issueCode) {
    'foreign_key' => '关联记录缺失',
    'transfer_roles' => '转账成员信息',
    'archived_member_wallet' => '归档成员荷包',
    'budget_category_over_total' => '${r.entityId} 分类预算超出总额',
    'wallet_ownership' => '荷包与账户合计不符',
    'historical_wallet_attribution' => '已删除账目的资金归属',
    _ => r.entityType == 'transaction' ? '账目 #${r.entityId} · 付款明细' : r.reason,
  };
}

Future<void> showRepairDetails(
  BuildContext context,
  LedgerController controller,
  DataRepairRecord r,
) async {
  final before = _values(r.before);
  final after = _values(r.after);
  final actual = before['balance_minor'];
  final rebuilt = before['rebuilt_minor'] ?? after['balance_minor'];
  final id = int.tryParse(r.entityId ?? '');
  final account = r.entityType == 'account'
      ? controller.accounts.where((a) => a.id == id).firstOrNull
      : null;
  final entry = r.entityType == 'transaction'
      ? controller.visibleEntries.where((e) => e.id == id).firstOrNull
      : null;
  final month = r.entityType == 'budget'
      ? DateTime.tryParse('${r.entityId}-01')
      : null;
  final wallet = r.entityType == 'wallet_state';
  final guidance = switch (r.issueCode) {
    'account_rebuild_invalid' || 'account_rebuild' =>
      '推算余额以期初余额为起点，加上收入、转入和余额调整，减去支出和转出。组合付款只计本账户的部分。\n\n先对照检查当时的银行或支付账单。若账面余额正确，优先查期初金额、导入起止日期、漏记或重复流水，不要直接按差额补记。若确实有错，请先备份，再更正对应账目并重新检查。',
    'foreign_key' =>
      '记录引用的上级数据不存在。请先备份，核对原始导入文件和历史快照。不要直接删除记录。需要协助时仅提供表名和记录编号。',
    'budget_category_over_total' => '核对该月总预算和分类额度，按实际计划调整其中一项。',
    'wallet_ownership' || 'historical_wallet_attribution' =>
      '先核对收入入账去向、支出扣款和已删除的旧账，再与成员荷包及公共资金对照。仅凭差额无法确定归属。',
    'archived_member_wallet' => '请在成员列表核对归档状态及公共资金变动。',
    'transfer_roles' => '转账只改变账户之间的资金分布，请核对转出及转入账户。',
    _ => '对照原始凭证核对金额、收付款账户和组合付款明细。确认来源后再更正账目并重新检查。',
  };
  final action = account != null
      ? '查看账户流水'
      : entry != null
      ? '查看账目'
      : month != null
      ? '查看该月预算'
      : wallet
      ? '核对入账荷包'
      : null;
  final canReview =
      account != null &&
      r.issueCode == 'account_rebuild_invalid' &&
      (before['can_calibrate'] == true ||
          before['baseline_minor'] != null ||
          r.reason.contains('导入流水'));
  final open = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(repairTitle(r, controller)),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r.reason),
          const SizedBox(height: 12),
          Text('检查时的数据 · ${r.createdAt.toLocal().toString().substring(0, 16)}'),
          if (actual is int && rebuilt is int) ...[
            Text('检查前余额  ${_money(actual)}'),
            Text(
              '${r.entityType == 'account' ? '推算余额' : '转回后余额'}  ${_money(rebuilt)}',
            ),
            Text('差额（前者减后者）  ${_money(actual - rebuilt)}'),
          ],
          for (final pair in const {
            'total_minor': '总预算',
            'category_total_minor': '分类合计',
            'member_total_minor': '成员荷包',
            'account_total_minor': '账户合计',
            'common_minor': '公共资金',
            'funding_total_minor': '付款合计',
          }.entries)
            if (before[pair.key] is int)
              Text('${pair.value}  ${_money(before[pair.key] as int)}'),
          if (before['detached_deleted_entries'] is int)
            Text('失去关联的删除记录  ${before['detached_deleted_entries']} 笔'),
          if (r.issueCode == 'foreign_key')
            Text('表 ${r.entityType} · 记录 ${r.entityId}'),
          if (r.entityType == 'transaction' && entry == null)
            const Text('当前没有可查看的对应账目。'),
          if (r.entityType == 'account' && account == null)
            const Text('当前账本中未找到该账户。'),
          const SizedBox(height: 16),
          const Text('如何核对', style: TextStyle(fontWeight: FontWeight.bold)),
          if (before['baseline_minor'] is int)
            Text('已按核实余额和此后的流水净变化推算，请核对基准确认后的账目及历史流水修改。')
          else
            Text(guidance),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('关闭'),
        ),
        if (canReview)
          TextButton(
            onPressed: () => Navigator.pop(dialog, 'review'),
            child: const Text('导入账户对账'),
          ),
        if (action != null)
          FilledButton(
            onPressed: () => Navigator.pop(dialog, 'open'),
            child: Text(action),
          ),
      ],
    ),
  );
  if (open == null || !context.mounted) return;
  if (open == 'review' && account != null) {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            BalanceReviewPage(controller: controller, accountId: account.id),
      ),
    );
    return;
  }
  if (account != null) {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            AccountDetailPage(controller: controller, accountId: account.id),
      ),
    );
  } else if (entry != null) {
    final nav = Navigator.of(context);
    await showEntryDetailSheet(
      context: context,
      controller: controller,
      entry: entry,
      onEdit: () =>
          EntrySheet.open(nav, controller: controller, initial: entry),
    );
  } else if (month != null) {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => BudgetPage(controller: controller, month: month),
      ),
    );
  } else if (wallet) {
    await WalletReviewPage.open(context, controller);
  }
}
