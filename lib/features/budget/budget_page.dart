import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../data/ledger_controller.dart';
import '../../data/ledger_repository.dart';
import '../../models/ledger_models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/swipe_action_tile.dart';

class BudgetPage extends StatefulWidget {
  const BudgetPage({required this.controller, required this.month, super.key});
  final LedgerController controller;
  final DateTime month;

  @override
  State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  LedgerController get controller => widget.controller;
  bool _editing = false;
  late DateTime _selectedMonth = DateTime(
    widget.month.year,
    widget.month.month,
  );
  bool _loading = false;
  Object? _loadError;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadBudget();
  }

  Future<void> _loadBudget() async {
    final int generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      await controller.loadBudgetMonth(_selectedMonth);
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _loading = false;
          _loadError = error;
        });
      }
    }
  }

  void _selectMonth(DateTime month) {
    final DateTime normalized = DateTime(month.year, month.month);
    if (normalized == _selectedMonth) return;
    setState(() {
      _selectedMonth = normalized;
      _editing = false;
    });
    _loadBudget();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (BuildContext context, Widget? child) {
      final BudgetMonthData? data = controller.budgetForMonth(_selectedMonth);
      final double spent = controller.budgetExpenseForMonth(_selectedMonth);
      final double outside = controller.outsideBudgetExpenseForMonth(
        _selectedMonth,
      );
      final double totalSpent = spent + outside;
      final double? budget = data?.total;
      final double progress = budget == null ? 0 : spent / budget;
      final List<LedgerMember> budgetMembers = controller.members
          .where((LedgerMember member) => (data?.members[member.id] ?? 0) > 0)
          .toList();
      final Map<String, double> categorySpent = <String, double>{};
      final Map<int, double> memberSpent = <int, double>{};
      for (final LedgerEntry entry
          in controller
              .entriesForMonth(_selectedMonth)
              .where(
                (item) => item.type == EntryType.expense && !item.outsideBudget,
              )) {
        categorySpent.update(
          entry.category,
          (value) => value + entry.amount,
          ifAbsent: () => entry.amount,
        );
        if (entry.memberShares.isNotEmpty) {
          for (final MemberShare share in entry.memberShares) {
            memberSpent.update(
              share.memberId,
              (double value) => value + share.amount,
              ifAbsent: () => share.amount,
            );
          }
        } else if (entry.memberIds.isNotEmpty) {
          final double share = entry.amount / entry.memberIds.length;
          for (final int memberId in entry.memberIds) {
            memberSpent.update(
              memberId,
              (double value) => value + share,
              ifAbsent: () => share,
            );
          }
        }
      }
      return Scaffold(
        appBar: AppBar(
          title: const Text('预算'),
          centerTitle: true,
          actions: <Widget>[
            TextButton(
              onPressed: data == null
                  ? null
                  : () => setState(() => _editing = !_editing),
              child: Text(_editing ? '完成' : '编辑'),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: <Widget>[
            _BudgetMonthNavigator(
              month: _selectedMonth,
              onPrevious: () => _selectMonth(
                DateTime(_selectedMonth.year, _selectedMonth.month - 1),
              ),
              onNext: () => _selectMonth(
                DateTime(_selectedMonth.year, _selectedMonth.month + 1),
              ),
              onPick: _pickMonth,
              onCurrent: _isCurrentMonth ? null : _goToCurrentMonth,
            ),
            const SizedBox(height: 10),
            if (_loadError != null && data == null)
              _BudgetLoadError(onRetry: _loadBudget)
            else if (_loading && data == null)
              const SizedBox(
                height: 260,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (data != null) ...<Widget>[
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: _BudgetHero(
                  key: ValueKey<String>(
                    '${_selectedMonth.year}-${_selectedMonth.month}',
                  ),
                  month: _selectedMonth,
                  spent: spent,
                  outside: outside,
                  totalSpent: totalSpent,
                  budget: budget,
                  progress: progress,
                  source: data.source,
                  recurringSince: data.recurringSince,
                  editing: _editing,
                  onTap: () => _editTotal(context, _selectedMonth, data),
                  onSetBudget: !data.isSet
                      ? () => _editTotal(context, _selectedMonth, data)
                      : null,
                ),
              ),
              if (budgetMembers.isNotEmpty || _editing) ...<Widget>[
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Text(
                    '成员预算（可选）',
                    style: TextStyle(fontSize: 12, color: Color(0xFF8A9099)),
                  ),
                ),
                ...budgetMembers.map(
                  (LedgerMember member) => Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: _editing && !member.archived
                          ? () => _editMemberBudget(context, member)
                          : null,
                      child: _CategoryBudget(
                        name: member.archived
                            ? '${member.name} · 已归档'
                            : member.name,
                        spent: memberSpent[member.id] ?? 0,
                        budget: data.members[member.id] ?? 0,
                        editing: _editing,
                      ),
                    ),
                  ),
                ),
                if (_editing)
                  OutlinedButton.icon(
                    onPressed: () => _addMemberBudget(context),
                    icon: const Icon(Icons.person_add_alt_1_outlined),
                    label: const Text('添加成员预算'),
                  ),
              ],
              if (data.isSet) ...<Widget>[
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Text(
                    '消费分类',
                    style: TextStyle(fontSize: 12, color: Color(0xFF8A9099)),
                  ),
                ),
                if (data.categories.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                        '还没有分类预算',
                        style: TextStyle(
                          fontSize: 16,
                          color: Color(0xFF8A9099),
                        ),
                      ),
                    ),
                  )
                else
                  ...data.categories.entries.map(
                    (entry) => Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: SwipeActionTile(
                        actionLabel: '删除',
                        onAction: () => controller.setCategoryBudget(
                          _selectedMonth,
                          entry.key,
                          0,
                        ),
                        onTap: _editing
                            ? () => _editCategory(
                                context,
                                _selectedMonth,
                                entry.key,
                                entry.value,
                              )
                            : null,
                        child: _CategoryBudget(
                          name: entry.key,
                          spent: categorySpent[entry.key] ?? 0,
                          budget: entry.value,
                          editing: _editing,
                        ),
                      ),
                    ),
                  ),
                if (_editing)
                  OutlinedButton.icon(
                    onPressed: () => _addCategory(context, _selectedMonth),
                    icon: const Icon(Icons.add),
                    label: const Text('添加分类预算'),
                  ),
              ],
            ],
          ],
        ),
      );
    },
  );

  bool get _isCurrentMonth {
    final DateTime now = DateTime.now();
    return _selectedMonth.year == now.year && _selectedMonth.month == now.month;
  }

  void _goToCurrentMonth() {
    final DateTime now = DateTime.now();
    _selectMonth(DateTime(now.year, now.month));
  }

  Future<void> _pickMonth() async {
    final DateTime? picked = await showModalBottomSheet<DateTime>(
      context: context,
      builder: (BuildContext context) =>
          _MonthPickerSheet(initial: _selectedMonth),
    );
    if (picked != null) _selectMonth(picked);
  }

  Future<void> _editTotal(
    BuildContext context,
    DateTime month,
    BudgetMonthData data,
  ) async {
    final ({double amount, bool recurring})? result = await _totalBudgetDialog(
      context,
      month,
      data.total ?? 0,
    );
    if (result == null) return;
    final double categoryTotal = data.categories.values.fold(
      0,
      (sum, value) => sum + value,
    );
    if (result.amount < categoryTotal && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('总预算不能小于分类预算合计 ¥${categoryTotal.toStringAsFixed(2)}'),
        ),
      );
      return;
    }
    if (result.recurring) {
      await controller.setRecurringMonthlyBudget(month, result.amount);
    } else {
      await controller.setMonthlyBudget(month, result.amount);
    }
  }

  Future<void> _addCategory(BuildContext context, DateTime month) async {
    final BudgetMonthData? data = controller.budgetForMonth(month);
    final List<String> available = controller
        .categoriesFor(EntryType.expense)
        .map((item) => item.name)
        .where(
          (name) =>
              !(data?.categories.containsKey(name) ?? false) &&
              name != '工资' &&
              name != '转账',
        )
        .toList();
    final String? category = await showModalBottomSheet<String>(
      context: context,
      builder: (BuildContext context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: available
              .map(
                (name) => ListTile(
                  title: Text(name),
                  onTap: () => Navigator.pop(context, name),
                ),
              )
              .toList(),
        ),
      ),
    );
    if (category == null || !context.mounted) return;
    final double? amount = await _amountDialog(context, '$category预算', 0);
    if (amount != null) await _saveCategory(context, month, category, amount);
  }

  Future<void> _editCategory(
    BuildContext context,
    DateTime month,
    String category,
    double current,
  ) async {
    final double? amount = await _amountDialog(
      context,
      '$category预算（填 0 删除）',
      current,
    );
    if (amount != null) await _saveCategory(context, month, category, amount);
  }

  Future<void> _editMemberBudget(
    BuildContext context,
    LedgerMember member,
  ) async {
    final BudgetMonthData? data = controller.budgetForMonth(_selectedMonth);
    final double? amount = await _amountDialog(
      context,
      '${member.name}的当月预算（填 0 删除）',
      data?.members[member.id] ?? 0,
    );
    if (amount != null) {
      await controller.setMemberBudget(_selectedMonth, member.id, amount);
    }
  }

  Future<void> _addMemberBudget(BuildContext context) async {
    final BudgetMonthData? data = controller.budgetForMonth(_selectedMonth);
    final List<LedgerMember> available = controller.members
        .where(
          (LedgerMember member) =>
              !member.archived && (data?.members[member.id] ?? 0) <= 0,
        )
        .toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('所有成员都已有预算')));
      return;
    }
    final int? memberId = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) =>
          _MemberBudgetPickerSheet(members: available),
    );
    if (memberId == null || !context.mounted) return;
    final LedgerMember member = available.firstWhere(
      (LedgerMember item) => item.id == memberId,
    );
    final double? amount = await _amountDialog(
      context,
      '${member.name}的当月预算',
      0,
    );
    if (amount != null && amount > 0) {
      await controller.setMemberBudget(_selectedMonth, member.id, amount);
    }
  }

  Future<void> _saveCategory(
    BuildContext context,
    DateTime month,
    String category,
    double amount,
  ) async {
    final bool saved = await controller.setCategoryBudget(
      month,
      category,
      amount,
    );
    if (!saved && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('分类预算合计不能超过总预算')));
    }
  }

  Future<double?> _amountDialog(
    BuildContext context,
    String title,
    double current,
  ) async {
    final _BudgetEditResult? result =
        await showModalBottomSheet<_BudgetEditResult>(
          context: context,
          isScrollControlled: true,
          builder: (BuildContext context) => _BudgetAmountSheet(
            title: title,
            current: current,
            allowZero: true,
          ),
        );
    return result?.amount;
  }

  Future<({double amount, bool recurring})?> _totalBudgetDialog(
    BuildContext context,
    DateTime month,
    double current,
  ) async {
    final _BudgetEditResult? result =
        await showModalBottomSheet<_BudgetEditResult>(
          context: context,
          isScrollControlled: true,
          builder: (BuildContext context) => _BudgetAmountSheet(
            title: '${month.month} 月总预算',
            current: current,
            repeatLabel: '从 ${month.year} 年 ${month.month} 月起，每月重复',
          ),
        );
    if (result == null) return null;
    return (amount: result.amount, recurring: result.recurring);
  }
}

