import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/ledger_controller.dart';
import '../../models/ledger_models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/swipe_action_tile.dart';
import '../entry/entry_detail_sheet.dart';
import '../entry/wallet_review_page.dart';
import '../entry/entry_sheet.dart' show categoryIconFromKey;
import '../recurring/recurring_rules_page.dart';
import 'period_picker_sheet.dart';

String normalizeSearch(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

int? searchAmount(String query) {
  final value = query.replaceFirst(RegExp(r'^[¥￥]\s*'), '');
  if (!RegExp(r'^(?:\d+|\d{1,3}(?:[,，]\d{3})+)(?:\.\d{1,2})? StatefulWidget {
  const HomePage({
    required this.controller,
    required this.onAddEntry,
    required this.onEditEntry,
    required this.onDeleteEntry,
    required this.onOpenStatistics,
    required this.onOpenSettings,
    required this.onOpenAccounts,
    required this.onOpenMembers,
    required this.onOpenBudget,
    this.onRepeatEntry,
    super.key,
  });

  final LedgerController controller;
  final VoidCallback onAddEntry;
  final ValueChanged<LedgerEntry> onEditEntry;
  final ValueChanged<LedgerEntry> onDeleteEntry;
  final VoidCallback onOpenStatistics;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenAccounts;
  final VoidCallback onOpenMembers;
  final ValueChanged<DateTime> onOpenBudget;
  final ValueChanged<LedgerEntry>? onRepeatEntry;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Set<int> _selectedEntryIds = <int>{};
  int? _year = DateTime.now().year;
  int? _month = DateTime.now().month;
  int? _day;
  bool _searching = false;
  bool _selecting = false;
  bool _budgetLoading = false;
  int _budgetRequestGeneration = 0;
  bool _initialBudgetRequested = false;
  bool _showEdgeButton = false;
  bool _edgeToBottom = true;
  double _lastScrollOffset = 0;
  Timer? _edgeButtonTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_handleScroll);
    _budgetLoading = !widget.controller.initialized;
    if (widget.controller.initialized) {
      _initialBudgetRequested = true;
      _loadSelectedBudget();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.controller.walletAllowances.isNotEmpty) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    _scrollController
      ..removeListener(_handleScroll)
      ..dispose();
    _edgeButtonTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (BuildContext context, Widget? child) {
        if (widget.controller.initialized && !_initialBudgetRequested) {
          _initialBudgetRequested = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _loadSelectedBudget();
          });
        }
        final String query = normalizeSearch(_searchController.text);
    final amountMinor = searchAmount(query);
        final List<LedgerEntry> periodEntries = widget.controller.visibleEntries
            .where(
              (LedgerEntry entry) =>
                  (_year == null || entry.occurredAt.year == _year) &&
                  (_month == null || entry.occurredAt.month == _month) &&
                  (_day == null || entry.occurredAt.day == _day),
            )
            .toList();
        final List<LedgerEntry> searchScope = _searching
            ? widget.controller.visibleEntries
            : periodEntries;
        final List<LedgerEntry> entries = searchScope.where((
          LedgerEntry entry,
        ) {
          if (query.isEmpty) return true;
          final String members = entry.memberIds
              .map(
                (int id) => widget.controller.members
                    .where((member) => member.id == id)
                    .map((member) => member.name)
                    .join(),
              )
              .join(' ');
          final String accounts = widget.controller.accounts
              .where(
                (account) =>
                    account.id == entry.accountId ||
                    account.id == entry.toAccountId ||
                    entry.fundings.any(
                      (EntryFunding funding) => funding.accountId == account.id,
                    ),
              )
              .map((account) => account.name)
              .join(' ');
          final String type = switch (entry.type) {
            EntryType.expense => '支出',
            EntryType.income => '收入',
            EntryType.transfer => '转账',
            EntryType.adjustment => '调整',
          };
          final String date =
              '${entry.occurredAt.year}-${entry.occurredAt.month.toString().padLeft(2, '0')}-${entry.occurredAt.day.toString().padLeft(2, '0')}';
          if (amountMinor != null && (entry.amount * 100).round() == amountMinor) {
            return true;
          }
          final fields = '${entry.category} ${entry.note} $members $accounts $type';
          return normalizeSearch(fields).contains(query) ||
              (amountMinor == null && date.contains(query));
        }).toList();
        final double income = periodEntries
            .where((entry) => entry.type == EntryType.income)
            .fold(0.0, (sum, entry) => sum + entry.amount);
        final double expense = periodEntries
            .where((entry) => entry.type == EntryType.expense)
            .fold(0.0, (sum, entry) => sum + entry.amount);
        final double budgetSpent = periodEntries
            .where(
              (entry) =>
                  entry.type == EntryType.expense && !entry.outsideBudget,
            )
            .fold(0.0, (sum, entry) => sum + entry.amount);
        final bool monthlyPeriod =
            _year != null && _month != null && _day == null;
        final DateTime? selectedBudgetMonth = monthlyPeriod
            ? DateTime(_year!, _month!)
            : null;
        final budgetData = selectedBudgetMonth == null
            ? null
            : widget.controller.budgetForMonth(selectedBudgetMonth);
        final List<_HomeRow> rows = _homeRows(entries);
        return PopScope<void>(
          canPop: !_searching && !_selecting,
          onPopInvokedWithResult: (bool didPop, void result) {
            if (didPop) return;
            if (_selecting) {
              _exitSelection();
            } else if (_searching) {
              _toggleSearch();
            }
          },
          child: Scaffold(
            extendBody: true,
            appBar: AppBar(
              centerTitle: false,
              leading: _selecting
                  ? IconButton(
                      onPressed: _exitSelection,
                      icon: const Icon(Icons.close),
                    )
                  : null,
              title: _selecting
                  ? Text('已选 ${_selectedEntryIds.length} 笔')
                  : _searching
                  ? TextField(
                      controller: _searchController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: '搜金额、备注、成员或日期（年-月）',
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    )
                  : InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _openPeriodPicker,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                _periodLabel(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.arrow_drop_down, size: 18),
                          ],
                        ),
                      ),
                    ),
              actions: <Widget>[
                if (!_selecting) ...<Widget>[
                  IconButton(
                    tooltip: _searching ? '关闭搜索' : '搜索',
                    onPressed: _toggleSearch,
                    icon: Icon(_searching ? Icons.close : Icons.search),
                  ),
                  IconButton(
                    tooltip: '多选',
                    onPressed: _startSelection,
                    icon: const Icon(Icons.checklist_rounded),
                  ),
                  IconButton(
                    tooltip: '设置',
                    onPressed: widget.onOpenSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
                ],
              ],
            ),
            body: CustomScrollView(
              controller: _scrollController,
              slivers: <Widget>[
                SliverToBoxAdapter(
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      reverseDuration: const Duration(milliseconds: 240),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder:
                          (Widget child, Animation<double> animation) {
                            final Animation<double> curved = CurvedAnimation(
                              parent: animation,
                              curve: Curves.easeOutCubic,
                              reverseCurve: Curves.easeInCubic,
                            );
                            return SizeTransition(
                              sizeFactor: curved,
                              axisAlignment: -1,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, -.14),
                                  end: Offset.zero,
                                ).animate(curved),
                                child: FadeTransition(
                                  opacity: curved,
                                  child: child,
                                ),
                              ),
                            );
                          },
                      child: !_searching && !_selecting
                          ? Padding(
                              key: const ValueKey<String>('dashboard'),
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                              child: Column(
                                children: <Widget>[
                                  if (widget.controller.walletAllowances.any(
                                    (rule) => rule.pending,
                                  ))
                                    Card(
                                      child: ListTile(
                                        leading: const Icon(
                                          Icons.event_repeat_outlined,
                                        ),
                                        title: const Text('定期荷包分配待确认'),
                                        subtitle: const Text(
                                          '查看到期计划，确认后从公共资金划入',
                                        ),
                                        trailing: const Icon(
                                          Icons.chevron_right,
                                        ),
                                        onTap: () => Navigator.of(context).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) => RecurringRulesPage(
                                              controller: widget.controller,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (widget
                                      .controller
                                      .legacyWalletIncomes
                                      .isNotEmpty)
                                    Card(
                                      child: ListTile(
                                        leading: const Icon(
                                          Icons.account_balance_wallet_outlined,
                                        ),
                                        title: Text(
                                          '有 ${widget.controller.legacyWalletIncomes.length} 笔旧收入存入了成员荷包',
                                        ),
                                        subtitle: const Text('点此核对去向，升级未重新分配'),
                                        trailing: const Icon(
                                          Icons.chevron_right,
                                        ),
                                        onTap: () => WalletReviewPage.open(
                                          context,
                                          widget.controller,
                                        ),
                                      ),
                                    ),
                                  _SummaryCard(
                                    income: income,
                                    expense: expense,
                                    spent: budgetSpent,
                                    budget: budgetData?.total,
                                    month: _month,
                                    monthlyPeriod: monthlyPeriod,
                                    loadingBudget: _budgetLoading,
                                    onBudgetTap: monthlyPeriod
                                        ? () => widget.onOpenBudget(
                                            DateTime(_year!, _month!),
                                          )
                                        : null,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: _QuickButton(
                                          icon: Icons.people_outline,
                                          label: '成员',
                                          onTap: widget.onOpenMembers,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: _QuickButton(
                                          icon: Icons
                                              .account_balance_wallet_outlined,
                                          label: '账户',
                                          onTap: widget.onOpenAccounts,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: _QuickButton(
                                          icon: Icons.insights_outlined,
                                          label: '统计',
                                          onTap: widget.onOpenStatistics,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox(
                              key: ValueKey<String>('dashboard-hidden'),
                            ),
                    ),
                  ),
                ),
                if (_searching)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        '共 ${entries.length} 笔',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (entries.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 72),
                      child: Center(
                        child: Text(_searching ? '全部账目中没有匹配结果' : '当前时间范围还没有账目'),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (BuildContext context, int index) {
                        final _HomeRow row = rows[index];
                        final List<LedgerEntry>? group = row.group;
                        if (group != null) return _groupHeader(group);
                        final LedgerEntry item = row.entry!;
                        return _EntryTile(
                          key: ValueKey<int>(item.id),
                          entry: item,
                          controller: widget.controller,
                          onEdit: () => widget.onEditEntry(item),
                          onRepeat: widget.onRepeatEntry == null
                              ? null
                              : () => widget.onRepeatEntry!(item),
                          onDelete: () => widget.onDeleteEntry(item),
                          selectionMode: _selecting,
                          selected: _selectedEntryIds.contains(item.id),
                          onToggleSelection: () => _toggleEntry(item),
                          onEnterSelection: () => _enterSelection(item),
                        );
                      },
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 92)),
              ],
            ),
            bottomNavigationBar: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              reverseDuration: const Duration(milliseconds: 220),
              transitionBuilder: (Widget child, Animation<double> animation) =>
                  SlideTransition(
                    position:
                        Tween<Offset>(
                          begin: const Offset(0, 1),
                          end: Offset.zero,
                        ).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOutCubic,
                            reverseCurve: Curves.easeInCubic,
                          ),
                        ),
                    child: FadeTransition(opacity: animation, child: child),
                  ),
              child: _selecting
                  ? KeyedSubtree(
                      key: const ValueKey<String>('selection-bar'),
                      child: _selectionBar(entries),
                    )
                  : KeyedSubtree(
                      key: const ValueKey<String>('entry-bar'),
                      child: Material(
                        type: MaterialType.transparency,
                        child: SafeArea(
                          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(28),
                                  onTap: widget.onAddEntry,
                                  child: Ink(
                                    height: 50,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: <Color>[
                                          AppTheme.accentOf(context).primary,
                                          AppTheme.accentOf(context).secondary,
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(28),
                                      boxShadow: <BoxShadow>[
                                        BoxShadow(
                                          color: AppTheme.accentOf(
                                            context,
                                          ).primary.withValues(alpha: .26),
                                          blurRadius: 18,
                                          offset: const Offset(0, 8),
                                        ),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: <Widget>[
                                        Icon(
                                          Icons.edit_outlined,
                                          color: Colors.white,
                                        ),
                                        SizedBox(width: 8),
                                        Text(
                                          '记一笔',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            floatingActionButton: _showEdgeButton
                ? FloatingActionButton.small(
                    heroTag: 'home-edge-scroll',
                    onPressed: _jumpToEdge,
                    child: Icon(
                      _edgeToBottom
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_up,
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _searchController.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    });
  }

  Future<void> _openPeriodPicker() async {
    final PeriodSelection? selected =
        await showModalBottomSheet<PeriodSelection>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (BuildContext context) => PeriodPickerSheet(
            allowUnselectedYear: true,
            initial: (year: _year, month: _month, day: _day),
          ),
        );
    if (selected == null) return;
    setState(() {
      _year = selected.year;
      _month = selected.month;
      _day = selected.day;
      _budgetLoading =
          selected.year != null &&
          selected.month != null &&
          selected.day == null;
    });
    if (!_budgetLoading) return;
    await _loadSelectedBudget();
  }

  Future<void> _loadSelectedBudget() async {
    if (!widget.controller.initialized) return;
    if (_year == null || _month == null || _day != null) return;
    final int generation = ++_budgetRequestGeneration;
    if (mounted) setState(() => _budgetLoading = true);
    await widget.controller.loadBudgetMonth(DateTime(_year!, _month!));
    if (mounted && generation == _budgetRequestGeneration) {
      setState(() => _budgetLoading = false);
    }
  }

  String _periodLabel() {
    final List<String> parts = <String>[
      if (_year != null) '${_year}年',
      if (_month != null) '${_month}月',
      if (_day != null) '${_day}日',
    ];
    return parts.isEmpty ? '全部' : parts.join();
  }

  List<_HomeRow> _homeRows(List<LedgerEntry> entries) {
    final Map<String, List<LedgerEntry>> groups = <String, List<LedgerEntry>>{};
    for (final LedgerEntry entry in entries) {
      final String key =
          '${entry.occurredAt.year}-${entry.occurredAt.month}-${entry.occurredAt.day}';
      groups.putIfAbsent(key, () => <LedgerEntry>[]).add(entry);
    }
    return groups.values
        .expand(
          (group) => <_HomeRow>[
            _HomeRow.group(group),
            ...group.map(_HomeRow.entry),
          ],
        )
        .toList();
  }

  Widget _groupHeader(List<LedgerEntry> values) {
    final DateTime date = values.first.occurredAt;
    final double income = values
        .where((item) => item.type == EntryType.income)
        .fold(0, (sum, item) => sum + item.amount);
    final double expense = values
        .where((item) => item.type == EntryType.expense)
        .fold(0, (sum, item) => sum + item.amount);
    final bool enlarged = MediaQuery.textScalerOf(context).scale(13) > 20;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 7),
      child: enlarged
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    if (_selecting)
                      Checkbox(
                        value: values.every(
                          (item) => _selectedEntryIds.contains(item.id),
                        ),
                        onChanged: (_) => _toggleEntries(values),
                      ),
                    Expanded(
                      child: Text(
                        '${_year == null ? '${date.year}年' : ''}${date.month}月${date.day}日 ${_weekday(date.weekday)}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 2,
                  children: <Widget>[
                    if (income > 0)
                      Text(
                        '收入 ${income.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.ledgerOf(context).income,
                        ),
                      ),
                    if (expense > 0)
                      Text(
                        '支出 ${expense.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.ledgerOf(context).expense,
                        ),
                      ),
                  ],
                ),
              ],
            )
          : Row(
              children: <Widget>[
                if (_selecting)
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: Checkbox(
                      value: values.every(
                        (item) => _selectedEntryIds.contains(item.id),
                      ),
                      onChanged: (_) => _toggleEntries(values),
                    ),
                  ),
                Text(
                  '${_year == null ? '${date.year}年' : ''}${date.month}月${date.day}日 ${_weekday(date.weekday)}',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (income > 0)
                  Text(
                    '收 ${income.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.ledgerOf(context).income,
                    ),
                  ),
                if (income > 0 && expense > 0) const SizedBox(width: 8),
                if (expense > 0)
                  Text(
                    '支 ${expense.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.ledgerOf(context).expense,
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _selectionBar(List<LedgerEntry> periodEntries) {
    final List<LedgerEntry> selectable = periodEntries
        .where((entry) => entry.type != EntryType.adjustment)
        .toList();
    final bool allSelected =
        selectable.isNotEmpty &&
        selectable.every((entry) => _selectedEntryIds.contains(entry.id));
    final bool hasSelection = _selectedEntryIds.isNotEmpty;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 12,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(8, 8, 8, 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextButton.icon(
                onPressed: () => _toggleAll(periodEntries),
                icon: Icon(
                  allSelected
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 20,
                ),
                label: const Text('全选'),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: IconButton(
                tooltip: '按条件筛选',
                onPressed: () => _showSelectionFilter(periodEntries),
                icon: const Icon(Icons.filter_alt_outlined, size: 20),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: FilledButton.tonal(
                onPressed: hasSelection ? _batchEdit : null,
                child: const Text('编辑'),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: FilledButton(
                onPressed: hasSelection ? _batchDelete : null,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.expense,
                  foregroundColor: Colors.white,
                ),
                child: const Text('删除'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _enterSelection(LedgerEntry entry) {
    if (entry.type == EntryType.adjustment) {
      _showAdjustmentProtected();
      return;
    }
    setState(() {
      _selecting = true;
      _selectedEntryIds.add(entry.id);
    });
  }

  void _startSelection() => setState(() {
    _selecting = true;
    _selectedEntryIds.clear();
  });

  void _exitSelection() => setState(() {
    _selecting = false;
    _selectedEntryIds.clear();
  });

  void _toggleEntry(LedgerEntry entry) {
    if (entry.type == EntryType.adjustment) {
      _showAdjustmentProtected();
      return;
    }
    setState(() {
      if (!_selecting) _selecting = true;
      if (!_selectedEntryIds.add(entry.id)) _selectedEntryIds.remove(entry.id);
    });
  }

  void _toggleEntries(List<LedgerEntry> entries) => setState(() {
    final List<LedgerEntry> selectable = entries
        .where((entry) => entry.type != EntryType.adjustment)
        .toList();
    final bool all = selectable.every(
      (entry) => _selectedEntryIds.contains(entry.id),
    );
    if (all) {
      _selectedEntryIds.removeAll(selectable.map((entry) => entry.id));
    } else {
      _selectedEntryIds.addAll(selectable.map((entry) => entry.id));
    }
  });

  void _toggleAll(List<LedgerEntry> entries) => setState(() {
    final List<LedgerEntry> selectable = entries
        .where((entry) => entry.type != EntryType.adjustment)
        .toList();
    final bool all =
        selectable.isNotEmpty &&
        selectable.every((entry) => _selectedEntryIds.contains(entry.id));
    if (all) {
      _selectedEntryIds.removeAll(selectable.map((entry) => entry.id));
    } else {
      _selectedEntryIds.addAll(selectable.map((entry) => entry.id));
    }
  });

  void _showAdjustmentProtected() {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('余额调整记录用于保持账户历史一致，不能删除或批量修改')));
  }

  List<LedgerEntry> get _selectedEntries => widget.controller.visibleEntries
      .where((entry) => _selectedEntryIds.contains(entry.id))
      .toList();

  Future<void> _showSelectionFilter(List<LedgerEntry> periodEntries) async {
    final TextEditingController startController = TextEditingController();
    final TextEditingController endController = TextEditingController();
    final Set<String> categories = <String>{};
    final Set<int> payerIds = <int>{};
    final Set<int> recorderIds = <int>{};
    final Set<int> accounts = <int>{};
    bool includeNoPayer = false;
    bool includeNoRecorder = false;
    bool includeNoNote = false;
    String payerQuery = '';
    String recorderQuery = '';
    final List<String> categoryOptions =
        periodEntries.map((entry) => entry.category).toSet().toList()..sort();
    final bool? apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) =>
            FractionallySizedBox(
              heightFactor: .86,
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Column(
                  children: <Widget>[
                    _SheetHeader(
                      title: '按条件选择账目',
                      onCancel: () => Navigator.pop(context, false),
                      onConfirm: () => Navigator.pop(context, true),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        children: <Widget>[
                          const _FilterTitle('按时间'),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: _DateInput(
                                  label: '开始日期',
                                  controller: startController,
                                  onPick: () => _pickDateInto(startController),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _DateInput(
                                  label: '结束日期',
                                  controller: endController,
                                  onPick: () => _pickDateInto(endController),
                                ),
                              ),
                            ],
                          ),
                          const _FilterTitle('按标签分类（可多选）'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: categoryOptions
                                .map(
                                  (category) => FilterChip(
                                    label: Text(category),
                                    selected: categories.contains(category),
                                    onSelected: (_) => update(() {
                                      if (!categories.add(category)) {
                                        categories.remove(category);
                                      }
                                    }),
                                  ),
                                )
                                .toList(),
                          ),
                          const _FilterTitle('按账户（可多选）'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: widget.controller.accounts
                                .map(
                                  (account) => FilterChip(
                                    label: Text(account.name),
                                    selected: accounts.contains(account.id),
                                    onSelected: (_) => update(() {
                                      if (!accounts.add(account.id)) {
                                        accounts.remove(account.id);
                                      }
                                    }),
                                  ),
                                )
                                .toList(),
                          ),
                          const _FilterTitle('按支出／收入归属（可多选）'),
                          TextField(
                            decoration: const InputDecoration(
                              hintText: '搜索成员',
                              prefixIcon: Icon(Icons.search, size: 20),
                            ),
                            onChanged: (String value) => update(
                              () => payerQuery = value.trim().toLowerCase(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: <Widget>[
                              FilterChip(
                                label: const Text('无指定'),
                                selected: includeNoPayer,
                                onSelected: (_) => update(
                                  () => includeNoPayer = !includeNoPayer,
                                ),
                              ),
                              ...widget.controller.members
                                  .where(
                                    (member) =>
                                        !member.archived &&
                                        member.name.toLowerCase().contains(
                                          payerQuery,
                                        ),
                                  )
                                  .map(
                                    (member) => FilterChip(
                                      avatar: CircleAvatar(
                                        backgroundColor: Color(
                                          member.colorValue,
                                        ),
                                      ),
                                      label: Text(member.name),
                                      selected: payerIds.contains(member.id),
                                      onSelected: (_) => update(() {
                                        if (!payerIds.add(member.id)) {
                                          payerIds.remove(member.id);
                                        }
                                      }),
                                    ),
                                  ),
                            ],
                          ),
                          const _FilterTitle('按记录（可多选）'),
                          TextField(
                            decoration: const InputDecoration(
                              hintText: '搜索记录成员',
                              prefixIcon: Icon(Icons.search, size: 20),
                            ),
                            onChanged: (String value) => update(
                              () => recorderQuery = value.trim().toLowerCase(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: <Widget>[
                              FilterChip(
                                label: const Text('无记录'),
                                selected: includeNoRecorder,
                                onSelected: (_) => update(
                                  () => includeNoRecorder = !includeNoRecorder,
                                ),
                              ),
                              ...widget.controller.members
                                  .where(
                                    (member) =>
                                        !member.archived &&
                                        member.name.toLowerCase().contains(
                                          recorderQuery,
                                        ),
                                  )
                                  .map(
                                    (member) => FilterChip(
                                      avatar: CircleAvatar(
                                        backgroundColor: Color(
                                          member.colorValue,
                                        ),
                                      ),
                                      label: Text(member.name),
                                      selected: recorderIds.contains(member.id),
                                      onSelected: (_) => update(() {
                                        if (!recorderIds.add(member.id)) {
                                          recorderIds.remove(member.id);
                                        }
                                      }),
                                    ),
                                  ),
                            ],
                          ),
                          const _FilterTitle('按备注'),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FilterChip(
                              label: const Text('无备注'),
                              selected: includeNoNote,
                              onSelected: (_) =>
                                  update(() => includeNoNote = !includeNoNote),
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
    );
    if (apply != true) return;
    final DateTime? start = _parseDate(startController.text);
    final DateTime? end = _parseDate(endController.text);
    if ((startController.text.trim().isNotEmpty && start == null) ||
        (endController.text.trim().isNotEmpty && end == null)) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('日期格式应为 YYYY-MM-DD')));
      }
      return;
    }
    final List<int> selected = periodEntries
        .where((entry) {
          final DateTime day = DateTime(
            entry.occurredAt.year,
            entry.occurredAt.month,
            entry.occurredAt.day,
          );
          if (start != null && day.isBefore(start)) return false;
          if (end != null && day.isAfter(end)) return false;
          if (categories.isNotEmpty && !categories.contains(entry.category)) {
            return false;
          }
          if (accounts.isNotEmpty &&
              !accounts.contains(entry.accountId) &&
              !entry.fundings.any(
                (EntryFunding funding) => accounts.contains(funding.accountId),
              )) {
            return false;
          }
          if (payerIds.isNotEmpty || includeNoPayer) {
            final bool payerMatched = entry.memberIds.any(payerIds.contains);
            final bool noPayerMatched =
                includeNoPayer && entry.memberIds.isEmpty;
            if (!payerMatched && !noPayerMatched) return false;
          }
          if (recorderIds.isNotEmpty || includeNoRecorder) {
            final List<int> entryRecorders = entry.recorderIds.isNotEmpty
                ? entry.recorderIds
                : <int>[?entry.recordedByMemberId];
            final bool recorderMatched = entryRecorders.any(
              recorderIds.contains,
            );
            final bool noRecorderMatched =
                includeNoRecorder && entryRecorders.isEmpty;
            if (!recorderMatched && !noRecorderMatched) return false;
          }
          if (includeNoNote && entry.note.trim().isNotEmpty) return false;
          return true;
        })
        .map((entry) => entry.id)
        .toList();
    setState(() {
      _selectedEntryIds
        ..clear()
        ..addAll(selected);
    });
  }

  Future<void> _pickDateInto(TextEditingController controller) async {
    final DateTime? value = await showDatePicker(
      context: context,
      firstDate: DateTime(1970),
      lastDate: DateTime.now(),
      initialDate: _parseDate(controller.text) ?? DateTime.now(),
    );
    if (value != null) controller.text = _dateKey(value);
  }

  Future<void> _batchEdit() async {
    final List<LedgerEntry> entries = _selectedEntries;
    if (entries.isEmpty) return;
    bool changeCategory = false;
    bool changeAccount = false;
    bool changePayers = false;
    bool changeRecorders = false;
    bool changeNote = false;
    final List<LedgerAccount> accounts = widget.controller.accounts
        .where((account) => !account.archived)
        .toList();
    final List<LedgerMember> activeMembers = widget.controller.members
        .where((member) => !member.archived)
        .toList();
    final List<String> categories = widget.controller.categories
        .map((category) => category.name)
        .toSet()
        .toList();
    String? category = categories.isEmpty ? null : categories.first;
    int? accountId = accounts.isEmpty ? null : accounts.first.id;
    final Set<int> payerIds = <int>{};
    final Set<int> recorderIds = <int>{};
    String payerQuery = '';
    String recorderQuery = '';
    final TextEditingController noteController = TextEditingController();
    final bool? save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _SheetHeader(
                  title: '批量编辑 ${entries.length} 笔',
                  onCancel: () => Navigator.pop(context, false),
                  onConfirm: () => Navigator.pop(context, true),
                ),
                CheckboxListTile(
                  title: const Text('统一标签'),
                  subtitle: const Text('所有选中的收支账目都替换为下方标签'),
                  value: changeCategory,
                  onChanged: (value) =>
                      update(() => changeCategory = value ?? false),
                ),
                if (changeCategory && categories.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: DropdownButtonFormField<String>(
                      initialValue: category,
                      decoration: const InputDecoration(labelText: '标签'),
                      items: categories
                          .map(
                            (name) => DropdownMenuItem<String>(
                              value: name,
                              child: Text(name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => category = value,
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一账户'),
                  subtitle: const Text('所有选中收支账目都替换为下方账户'),
                  value: changeAccount,
                  onChanged: (value) =>
                      update(() => changeAccount = value ?? false),
                ),
                if (changeAccount && accounts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: DropdownButtonFormField<int>(
                      initialValue: accountId,
                      decoration: const InputDecoration(labelText: '账户'),
                      items: accounts
                          .map(
                            (account) => DropdownMenuItem<int>(
                              value: account.id,
                              child: Text(account.name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => accountId = value,
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一支出／收入归属'),
                  subtitle: const Text('修改账目的支出归属或收入归属'),
                  value: changePayers,
                  onChanged: (value) =>
                      update(() => changePayers = value ?? false),
                ),
                if (changePayers)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: <Widget>[
                        TextField(
                          decoration: const InputDecoration(
                            hintText: '搜索成员',
                            prefixIcon: Icon(Icons.search, size: 20),
                          ),
                          onChanged: (String value) => update(
                            () => payerQuery = value.trim().toLowerCase(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: <Widget>[
                            FilterChip(
                              label: const Text('无指定'),
                              selected: payerIds.isEmpty,
                              onSelected: (_) => update(payerIds.clear),
                            ),
                            FilterChip(
                              label: const Text('全体成员'),
                              selected:
                                  activeMembers.isNotEmpty &&
                                  payerIds.length == activeMembers.length &&
                                  activeMembers.every(
                                    (member) => payerIds.contains(member.id),
                                  ),
                              onSelected: (_) => update(() {
                                payerIds
                                  ..clear()
                                  ..addAll(
                                    activeMembers.map((member) => member.id),
                                  );
                              }),
                            ),
                            ...activeMembers
                                .where(
                                  (member) => member.name
                                      .toLowerCase()
                                      .contains(payerQuery),
                                )
                                .map(
                                  (member) => FilterChip(
                                    label: Text(member.name),
                                    selected: payerIds.contains(member.id),
                                    onSelected: (_) => update(() {
                                      if (!payerIds.add(member.id)) {
                                        payerIds.remove(member.id);
                                      }
                                    }),
                                  ),
                                ),
                          ],
                        ),
                      ],
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一记录'),
                  subtitle: const Text('修改谁记录了这些账目，可留空'),
                  value: changeRecorders,
                  onChanged: (value) =>
                      update(() => changeRecorders = value ?? false),
                ),
                if (changeRecorders)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: <Widget>[
                        TextField(
                          decoration: const InputDecoration(
                            hintText: '搜索记录成员',
                            prefixIcon: Icon(Icons.search, size: 20),
                          ),
                          onChanged: (String value) => update(
                            () => recorderQuery = value.trim().toLowerCase(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: <Widget>[
                            FilterChip(
                              label: const Text('无记录'),
                              selected: recorderIds.isEmpty,
                              onSelected: (_) => update(recorderIds.clear),
                            ),
                            ...activeMembers
                                .where(
                                  (member) => member.name
                                      .toLowerCase()
                                      .contains(recorderQuery),
                                )
                                .map(
                                  (member) => FilterChip(
                                    label: Text(member.name),
                                    selected: recorderIds.contains(member.id),
                                    onSelected: (_) => update(() {
                                      if (!recorderIds.add(member.id)) {
                                        recorderIds.remove(member.id);
                                      }
                                    }),
                                  ),
                                ),
                          ],
                        ),
                      ],
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一备注'),
                  subtitle: const Text('所有选中账目都替换为输入内容'),
                  value: changeNote,
                  onChanged: (value) =>
                      update(() => changeNote = value ?? false),
                ),
                if (changeNote)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        TextField(
                          controller: noteController,
                          decoration: const InputDecoration(
                            labelText: '统一备注',
                            hintText: '输入要替换成的备注',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: noteController.clear,
                          icon: const Icon(Icons.clear, size: 17),
                          label: const Text('设为无备注'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (save != true) return;
    if (!changeCategory &&
        !changeAccount &&
        !changePayers &&
        !changeRecorders &&
        !changeNote) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请至少选择一项要修改的内容')));
      }
      return;
    }
    try {
      await widget.controller.batchUpdateEntries(
        entries,
        changeCategory: changeCategory,
        category: category,
        changeAccount: changeAccount,
        accountId: accountId,
        changePayers: changePayers,
        payerIds: payerIds.toList(),
        changeRecorders: changeRecorders,
        recorderIds: recorderIds.toList(),
        changeNote: changeNote,
        note: noteController.text.trim(),
      );
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${error.message}')));
      }
      return;
    }
    if (mounted) {
      _exitSelection();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已修改 ${entries.length} 笔账目')));
    }
  }

  Future<void> _batchDelete() async {
    final List<LedgerEntry> entries = _selectedEntries;
    if (entries.isEmpty) return;
    if (entries.any((entry) => entry.type == EntryType.adjustment)) {
      _showAdjustmentProtected();
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除 ${entries.length} 笔账目？'),
        content: const Text('账户余额会同步恢复，此操作无法撤销。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.expense,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.controller.deleteEntries(entries);
    if (mounted) {
      _exitSelection();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已删除 ${entries.length} 笔账目')));
    }
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final double offset = _scrollController.offset;
    final double delta = offset - _lastScrollOffset;
    _lastScrollOffset = offset;
    if (delta.abs() < 4) return;
    final bool down = delta > 0;
    final bool available = down
        ? _scrollController.position.extentAfter > 24
        : _scrollController.position.extentBefore > 24;
    _edgeButtonTimer?.cancel();
    if (mounted) {
      setState(() {
        _edgeToBottom = down;
        _showEdgeButton = available;
      });
    }
    _edgeButtonTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) setState(() => _showEdgeButton = false);
    });
  }

  void _jumpToEdge() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _edgeToBottom ? _scrollController.position.maxScrollExtent : 0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
    setState(() => _showEdgeButton = false);
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.title,
    required this.onCancel,
    required this.onConfirm,
  });

  final String title;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 52,
    child: Row(
      children: <Widget>[
        TextButton(onPressed: onCancel, child: const Text('取消')),
        Expanded(
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        TextButton(onPressed: onConfirm, child: const Text('确定')),
      ],
    ),
  );
}

class _FilterTitle extends StatelessWidget {
  const _FilterTitle(this.value);
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
    child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
  );
}

class _DateInput extends StatelessWidget {
  const _DateInput({
    required this.label,
    required this.controller,
    required this.onPick,
  });

  final String label;
  final TextEditingController controller;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    keyboardType: TextInputType.datetime,
    decoration: InputDecoration(
      labelText: label,
      hintText: 'YYYY-MM-DD',
      suffixIcon: IconButton(
        onPressed: onPick,
        icon: const Icon(Icons.calendar_month_outlined),
      ),
    ),
  );
}

DateTime? _parseDate(String text) {
  final RegExpMatch? match = RegExp(
    r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$',
  ).firstMatch(text.trim());
  if (match == null) return null;
  return DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  );
}

String _dateKey(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

class _HomeRow {
  const _HomeRow.entry(this.entry) : group = null;
  const _HomeRow.group(this.group) : entry = null;

  final LedgerEntry? entry;
  final List<LedgerEntry>? group;
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.income,
    required this.expense,
    required this.spent,
    required this.budget,
    required this.month,
    required this.monthlyPeriod,
    required this.loadingBudget,
    required this.onBudgetTap,
  });
  final double income;
  final double expense;
  final double spent;
  final double? budget;
  final int? month;
  final bool monthlyPeriod;
  final bool loadingBudget;
  final VoidCallback? onBudgetTap;

  @override
  Widget build(BuildContext context) {
    final bool hasBudget = budget != null && budget! > 0;
    final bool over = hasBudget && spent > budget!;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            AppTheme.accentOf(context).primary,
            AppTheme.accentOf(context).secondary,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppTheme.accentOf(context).primary.withValues(alpha: .20),
            blurRadius: 16,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _SummaryValue(label: '↓ 收入', value: income),
                ),
                Container(width: 1, height: 44, color: Colors.white38),
                Expanded(
                  child: _SummaryValue(label: '↑ 支出', value: expense),
                ),
              ],
            ),
          ),
          Material(
            color: Colors.black.withValues(alpha: .14),
            child: InkWell(
              onTap: onBudgetTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 9,
                ),
                child: monthlyPeriod
                    ? Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              loadingBudget
                                  ? '正在读取预算…'
                                  : hasBudget
                                  ? '${month ?? ''}月预算 ¥${budget!.toStringAsFixed(2)}'
                                  : '${month ?? ''}月未设置预算',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          if (!loadingBudget && hasBudget) ...<Widget>[
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                over
                                    ? '超支 ¥${(spent - budget!).toStringAsFixed(2)}'
                                    : '剩余 ¥${(budget! - spent).toStringAsFixed(2)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: over
                                      ? const Color(0xFFFFD5D5)
                                      : Colors.white,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right,
                              size: 20,
                              color: Colors.white,
                            ),
                          ] else if (!loadingBudget)
                            const Icon(
                              Icons.chevron_right,
                              size: 20,
                              color: Colors.white,
                            ),
                        ],
                      )
                    : const Row(
                        children: <Widget>[
                          Icon(
                            Icons.info_outline_rounded,
                            size: 17,
                            color: Colors.white,
                          ),
                          SizedBox(width: 7),
                          Text(
                            '预算仅按月设置',
                            style: TextStyle(fontSize: 13, color: Colors.white),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryValue extends StatelessWidget {
  const _SummaryValue({required this.label, required this.value});
  final String label;
  final double value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value.toStringAsFixed(2),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w700,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _QuickButton extends StatelessWidget {
  const _QuickButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Column(
          children: <Widget>[
            Icon(icon, size: 21),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    ),
  );
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.controller,
    required this.onEdit,
    this.onRepeat,
    required this.onDelete,
    required this.selectionMode,
    required this.selected,
    required this.onToggleSelection,
    required this.onEnterSelection,
    super.key,
  });
  final LedgerEntry entry;
  final LedgerController controller;
  final VoidCallback onEdit;
  final VoidCallback? onRepeat;
  final VoidCallback onDelete;
  final bool selectionMode;
  final bool selected;
  final VoidCallback onToggleSelection;
  final VoidCallback onEnterSelection;

  @override
  Widget build(BuildContext context) {
    final bool adjustment = entry.type == EntryType.adjustment;
    final bool expense =
        entry.type == EntryType.expense ||
        (adjustment && entry.adjustmentDelta < 0);
    final bool transfer = entry.type == EntryType.transfer;
    final Color kindColor = expense
        ? AppTheme.ledgerOf(context).expense
        : transfer
        ? AppTheme.ledgerOf(context).transfer
        : AppTheme.ledgerOf(context).income;
    final List<LedgerAccount> matchingAccounts = controller.accounts
        .where((LedgerAccount item) => item.id == entry.accountId)
        .toList();
    final LedgerAccount? account = matchingAccounts.isEmpty
        ? null
        : matchingAccounts.first;
    final List<LedgerAccount> matchingToAccounts = controller.accounts
        .where((LedgerAccount item) => item.id == entry.toAccountId)
        .toList();
    final LedgerAccount? toAccount = matchingToAccounts.isEmpty
        ? null
        : matchingToAccounts.first;
    final List<LedgerMember> members = controller.members
        .where((LedgerMember member) => entry.memberIds.contains(member.id))
        .toList();
    final double shownAmount = adjustment
        ? entry.adjustmentDelta.abs()
        : entry.amount;
    final String amountText =
        '${expense
            ? '-'
            : transfer
            ? ''
            : '+'}${shownAmount.toStringAsFixed(2)}';
    final String accountText = transfer
        ? '${account?.name ?? ''} → ${toAccount?.name ?? ''}'
        : account?.name ?? '';
    final String titleText = adjustment
        ? '余额调整'
        : transfer
        ? '转账'
        : entry.category;
    final String noteText = <String>[
      if (entry.outsideBudget) '预算外',
      if (entry.note.isNotEmpty) entry.note,
    ].join(' · ');
    final bool enlarged = MediaQuery.textScalerOf(context).scale(16) > 24;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SwipeActionTile(
        actionLabel: '删除',
        onAction: () => _confirmDelete(context),
        leftSwipeEnabled: !selectionMode && !adjustment,
        onSwipeRight: selectionMode && !adjustment ? onToggleSelection : null,
        rightSwipeSelected: selected,
        onTap: selectionMode
            ? onToggleSelection
            : () => showEntryDetailSheet(
                context: context,
                controller: controller,
                entry: entry,
                onEdit: onEdit,
                onRepeat: onRepeat,
              ),
        onLongPress: adjustment
            ? () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('余额调整记录用于保持账户历史一致，不能删除或批量修改')),
              )
            : selectionMode
            ? onToggleSelection
            : onEnterSelection,
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: .55),
            ),
          ),
          child: enlarged
              ? Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          if (selectionMode)
                            Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: Icon(
                                selected
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: selected
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.outline,
                              ),
                            ),
                          SizedBox(
                            width: 44,
                            height: 44,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: <Widget>[
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: kindColor.withValues(alpha: .10),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Icon(
                                    transfer
                                        ? Icons.swap_horiz
                                        : adjustment
                                        ? Icons.account_balance_wallet_outlined
                                        : _entryCategoryIcon(
                                            controller,
                                            entry.category,
                                          ),
                                    color: kindColor,
                                    size: 21,
                                  ),
                                ),
                                if (controller.multiEnabled)
                                  Positioned(
                                    right: -2,
                                    bottom: -2,
                                    child: _MemberBadge(members: members),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              titleText,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          amountText,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                            color: kindColor,
                          ),
                        ),
                      ),
                      if (noteText.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          noteText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (accountText.isNotEmpty)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            accountText,
                            maxLines: 2,
                            textAlign: TextAlign.right,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                )
              : ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 2,
                  ),
                  leading: SizedBox(
                    width: selectionMode ? 72 : 44,
                    height: 44,
                    child: Row(
                      children: <Widget>[
                        if (selectionMode)
                          SizedBox(
                            width: 28,
                            child: Icon(
                              selected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              color: selected
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.outline,
                            ),
                          ),
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: <Widget>[
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: kindColor.withValues(alpha: .10),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  transfer
                                      ? Icons.swap_horiz
                                      : adjustment
                                      ? Icons.account_balance_wallet_outlined
                                      : _entryCategoryIcon(
                                          controller,
                                          entry.category,
                                        ),
                                  size: 21,
                                  color: kindColor,
                                ),
                              ),
                              if (controller.multiEnabled)
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: _MemberBadge(members: members),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  title: Text(
                    titleText,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: noteText.isEmpty
                      ? null
                      : Text(
                          noteText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        amountText,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                          color: expense
                              ? AppTheme.ledgerOf(context).expense
                              : transfer
                              ? AppTheme.ledgerOf(context).transfer
                              : AppTheme.ledgerOf(context).income,
                        ),
                      ),
                      Text(
                        accountText,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF8A9099),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除这笔账目？'),
        content: Text(entry.note.isEmpty ? entry.category : entry.note),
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
    if (confirmed == true) onDelete();
  }
}

class _MemberBadge extends StatelessWidget {
  const _MemberBadge({required this.members});
  final List<LedgerMember> members;

  @override
  Widget build(BuildContext context) {
    if (members.isEmpty) {
      return _badge(context, '?', Theme.of(context).colorScheme.outline);
    }
    if (members.length == 1) {
      return _badge(
        context,
        members.first.name.substring(0, 1),
        Color(members.first.colorValue),
      );
    }
    return _badge(
      context,
      '${members.length}',
      Color(members.first.colorValue),
    );
  }

  Widget _badge(BuildContext context, String text, Color color) => Container(
    width: 19,
    height: 19,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      shape: BoxShape.circle,
      border: Border.all(color: color, width: 1.5),
    ),
    child: Center(
      child: Transform.translate(
        offset: const Offset(0, -0.5),
        child: Text(
          text,
          textScaler: TextScaler.noScaling,
          textAlign: TextAlign.center,
          strutStyle: const StrutStyle(
            fontSize: 9,
            height: 1,
            leading: 0,
            forceStrutHeight: true,
          ),
          style: TextStyle(
            fontSize: 9,
            height: 1,
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );
}

String _weekday(int day) =>
    const <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'][day - 1];

IconData _categoryIcon(String category) => switch (category) {
  '餐饮' => Icons.restaurant_outlined,
  '交通' => Icons.directions_car_outlined,
  '购物' => Icons.shopping_bag_outlined,
  '住房' => Icons.home_outlined,
  '居住' => Icons.home_outlined,
  '娱乐' => Icons.sports_esports_outlined,
  '医疗' => Icons.medical_services_outlined,
  '学习' => Icons.menu_book_outlined,
  '旅行' => Icons.flight_outlined,
  '红包' => Icons.card_giftcard_outlined,
  '理财' => Icons.show_chart,
  '工资' => Icons.payments_outlined,
  '通讯' => Icons.phone_android_outlined,
  '健身' => Icons.fitness_center_outlined,
  '美妆' => Icons.brush_outlined,
  '服饰' => Icons.checkroom_outlined,
  '打赏' => Icons.volunteer_activism_outlined,
  '报销' => Icons.receipt_long_outlined,
  '礼物' => Icons.card_giftcard_outlined,
  '兼职' => Icons.work_history_outlined,
  '其他' => Icons.more_horiz,
  _ => Icons.label_outline,
};

IconData _entryCategoryIcon(LedgerController controller, String categoryName) {
  final List<LedgerCategory> matching = controller.categories
      .where((item) => item.name == categoryName)
      .toList();
  if (matching.isEmpty) return _categoryIcon(categoryName);
  return categoryIconFromKey(matching.first.icon);
}
).hasMatch(value)) {
    return null;
  }
  final parts = value.replaceAll(RegExp('[,，]'), '').split('.');
  final whole = int.tryParse(parts.first);
  if (whole == null || whole > 90071992547409) return null;
  return whole * 100 + (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

class HomePage extends StatefulWidget {
  const HomePage({
    required this.controller,
    required this.onAddEntry,
    required this.onEditEntry,
    required this.onDeleteEntry,
    required this.onOpenStatistics,
    required this.onOpenSettings,
    required this.onOpenAccounts,
    required this.onOpenMembers,
    required this.onOpenBudget,
    this.onRepeatEntry,
    super.key,
  });

  final LedgerController controller;
  final VoidCallback onAddEntry;
  final ValueChanged<LedgerEntry> onEditEntry;
  final ValueChanged<LedgerEntry> onDeleteEntry;
  final VoidCallback onOpenStatistics;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenAccounts;
  final VoidCallback onOpenMembers;
  final ValueChanged<DateTime> onOpenBudget;
  final ValueChanged<LedgerEntry>? onRepeatEntry;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Set<int> _selectedEntryIds = <int>{};
  int? _year = DateTime.now().year;
  int? _month = DateTime.now().month;
  int? _day;
  bool _searching = false;
  bool _selecting = false;
  bool _budgetLoading = false;
  int _budgetRequestGeneration = 0;
  bool _initialBudgetRequested = false;
  bool _showEdgeButton = false;
  bool _edgeToBottom = true;
  double _lastScrollOffset = 0;
  Timer? _edgeButtonTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_handleScroll);
    _budgetLoading = !widget.controller.initialized;
    if (widget.controller.initialized) {
      _initialBudgetRequested = true;
      _loadSelectedBudget();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.controller.walletAllowances.isNotEmpty) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    _scrollController
      ..removeListener(_handleScroll)
      ..dispose();
    _edgeButtonTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (BuildContext context, Widget? child) {
        if (widget.controller.initialized && !_initialBudgetRequested) {
          _initialBudgetRequested = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _loadSelectedBudget();
          });
        }
        final String query = _searchController.text.trim().toLowerCase();
        final List<LedgerEntry> periodEntries = widget.controller.visibleEntries
            .where(
              (LedgerEntry entry) =>
                  (_year == null || entry.occurredAt.year == _year) &&
                  (_month == null || entry.occurredAt.month == _month) &&
                  (_day == null || entry.occurredAt.day == _day),
            )
            .toList();
        final List<LedgerEntry> searchScope = _searching
            ? widget.controller.visibleEntries
            : periodEntries;
        final List<LedgerEntry> entries = searchScope.where((
          LedgerEntry entry,
        ) {
          if (query.isEmpty) return true;
          final String members = entry.memberIds
              .map(
                (int id) => widget.controller.members
                    .where((member) => member.id == id)
                    .map((member) => member.name)
                    .join(),
              )
              .join(' ');
          final String accounts = widget.controller.accounts
              .where(
                (account) =>
                    account.id == entry.accountId ||
                    account.id == entry.toAccountId ||
                    entry.fundings.any(
                      (EntryFunding funding) => funding.accountId == account.id,
                    ),
              )
              .map((account) => account.name)
              .join(' ');
          final String type = switch (entry.type) {
            EntryType.expense => '支出',
            EntryType.income => '收入',
            EntryType.transfer => '转账',
            EntryType.adjustment => '调整',
          };
          final String date =
              '${entry.occurredAt.year}-${entry.occurredAt.month.toString().padLeft(2, '0')}-${entry.occurredAt.day.toString().padLeft(2, '0')}';
          return '${entry.category} ${entry.note} $members $accounts $type $date ${entry.amount.toStringAsFixed(2)}'
              .toLowerCase()
              .contains(query);
        }).toList();
        final double income = periodEntries
            .where((entry) => entry.type == EntryType.income)
            .fold(0.0, (sum, entry) => sum + entry.amount);
        final double expense = periodEntries
            .where((entry) => entry.type == EntryType.expense)
            .fold(0.0, (sum, entry) => sum + entry.amount);
        final double budgetSpent = periodEntries
            .where(
              (entry) =>
                  entry.type == EntryType.expense && !entry.outsideBudget,
            )
            .fold(0.0, (sum, entry) => sum + entry.amount);
        final bool monthlyPeriod =
            _year != null && _month != null && _day == null;
        final DateTime? selectedBudgetMonth = monthlyPeriod
            ? DateTime(_year!, _month!)
            : null;
        final budgetData = selectedBudgetMonth == null
            ? null
            : widget.controller.budgetForMonth(selectedBudgetMonth);
        final List<_HomeRow> rows = _homeRows(entries);
        return PopScope<void>(
          canPop: !_searching && !_selecting,
          onPopInvokedWithResult: (bool didPop, void result) {
            if (didPop) return;
            if (_selecting) {
              _exitSelection();
            } else if (_searching) {
              _toggleSearch();
            }
          },
          child: Scaffold(
            extendBody: true,
            appBar: AppBar(
              centerTitle: false,
              leading: _selecting
                  ? IconButton(
                      onPressed: _exitSelection,
                      icon: const Icon(Icons.close),
                    )
                  : null,
              title: _selecting
                  ? Text('已选 ${_selectedEntryIds.length} 笔')
                  : _searching
                  ? TextField(
                      controller: _searchController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: '全局搜索标签、成员、备注或日期',
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    )
                  : InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _openPeriodPicker,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                _periodLabel(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.arrow_drop_down, size: 18),
                          ],
                        ),
                      ),
                    ),
              actions: <Widget>[
                if (!_selecting) ...<Widget>[
                  IconButton(
                    tooltip: _searching ? '关闭搜索' : '搜索',
                    onPressed: _toggleSearch,
                    icon: Icon(_searching ? Icons.close : Icons.search),
                  ),
                  IconButton(
                    tooltip: '多选',
                    onPressed: _startSelection,
                    icon: const Icon(Icons.checklist_rounded),
                  ),
                  IconButton(
                    tooltip: '设置',
                    onPressed: widget.onOpenSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
                ],
              ],
            ),
            body: CustomScrollView(
              controller: _scrollController,
              slivers: <Widget>[
                SliverToBoxAdapter(
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      reverseDuration: const Duration(milliseconds: 240),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder:
                          (Widget child, Animation<double> animation) {
                            final Animation<double> curved = CurvedAnimation(
                              parent: animation,
                              curve: Curves.easeOutCubic,
                              reverseCurve: Curves.easeInCubic,
                            );
                            return SizeTransition(
                              sizeFactor: curved,
                              axisAlignment: -1,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, -.14),
                                  end: Offset.zero,
                                ).animate(curved),
                                child: FadeTransition(
                                  opacity: curved,
                                  child: child,
                                ),
                              ),
                            );
                          },
                      child: !_searching && !_selecting
                          ? Padding(
                              key: const ValueKey<String>('dashboard'),
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                              child: Column(
                                children: <Widget>[
                                  if (widget.controller.walletAllowances.any(
                                    (rule) => rule.pending,
                                  ))
                                    Card(
                                      child: ListTile(
                                        leading: const Icon(
                                          Icons.event_repeat_outlined,
                                        ),
                                        title: const Text('定期荷包分配待确认'),
                                        subtitle: const Text(
                                          '查看到期计划，确认后从公共资金划入',
                                        ),
                                        trailing: const Icon(
                                          Icons.chevron_right,
                                        ),
                                        onTap: () => Navigator.of(context).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) => RecurringRulesPage(
                                              controller: widget.controller,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (widget
                                      .controller
                                      .legacyWalletIncomes
                                      .isNotEmpty)
                                    Card(
                                      child: ListTile(
                                        leading: const Icon(
                                          Icons.account_balance_wallet_outlined,
                                        ),
                                        title: Text(
                                          '有 ${widget.controller.legacyWalletIncomes.length} 笔旧收入存入了成员荷包',
                                        ),
                                        subtitle: const Text('点此核对去向，升级未重新分配'),
                                        trailing: const Icon(
                                          Icons.chevron_right,
                                        ),
                                        onTap: () => WalletReviewPage.open(
                                          context,
                                          widget.controller,
                                        ),
                                      ),
                                    ),
                                  _SummaryCard(
                                    income: income,
                                    expense: expense,
                                    spent: budgetSpent,
                                    budget: budgetData?.total,
                                    month: _month,
                                    monthlyPeriod: monthlyPeriod,
                                    loadingBudget: _budgetLoading,
                                    onBudgetTap: monthlyPeriod
                                        ? () => widget.onOpenBudget(
                                            DateTime(_year!, _month!),
                                          )
                                        : null,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: _QuickButton(
                                          icon: Icons.people_outline,
                                          label: '成员',
                                          onTap: widget.onOpenMembers,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: _QuickButton(
                                          icon: Icons
                                              .account_balance_wallet_outlined,
                                          label: '账户',
                                          onTap: widget.onOpenAccounts,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: _QuickButton(
                                          icon: Icons.insights_outlined,
                                          label: '统计',
                                          onTap: widget.onOpenStatistics,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox(
                              key: ValueKey<String>('dashboard-hidden'),
                            ),
                    ),
                  ),
                ),
                if (_searching)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        '共 ${entries.length} 笔',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (entries.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 72),
                      child: Center(
                        child: Text(_searching ? '全部账目中没有匹配结果' : '当前时间范围还没有账目'),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (BuildContext context, int index) {
                        final _HomeRow row = rows[index];
                        final List<LedgerEntry>? group = row.group;
                        if (group != null) return _groupHeader(group);
                        final LedgerEntry item = row.entry!;
                        return _EntryTile(
                          key: ValueKey<int>(item.id),
                          entry: item,
                          controller: widget.controller,
                          onEdit: () => widget.onEditEntry(item),
                          onRepeat: widget.onRepeatEntry == null
                              ? null
                              : () => widget.onRepeatEntry!(item),
                          onDelete: () => widget.onDeleteEntry(item),
                          selectionMode: _selecting,
                          selected: _selectedEntryIds.contains(item.id),
                          onToggleSelection: () => _toggleEntry(item),
                          onEnterSelection: () => _enterSelection(item),
                        );
                      },
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 92)),
              ],
            ),
            bottomNavigationBar: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              reverseDuration: const Duration(milliseconds: 220),
              transitionBuilder: (Widget child, Animation<double> animation) =>
                  SlideTransition(
                    position:
                        Tween<Offset>(
                          begin: const Offset(0, 1),
                          end: Offset.zero,
                        ).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOutCubic,
                            reverseCurve: Curves.easeInCubic,
                          ),
                        ),
                    child: FadeTransition(opacity: animation, child: child),
                  ),
              child: _selecting
                  ? KeyedSubtree(
                      key: const ValueKey<String>('selection-bar'),
                      child: _selectionBar(entries),
                    )
                  : KeyedSubtree(
                      key: const ValueKey<String>('entry-bar'),
                      child: Material(
                        type: MaterialType.transparency,
                        child: SafeArea(
                          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(28),
                                  onTap: widget.onAddEntry,
                                  child: Ink(
                                    height: 50,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: <Color>[
                                          AppTheme.accentOf(context).primary,
                                          AppTheme.accentOf(context).secondary,
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(28),
                                      boxShadow: <BoxShadow>[
                                        BoxShadow(
                                          color: AppTheme.accentOf(
                                            context,
                                          ).primary.withValues(alpha: .26),
                                          blurRadius: 18,
                                          offset: const Offset(0, 8),
                                        ),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: <Widget>[
                                        Icon(
                                          Icons.edit_outlined,
                                          color: Colors.white,
                                        ),
                                        SizedBox(width: 8),
                                        Text(
                                          '记一笔',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            floatingActionButton: _showEdgeButton
                ? FloatingActionButton.small(
                    heroTag: 'home-edge-scroll',
                    onPressed: _jumpToEdge,
                    child: Icon(
                      _edgeToBottom
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_up,
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _searchController.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    });
  }

  Future<void> _openPeriodPicker() async {
    final PeriodSelection? selected =
        await showModalBottomSheet<PeriodSelection>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (BuildContext context) => PeriodPickerSheet(
            allowUnselectedYear: true,
            initial: (year: _year, month: _month, day: _day),
          ),
        );
    if (selected == null) return;
    setState(() {
      _year = selected.year;
      _month = selected.month;
      _day = selected.day;
      _budgetLoading =
          selected.year != null &&
          selected.month != null &&
          selected.day == null;
    });
    if (!_budgetLoading) return;
    await _loadSelectedBudget();
  }

  Future<void> _loadSelectedBudget() async {
    if (!widget.controller.initialized) return;
    if (_year == null || _month == null || _day != null) return;
    final int generation = ++_budgetRequestGeneration;
    if (mounted) setState(() => _budgetLoading = true);
    await widget.controller.loadBudgetMonth(DateTime(_year!, _month!));
    if (mounted && generation == _budgetRequestGeneration) {
      setState(() => _budgetLoading = false);
    }
  }

  String _periodLabel() {
    final List<String> parts = <String>[
      if (_year != null) '${_year}年',
      if (_month != null) '${_month}月',
      if (_day != null) '${_day}日',
    ];
    return parts.isEmpty ? '全部' : parts.join();
  }

  List<_HomeRow> _homeRows(List<LedgerEntry> entries) {
    final Map<String, List<LedgerEntry>> groups = <String, List<LedgerEntry>>{};
    for (final LedgerEntry entry in entries) {
      final String key =
          '${entry.occurredAt.year}-${entry.occurredAt.month}-${entry.occurredAt.day}';
      groups.putIfAbsent(key, () => <LedgerEntry>[]).add(entry);
    }
    return groups.values
        .expand(
          (group) => <_HomeRow>[
            _HomeRow.group(group),
            ...group.map(_HomeRow.entry),
          ],
        )
        .toList();
  }

  Widget _groupHeader(List<LedgerEntry> values) {
    final DateTime date = values.first.occurredAt;
    final double income = values
        .where((item) => item.type == EntryType.income)
        .fold(0, (sum, item) => sum + item.amount);
    final double expense = values
        .where((item) => item.type == EntryType.expense)
        .fold(0, (sum, item) => sum + item.amount);
    final bool enlarged = MediaQuery.textScalerOf(context).scale(13) > 20;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 7),
      child: enlarged
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    if (_selecting)
                      Checkbox(
                        value: values.every(
                          (item) => _selectedEntryIds.contains(item.id),
                        ),
                        onChanged: (_) => _toggleEntries(values),
                      ),
                    Expanded(
                      child: Text(
                        '${_year == null ? '${date.year}年' : ''}${date.month}月${date.day}日 ${_weekday(date.weekday)}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 2,
                  children: <Widget>[
                    if (income > 0)
                      Text(
                        '收入 ${income.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.ledgerOf(context).income,
                        ),
                      ),
                    if (expense > 0)
                      Text(
                        '支出 ${expense.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.ledgerOf(context).expense,
                        ),
                      ),
                  ],
                ),
              ],
            )
          : Row(
              children: <Widget>[
                if (_selecting)
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: Checkbox(
                      value: values.every(
                        (item) => _selectedEntryIds.contains(item.id),
                      ),
                      onChanged: (_) => _toggleEntries(values),
                    ),
                  ),
                Text(
                  '${_year == null ? '${date.year}年' : ''}${date.month}月${date.day}日 ${_weekday(date.weekday)}',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (income > 0)
                  Text(
                    '收 ${income.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.ledgerOf(context).income,
                    ),
                  ),
                if (income > 0 && expense > 0) const SizedBox(width: 8),
                if (expense > 0)
                  Text(
                    '支 ${expense.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.ledgerOf(context).expense,
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _selectionBar(List<LedgerEntry> periodEntries) {
    final List<LedgerEntry> selectable = periodEntries
        .where((entry) => entry.type != EntryType.adjustment)
        .toList();
    final bool allSelected =
        selectable.isNotEmpty &&
        selectable.every((entry) => _selectedEntryIds.contains(entry.id));
    final bool hasSelection = _selectedEntryIds.isNotEmpty;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 12,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(8, 8, 8, 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextButton.icon(
                onPressed: () => _toggleAll(periodEntries),
                icon: Icon(
                  allSelected
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 20,
                ),
                label: const Text('全选'),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: IconButton(
                tooltip: '按条件筛选',
                onPressed: () => _showSelectionFilter(periodEntries),
                icon: const Icon(Icons.filter_alt_outlined, size: 20),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: FilledButton.tonal(
                onPressed: hasSelection ? _batchEdit : null,
                child: const Text('编辑'),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: FilledButton(
                onPressed: hasSelection ? _batchDelete : null,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.expense,
                  foregroundColor: Colors.white,
                ),
                child: const Text('删除'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _enterSelection(LedgerEntry entry) {
    if (entry.type == EntryType.adjustment) {
      _showAdjustmentProtected();
      return;
    }
    setState(() {
      _selecting = true;
      _selectedEntryIds.add(entry.id);
    });
  }

  void _startSelection() => setState(() {
    _selecting = true;
    _selectedEntryIds.clear();
  });

  void _exitSelection() => setState(() {
    _selecting = false;
    _selectedEntryIds.clear();
  });

  void _toggleEntry(LedgerEntry entry) {
    if (entry.type == EntryType.adjustment) {
      _showAdjustmentProtected();
      return;
    }
    setState(() {
      if (!_selecting) _selecting = true;
      if (!_selectedEntryIds.add(entry.id)) _selectedEntryIds.remove(entry.id);
    });
  }

  void _toggleEntries(List<LedgerEntry> entries) => setState(() {
    final List<LedgerEntry> selectable = entries
        .where((entry) => entry.type != EntryType.adjustment)
        .toList();
    final bool all = selectable.every(
      (entry) => _selectedEntryIds.contains(entry.id),
    );
    if (all) {
      _selectedEntryIds.removeAll(selectable.map((entry) => entry.id));
    } else {
      _selectedEntryIds.addAll(selectable.map((entry) => entry.id));
    }
  });

  void _toggleAll(List<LedgerEntry> entries) => setState(() {
    final List<LedgerEntry> selectable = entries
        .where((entry) => entry.type != EntryType.adjustment)
        .toList();
    final bool all =
        selectable.isNotEmpty &&
        selectable.every((entry) => _selectedEntryIds.contains(entry.id));
    if (all) {
      _selectedEntryIds.removeAll(selectable.map((entry) => entry.id));
    } else {
      _selectedEntryIds.addAll(selectable.map((entry) => entry.id));
    }
  });

  void _showAdjustmentProtected() {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('余额调整记录用于保持账户历史一致，不能删除或批量修改')));
  }

  List<LedgerEntry> get _selectedEntries => widget.controller.visibleEntries
      .where((entry) => _selectedEntryIds.contains(entry.id))
      .toList();

  Future<void> _showSelectionFilter(List<LedgerEntry> periodEntries) async {
    final TextEditingController startController = TextEditingController();
    final TextEditingController endController = TextEditingController();
    final Set<String> categories = <String>{};
    final Set<int> payerIds = <int>{};
    final Set<int> recorderIds = <int>{};
    final Set<int> accounts = <int>{};
    bool includeNoPayer = false;
    bool includeNoRecorder = false;
    bool includeNoNote = false;
    String payerQuery = '';
    String recorderQuery = '';
    final List<String> categoryOptions =
        periodEntries.map((entry) => entry.category).toSet().toList()..sort();
    final bool? apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) =>
            FractionallySizedBox(
              heightFactor: .86,
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Column(
                  children: <Widget>[
                    _SheetHeader(
                      title: '按条件选择账目',
                      onCancel: () => Navigator.pop(context, false),
                      onConfirm: () => Navigator.pop(context, true),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        children: <Widget>[
                          const _FilterTitle('按时间'),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: _DateInput(
                                  label: '开始日期',
                                  controller: startController,
                                  onPick: () => _pickDateInto(startController),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _DateInput(
                                  label: '结束日期',
                                  controller: endController,
                                  onPick: () => _pickDateInto(endController),
                                ),
                              ),
                            ],
                          ),
                          const _FilterTitle('按标签分类（可多选）'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: categoryOptions
                                .map(
                                  (category) => FilterChip(
                                    label: Text(category),
                                    selected: categories.contains(category),
                                    onSelected: (_) => update(() {
                                      if (!categories.add(category)) {
                                        categories.remove(category);
                                      }
                                    }),
                                  ),
                                )
                                .toList(),
                          ),
                          const _FilterTitle('按账户（可多选）'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: widget.controller.accounts
                                .map(
                                  (account) => FilterChip(
                                    label: Text(account.name),
                                    selected: accounts.contains(account.id),
                                    onSelected: (_) => update(() {
                                      if (!accounts.add(account.id)) {
                                        accounts.remove(account.id);
                                      }
                                    }),
                                  ),
                                )
                                .toList(),
                          ),
                          const _FilterTitle('按支出／收入归属（可多选）'),
                          TextField(
                            decoration: const InputDecoration(
                              hintText: '搜索成员',
                              prefixIcon: Icon(Icons.search, size: 20),
                            ),
                            onChanged: (String value) => update(
                              () => payerQuery = value.trim().toLowerCase(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: <Widget>[
                              FilterChip(
                                label: const Text('无指定'),
                                selected: includeNoPayer,
                                onSelected: (_) => update(
                                  () => includeNoPayer = !includeNoPayer,
                                ),
                              ),
                              ...widget.controller.members
                                  .where(
                                    (member) =>
                                        !member.archived &&
                                        member.name.toLowerCase().contains(
                                          payerQuery,
                                        ),
                                  )
                                  .map(
                                    (member) => FilterChip(
                                      avatar: CircleAvatar(
                                        backgroundColor: Color(
                                          member.colorValue,
                                        ),
                                      ),
                                      label: Text(member.name),
                                      selected: payerIds.contains(member.id),
                                      onSelected: (_) => update(() {
                                        if (!payerIds.add(member.id)) {
                                          payerIds.remove(member.id);
                                        }
                                      }),
                                    ),
                                  ),
                            ],
                          ),
                          const _FilterTitle('按记录（可多选）'),
                          TextField(
                            decoration: const InputDecoration(
                              hintText: '搜索记录成员',
                              prefixIcon: Icon(Icons.search, size: 20),
                            ),
                            onChanged: (String value) => update(
                              () => recorderQuery = value.trim().toLowerCase(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: <Widget>[
                              FilterChip(
                                label: const Text('无记录'),
                                selected: includeNoRecorder,
                                onSelected: (_) => update(
                                  () => includeNoRecorder = !includeNoRecorder,
                                ),
                              ),
                              ...widget.controller.members
                                  .where(
                                    (member) =>
                                        !member.archived &&
                                        member.name.toLowerCase().contains(
                                          recorderQuery,
                                        ),
                                  )
                                  .map(
                                    (member) => FilterChip(
                                      avatar: CircleAvatar(
                                        backgroundColor: Color(
                                          member.colorValue,
                                        ),
                                      ),
                                      label: Text(member.name),
                                      selected: recorderIds.contains(member.id),
                                      onSelected: (_) => update(() {
                                        if (!recorderIds.add(member.id)) {
                                          recorderIds.remove(member.id);
                                        }
                                      }),
                                    ),
                                  ),
                            ],
                          ),
                          const _FilterTitle('按备注'),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FilterChip(
                              label: const Text('无备注'),
                              selected: includeNoNote,
                              onSelected: (_) =>
                                  update(() => includeNoNote = !includeNoNote),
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
    );
    if (apply != true) return;
    final DateTime? start = _parseDate(startController.text);
    final DateTime? end = _parseDate(endController.text);
    if ((startController.text.trim().isNotEmpty && start == null) ||
        (endController.text.trim().isNotEmpty && end == null)) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('日期格式应为 YYYY-MM-DD')));
      }
      return;
    }
    final List<int> selected = periodEntries
        .where((entry) {
          final DateTime day = DateTime(
            entry.occurredAt.year,
            entry.occurredAt.month,
            entry.occurredAt.day,
          );
          if (start != null && day.isBefore(start)) return false;
          if (end != null && day.isAfter(end)) return false;
          if (categories.isNotEmpty && !categories.contains(entry.category)) {
            return false;
          }
          if (accounts.isNotEmpty &&
              !accounts.contains(entry.accountId) &&
              !entry.fundings.any(
                (EntryFunding funding) => accounts.contains(funding.accountId),
              )) {
            return false;
          }
          if (payerIds.isNotEmpty || includeNoPayer) {
            final bool payerMatched = entry.memberIds.any(payerIds.contains);
            final bool noPayerMatched =
                includeNoPayer && entry.memberIds.isEmpty;
            if (!payerMatched && !noPayerMatched) return false;
          }
          if (recorderIds.isNotEmpty || includeNoRecorder) {
            final List<int> entryRecorders = entry.recorderIds.isNotEmpty
                ? entry.recorderIds
                : <int>[?entry.recordedByMemberId];
            final bool recorderMatched = entryRecorders.any(
              recorderIds.contains,
            );
            final bool noRecorderMatched =
                includeNoRecorder && entryRecorders.isEmpty;
            if (!recorderMatched && !noRecorderMatched) return false;
          }
          if (includeNoNote && entry.note.trim().isNotEmpty) return false;
          return true;
        })
        .map((entry) => entry.id)
        .toList();
    setState(() {
      _selectedEntryIds
        ..clear()
        ..addAll(selected);
    });
  }

  Future<void> _pickDateInto(TextEditingController controller) async {
    final DateTime? value = await showDatePicker(
      context: context,
      firstDate: DateTime(1970),
      lastDate: DateTime.now(),
      initialDate: _parseDate(controller.text) ?? DateTime.now(),
    );
    if (value != null) controller.text = _dateKey(value);
  }

  Future<void> _batchEdit() async {
    final List<LedgerEntry> entries = _selectedEntries;
    if (entries.isEmpty) return;
    bool changeCategory = false;
    bool changeAccount = false;
    bool changePayers = false;
    bool changeRecorders = false;
    bool changeNote = false;
    final List<LedgerAccount> accounts = widget.controller.accounts
        .where((account) => !account.archived)
        .toList();
    final List<LedgerMember> activeMembers = widget.controller.members
        .where((member) => !member.archived)
        .toList();
    final List<String> categories = widget.controller.categories
        .map((category) => category.name)
        .toSet()
        .toList();
    String? category = categories.isEmpty ? null : categories.first;
    int? accountId = accounts.isEmpty ? null : accounts.first.id;
    final Set<int> payerIds = <int>{};
    final Set<int> recorderIds = <int>{};
    String payerQuery = '';
    String recorderQuery = '';
    final TextEditingController noteController = TextEditingController();
    final bool? save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _SheetHeader(
                  title: '批量编辑 ${entries.length} 笔',
                  onCancel: () => Navigator.pop(context, false),
                  onConfirm: () => Navigator.pop(context, true),
                ),
                CheckboxListTile(
                  title: const Text('统一标签'),
                  subtitle: const Text('所有选中的收支账目都替换为下方标签'),
                  value: changeCategory,
                  onChanged: (value) =>
                      update(() => changeCategory = value ?? false),
                ),
                if (changeCategory && categories.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: DropdownButtonFormField<String>(
                      initialValue: category,
                      decoration: const InputDecoration(labelText: '标签'),
                      items: categories
                          .map(
                            (name) => DropdownMenuItem<String>(
                              value: name,
                              child: Text(name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => category = value,
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一账户'),
                  subtitle: const Text('所有选中收支账目都替换为下方账户'),
                  value: changeAccount,
                  onChanged: (value) =>
                      update(() => changeAccount = value ?? false),
                ),
                if (changeAccount && accounts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: DropdownButtonFormField<int>(
                      initialValue: accountId,
                      decoration: const InputDecoration(labelText: '账户'),
                      items: accounts
                          .map(
                            (account) => DropdownMenuItem<int>(
                              value: account.id,
                              child: Text(account.name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => accountId = value,
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一支出／收入归属'),
                  subtitle: const Text('修改账目的支出归属或收入归属'),
                  value: changePayers,
                  onChanged: (value) =>
                      update(() => changePayers = value ?? false),
                ),
                if (changePayers)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: <Widget>[
                        TextField(
                          decoration: const InputDecoration(
                            hintText: '搜索成员',
                            prefixIcon: Icon(Icons.search, size: 20),
                          ),
                          onChanged: (String value) => update(
                            () => payerQuery = value.trim().toLowerCase(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: <Widget>[
                            FilterChip(
                              label: const Text('无指定'),
                              selected: payerIds.isEmpty,
                              onSelected: (_) => update(payerIds.clear),
                            ),
                            FilterChip(
                              label: const Text('全体成员'),
                              selected:
                                  activeMembers.isNotEmpty &&
                                  payerIds.length == activeMembers.length &&
                                  activeMembers.every(
                                    (member) => payerIds.contains(member.id),
                                  ),
                              onSelected: (_) => update(() {
                                payerIds
                                  ..clear()
                                  ..addAll(
                                    activeMembers.map((member) => member.id),
                                  );
                              }),
                            ),
                            ...activeMembers
                                .where(
                                  (member) => member.name
                                      .toLowerCase()
                                      .contains(payerQuery),
                                )
                                .map(
                                  (member) => FilterChip(
                                    label: Text(member.name),
                                    selected: payerIds.contains(member.id),
                                    onSelected: (_) => update(() {
                                      if (!payerIds.add(member.id)) {
                                        payerIds.remove(member.id);
                                      }
                                    }),
                                  ),
                                ),
                          ],
                        ),
                      ],
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一记录'),
                  subtitle: const Text('修改谁记录了这些账目，可留空'),
                  value: changeRecorders,
                  onChanged: (value) =>
                      update(() => changeRecorders = value ?? false),
                ),
                if (changeRecorders)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: <Widget>[
                        TextField(
                          decoration: const InputDecoration(
                            hintText: '搜索记录成员',
                            prefixIcon: Icon(Icons.search, size: 20),
                          ),
                          onChanged: (String value) => update(
                            () => recorderQuery = value.trim().toLowerCase(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: <Widget>[
                            FilterChip(
                              label: const Text('无记录'),
                              selected: recorderIds.isEmpty,
                              onSelected: (_) => update(recorderIds.clear),
                            ),
                            ...activeMembers
                                .where(
                                  (member) => member.name
                                      .toLowerCase()
                                      .contains(recorderQuery),
                                )
                                .map(
                                  (member) => FilterChip(
                                    label: Text(member.name),
                                    selected: recorderIds.contains(member.id),
                                    onSelected: (_) => update(() {
                                      if (!recorderIds.add(member.id)) {
                                        recorderIds.remove(member.id);
                                      }
                                    }),
                                  ),
                                ),
                          ],
                        ),
                      ],
                    ),
                  ),
                CheckboxListTile(
                  title: const Text('统一备注'),
                  subtitle: const Text('所有选中账目都替换为输入内容'),
                  value: changeNote,
                  onChanged: (value) =>
                      update(() => changeNote = value ?? false),
                ),
                if (changeNote)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        TextField(
                          controller: noteController,
                          decoration: const InputDecoration(
                            labelText: '统一备注',
                            hintText: '输入要替换成的备注',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: noteController.clear,
                          icon: const Icon(Icons.clear, size: 17),
                          label: const Text('设为无备注'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (save != true) return;
    if (!changeCategory &&
        !changeAccount &&
        !changePayers &&
        !changeRecorders &&
        !changeNote) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请至少选择一项要修改的内容')));
      }
      return;
    }
    try {
      await widget.controller.batchUpdateEntries(
        entries,
        changeCategory: changeCategory,
        category: category,
        changeAccount: changeAccount,
        accountId: accountId,
        changePayers: changePayers,
        payerIds: payerIds.toList(),
        changeRecorders: changeRecorders,
        recorderIds: recorderIds.toList(),
        changeNote: changeNote,
        note: noteController.text.trim(),
      );
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${error.message}')));
      }
      return;
    }
    if (mounted) {
      _exitSelection();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已修改 ${entries.length} 笔账目')));
    }
  }

  Future<void> _batchDelete() async {
    final List<LedgerEntry> entries = _selectedEntries;
    if (entries.isEmpty) return;
    if (entries.any((entry) => entry.type == EntryType.adjustment)) {
      _showAdjustmentProtected();
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除 ${entries.length} 笔账目？'),
        content: const Text('账户余额会同步恢复，此操作无法撤销。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.expense,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.controller.deleteEntries(entries);
    if (mounted) {
      _exitSelection();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已删除 ${entries.length} 笔账目')));
    }
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final double offset = _scrollController.offset;
    final double delta = offset - _lastScrollOffset;
    _lastScrollOffset = offset;
    if (delta.abs() < 4) return;
    final bool down = delta > 0;
    final bool available = down
        ? _scrollController.position.extentAfter > 24
        : _scrollController.position.extentBefore > 24;
    _edgeButtonTimer?.cancel();
    if (mounted) {
      setState(() {
        _edgeToBottom = down;
        _showEdgeButton = available;
      });
    }
    _edgeButtonTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) setState(() => _showEdgeButton = false);
    });
  }

  void _jumpToEdge() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _edgeToBottom ? _scrollController.position.maxScrollExtent : 0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
    setState(() => _showEdgeButton = false);
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.title,
    required this.onCancel,
    required this.onConfirm,
  });

  final String title;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 52,
    child: Row(
      children: <Widget>[
        TextButton(onPressed: onCancel, child: const Text('取消')),
        Expanded(
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        TextButton(onPressed: onConfirm, child: const Text('确定')),
      ],
    ),
  );
}

class _FilterTitle extends StatelessWidget {
  const _FilterTitle(this.value);
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
    child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
  );
}

class _DateInput extends StatelessWidget {
  const _DateInput({
    required this.label,
    required this.controller,
    required this.onPick,
  });

  final String label;
  final TextEditingController controller;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    keyboardType: TextInputType.datetime,
    decoration: InputDecoration(
      labelText: label,
      hintText: 'YYYY-MM-DD',
      suffixIcon: IconButton(
        onPressed: onPick,
        icon: const Icon(Icons.calendar_month_outlined),
      ),
    ),
  );
}

DateTime? _parseDate(String text) {
  final RegExpMatch? match = RegExp(
    r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$',
  ).firstMatch(text.trim());
  if (match == null) return null;
  return DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  );
}

String _dateKey(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

class _HomeRow {
  const _HomeRow.entry(this.entry) : group = null;
  const _HomeRow.group(this.group) : entry = null;

  final LedgerEntry? entry;
  final List<LedgerEntry>? group;
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.income,
    required this.expense,
    required this.spent,
    required this.budget,
    required this.month,
    required this.monthlyPeriod,
    required this.loadingBudget,
    required this.onBudgetTap,
  });
  final double income;
  final double expense;
  final double spent;
  final double? budget;
  final int? month;
  final bool monthlyPeriod;
  final bool loadingBudget;
  final VoidCallback? onBudgetTap;

  @override
  Widget build(BuildContext context) {
    final bool hasBudget = budget != null && budget! > 0;
    final bool over = hasBudget && spent > budget!;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            AppTheme.accentOf(context).primary,
            AppTheme.accentOf(context).secondary,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppTheme.accentOf(context).primary.withValues(alpha: .20),
            blurRadius: 16,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _SummaryValue(label: '↓ 收入', value: income),
                ),
                Container(width: 1, height: 44, color: Colors.white38),
                Expanded(
                  child: _SummaryValue(label: '↑ 支出', value: expense),
                ),
              ],
            ),
          ),
          Material(
            color: Colors.black.withValues(alpha: .14),
            child: InkWell(
              onTap: onBudgetTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 9,
                ),
                child: monthlyPeriod
                    ? Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              loadingBudget
                                  ? '正在读取预算…'
                                  : hasBudget
                                  ? '${month ?? ''}月预算 ¥${budget!.toStringAsFixed(2)}'
                                  : '${month ?? ''}月未设置预算',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          if (!loadingBudget && hasBudget) ...<Widget>[
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                over
                                    ? '超支 ¥${(spent - budget!).toStringAsFixed(2)}'
                                    : '剩余 ¥${(budget! - spent).toStringAsFixed(2)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: over
                                      ? const Color(0xFFFFD5D5)
                                      : Colors.white,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right,
                              size: 20,
                              color: Colors.white,
                            ),
                          ] else if (!loadingBudget)
                            const Icon(
                              Icons.chevron_right,
                              size: 20,
                              color: Colors.white,
                            ),
                        ],
                      )
                    : const Row(
                        children: <Widget>[
                          Icon(
                            Icons.info_outline_rounded,
                            size: 17,
                            color: Colors.white,
                          ),
                          SizedBox(width: 7),
                          Text(
                            '预算仅按月设置',
                            style: TextStyle(fontSize: 13, color: Colors.white),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryValue extends StatelessWidget {
  const _SummaryValue({required this.label, required this.value});
  final String label;
  final double value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value.toStringAsFixed(2),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w700,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _QuickButton extends StatelessWidget {
  const _QuickButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Column(
          children: <Widget>[
            Icon(icon, size: 21),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    ),
  );
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.controller,
    required this.onEdit,
    this.onRepeat,
    required this.onDelete,
    required this.selectionMode,
    required this.selected,
    required this.onToggleSelection,
    required this.onEnterSelection,
    super.key,
  });
  final LedgerEntry entry;
  final LedgerController controller;
  final VoidCallback onEdit;
  final VoidCallback? onRepeat;
  final VoidCallback onDelete;
  final bool selectionMode;
  final bool selected;
  final VoidCallback onToggleSelection;
  final VoidCallback onEnterSelection;

  @override
  Widget build(BuildContext context) {
    final bool adjustment = entry.type == EntryType.adjustment;
    final bool expense =
        entry.type == EntryType.expense ||
        (adjustment && entry.adjustmentDelta < 0);
    final bool transfer = entry.type == EntryType.transfer;
    final Color kindColor = expense
        ? AppTheme.ledgerOf(context).expense
        : transfer
        ? AppTheme.ledgerOf(context).transfer
        : AppTheme.ledgerOf(context).income;
    final List<LedgerAccount> matchingAccounts = controller.accounts
        .where((LedgerAccount item) => item.id == entry.accountId)
        .toList();
    final LedgerAccount? account = matchingAccounts.isEmpty
        ? null
        : matchingAccounts.first;
    final List<LedgerAccount> matchingToAccounts = controller.accounts
        .where((LedgerAccount item) => item.id == entry.toAccountId)
        .toList();
    final LedgerAccount? toAccount = matchingToAccounts.isEmpty
        ? null
        : matchingToAccounts.first;
    final List<LedgerMember> members = controller.members
        .where((LedgerMember member) => entry.memberIds.contains(member.id))
        .toList();
    final double shownAmount = adjustment
        ? entry.adjustmentDelta.abs()
        : entry.amount;
    final String amountText =
        '${expense
            ? '-'
            : transfer
            ? ''
            : '+'}${shownAmount.toStringAsFixed(2)}';
    final String accountText = transfer
        ? '${account?.name ?? ''} → ${toAccount?.name ?? ''}'
        : account?.name ?? '';
    final String titleText = adjustment
        ? '余额调整'
        : transfer
        ? '转账'
        : entry.category;
    final String noteText = <String>[
      if (entry.outsideBudget) '预算外',
      if (entry.note.isNotEmpty) entry.note,
    ].join(' · ');
    final bool enlarged = MediaQuery.textScalerOf(context).scale(16) > 24;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SwipeActionTile(
        actionLabel: '删除',
        onAction: () => _confirmDelete(context),
        leftSwipeEnabled: !selectionMode && !adjustment,
        onSwipeRight: selectionMode && !adjustment ? onToggleSelection : null,
        rightSwipeSelected: selected,
        onTap: selectionMode
            ? onToggleSelection
            : () => showEntryDetailSheet(
                context: context,
                controller: controller,
                entry: entry,
                onEdit: onEdit,
                onRepeat: onRepeat,
              ),
        onLongPress: adjustment
            ? () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('余额调整记录用于保持账户历史一致，不能删除或批量修改')),
              )
            : selectionMode
            ? onToggleSelection
            : onEnterSelection,
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: .55),
            ),
          ),
          child: enlarged
              ? Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          if (selectionMode)
                            Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: Icon(
                                selected
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: selected
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.outline,
                              ),
                            ),
                          SizedBox(
                            width: 44,
                            height: 44,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: <Widget>[
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: kindColor.withValues(alpha: .10),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Icon(
                                    transfer
                                        ? Icons.swap_horiz
                                        : adjustment
                                        ? Icons.account_balance_wallet_outlined
                                        : _entryCategoryIcon(
                                            controller,
                                            entry.category,
                                          ),
                                    color: kindColor,
                                    size: 21,
                                  ),
                                ),
                                if (controller.multiEnabled)
                                  Positioned(
                                    right: -2,
                                    bottom: -2,
                                    child: _MemberBadge(members: members),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              titleText,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          amountText,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                            color: kindColor,
                          ),
                        ),
                      ),
                      if (noteText.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          noteText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (accountText.isNotEmpty)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            accountText,
                            maxLines: 2,
                            textAlign: TextAlign.right,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                )
              : ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 2,
                  ),
                  leading: SizedBox(
                    width: selectionMode ? 72 : 44,
                    height: 44,
                    child: Row(
                      children: <Widget>[
                        if (selectionMode)
                          SizedBox(
                            width: 28,
                            child: Icon(
                              selected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              color: selected
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.outline,
                            ),
                          ),
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: <Widget>[
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: kindColor.withValues(alpha: .10),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  transfer
                                      ? Icons.swap_horiz
                                      : adjustment
                                      ? Icons.account_balance_wallet_outlined
                                      : _entryCategoryIcon(
                                          controller,
                                          entry.category,
                                        ),
                                  size: 21,
                                  color: kindColor,
                                ),
                              ),
                              if (controller.multiEnabled)
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: _MemberBadge(members: members),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  title: Text(
                    titleText,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: noteText.isEmpty
                      ? null
                      : Text(
                          noteText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        amountText,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                          color: expense
                              ? AppTheme.ledgerOf(context).expense
                              : transfer
                              ? AppTheme.ledgerOf(context).transfer
                              : AppTheme.ledgerOf(context).income,
                        ),
                      ),
                      Text(
                        accountText,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF8A9099),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除这笔账目？'),
        content: Text(entry.note.isEmpty ? entry.category : entry.note),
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
    if (confirmed == true) onDelete();
  }
}

class _MemberBadge extends StatelessWidget {
  const _MemberBadge({required this.members});
  final List<LedgerMember> members;

  @override
  Widget build(BuildContext context) {
    if (members.isEmpty) {
      return _badge(context, '?', Theme.of(context).colorScheme.outline);
    }
    if (members.length == 1) {
      return _badge(
        context,
        members.first.name.substring(0, 1),
        Color(members.first.colorValue),
      );
    }
    return _badge(
      context,
      '${members.length}',
      Color(members.first.colorValue),
    );
  }

  Widget _badge(BuildContext context, String text, Color color) => Container(
    width: 19,
    height: 19,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      shape: BoxShape.circle,
      border: Border.all(color: color, width: 1.5),
    ),
    child: Center(
      child: Transform.translate(
        offset: const Offset(0, -0.5),
        child: Text(
          text,
          textScaler: TextScaler.noScaling,
          textAlign: TextAlign.center,
          strutStyle: const StrutStyle(
            fontSize: 9,
            height: 1,
            leading: 0,
            forceStrutHeight: true,
          ),
          style: TextStyle(
            fontSize: 9,
            height: 1,
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );
}

String _weekday(int day) =>
    const <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'][day - 1];

IconData _categoryIcon(String category) => switch (category) {
  '餐饮' => Icons.restaurant_outlined,
  '交通' => Icons.directions_car_outlined,
  '购物' => Icons.shopping_bag_outlined,
  '住房' => Icons.home_outlined,
  '居住' => Icons.home_outlined,
  '娱乐' => Icons.sports_esports_outlined,
  '医疗' => Icons.medical_services_outlined,
  '学习' => Icons.menu_book_outlined,
  '旅行' => Icons.flight_outlined,
  '红包' => Icons.card_giftcard_outlined,
  '理财' => Icons.show_chart,
  '工资' => Icons.payments_outlined,
  '通讯' => Icons.phone_android_outlined,
  '健身' => Icons.fitness_center_outlined,
  '美妆' => Icons.brush_outlined,
  '服饰' => Icons.checkroom_outlined,
  '打赏' => Icons.volunteer_activism_outlined,
  '报销' => Icons.receipt_long_outlined,
  '礼物' => Icons.card_giftcard_outlined,
  '兼职' => Icons.work_history_outlined,
  '其他' => Icons.more_horiz,
  _ => Icons.label_outline,
};

IconData _entryCategoryIcon(LedgerController controller, String categoryName) {
  final List<LedgerCategory> matching = controller.categories
      .where((item) => item.name == categoryName)
      .toList();
  if (matching.isEmpty) return _categoryIcon(categoryName);
  return categoryIconFromKey(matching.first.icon);
}
