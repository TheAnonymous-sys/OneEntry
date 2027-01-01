import 'package:flutter/material.dart';
import '../../data/ledger_controller.dart';
import '../../models/ledger_models.dart';
import '../../services/tonglv_importer.dart';

Future<TonglvImportBundle?> reviewPaymentBill(
  BuildContext context,
  LedgerController controller,
  TonglvImportBundle bill,
  Set<String> known,
) => Navigator.push<TonglvImportBundle>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        PaymentReview(controller: controller, bill: bill, known: known),
  ),
);

class PaymentIndex {
  final Map<(int, int), List<LedgerEntry>> _byDay = {};
  static int _day(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
  PaymentIndex(Iterable<LedgerEntry> entries) {
    for (final e in entries) {
      if (e.type != EntryType.expense && e.type != EntryType.income) continue;
      final cents =
          (e.amount * 100).round() * (e.type == EntryType.expense ? -1 : 1);
      _byDay.putIfAbsent((_day(e.occurredAt), cents), () => []).add(e);
    }
  }
  List<LedgerEntry> candidates(TonglvEntry row, int? account) {
    final day = _day(row.occurredAt);
    final cents = (row.amount * 100).round();
    final hits = <LedgerEntry>[
      for (int d = day - 1; d <= day + 1; d++) ...?_byDay[(d, cents)],
    ];
    int cost(LedgerEntry e) {
      final gap = row.occurredAt.difference(e.occurredAt).inMinutes.abs();
      final same =
          e.accountId == account ||
          e.fundings.any((f) => f.accountId == account);
      final note = e.note.trim();
      return gap +
          (same ? 0 : 90) -
          (note.isNotEmpty && row.title.contains(note) ? 60 : 0);
    }

    return hits..sort((a, b) => cost(a).compareTo(cost(b)));
  }
}

class PaymentReview extends StatefulWidget {
  const PaymentReview({
    super.key,
    required this.controller,
    required this.bill,
    required this.known,
  });
  final LedgerController controller;
  final TonglvImportBundle bill;
  final Set<String> known;
  @override
  State<PaymentReview> createState() => _ReviewState();
}

class _ReviewState extends State<PaymentReview> {
  late final accounts = widget.controller.accounts
      .where((a) => !a.archived)
      .toList();
  late final index = PaymentIndex(widget.controller.visibleEntries);
  final targets = <String, int>{};
  final rows = <TonglvEntry>[];
  final suspects = <String>{};
  final selected = <String>{};
  final matches = <String, String>{};
  bool history = true;
  bool onlyReview = false;
  String query = '';
  @override
  void initState() {
    super.initState();
    final seen = {...widget.known};
    for (final a in widget.bill.accounts) {
      final same = accounts.where((e) => e.name == a.name).firstOrNull;
      if (same != null) targets[a.sourceId] = same.id;
    }
    for (final row in widget.bill.entries) {
      if (!seen.add(row.sourceId)) continue;
      rows.add(row);
      if (index.candidates(row, null).isNotEmpty) {
        suspects.add(row.sourceId);
      } else {
        selected.add(row.sourceId);
      }
    }
    onlyReview = suspects.isNotEmpty;
  }

