import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/ledger_controller.dart';
import '../../models/ledger_models.dart';
import '../../theme/app_theme.dart';
import '../home/period_picker_sheet.dart';
import '../entry/entry_detail_sheet.dart';
import '../entry/entry_sheet.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({required this.controller, super.key});
  final LedgerController controller;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  String _mode = 'month';
  DateTime _anchor = DateTime.now();
  bool _showIncome = true;
  bool _showExpense = true;
  EntryType _breakdown = EntryType.expense;
  String? _pointLabel;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (BuildContext context, Widget? child) {
      final period = _range(_anchor);
      final today = DateTime.now();
      final cutoff = DateTime(
        today.year,
        today.month,
        today.day + 1,
      ).subtract(const Duration(milliseconds: 1));
      final range = (
        start: period.start,
        end: period.end.isAfter(cutoff) && !period.start.isAfter(cutoff)
            ? cutoff
            : period.end,
      );
      final List<LedgerEntry> entries = _entries(range);
      final ({DateTime start, DateTime end}) previous = _previousRange(range);
      final List<LedgerEntry> previousEntries = _entries(previous);
      final double income = _sum(entries, EntryType.income);
      final double expense = _sum(entries, EntryType.expense);
      final double previousIncome = _sum(previousEntries, EntryType.income);
      final double previousExpense = _sum(previousEntries, EntryType.expense);
      final List<_Slice> categorySlices = _categorySlices(entries);
      final List<_Slice> memberSlices = _memberSlices(entries);
      return Scaffold(
        appBar: AppBar(title: const Text('统计')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 100),
          children: <Widget>[
            _ModeTabs(
              value: _mode,
              onChanged: (String value) => setState(() {
                _mode = value;
                _anchor = DateTime.now();
                _pointLabel = null;
              }),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                IconButton(
                  onPressed: () => _shift(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _pickPeriod,
                  child: SizedBox(
                    width: 180,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        _periodLabel(range),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _canNext() ? () => _shift(1) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Text(
                          '收支统计',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        _TogglePill(
                          label: '收入',
                          selected: _showIncome,
                          onTap: () =>
                              setState(() => _showIncome = !_showIncome),
                        ),
                        const SizedBox(width: 6),
                        _TogglePill(
                          label: '支出',
                          selected: _showExpense,
                          onTap: () =>
                              setState(() => _showExpense = !_showExpense),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _LineLegend(
                            label: '收入 ¥${income.toStringAsFixed(2)}',
                            color: AppTheme.ledgerOf(context).income,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: _LineLegend(
                            label: '支出 ¥${expense.toStringAsFixed(2)}',
                            color: AppTheme.ledgerOf(context).expense,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_mode == 'day' ||
                        (_mode == 'year' && range.end.month == 1) ||
                        DateUtils.isSameDay(range.start, range.end)) ...[
                      if (_showIncome)
                        _amountBar(context, income, expense, true),
                      if (_showExpense)
                        _amountBar(context, expense, income, false),
                      const SizedBox(height: 8),
                    ] else ...[
                      _InteractiveLineChart(
                        entries: entries,
                        range: range,
                        yearly: _mode == 'year',
                        showIncome: _showIncome,
                        showExpense: _showExpense,
                        onPoint: (String value) =>
                            setState(() => _pointLabel = value),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Center(
                          child: Text(
                            _pointLabel ?? '点击折线上的圆点查看日期与金额',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF8A9099),
                            ),
                          ),
                        ),
                      ),
                    ],
                    Text(
                      DateUtils.isSameDay(previous.start, previous.end)
                          ? '对比 ${previous.start.year}/${previous.start.month}/${previous.start.day}'
                          : '对比 ${previous.start.year}/${previous.start.month}/${previous.start.day} 至 ${previous.end.year}/${previous.end.month}/${previous.end.day}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    if (_showIncome)
                      _ComparisonRow(
                        label: '收入',
                        amount: income,
                        previous: previousIncome,
                      ),
                    if (_showIncome && _showExpense) const SizedBox(height: 6),
                    if (_showExpense)
                      _ComparisonRow(
                        label: '支出',
                        amount: expense,
                        previous: previousExpense,
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _BreakdownCard(
              title: '标签构成',
              slices: categorySlices,
              type: _breakdown,
              onTypeChanged: (EntryType value) =>
                  setState(() => _breakdown = value),
            ),
            ..._sliceCards(categorySlices, entries, isMember: false),
            if (widget.controller.multiEnabled) ...<Widget>[
              const SizedBox(height: 12),
              _BreakdownCard(
                title: _breakdown == EntryType.income ? '收入归属构成' : '支出归属构成',
                slices: memberSlices,
                type: _breakdown,
                onTypeChanged: (EntryType value) =>
                    setState(() => _breakdown = value),
              ),
              ..._sliceCards(memberSlices, entries, isMember: true),
            ],
          ],
        ),
      );
    },
  );

  List<Widget> _sliceCards(
    List<_Slice> slices,
    List<LedgerEntry> entries, {
    required bool isMember,
  }) {
    final double total = slices.fold(0, (sum, item) => sum + item.value);
    if (slices.isEmpty) {
      return <Widget>[const Card(child: ListTile(title: Text('该时间段暂无数据')))];
    }
    return slices
        .map(
          (item) => Card(
            child: ListTile(
              onTap: () => _showSliceDetail(item, entries, isMember),
              leading: CircleAvatar(radius: 9, backgroundColor: item.color),
              title: Text(item.name),
              subtitle: Text(
                '${total == 0 ? 0 : item.value / total * 100 ~/ 1}%',
              ),
              trailing: Text('¥${item.value.toStringAsFixed(2)}'),
              leadingAndTrailingTextStyle: Theme.of(
                context,
              ).textTheme.bodyMedium,
            ),
          ),
        )
        .toList();
  }

  Future<void> _showSliceDetail(
    _Slice slice,
    List<LedgerEntry> entries,
    bool isMember,
  ) async {
    int? memberId;
    if (isMember) {
      final List<LedgerMember> matches = widget.controller.members
          .where((member) => !member.archived && member.name == slice.name)
          .toList();
      memberId = matches.isEmpty ? null : matches.first.id;
    }
    final List<LedgerEntry> matching = entries
        .where(
          (entry) =>
              entry.type == _breakdown &&
              (isMember
                  ? memberId != null && entry.memberIds.contains(memberId)
                  : entry.category == slice.name),
        )
        .toList();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _StatisticsDetailPage(
          controller: widget.controller,
          title: slice.name,
          color: slice.color,
          type: _breakdown,
          total: slice.value,
          entryIds: matching.map((entry) => entry.id).toSet(),
          onEdit: _editEntry,
        ),
      ),
    );
  }

  Future<void> _editEntry(LedgerEntry entry) async {
    final LedgerEntry? updated = await Navigator.of(context).push<LedgerEntry>(
      MaterialPageRoute<LedgerEntry>(
        builder: (_) =>
            EntrySheet(controller: widget.controller, initial: entry),
      ),
    );
    if (updated != null) {
      await widget.controller.updateEntry(entry, updated);
    }
  }

  Widget _amountBar(
    BuildContext context,
    double amount,
    double other,
    bool income,
  ) {
    final maximum = math.max(amount, other);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LinearProgressIndicator(
        value: maximum <= 0 ? 0 : amount / maximum,
        minHeight: 12,
        borderRadius: BorderRadius.circular(6),
        color: income
            ? AppTheme.ledgerOf(context).income
            : AppTheme.ledgerOf(context).expense,
        semanticsLabel: income ? '收入' : '支出',
        semanticsValue: amount.toStringAsFixed(2),
      ),
    );
  }

  List<LedgerEntry> _entries(({DateTime start, DateTime end}) range) => widget
      .controller
      .entries
      .where(
        (entry) =>
            entry.netAmount > 0 &&
            entry.occurredAt.compareTo(range.start) >= 0 &&
            entry.occurredAt.compareTo(range.end) <= 0 &&
            entry.type != EntryType.transfer &&
            entry.type != EntryType.adjustment,
      )
      .toList();

  double _sum(List<LedgerEntry> entries, EntryType type) => entries
      .where((entry) => entry.type == type)
      .fold(0, (sum, entry) => sum + entry.netAmount);

  List<_Slice> _categorySlices(List<LedgerEntry> entries) {
    final Map<String, double> values = <String, double>{};
    for (final LedgerEntry entry in entries.where(
      (item) => item.type == _breakdown,
    )) {
      values.update(
        entry.category,
        (value) => value + entry.netAmount,
        ifAbsent: () => entry.netAmount,
      );
    }
    int index = 0;
    return values.entries.map((item) {
      final _Slice result = _Slice(
        item.key,
        item.value,
        _palette[index % _palette.length],
      );
      index++;
      return result;
    }).toList()..sort((a, b) => b.value.compareTo(a.value));
  }

  List<_Slice> _memberSlices(List<LedgerEntry> entries) {
    final Map<int, double> values = <int, double>{};
    for (final LedgerEntry entry in entries.where(
      (item) => item.type == _breakdown,
    )) {
      if (entry.memberIds.isEmpty) continue;
      for (final int id in entry.memberIds) {
        final LedgerMember? member = widget.controller.members
            .where((LedgerMember member) => member.id == id && !member.archived)
            .firstOrNull;
        if (member == null) continue;
        final double share = entry.netShare(id);
        values.update(id, (value) => value + share, ifAbsent: () => share);
      }
    }
    return values.entries.map((item) {
      final LedgerMember member = widget.controller.members.firstWhere(
        (member) => member.id == item.key && !member.archived,
      );
      return _Slice(member.name, item.value, Color(member.colorValue));
    }).toList()..sort((a, b) => b.value.compareTo(a.value));
  }

  ({DateTime start, DateTime end}) _range(DateTime anchor) {
    if (_mode == 'year') {
      return (
        start: DateTime(anchor.year),
        end: DateTime(anchor.year, 12, 31, 23, 59, 59, 999),
      );
    }
    if (_mode == 'week') {
      final DateTime start = DateTime(
        anchor.year,
        anchor.month,
        anchor.day - anchor.weekday + 1,
      );
      return (
        start: start,
        end: start
            .add(const Duration(days: 7))
            .subtract(const Duration(milliseconds: 1)),
      );
    }
    if (_mode == 'day') {
      final DateTime start = DateTime(anchor.year, anchor.month, anchor.day);
      return (
        start: start,
        end: start
            .add(const Duration(days: 1))
            .subtract(const Duration(milliseconds: 1)),
      );
    }
    return (
      start: DateTime(anchor.year, anchor.month),
      end: DateTime(
        anchor.year,
        anchor.month + 1,
      ).subtract(const Duration(milliseconds: 1)),
    );
  }

  ({DateTime start, DateTime end}) _previousRange(
    ({DateTime start, DateTime end}) current,
  ) {
    final start = current.start;
    final prev = _range(switch (_mode) {
      'year' => DateTime(start.year - 1),
      'month' => DateTime(start.year, start.month - 1),
      'week' => DateTime(start.year, start.month, start.day - 7),
      _ => DateTime(start.year, start.month, start.day - 1),
    });
    if (current.end == _range(start).end) return prev;
    final last = current.end;
    final targetMonth = _mode == 'year' ? last.month : prev.start.month;
    final day = _mode == 'week'
        ? prev.start.day + last.weekday - 1
        : math.min(last.day, DateTime(prev.start.year, targetMonth + 1, 0).day);
    final end = DateTime(
      prev.start.year,
      targetMonth,
      day + 1,
    ).subtract(const Duration(milliseconds: 1));
    return (start: prev.start, end: end.isAfter(prev.end) ? prev.end : end);
  }

  String _periodLabel(({DateTime start, DateTime end}) range) {
    if (_mode == 'year') return '${_anchor.year}年';
    if (_mode == 'month') return '${_anchor.year}年${_anchor.month}月';
    if (_mode == 'day') {
      return '${_anchor.year}年${_anchor.month}月${_anchor.day}日';
    }
    return '${range.start.month}月${range.start.day}日—${range.end.month}月${range.end.day}日';
  }

  void _shift(int direction) => setState(() {
    _anchor = _mode == 'year'
        ? DateTime(_anchor.year + direction, 1, 1)
        : _mode == 'month'
        ? DateTime(_anchor.year, _anchor.month + direction, 1)
        : _anchor.add(Duration(days: (_mode == 'day' ? 1 : 7) * direction));
    _pointLabel = null;
  });

  bool _canNext() {
    final DateTime next = _mode == 'year'
        ? DateTime(_anchor.year + 1)
        : _mode == 'month'
        ? DateTime(_anchor.year, _anchor.month + 1)
        : _anchor.add(Duration(days: _mode == 'day' ? 1 : 7));
    return _range(next).start.isBefore(DateTime.now());
  }

  Future<void> _pickPeriod() async {
    final PeriodSelection? selected =
        await showModalBottomSheet<PeriodSelection>(
          context: context,
          backgroundColor: Colors.transparent,
          builder: (_) => PeriodPickerSheet(
            initial: (
              year: _anchor.year,
              month: _mode == 'year' ? null : _anchor.month,
              day: _mode == 'week' || _mode == 'day' ? _anchor.day : null,
            ),
          ),
        );
    if (selected == null) return;
    setState(() {
      _anchor = DateTime(
        selected.year ?? _anchor.year,
        selected.month ?? 1,
        selected.day ?? 1,
      );
      _pointLabel = null;
    });
  }
}

class _StatisticsDetailPage extends StatelessWidget {
  const _StatisticsDetailPage({
    required this.controller,
    required this.title,
    required this.color,
    required this.type,
    required this.total,
    required this.entryIds,
    required this.onEdit,
  });

  final LedgerController controller;
  final String title;
  final Color color;
  final EntryType type;
  final double total;
  final Set<int> entryIds;
  final ValueChanged<LedgerEntry> onEdit;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (BuildContext context, Widget? child) {
      final List<LedgerEntry> entries = controller.visibleEntries
          .where((entry) => entryIds.contains(entry.id))
          .toList();
      final Map<String, List<LedgerEntry>> months =
          <String, List<LedgerEntry>>{};
      for (final LedgerEntry entry in entries) {
        final String key =
            '${entry.occurredAt.year}年${entry.occurredAt.month}月';
        months.putIfAbsent(key, () => <LedgerEntry>[]).add(entry);
      }
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: <Widget>[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        CircleAvatar(radius: 9, backgroundColor: color),
                        const SizedBox(width: 10),
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '合计',
                      style: TextStyle(color: Color(0xFF8A9099)),
                    ),
                    Text(
                      '¥${total.toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _DetailMetric(
                            label: '类型',
                            value: type == EntryType.expense ? '支出' : '收入',
                          ),
                        ),
                        Expanded(
                          child: _DetailMetric(
                            label: '笔数',
                            value: '${entries.length}',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
              child: Text('相关账目'),
            ),
            if (entries.isEmpty)
              const Center(child: Text('暂无相关账目'))
            else
              ...months.entries.map(
                (month) => Card(
                  clipBehavior: Clip.antiAlias,
                  child: ExpansionTile(
                    initiallyExpanded: month.key == months.keys.first,
                    title: Text(
                      month.key,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text('${month.value.length} 笔'),
                    children: month.value
                        .map(
                          (entry) => ListTile(
                            onTap: () => showEntryDetailSheet(
                              context: context,
                              controller: controller,
                              entry: entry,
                              onEdit: () => onEdit(entry),
                            ),
                            onLongPress: () => onEdit(entry),
                            leading: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: const Icon(Icons.receipt_long_outlined),
                            ),
                            title: Text(entry.category),
                            subtitle: entry.note.isEmpty
                                ? null
                                : Text(entry.note),
                            trailing: Text(
                              '${entry.type == EntryType.expense ? '-' : '+'}¥${entry.netAmount.toStringAsFixed(2)}',
                              style: TextStyle(
                                color: entry.type == EntryType.expense
                                    ? AppTheme.ledgerOf(context).expense
                                    : AppTheme.ledgerOf(context).income,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _DetailMetric extends StatelessWidget {
  const _DetailMetric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(label, style: const TextStyle(color: Color(0xFF8A9099))),
      const SizedBox(height: 3),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
    ],
  );
}

class _ModeTabs extends StatelessWidget {
  const _ModeTabs({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Center(
    child: SegmentedButton<String>(
      segments: const <ButtonSegment<String>>[
        ButtonSegment(value: 'year', label: Text('年')),
        ButtonSegment(value: 'month', label: Text('月')),
        ButtonSegment(value: 'week', label: Text('周')),
        ButtonSegment(value: 'day', label: Text('日')),
      ],
      selected: <String>{value},
      onSelectionChanged: (values) => onChanged(values.first),
      showSelectedIcon: false,
    ),
  );
}

class _TogglePill extends StatelessWidget {
  const _TogglePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(20),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: selected
            ? Theme.of(context).colorScheme.surfaceContainerHighest
            : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(fontWeight: selected ? FontWeight.w700 : null),
      ),
    ),
  );
}

class _ComparisonRow extends StatelessWidget {
  const _ComparisonRow({
    required this.label,
    required this.amount,
    required this.previous,
  });
  final String label;
  final double amount;
  final double previous;

  @override
  Widget build(BuildContext context) {
    final double percent = previous == 0
        ? (amount == 0 ? 0 : 100)
        : (amount - previous) / previous * 100;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: <Widget>[
          Text(label),
          Icon(
            percent > 0
                ? Icons.arrow_upward
                : percent < 0
                ? Icons.arrow_downward
                : Icons.remove,
            size: 17,
          ),
          Text(
            '¥${amount.toStringAsFixed(2)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(
            previous == 0
                ? (amount == 0 ? '持平' : '上期为零')
                : '${percent >= 0 ? '+' : ''}${percent.toStringAsFixed(1)}%',
          ),
        ],
      ),
    );
  }
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    required this.title,
    required this.slices,
    required this.type,
    required this.onTypeChanged,
  });
  final String title;
  final List<_Slice> slices;
  final EntryType type;
  final ValueChanged<EntryType> onTypeChanged;

  @override
  Widget build(BuildContext context) {
    final double total = slices.fold(0, (sum, item) => sum + item.value);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                _TogglePill(
                  label: '收入',
                  selected: type == EntryType.income,
                  onTap: () => onTypeChanged(EntryType.income),
                ),
                const SizedBox(width: 6),
                _TogglePill(
                  label: '支出',
                  selected: type == EntryType.expense,
                  onTap: () => onTypeChanged(EntryType.expense),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flex(
              direction:
                  MediaQuery.sizeOf(context).width < 450 ||
                      MediaQuery.textScalerOf(context).scale(14) > 18
                  ? Axis.vertical
                  : Axis.horizontal,
              children: <Widget>[
                SizedBox(
                  width: 166,
                  height: 166,
                  child: CustomPaint(
                    painter: _PiePainter(slices),
                    child: Center(
                      child: Text(
                        '合计\n${total.toStringAsFixed(2)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  fit: FlexFit.loose,
                  flex:
                      MediaQuery.sizeOf(context).width < 450 ||
                          MediaQuery.textScalerOf(context).scale(14) > 18
                      ? 0
                      : 1,
                  child: Column(
                    children: slices.take(6).map((item) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: <Widget>[
                            CircleAvatar(
                              radius: 5,
                              backgroundColor: item.color,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                item.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              '${total == 0 ? 0 : (item.value / total * 100).round()}%',
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LineLegend extends StatelessWidget {
  const _LineLegend({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      SizedBox(
        width: 24,
        height: 8,
        child: CustomPaint(painter: _LegendLinePainter(color: color)),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ),
    ],
  );
}

class _LegendLinePainter extends CustomPainter {
  const _LegendLinePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _LegendLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _InteractiveLineChart extends StatelessWidget {
  final bool yearly;
  const _InteractiveLineChart({
    required this.yearly,
    required this.entries,
    required this.range,
    required this.showIncome,
    required this.showExpense,
    required this.onPoint,
  });
  final List<LedgerEntry> entries;
  final ({DateTime start, DateTime end}) range;
  final bool showIncome;
  final bool showExpense;
  final ValueChanged<String> onPoint;

  @override
  Widget build(BuildContext context) {
    final int days = math.max(1, range.end.difference(range.start).inDays + 1);
    final int buckets = yearly ? range.end.month : days;
    final List<double> income = List<double>.filled(buckets, 0);
    final List<double> expense = List<double>.filled(buckets, 0);
    for (final LedgerEntry entry in entries) {
      final int day = entry.occurredAt.difference(range.start).inDays;
      final index = yearly
          ? entry.occurredAt.month - 1
          : day.clamp(0, buckets - 1);
      if (entry.type == EntryType.income) income[index] += entry.netAmount;
      if (entry.type == EntryType.expense) expense[index] += entry.netAmount;
    }
    final DateTime middle = range.start.add(
      Duration(
        milliseconds: range.end.difference(range.start).inMilliseconds ~/ 2,
      ),
    );
    String label(DateTime value) =>
        yearly ? '${value.month}月' : '${value.month}/${value.day}';
    return Container(
      height: 190,
      decoration: BoxDecoration(
        color: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: .42),
        borderRadius: BorderRadius.circular(14),
      ),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) =>
            GestureDetector(
              onTapDown: (TapDownDetails details) {
                final double plotWidth = math.max(1, constraints.maxWidth - 52);
                final double step = plotWidth / math.max(1, buckets - 1);
                final int index = ((details.localPosition.dx - 42) / step)
                    .round()
                    .clamp(0, buckets - 1);
                final date = yearly
                    ? DateTime(range.start.year, index + 1)
                    : DateTime(
                        range.start.year,
                        range.start.month,
                        range.start.day + index,
                      );
                onPoint(
                  '${label(date)}（收入 ¥${income[index].toStringAsFixed(2)}，支出 ¥${expense[index].toStringAsFixed(2)}）',
                );
              },
              child: CustomPaint(
                size: Size(constraints.maxWidth, 190),
                painter: _LinePainter(
                  income: income,
                  expense: expense,
                  showIncome: showIncome,
                  showExpense: showExpense,
                  incomeColor: AppTheme.ledgerOf(context).income,
                  expenseColor: AppTheme.ledgerOf(context).expense,
                  gridColor: Theme.of(context).colorScheme.outlineVariant,
                  labelColor: Theme.of(context).colorScheme.onSurfaceVariant,
                  xLabels: [
                    label(range.start),
                    if (buckets > 2) label(middle),
                    if (buckets > 1) label(range.end),
                  ],
                ),
              ),
            ),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.income,
    required this.expense,
    required this.showIncome,
    required this.showExpense,
    required this.incomeColor,
    required this.expenseColor,
    required this.gridColor,
    required this.labelColor,
    required this.xLabels,
  });
  final List<double> income;
  final List<double> expense;
  final bool showIncome;
  final bool showExpense;
  final Color incomeColor;
  final Color expenseColor;
  final Color gridColor;
  final Color labelColor;
  final List<String> xLabels;

  @override
  void paint(Canvas canvas, Size size) {
    final double maxValue = math.max(
      1,
      <double>[
        if (showIncome) ...income,
        if (showExpense) ...expense,
      ].fold(0, math.max),
    );
    const double left = 42;
    const double right = 10;
    const double top = 12;
    const double bottom = 28;
    final Rect plot = Rect.fromLTRB(
      left,
      top,
      size.width - right,
      size.height - bottom,
    );
    final Paint grid = Paint()
      ..color = gridColor.withValues(alpha: .65)
      ..strokeWidth = 1;
    for (int index = 0; index < 3; index++) {
      final double y = plot.top + plot.height * index / 2;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      final double value = maxValue * (1 - index / 2);
      _drawLabel(
        canvas,
        value >= 1000
            ? '${(value / 1000).toStringAsFixed(value >= 10000 ? 0 : 1)}k'
            : value.toStringAsFixed(0),
        Offset(4, y - 7),
        labelColor,
      );
    }
    for (int index = 0; index < xLabels.length; index++) {
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: xLabels[index],
          style: TextStyle(fontSize: 10, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final double x = xLabels.length == 1
          ? plot.center.dx
          : plot.left + plot.width * index / (xLabels.length - 1);
      painter.paint(
        canvas,
        Offset(
          (x - painter.width / 2).clamp(0, size.width - painter.width),
          plot.bottom + 8,
        ),
      );
    }

    void draw(List<double> values, Color color, {required bool fill}) {
      final Path path = Path();
      final Paint line = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final Paint point = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      final List<Offset> points = <Offset>[];
      for (int index = 0; index < values.length; index++) {
        final double x = values.length == 1
            ? plot.center.dx
            : plot.left + plot.width * index / (values.length - 1);
        final double y = plot.bottom - plot.height * values[index] / maxValue;
        final Offset position = Offset(x, y);
        points.add(position);
        if (index == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      if (fill && points.isNotEmpty) {
        final Path area = Path.from(path)
          ..lineTo(points.last.dx, plot.bottom)
          ..lineTo(points.first.dx, plot.bottom)
          ..close();
        final Paint areaPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              color.withValues(alpha: .16),
              color.withValues(alpha: .015),
            ],
          ).createShader(plot);
        canvas.drawPath(area, areaPaint);
      }
      canvas.drawPath(path, line);
      for (int index = 0; index < points.length; index++) {
        if (values[index] <= 0) continue;
        canvas.drawCircle(points[index], 3.5, point);
        canvas.drawCircle(points[index], 1.5, Paint()..color = Colors.white);
      }
    }

    if (showIncome) {
      draw(income, incomeColor, fill: !showExpense);
    }
    if (showExpense) {
      draw(expense, expenseColor, fill: !showIncome);
    }
  }

  void _drawLabel(Canvas canvas, String text, Offset offset, Color color) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 10, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 36);
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _LinePainter oldDelegate) => true;
}

class _PiePainter extends CustomPainter {
  const _PiePainter(this.slices);
  final List<_Slice> slices;

  @override
  void paint(Canvas canvas, Size size) {
    final double total = slices.fold(0, (sum, item) => sum + item.value);
    final Rect rect = Offset.zero & size;
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 24;
    if (total == 0) {
      paint.color = const Color(0xFFE0E4E9);
      canvas.drawCircle(size.center(Offset.zero), size.width / 2 - 18, paint);
      return;
    }
    double start = -math.pi / 2;
    for (final _Slice slice in slices) {
      final double sweep = math.pi * 2 * slice.value / total;
      paint.color = slice.color;
      canvas.drawArc(rect.deflate(18), start, sweep, false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _PiePainter oldDelegate) => true;
}

class _Slice {
  const _Slice(this.name, this.value, this.color);
  final String name;
  final double value;
  final Color color;
}

const List<Color> _palette = <Color>[
  Color(0xFF0EB078),
  Color(0xFF2E7CF6),
  Color(0xFFF5A623),
  Color(0xFFEB4E6B),
  Color(0xFF8E6BE0),
  Color(0xFF00B0D6),
];
