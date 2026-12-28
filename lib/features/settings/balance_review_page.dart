import 'package:flutter/material.dart';
import '../../data/ledger_controller.dart';
import '../../data/ledger_repository.dart';
import '../accounts/accounts_page.dart';

class BalanceReviewPage extends StatefulWidget {
  const BalanceReviewPage({
    required this.controller,
    this.accountId,
    super.key,
  });
  final LedgerController controller;
  final int? accountId;
  @override
  State<BalanceReviewPage> createState() => _BalanceReviewPageState();
}

class _BalanceReviewPageState extends State<BalanceReviewPage> {
  late Future<List<BalanceReview>> _items;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    _items = widget.controller.balanceReviews();
  }

  void _reload() {
    if (mounted) setState(() => _items = widget.controller.balanceReviews());
  }

  String money(int n) =>
      '${n < 0 ? '-' : ''}¥${(n.abs() / 100).toStringAsFixed(2)}';
  Future<void> _confirm(BalanceReview r) async {
    final remove = r.base != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(remove ? '撤销对账基准？' : '已核实实际余额？'),
        content: Text(
          remove
              ? '${r.name} 将恢复按全部流水推算，历史差额可能再次出现。不会改变余额或账目。'
              : '请确认${r.archived ? '归档时' : '当前'}「${r.name}」的实际余额为 ${money(r.actual)}。\n\n确认后，历史差额 ${money(r.actual - r.raw)} 仅用于核对。不会新增收支、改动期初金额或调整荷包。若金额不符，请取消并核实流水。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(remove ? '确认撤销' : '余额正确，设为基准'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.controller.changeBalanceBase(r, remove: remove);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(remove ? '已撤销，请重新检查账本' : '已设置，账目和余额未变')),
        );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is StateError ? e.message : '保存失败，请重新核对')),
        );
    } finally {
      _saving = false;
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('导入账户对账')),
    body: SafeArea(
      child: FutureBuilder<List<BalanceReview>>(
        future: _items,
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return Center(
              child: TextButton(
                onPressed: _reload,
                child: const Text('读取失败，点击重试'),
              ),
            );
          if (snapshot.connectionState != ConnectionState.done)
            return const Center(child: CircularProgressIndicator());
          final rows = snapshot.requireData.where(
            (r) => widget.accountId == null || widget.accountId == r.id,
          );
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                '请逐个与银行或支付账单核对。确认后，以核实余额加上此后流水净变化进行对账。新的差额仍会提示，基准可撤销。',
              ),
              if (rows.isEmpty)
                const ListTile(
                  title: Text('暂无可校准的账户'),
                  subtitle: Text('只列出有历史差额的导入账户和已设基准的账户。付款明细异常时请先核对账目。'),
                ),
              for (final r in rows) _card(r),
            ],
          );
        },
      ),
    ),
  );
  Widget _card(BalanceReview r) {
    final base = r.base;
    final expected = r.raw + (base == null ? 0 : base.actual - base.raw);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${r.name}${r.archived ? '（已归档）' : ''}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text('账面余额  ${money(r.actual)}'),
            if (base != null) ...[
              Text(
                '已核实  ${money(base.actual)} · ${DateTime.fromMillisecondsSinceEpoch(base.time).toString().substring(0, 16)}',
              ),
              Text('历史差额  ${money(base.actual - base.raw)}'),
            ],
            if (r.blocked)
              const Text('付款明细异常，暂不能推算余额')
            else ...[
              Text('${base == null ? '原流水推算' : '按基准推算'}  ${money(expected)}'),
              Text(
                '${base == null ? '历史差额' : '新增差额'}  ${money(r.actual - expected)}',
              ),
            ],
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: _saving
                      ? null
                      : () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => AccountDetailPage(
                                controller: widget.controller,
                                accountId: r.id,
                              ),
                            ),
                          );
                          _reload();
                        },
                  child: const Text('查看流水'),
                ),
                OutlinedButton(
                  onPressed: _saving ? null : () => _confirm(r),
                  child: Text(base == null ? '核实余额' : '撤销基准'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