  String date(DateTime t) => t.toString().substring(0, 16);
  String money(int cents) => (cents / 100).toStringAsFixed(2);
  String accountName(int id) =>
      widget.controller.accounts.where((a) => a.id == id).firstOrNull?.name ??
      '未知账户';
  String description(TonglvEntry e) =>
      [e.title, e.note, e.category].where((s) => s.isNotEmpty).join(' · ');
  Future<void> decide(TonglvEntry row) async {
    final key = row.sourceId;
    final hits = index.candidates(row, targets[row.accountSourceId]);
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => FractionallySizedBox(
        heightFactor: .8,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Text(
              '平台流水 ¥${row.amount.toStringAsFixed(2)}',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            Text('${date(row.occurredAt)}  ${description(row)}'),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('作为新账导入'),
              onTap: () => Navigator.pop(ctx, 'add'),
            ),
            ListTile(
              leading: const Icon(Icons.pause),
              title: const Text('本次跳过'),
              onTap: () => Navigator.pop(ctx, 'skip'),
            ),
            if (hits.isNotEmpty)
              const Text('同方向、同金额，日期相差不超过一天。点选同一笔，保留原账目并记住单号。'),
            for (final h in hits)
              ListTile(
                enabled:
                    h.entryUuid != null &&
                    (!matches.containsValue(h.entryUuid) ||
                        matches[key] == h.entryUuid),
                selected: matches[key] != null && matches[key] == h.entryUuid,
                title: Text('${h.category} · ${h.note}'),
                subtitle: Text(
                  '${date(h.occurredAt)} · ${accountName(h.accountId)} · 相差 ${row.occurredAt.difference(h.occurredAt).inMinutes.abs()} 分钟',
                ),
                trailing: const Icon(Icons.link),
                onTap: () => Navigator.pop(ctx, h.entryUuid),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    setState(() {
      selected.remove(key);
      matches.remove(key);
      if (choice == 'add') {
        selected.add(key);
      } else if (choice != 'skip') {
        matches[key] = choice;
      }
    });
  }

  Future<void> finish() async {
    final included = rows.where((r) => selected.contains(r.sourceId)).toList();
    final totals = <String, int>{};
    for (final row in included) {
      final name = targets.containsKey(row.accountSourceId)
          ? accountName(targets[row.accountSourceId]!)
          : widget.bill.accounts
                .firstWhere((a) => a.sourceId == row.accountSourceId)
                .name;
      totals.update(
        name,
        (n) => n + (row.amount * 100).round(),
        ifAbsent: () => (row.amount * 100).round(),
      );
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认对账结果'),
        content: SingleChildScrollView(
          child: Text(
            [
              '新增 ${included.length} 笔，匹配 ${matches.length} 笔，本次跳过 ${rows.length - included.length - matches.length} 笔。',
              '匹配只记录单号对应关系，保留原账。',
              if (included.isNotEmpty)
                history
                    ? '按净额反向调整各账户期初余额，本次不改变当前余额和荷包。以后修改或删除新增流水仍会影响余额。'
                    : '将调整当前余额与公共资金，可能出现负余额。',
              for (final t in totals.entries)
                '${t.key} · 流水净额 ¥${money(t.value)}',
            ].join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('返回检查'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认写入'),
          ),
        ],
      ),
    );
    if (ok == true && mounted)
      Navigator.pop(
        context,
        TonglvImportBundle(
          members: const [],
          accounts: widget.bill.accounts,
          entries: included,
          backupVersion: widget.bill.backupVersion,
          platform: widget.bill.platform,
          historyOnly: history,
          targets: targets,
          matches: matches,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final visible = rows
        .where(
          (r) =>
              (!onlyReview || suspects.contains(r.sourceId)) &&
              '${description(r)} ${date(r.occurredAt)} ${r.amount.toStringAsFixed(2)}'
                  .contains(query),
        )
        .toList();
    final sources = {for (final a in widget.bill.accounts) a.sourceId: a.name};
    final chosen = rows.where((r) => selected.contains(r.sourceId));
    final incoming = chosen
        .where((r) => r.amount > 0)
        .fold<int>(0, (s, r) => s + (r.amount * 100).round());
    final outgoing = chosen
        .where((r) => r.amount < 0)
        .fold<int>(0, (s, r) => s - (r.amount * 100).round());
    return Scaffold(
      appBar: AppBar(title: Text('${widget.bill.platform}对账')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(12),
        child: FilledButton(
          onPressed: selected.isEmpty && matches.isEmpty ? null : finish,
          child: Text('核对结果 · 新增 ${selected.length} · 匹配 ${matches.length}'),
        ),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: visible.length + 1,
        itemBuilder: (ctx, i) {
          if (i == 0)
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '已选收入 ¥${money(incoming)}　支出 ¥${money(outgoing)}',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                Text(
                  '相同单号排除 ${widget.bill.entries.length - rows.length} 笔 · 疑似重复 ${suspects.length} 笔',
                ),
                for (final item in widget.bill.exclusions.entries)
                  Text('跳过 ${item.value} 笔 · ${item.key}'),
                if (rows.isEmpty)
                  const Text('没有需要导入的新流水')
                else ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: history,
                    onChanged: (v) => setState(() => history = v),
                    title: Text(history ? '补充历史 · 保持余额' : '正常追加 · 更新余额'),
                    subtitle: Text(
                      history ? '调整期初余额，保留当前账户与荷包余额' : '流水计入当前账户与公共资金',
                    ),
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('支付方式对应账户'),
                    subtitle: const Text('同名优先，未匹配时可手动选择'),
                    children: [
                      for (final a in widget.bill.accounts)
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          decoration: InputDecoration(labelText: a.name),
                          initialValue: targets[a.sourceId] ?? 0,
                          items: [
                            if (!accounts.any((e) => e.name == a.name))
                              const DropdownMenuItem(
                                value: 0,
                                child: Text('按原名新建'),
                              ),
                            for (final e in accounts)
                              DropdownMenuItem(
                                value: e.id,
                                child: Text(e.name),
                              ),
                          ],
                          onChanged: (v) => setState(() {
                            if (v == 0 || v == null) {
                              targets.remove(a.sourceId);
                            } else {
                              targets[a.sourceId] = v;
                            }
                          }),
                        ),
                    ],
                  ),
                  const Text('疑似重复默认跳过，其余默认勾选。点流水可确认同一笔或单独导入。'),
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: '商户、金额、日期',
                    ),
                    onChanged: (v) => setState(() => query = v.trim()),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text('全部 ${rows.length}'),
                        selected: !onlyReview,
                        onSelected: (_) => setState(() => onlyReview = false),
                      ),
                      ChoiceChip(
                        label: Text('疑似重复 ${suspects.length}'),
                        selected: onlyReview,
                        onSelected: (_) => setState(() => onlyReview = true),
                      ),
                      TextButton(
                        onPressed: () => setState(
                          () => selected.removeAll(
                            visible.map((e) => e.sourceId),
                          ),
                        ),
                        child: const Text('取消当前筛选项的勾选'),
                      ),
                    ],
                  ),
                ],
              ],
            );
          final row = visible[i - 1];
          final key = row.sourceId;
          final target = targets[row.accountSourceId];
          return Card(
            child: ListTile(
              onTap: () => decide(row),
              leading: matches.containsKey(key)
                  ? const Icon(Icons.link)
                  : Checkbox(
                      value: selected.contains(key),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          selected.add(key);
                        } else {
                          selected.remove(key);
                        }
                      }),
                    ),
              title: Text(
                '¥${row.amount.toStringAsFixed(2)} · ${matches.containsKey(key)
                    ? '同一笔'
                    : suspects.contains(key)
                    ? '疑似重复'
                    : selected.contains(key)
                    ? '待导入'
                    : '本次跳过'}',
              ),
              subtitle: Text(
                '${description(row)}\n${date(row.occurredAt)} · ${target == null ? sources[row.accountSourceId] : accountName(target)}',
              ),
            ),
          );
        },
      ),
    );
  }
}