class _BudgetEditResult {
  const _BudgetEditResult({required this.amount, required this.recurring});
  final double amount;
  final bool recurring;
}

class _BudgetAmountSheet extends StatefulWidget {
  const _BudgetAmountSheet({
    required this.title,
    required this.current,
    this.allowZero = false,
    this.repeatLabel,
  });

  final String title;
  final double current;
  final bool allowZero;
  final String? repeatLabel;

  @override
  State<_BudgetAmountSheet> createState() => _BudgetAmountSheetState();
}

class _BudgetAmountSheetState extends State<_BudgetAmountSheet> {
  late final TextEditingController _input = TextEditingController(
    text: widget.current > 0 ? widget.current.toStringAsFixed(2) : '',
  );
  bool _recurring = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _save() {
    final String normalized = _input.text.trim().replaceAll(
      RegExp(r'[,，\s¥￥]'),
      '',
    );
    final bool validShape = RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(normalized);
    final double? amount = validShape ? double.tryParse(normalized) : null;
    if (amount == null || !amount.isFinite) {
      setState(() => _error = '请输入有效金额，例如 1500 或 1,500.00');
      return;
    }
    if (amount < 0 || (!widget.allowZero && amount <= 0)) {
      setState(() => _error = widget.allowZero ? '金额不能小于 0' : '预算必须大于 0');
      return;
    }
    if (amount > 999999999.99) {
      setState(() => _error = '金额不能超过 ¥999,999,999.99');
      return;
    }
    Navigator.pop(
      context,
      _BudgetEditResult(amount: amount, recurring: _recurring),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 52,
            child: Row(
              children: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                Expanded(
                  child: Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(onPressed: _save, child: const Text('保存')),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: TextField(
              controller: _input,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(prefixText: '¥ ', errorText: _error),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _save(),
            ),
          ),
          if (widget.repeatLabel != null)
            RadioGroup<bool>(
              groupValue: _recurring,
              onChanged: (bool? value) =>
                  setState(() => _recurring = value ?? false),
              child: Column(
                children: <Widget>[
                  const RadioListTile<bool>(value: false, title: Text('仅此月')),
                  RadioListTile<bool>(
                    value: true,
                    title: Text(widget.repeatLabel!),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class _MemberBudgetPickerSheet extends StatefulWidget {
  const _MemberBudgetPickerSheet({required this.members});
  final List<LedgerMember> members;

  @override
  State<_MemberBudgetPickerSheet> createState() =>
      _MemberBudgetPickerSheetState();
}

class _MemberBudgetPickerSheetState extends State<_MemberBudgetPickerSheet> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = _search.text.trim().toLowerCase();
    final List<LedgerMember> filtered = widget.members
        .where(
          (LedgerMember member) => member.name.toLowerCase().contains(query),
        )
        .toList();
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * .7).clamp(360, 620),
      child: Column(
        children: <Widget>[
          SizedBox(
            height: 52,
            child: Row(
              children: <Widget>[
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
                const Expanded(
                  child: Text(
                    '选择成员',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: '搜索成员',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? const Center(child: Text('没有匹配的成员'))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                    itemCount: filtered.length,
                    itemBuilder: (BuildContext context, int index) {
                      final LedgerMember member = filtered[index];
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Color(member.colorValue),
                          child: Text(
                            member.name.substring(0, 1),
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        title: Text(member.name),
                        onTap: () => Navigator.pop(context, member.id),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _BudgetMonthNavigator extends StatelessWidget {
  const _BudgetMonthNavigator({
    required this.month,
    required this.onPrevious,
    required this.onNext,
    required this.onPick,
    required this.onCurrent,
  });

  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onPick;
  final VoidCallback? onCurrent;

  @override
  Widget build(BuildContext context) => Column(
    children: <Widget>[
      Row(
        children: <Widget>[
          Semantics(
            label: '上个月',
            button: true,
            child: IconButton(
              tooltip: '上个月',
              onPressed: onPrevious,
              icon: const Icon(Icons.chevron_left),
            ),
          ),
          Expanded(
            child: TextButton(
              onPressed: onPick,
              child: Text(
                '${month.year} 年 ${month.month} 月',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          Semantics(
            label: '下个月',
            button: true,
            child: IconButton(
              tooltip: '下个月',
              onPressed: onNext,
              icon: const Icon(Icons.chevron_right),
            ),
          ),
        ],
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 180),
        child: onCurrent == null
            ? const SizedBox.shrink()
            : TextButton(onPressed: onCurrent, child: const Text('回到本月')),
      ),
    ],
  );
}

class _BudgetLoadError extends StatelessWidget {
  const _BudgetLoadError({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 260,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        const Text('预算读取失败'),
        const SizedBox(height: 8),
        TextButton(onPressed: onRetry, child: const Text('重试')),
      ],
    ),
  );
}

class _MonthPickerSheet extends StatefulWidget {
  const _MonthPickerSheet({required this.initial});
  final DateTime initial;

  @override
  State<_MonthPickerSheet> createState() => _MonthPickerSheetState();
}

class _MonthPickerSheetState extends State<_MonthPickerSheet> {
  late int _year = widget.initial.year;
  late int _month = widget.initial.month;
  late final List<int> _years = List<int>.generate(
    41,
    (int index) => DateTime.now().year - 30 + index,
  );
  late final FixedExtentScrollController _yearController =
      FixedExtentScrollController(
        initialItem: _years.indexOf(_year).clamp(0, _years.length - 1),
      );
  late final FixedExtentScrollController _monthController =
      FixedExtentScrollController(initialItem: _month - 1);

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          height: 52,
          child: Row(
            children: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              const Expanded(
                child: Text(
                  '跳转到月份',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.pop(context, DateTime(_year, _month)),
                child: const Text('确定'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 220,
          child: Row(
            children: <Widget>[
              Expanded(
                child: CupertinoPicker.builder(
                  scrollController: _yearController,
                  itemExtent: 42,
                  useMagnifier: true,
                  childCount: _years.length,
                  onSelectedItemChanged: (int index) =>
                      setState(() => _year = _years[index]),
                  itemBuilder: (BuildContext context, int index) =>
                      Center(child: Text('${_years[index]} 年')),
                ),
              ),
              Expanded(
                child: CupertinoPicker.builder(
                  scrollController: _monthController,
                  itemExtent: 42,
                  useMagnifier: true,
                  childCount: 12,
                  onSelectedItemChanged: (int index) =>
                      setState(() => _month = index + 1),
                  itemBuilder: (BuildContext context, int index) =>
                      Center(child: Text('${index + 1} 月')),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _BudgetHero extends StatelessWidget {
  const _BudgetHero({
    required this.month,
    required this.spent,
    required this.outside,
    required this.totalSpent,
    required this.budget,
    required this.progress,
    required this.source,
    required this.recurringSince,
    required this.editing,
    required this.onTap,
    required this.onSetBudget,
    super.key,
  });
  final DateTime month;
  final double spent;
  final double outside;
  final double totalSpent;
  final double? budget;
  final double progress;
  final BudgetSource source;
  final DateTime? recurringSince;
  final bool editing;
  final VoidCallback? onTap;
  final VoidCallback? onSetBudget;

  @override
  Widget build(BuildContext context) {
    final bool isSet = budget != null && budget! > 0;
    final double remaining = (budget ?? 0) - spent;
    final bool over = remaining < 0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (isSet)
              Row(
                children: <Widget>[
                  Text(
                    source == BudgetSource.recurring
                        ? '每月重复 · 始于 ${recurringSince?.year ?? month.year} 年 ${recurringSince?.month ?? month.month} 月'
                        : '仅此月',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  TextButton(onPressed: onTap, child: const Text('修改预算')),
                ],
              ),
            if (isSet) const SizedBox(height: 17),
            if (!isSet) ...<Widget>[
              const Text(
                '该月未设置预算',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                '预算内支出 ¥${spent.toStringAsFixed(2)}，仍可照常查看消费明细。',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: onSetBudget, child: const Text('设置预算')),
              const SizedBox(height: 16),
            ] else ...<Widget>[
              Text(
                over ? '已超支' : '剩余预算',
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '¥${remaining.abs().toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: over ? AppTheme.ledgerOf(context).expense : null,
                ),
              ),
              const SizedBox(height: 18),
              LinearProgressIndicator(
                value: progress.clamp(0, 1),
                minHeight: 9,
                color: over
                    ? AppTheme.ledgerOf(context).expense
                    : Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(99),
              ),
              const SizedBox(height: 8),
              Text(
                '预算已使用 ${(progress * 100).toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
            ],
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _Value(label: '预算内', value: spent),
                  ),
                  Expanded(
                    child: _Value(
                      label: '预算外',
                      value: outside,
                      emphasize: outside > 0,
                    ),
                  ),
                  if (isSet)
                    Expanded(
                      child: _Value(
                        label: editing ? '当月预算 ›' : '当月预算',
                        value: budget!,
                      ),
                    ),
                ],
              ),
            ),
            if (outside > 0) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                '当月总支出 ¥${totalSpent.toStringAsFixed(2)}，其中预算外 ¥${outside.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Value extends StatelessWidget {
  const _Value({
    required this.label,
    required this.value,
    this.emphasize = false,
  });
  final String label;
  final double value;
  final bool emphasize;
  @override
  Widget build(BuildContext context) => Column(
    children: <Widget>[
      Text(
        label,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 12,
        ),
      ),
      const SizedBox(height: 3),
      Text(
        '¥${value.toStringAsFixed(2)}',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 16,
          color: emphasize ? AppTheme.ledgerOf(context).expense : null,
        ),
      ),
    ],
  );
}

class _CategoryBudget extends StatelessWidget {
  const _CategoryBudget({
    required this.name,
    required this.spent,
    required this.budget,
    required this.editing,
  });
  final String name;
  final double spent;
  final double budget;
  final bool editing;
  @override
  Widget build(BuildContext context) {
    final double progress = budget == 0 ? 0 : spent / budget;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Flexible(
                flex: 2,
                child: Text(
                  '¥${spent.toStringAsFixed(0)} / ¥${budget.toStringAsFixed(0)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: Color(0xFF8A9099),
                    fontSize: 12,
                  ),
                ),
              ),
              if (editing) const Icon(Icons.chevron_right, size: 18),
            ],
          ),
          const SizedBox(height: 9),
          LinearProgressIndicator(
            value: progress.clamp(0, 1),
            minHeight: 9,
            color: progress > 1
                ? AppTheme.ledgerOf(context).expense
                : Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(99),
          ),
          if (progress > 1)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '超支 ¥${(spent - budget).toStringAsFixed(0)}（${(progress * 100).toStringAsFixed(1)}%）',
                  style: TextStyle(
                    color: AppTheme.ledgerOf(context).expense,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
