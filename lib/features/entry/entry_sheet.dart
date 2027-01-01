import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/ledger_controller.dart';
import '../../models/ledger_models.dart';
import '../../theme/app_theme.dart';
import '../../utils/amount_expression.dart';
import 'wallet_review_page.dart';

class EntrySheet extends StatefulWidget {
  const EntrySheet({
    required this.controller,
    this.initial,
    this.draft,
    this.onCommit,
    super.key,
  });

  final LedgerController controller;
  final LedgerEntry? initial;
  final LedgerEntry? draft;
  final Future<LedgerEntry> Function(LedgerEntry)? onCommit;

  static Future<LedgerEntry?> open(
    NavigatorState navigator, {
    required LedgerController controller,
    LedgerEntry? initial,
    LedgerEntry? draft,
  }) async {
    final saved = await navigator.push<LedgerEntry>(
      MaterialPageRoute<LedgerEntry>(
        builder: (_) => EntrySheet(
          controller: controller,
          initial: initial,
          draft: draft,
          onCommit: (value) => controller.commitEntry(value, previous: initial),
        ),
      ),
    );
    if (saved == null) return null;

    // Only reload after the transaction has returned. Never retry the write.
    var refreshed = false;
    try {
      await controller.initialize();
      refreshed = controller.entries.any((e) => e.id == saved.id);
    } on Object {
      // The load failure is recorded by the controller when diagnostics are on.
    }
    if (!navigator.mounted) return saved;
    if (!refreshed) {
      final overlay = navigator.overlay;
      if (overlay != null) {
        await showDialog<void>(
          context: overlay.context,
          builder: (context) => AlertDialog(
            title: const Text('账目已写入'),
            content: const Text('列表刷新失败，请重新打开一笔核对，避免重复记账。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('知道了'),
              ),
            ],
          ),
        );
      }
    }
    return saved;
  }

  @override
  State<EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends State<EntrySheet> with WidgetsBindingObserver {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode(debugLabel: 'entry-amount');
  EntryType _type = EntryType.expense;
  String _category = '餐饮';
  int _accountId = 1;
  int? _toAccountId = 2;
  final Set<int> _members = <int>{};
  int? _initiatorId;
  final Set<int> _recorders = <int>{};
  final Map<int, double> _customPayerAmounts = <int, double>{};
  bool _customPayerSplit = false;
  List<MemberShare> _originalEqualShares = const [];
  bool _manualWalletSource = false;
  bool _preserveIncomeSources = false;
  int? _manualWalletSourceMemberId;
  bool _showMoreInfo = false;
  bool _keyboardWasVisible = false;
  final List<EntryFunding> _fundings = <EntryFunding>[];
  bool _recurring = false;
  bool _outsideBudget = false;
  String _frequency = 'month';
  DateTime _occurredAt = DateTime.now();

  bool _smartRecall = false;
  Future<void> _loadRecall() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted)
      setState(() => _smartRecall = prefs.getBool('smart_recall') ?? true);
  }

  Widget _recall(
    List<LedgerAccount> accounts,
    List<LedgerCategory> categories,
  ) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _noteController,
      builder: (context, value, child) {
        final query = value.text.trim().toLowerCase();
        if (query.isEmpty || !value.composing.isCollapsed)
          return const SizedBox.shrink();
        final match = widget.controller.visibleEntries
            .where(
              (e) => e.type == _type && e.note.trim().toLowerCase() == query,
            )
            .firstOrNull;
        if (match == null) return const SizedBox.shrink();
        final previous = _findAccount(accounts, match.accountId);
        final amount = match.amount.toStringAsFixed(2);
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('上次同备注 · 点选填入'),
              Wrap(
                spacing: 6,
                children: [
                  if (categories.any((c) => c.name == match.category))
                    ActionChip(
                      label: Text('分类 · ${match.category}'),
                      onPressed: () =>
                          setState(() => _category = match.category),
                    ),
                  if (_fundings.length <= 1)
                    ActionChip(
                      label: Text('金额 · ¥$amount'),
                      onPressed: () =>
                          setState(() => _amountController.text = amount),
                    ),
                  if (previous != null &&
                      match.fundings.length <= 1 &&
                      _fundings.isEmpty)
                    ActionChip(
                      label: Text('账户 · ${previous.name}'),
                      onPressed: () => setState(() => _accountId = previous.id),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.initial == null && widget.draft == null) _loadRecall();
    final List<LedgerAccount> activeAccounts = widget.controller.accounts
        .where((LedgerAccount account) => !account.archived)
        .toList();
    if (activeAccounts.isNotEmpty) {
      _accountId = _lastUsedAccountId(activeAccounts);
    }
    if (activeAccounts.length > 1) {
      _toAccountId = activeAccounts
          .firstWhere((account) => account.id != _accountId)
          .id;
    }
    _members.clear();
    final List<LedgerMember> activeMembers = widget.controller.members
        .where((LedgerMember member) => !member.archived)
        .toList();
    if (activeMembers.length == 1) _members.add(activeMembers.first.id);
    if (widget.controller.categories.isNotEmpty) {
      final List<LedgerCategory> expense = widget.controller.categoriesFor(
        EntryType.expense,
      );
      if (expense.isNotEmpty) _category = expense.first.name;
    }
    final LedgerEntry? source = widget.initial ?? widget.draft;
    if (source != null) {
      _type = source.type;
      _preserveIncomeSources = widget.initial?.type == EntryType.income;
      _manualWalletSource = _type == EntryType.income;
      _category = source.category;
      _accountId = source.accountId;
      _toAccountId = source.toAccountId;
      _members
        ..clear()
        ..addAll(source.memberIds);
      _initiatorId = source.initiatedByMemberId;
      _fundings
        ..clear()
        ..addAll(source.fundings);
      _recorders
        ..clear()
        ..addAll(
          source.recorderIds.isNotEmpty
              ? source.recorderIds
              : <int>[?source.recordedByMemberId],
        );
      if (!source.usesCustomSplit) {
        _originalEqualShares = source.memberShares;
      } else {
        _customPayerSplit = true;
        _customPayerAmounts
          ..clear()
          ..addEntries(
            source.memberShares.map(
              (MemberShare share) =>
                  MapEntry<int, double>(share.memberId, share.amount),
            ),
          );
      }
      if ((source.type == EntryType.expense ||
              source.type == EntryType.income) &&
          source.walletSources.isNotEmpty) {
        final Set<int?> sourceIds = source.walletSources
            .map((WalletSource item) => item.sourceMemberId)
            .toSet();
        if (sourceIds.length == 1) {
          _manualWalletSource = true;
          _manualWalletSourceMemberId = sourceIds.single;
        } else {
          _manualWalletSource = false;
        }
      }
      _showMoreInfo = _initiatorId != null || _recorders.isNotEmpty;
      _recurring = source.recurring;
      _outsideBudget = source.outsideBudget;
      _frequency = source.recurringFrequency;
      _occurredAt = source.occurredAt;
      _amountController.text = source.amount.toStringAsFixed(2);
      _noteController.text = source.note;
    } else {
      final List<LedgerCategory> expense = widget.controller.categoriesFor(
        EntryType.expense,
      );
      _category = _lastUsedCategory(expense) ?? _category;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _amountController.selection = TextSelection.collapsed(
        offset: _amountController.text.length,
      );
      _amountFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _amountController.dispose();
    _noteController.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final bool visible =
        WidgetsBinding
            .instance
            .platformDispatcher
            .views
            .first
            .viewInsets
            .bottom >
        0;
    if (_keyboardWasVisible && !visible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _amountFocusNode.hasFocus) {
          _amountFocusNode.unfocus();
        }
      });
    }
    _keyboardWasVisible = visible;
  }

  int _lastUsedAccountId(List<LedgerAccount> activeAccounts) {
    final Set<int> activeIds = activeAccounts
        .map((account) => account.id)
        .toSet();
    for (final LedgerEntry entry in widget.controller.visibleEntries) {
      if (entry.type == EntryType.expense || entry.type == EntryType.income) {
        return activeIds.contains(entry.accountId)
            ? entry.accountId
            : activeAccounts.first.id;
      }
    }
    return activeAccounts.first.id;
  }

  String? _lastUsedCategory(List<LedgerCategory> available) {
    final Set<String> names = available
        .map((LedgerCategory category) => category.name)
        .toSet();
    for (final LedgerEntry entry in widget.controller.visibleEntries) {
      if (entry.type == EntryType.expense && names.contains(entry.category)) {
        return entry.category;
      }
    }
    return null;
  }

  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _submit();
    } finally {
      if (mounted && ModalRoute.of(context)?.isActive == true) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _submit() async {
    final double? amount = evaluateAmountExpression(_amountController.text);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入有效的金额或算式')));
      return;
    }
    if ((amount * 100).round() == 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('账目金额至少为 0.01 元')));
      return;
    }
    if (_type == EntryType.transfer &&
        (_toAccountId == null || _toAccountId == _accountId)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请选择两个不同的账户')));
      return;
    }
    late final List<EntryFunding> fundings;
    try {
      fundings = _fundingsForSave(amount);
    } on StateError catch (error) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${error.message}')));
      return;
    }
    final String? fundingError = _validateLocalFundings(fundings);
    if (fundingError != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(fundingError)));
      return;
    }
    late final List<MemberShare> payerShares;
    try {
      payerShares = _type == EntryType.transfer
          ? const <MemberShare>[]
          : _memberSharesForSave(amount);
    } on StateError catch (error) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${error.message}')));
      return;
    }
    final List<WalletSource>? walletSources = await _walletSourcesForSave(
      amount,
      payerShares,
    );
    if (walletSources == null || !mounted) return;
    if (_publicIncome && widget.initial != null) {
      final previous = widget.controller.entries
          .where((e) => e.id == widget.initial!.id)
          .firstOrNull;
      if (previous != null && previous.type == EntryType.income) {
        final requiredCents = <int, int>{};
        for (final part in previous.walletSources) {
          final id = part.sourceMemberId;
          if (id != null)
            requiredCents[id] =
                (requiredCents[id] ?? 0) + (part.amount * 100).round();
        }
        if (requiredCents.entries.any(
          (item) =>
              item.value >
              ((widget.controller.memberWallets[item.key] ?? 0) * 100).round(),
        )) {
          final review = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('部分收入已从荷包支出或转移'),
              content: const Text(
                '当前荷包余额不足以直接转回。可以一起核对原收入和相关支出。确认转回只会修改荷包，本页其他改动不会保存。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('继续编辑'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('一起核对'),
                ),
              ],
            ),
          );
          if (!mounted || review != true) return;
          final applied = await WalletReviewPage.open(
            context,
            widget.controller,
            income: previous,
          );
          if (mounted && applied == true) Navigator.pop(context);
          return;
        }
      }
    }
    final draft = LedgerEntry(
      id: widget.initial?.id ?? 0,
      type: _type,
      amount: amount,
      category: _type == EntryType.transfer ? '转账' : _category,
      occurredAt: _occurredAt,
      note: _noteController.text.trim(),
      accountId: _accountId,
      toAccountId: _type == EntryType.transfer ? _toAccountId : null,
      memberIds: _type == EntryType.transfer
          ? const <int>[]
          : _members.toList(),
      memberShares: payerShares,
      customSplit:
          _customPayerSplit &&
          payerShares.length > 1 &&
          payerShares.every((s) => _customPayerAmounts[s.memberId] == s.amount),
      fundings: fundings,
      walletSources: walletSources,
      outsideBudget: _type == EntryType.expense && _outsideBudget,
      initiatedByMemberId: _type == EntryType.transfer ? null : _initiatorId,
      recordedByMemberId: _type == EntryType.transfer
          ? null
          : _recorders.firstOrNull,
      recorderIds: _type == EntryType.transfer
          ? const <int>[]
          : _recorders.toList(),
      visibility: EntryVisibility.all,
      recurring: _type != EntryType.transfer && _recurring,
      recurringFrequency: _frequency,
    );
    final commit = widget.onCommit;
    if (commit == null) {
      Navigator.of(context).pop(draft);
      return;
    }
    final route = ModalRoute.of<LedgerEntry>(context)!;
    final navigator = Navigator.of(context);
    late final LedgerEntry saved;
    try {
      saved = await commit(draft);
    } catch (error) {
      if (!mounted) return;
      final reason = error is StateError ? error.message : null;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(reason != null ? '账目未保存' : '未能确认保存结果'),
          content: Text(
            reason != null
                ? '$reason。已保留本页填写的内容。'
                : '已保留本页填写的内容。请先核对账本和账户余额，避免重复记账。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return;
    }
    if (!mounted || !route.isActive) return;
    if (route.isCurrent) {
      navigator.pop(saved);
    } else {
      navigator.removeRoute(route, saved);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<LedgerAccount> accounts = widget.controller.accounts
        .where((LedgerAccount account) => !account.archived)
        .toList();
    final List<LedgerMember> members = widget.controller.members
        .where((LedgerMember member) => !member.archived)
        .toList();
    final LedgerAccount? account = _findAccount(accounts, _accountId);
    final LedgerAccount? toAccount = _findAccount(accounts, _toAccountId);
    final Color surface = Theme.of(context).colorScheme.surface;
    final List<LedgerCategory> categories = widget.controller.categoriesFor(
      _type,
      memberId: _recorders.length == 1 ? _recorders.first : null,
    );

    return PopScope<LedgerEntry>(
      canPop: !_saving,
      child: AbsorbPointer(
        absorbing: _saving,
        child: Scaffold(
          appBar: AppBar(
            centerTitle: true,
            title: Text(widget.initial == null ? '记一笔' : '编辑账目'),
            actions: <Widget>[
              IconButton(
                key: const Key('commit-entry'),
                tooltip: '保存',
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const Icon(Icons.hourglass_top_rounded)
                    : const Icon(Icons.check_rounded),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.only(
                left: 14,
                right: 14,
                bottom: MediaQuery.viewInsetsOf(context).bottom + 22,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SizedBox(height: 10),
                  _TypeTabs(selected: _type, onSelected: _changeType),
                  const SizedBox(height: 14),
                  _AmountBox(
                    controller: _amountController,
                    focusNode: _amountFocusNode,
                    category: _type == EntryType.transfer ? '转账' : _category,
                    icon: _type == EntryType.transfer
                        ? Icons.swap_horiz
                        : _categoryIconFor(categories),
                  ),
                  if (_type != EntryType.transfer) ...<Widget>[
                    _CategoryGrid(
                      categories: categories,
                      selected: _category,
                      onSelected: (String value) {
                        _dismissKeyboard();
                        setState(() => _category = value);
                      },
                      onAdd: _addCategory,
                      onLongPress: (LedgerCategory category) =>
                          _addCategory(category),
                    ),
                    if (widget.controller.multiEnabled)
                      _PickerField(
                        title: _type == EntryType.income ? '收入归属' : '支出归属',
                        value: _memberSummary(members),
                        helpText: _type == EntryType.income
                            ? '该笔收入计入哪些成员的收入统计，不代表资金一定进入这些成员的荷包。'
                            : '该笔消费计入哪些成员的支出统计，不代表由这些成员出资。',
                        onTap: () => _pickMembers(members),
                      ),
                    if (_type == EntryType.expense || _type == EntryType.income)
                      _PickerField(
                        title: _type == EntryType.expense ? '扣款荷包' : '入账荷包',
                        value: _walletSourceSummary(members),
                        helpText: _type == EntryType.expense
                            ? '用于支付该笔消费的成员荷包或公共资金，会减少对应余额。'
                            : '公共资金不向成员分钱。选择跟随收入归属时，按归属金额分配；指定一个荷包时，整笔存入该荷包。',
                        onTap: () => _pickWalletSourceForEntry(members),
                      ),
                    if (_showSplit)
                      _PickerField(
                        title: _type == EntryType.income ? '归属金额' : '分摊金额',
                        value:
                            _customPayerSplit && _customPayerAmounts.isNotEmpty
                            ? '自由填写'
                            : '均分 · 可自由填写',
                        onTap: () => _editPayerSplit(members),
                      ),
                    _PickerField(
                      title: _type == EntryType.expense ? '付款账户' : '收款账户',
                      value: _fundingSummary(accounts, account),
                      helpText: _type == EntryType.expense
                          ? '实际从哪个账户扣款。'
                          : '实际存入哪个账户。',
                      onTap: () => _editFundings(accounts: accounts),
                    ),
                    if (widget.controller.multiEnabled) ...<Widget>[
                      _PickerField(
                        title: '更多信息',
                        value: _showMoreInfo
                            ? _moreInfoSummary(members)
                            : '发起者、记录者（可选）',
                        onTap: () =>
                            setState(() => _showMoreInfo = !_showMoreInfo),
                        showTapEffect: false,
                      ),
                      if (_showMoreInfo)
                        _PickerField(
                          title: '发起者',
                          value: _initiatorSummary(members),
                          helpText: _type == EntryType.expense
                              ? '谁发起了该笔消费，不影响余额和收支统计。'
                              : '谁发起或促成了该笔收入，不影响余额和收支统计。',
                          onTap: () => _pickInitiator(members),
                        ),
                      if (_showMoreInfo)
                        _PickerField(
                          title: '记录者',
                          value: _recorderSummary(members),
                          helpText: '谁录入了这笔账，不影响余额和收支统计。',
                          onTap: () => _pickRecorders(members),
                        ),
                    ],
                  ] else ...<Widget>[
                    _PickerField(
                      title: '转出账户',
                      value: account?.name ?? '请选择',
                      onTap: () => _pickAccount(
                        title: '选择转出账户',
                        accounts: accounts,
                        selectedId: _accountId,
                        excludedId: _toAccountId,
                        onSelected: (int id) => setState(() => _accountId = id),
                      ),
                    ),
                    _PickerField(
                      title: '转入账户',
                      value: toAccount?.name ?? '请选择',
                      onTap: () => _pickAccount(
                        title: '选择转入账户',
                        accounts: accounts,
                        selectedId: _toAccountId,
                        excludedId: _accountId,
                        onSelected: (int id) =>
                            setState(() => _toAccountId = id),
                      ),
                    ),
                  ],
                  Container(
                    margin: const EdgeInsets.only(top: 10),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: <Widget>[
                        InkWell(
                          onTap: _pickDateTime,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 16,
                            ),
                            child: Row(
                              children: <Widget>[
                                const Text('时间'),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _formatDateTime(_occurredAt),
                                    maxLines: 2,
                                    textAlign: TextAlign.right,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(height: 1, indent: 16, endIndent: 16),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: TextField(
                            controller: _noteController,
                            decoration: const InputDecoration(
                              labelText: '备注',
                              hintText: '写点什么…',
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        if (_smartRecall && _type != EntryType.transfer)
                          _recall(accounts, categories),
                      ],
                    ),
                  ),
                  if (_type != EntryType.transfer)
                    Container(
                      margin: const EdgeInsets.only(top: 10),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: <Widget>[
                          if (_type == EntryType.expense) ...<Widget>[
                            SwitchListTile(
                              title: const Text('预算外花销'),
                              subtitle: const Text('计入本月总支出，但不占用预算额度'),
                              value: _outsideBudget,
                              onChanged: (bool value) =>
                                  setState(() => _outsideBudget = value),
                            ),
                            const Divider(height: 1, indent: 16, endIndent: 16),
                          ],
                          SwitchListTile(
                            title: const Text('设为周期账目'),
                            subtitle: const Text('到期时提醒手动确认记账'),
                            value: _recurring,
                            onChanged: (bool value) =>
                                setState(() => _recurring = value),
                          ),
                          if (_recurring) ...<Widget>[
                            const Divider(height: 1, indent: 16, endIndent: 16),
                            ListTile(
                              title: const Text('重复周期'),
                              trailing: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: _frequency,
                                  items: const <DropdownMenuItem<String>>[
                                    DropdownMenuItem(
                                      value: 'year',
                                      child: Text('每年'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'month',
                                      child: Text('每月'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'week',
                                      child: Text('每周'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'day',
                                      child: Text('每天'),
                                    ),
                                  ],
                                  onChanged: (String? value) => setState(
                                    () => _frequency = value ?? _frequency,
                                  ),
                                ),
                              ),
                            ),
                          ],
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
  }

  Future<void> _pickAccount({
    required String title,
    required List<LedgerAccount> accounts,
    required int? selectedId,
    required ValueChanged<int> onSelected,
    int? excludedId,
  }) async {
    _dismissKeyboard();
    final int? result = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => _AccountPickerSheet(
        title: title,
        accounts: accounts,
        selectedId: selectedId,
        excludedId: excludedId,
      ),
    );
    if (!mounted) return;
    _dismissKeyboard();
    if (result != null) onSelected(result);
  }

  bool get _publicIncome =>
      _type == EntryType.income &&
      _manualWalletSource &&
      _manualWalletSourceMemberId == null;

  bool get _showSplit =>
      widget.controller.multiEnabled &&
      _members.length > 1 &&
      !_publicIncome &&
      (_type == EntryType.income ||
          widget.initial != null ||
          _customPayerSplit ||
          widget.controller.splitMode == 'custom');

  Future<void> _pickMembers(List<LedgerMember> members) async {
    _dismissKeyboard();
    final Set<int>? result = await showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => _MemberPickerSheet(
        title: _type == EntryType.income ? '选择收入归属' : '选择支出归属',
        members: members,
        selectedIds: _members,
      ),
    );
    if (!mounted) return;
    _dismissKeyboard();
    if (result == null) return;
    setState(() {
      if (!_members.containsAll(result) || !result.containsAll(_members)) {
        _preserveIncomeSources = false;
        _customPayerSplit = false;
        _originalEqualShares = const [];
        _customPayerAmounts.clear();
      }
      _members
        ..clear()
        ..addAll(result);
    });
    if (_type == EntryType.expense &&
        _showSplit &&
        widget.controller.splitMode == 'custom') {
      await _editPayerSplit(members);
    }
  }

  Future<void> _editPayerSplit(List<LedgerMember> members) async {
    final double? amount = evaluateAmountExpression(_amountController.text);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先输入账目金额')));
      return;
    }
    final _PayerSplitResult? result =
        await showModalBottomSheet<_PayerSplitResult>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (BuildContext context) => _PayerSplitSheet(
            title: _type == EntryType.income ? '归属金额' : '分摊金额',
            total: amount,
            members: members
                .where((LedgerMember member) => _members.contains(member.id))
                .toList(),
            initial: _customPayerSplit
                ? _customPayerAmounts
                : {
                    for (final share in _memberSharesForSave(amount))
                      share.memberId: share.amount,
                  },
          ),
        );
    if (!mounted || result == null) return;
    setState(() {
      _preserveIncomeSources = false;
      _originalEqualShares = const [];
      _customPayerSplit = result.custom;
      _customPayerAmounts
        ..clear()
        ..addAll(result.amounts);
    });
  }

  String _memberName(List<LedgerMember> members, int? memberId) =>
      members
          .where((LedgerMember member) => member.id == memberId)
          .map((LedgerMember member) => member.name)
          .firstOrNull ??
      '系统记录';

  String _recorderSummary(List<LedgerMember> members) {
    if (_recorders.isEmpty) return '未设置';
    return _recorders.map((int id) => _memberName(members, id)).join('、');
  }

  String _initiatorSummary(List<LedgerMember> members) =>
      _initiatorId == null ? '未设置' : _memberName(members, _initiatorId);

  String _moreInfoSummary(List<LedgerMember> members) {
    final List<String> values = <String>[];
    if (_initiatorId != null) {
      values.add('发起者：${_initiatorSummary(members)}');
    }
    if (_recorders.isNotEmpty) {
      values.add('记录者：${_recorderSummary(members)}');
    }
    return values.isEmpty ? '均未设置' : values.join(' · ');
  }

  Future<void> _pickInitiator(List<LedgerMember> members) async {
    _dismissKeyboard();
    final Set<int>? result = await showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => _MemberPickerSheet(
        title: '选择发起者',
        members: members,
        selectedIds: <int>{?_initiatorId},
        singleSelection: true,
      ),
    );
    if (!mounted || result == null) return;
    setState(() => _initiatorId = result.firstOrNull);
  }

  Future<void> _pickRecorders(List<LedgerMember> members) async {
    _dismissKeyboard();
    final Set<int>? result = await showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => _MemberPickerSheet(
        title: '选择记录者',
        members: members,
        selectedIds: _recorders,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _recorders
        ..clear()
        ..addAll(result);
      final List<LedgerCategory> available = widget.controller.categoriesFor(
        _type,
        memberId: _recorders.length == 1 ? _recorders.first : null,
      );
      if (!available.any((LedgerCategory item) => item.name == _category) &&
          available.isNotEmpty) {
        _category = available.first.name;
      }
    });
  }

  String _walletSourceSummary(List<LedgerMember> members) {
    String sourceName(int? memberId) =>
        memberId == null ? '公共资金' : '${_memberName(members, memberId)}的荷包';
    if (_manualWalletSource) {
      return sourceName(_manualWalletSourceMemberId);
    }
    if (_type == EntryType.income) {
      if (_members.isEmpty) return '自动 · 公共资金';
      if (_members.length == 1) return '自动 · ${sourceName(_members.first)}';
      return '按收入归属分配';
    }
    if (_members.isEmpty) return '自动 · 公共资金';
    if (_members.length > 1) {
      return '自动 · 公共资金';
    }
    final int memberId = _members.first;
    final double memberBalance = widget.controller.memberWallets[memberId] ?? 0;
    if (memberBalance <= .004 && widget.controller.commonFund > .004) {
      return '自动 · 公共资金';
    }
    return '自动 · ${sourceName(memberId)}';
  }

  Future<void> _pickWalletSourceForEntry(List<LedgerMember> members) async {
    _dismissKeyboard();
    final _WalletSourceSelection? result =
        await showModalBottomSheet<_WalletSourceSelection>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (BuildContext context) => _WalletSourcePickerSheet(
            type: _type,
            members: members,
            commonFund: widget.controller.commonFund,
            memberWallets: widget.controller.memberWallets,
            automatic: !_manualWalletSource,
            selectedMemberId: _manualWalletSourceMemberId,
          ),
        );
    if (!mounted || result == null) return;
    setState(() {
      _preserveIncomeSources = false;
      _manualWalletSource = !result.automatic;
      _manualWalletSourceMemberId = result.memberId;
    });
  }

  List<EntryFunding> _fundingsForSave(double amount) {
    if (_type == EntryType.transfer) {
      return <EntryFunding>[
        EntryFunding(accountId: _accountId, amount: amount),
      ];
    }
    if (_type == EntryType.income && _fundings.isEmpty) {
      return <EntryFunding>[
        EntryFunding(accountId: _accountId, amount: amount),
      ];
    }
    if (_fundings.isEmpty) {
      final List<EntryFunding> suggested = _suggestFundings(amount);
      final int allocated = suggested.fold<int>(
        0,
        (int sum, EntryFunding item) => sum + (item.amount * 100).round(),
      );
      if (allocated != (amount * 100).round()) {
        throw StateError('所有可用账户合计仍不足，请调整金额或使用信用账户');
      }
      return suggested;
    }
    if (_fundings.length == 1) {
      final EntryFunding only = _fundings.first;
      return <EntryFunding>[
        EntryFunding(accountId: only.accountId, amount: amount),
      ];
    }
    final int expected = (amount * 100).round();
    final int actual = _fundings.fold<int>(
      0,
      (int sum, EntryFunding item) => sum + (item.amount * 100).round(),
    );
    if (actual != expected) {
      throw StateError('组合付款合计必须等于账目金额');
    }
    return List<EntryFunding>.from(_fundings);
  }

  // updateEntry reverses the original expense before applying its replacement.
  // Mirror that for validation only. A repeated entry (draft) gets no credit.
  double _availableAccount(LedgerAccount account) {
    var available = account.availableToSpend;
    final original = widget.initial;
    if (original != null && original.type == EntryType.expense) {
      for (final part in original.fundings) {
        if (part.accountId == account.id) available += part.amount;
      }
    }
    return available;
  }

  double _availableWallet(int? id) {
    double available = id == null
        ? widget.controller.commonFund
        : widget.controller.memberWallets[id] ?? 0;
    final original = widget.initial;
    if (original != null && original.type == EntryType.expense) {
      for (final part in original.walletSources) {
        if (part.sourceMemberId == id) available += part.amount;
      }
    }
    return available;
  }

  List<EntryFunding> _suggestFundings(double amount) {
    if (_type == EntryType.income) {
      return [EntryFunding(accountId: _accountId, amount: amount)];
    }
    final List<LedgerAccount> active = widget.controller.accounts
        .where(
          (LedgerAccount account) =>
              !account.archived && account.kind != AccountKind.loan,
        )
        .toList();
    active.sort((LedgerAccount a, LedgerAccount b) {
      if (a.id == _accountId) return -1;
      if (b.id == _accountId) return 1;
      return widget.controller.accounts
          .indexOf(a)
          .compareTo(widget.controller.accounts.indexOf(b));
    });
    int remaining = (amount * 100).round();
    final List<EntryFunding> result = <EntryFunding>[];
    for (final LedgerAccount account in active) {
      final int available = (_availableAccount(account) * 100).round().clamp(
        0,
        remaining,
      );
      if (available <= 0) continue;
      result.add(EntryFunding(accountId: account.id, amount: available / 100));
      remaining -= available;
      if (remaining == 0) return result;
    }
    return result;
  }

  List<MemberShare> _memberSharesForSave(double amount) {
    if (_members.isEmpty) return const <MemberShare>[];
    final int totalMinor = (amount * 100).round();
    if (_customPayerSplit) {
      final List<MemberShare> custom = _members
          .map(
            (int memberId) => MemberShare(
              memberId: memberId,
              amount: _customPayerAmounts[memberId] ?? 0,
            ),
          )
          .where((MemberShare share) => share.amount > 0)
          .toList();
      final int customTotal = custom.fold<int>(
        0,
        (int sum, MemberShare share) => sum + (share.amount * 100).round(),
      );
      if (customTotal == totalMinor) return custom;
      // A hidden editor must never prevent changing the amount of pooled income.
      if (!_publicIncome && _members.length > 1) {
        throw StateError(
          _type == EntryType.income ? '自定义归属金额合计必须等于账目金额' : '自定义分摊金额合计必须等于账目金额',
        );
      }
    }
    // Changing only a note must not move spare cents to a different member.
    if (_originalEqualShares.isNotEmpty &&
        _originalEqualShares.fold<int>(
              0,
              (sum, share) => sum + (share.amount * 100).round(),
            ) ==
            totalMinor) {
      return _originalEqualShares;
    }
    return equalMemberShares(_members, totalMinor);
  }

  Future<List<WalletSource>?> _walletSourcesForSave(
    double amount,
    List<MemberShare> payerShares,
  ) async {
    if (_type == EntryType.transfer || _type == EntryType.adjustment) {
      return const <WalletSource>[];
    }
    if (_type == EntryType.income && _preserveIncomeSources) {
      final original = widget.initial!;
      if ((original.amount * 100).round() == (amount * 100).round() &&
          original.walletSources.isNotEmpty) {
        return original.walletSources;
      }
    }
    if (_manualWalletSource) {
      if (_type == EntryType.expense) {
        final double available = _availableWallet(_manualWalletSourceMemberId);
        if (available + .004 < amount) {
          final String source = _manualWalletSourceMemberId == null
              ? '公共资金'
              : '${_memberName(widget.controller.members, _manualWalletSourceMemberId)}的荷包';
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('$source余额不足，请更换扣款荷包')));
          return null;
        }
      }
      if (payerShares.isEmpty) {
        return <WalletSource>[
          WalletSource(
            sourceMemberId: _manualWalletSourceMemberId,
            amount: amount,
          ),
        ];
      }
      return payerShares
          .where((share) => share.amount > 0)
          .map(
            (MemberShare share) => WalletSource(
              sourceMemberId: _manualWalletSourceMemberId,
              payerMemberId: share.memberId,
              amount: share.amount,
            ),
          )
          .toList();
    }
    if (_type == EntryType.income) {
      if (payerShares.isEmpty)
        return <WalletSource>[WalletSource(amount: amount)];
      return payerShares
          .where((share) => share.amount > 0)
          .map(
            (MemberShare share) => WalletSource(
              sourceMemberId: share.memberId,
              payerMemberId: share.memberId,
              amount: share.amount,
            ),
          )
          .toList();
    }
    if (payerShares.isEmpty) {
      if (_availableWallet(null) + .004 < amount) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('公共资金不足，请更换扣款荷包')));
        return null;
      }
      return <WalletSource>[WalletSource(amount: amount)];
    }

    final Map<int?, double> used = <int?, double>{};
    final List<WalletSource> result = <WalletSource>[];
    final List<(int, double)> shortages = <(int, double)>[];
    final Set<int> payerIds = payerShares
        .map((MemberShare share) => share.memberId)
        .toSet();
    final String contextRule = payerIds.length == 1 ? 'own' : 'common';
    for (final MemberShare share in payerShares) {
      final String rule = contextRule;
      double shortage = share.amount;
      if (rule == 'common') {
        shortage = _takeAvailableWalletSource(
          sourceMemberId: null,
          payerMemberId: share.memberId,
          requested: shortage,
          used: used,
          result: result,
        );
      }
      shortage = _takeAvailableWalletSource(
        sourceMemberId: share.memberId,
        payerMemberId: share.memberId,
        requested: shortage,
        used: used,
        result: result,
      );
      if (shortage > .004 && rule != 'common') {
        shortage = _takeAvailableWalletSource(
          sourceMemberId: null,
          payerMemberId: share.memberId,
          requested: shortage,
          used: used,
          result: result,
        );
      }
      if (shortage > .004) shortages.add((share.memberId, shortage));
    }
    for (final (int payerId, double initialShortage) in shortages) {
      double remaining = initialShortage;
      while (remaining > .004) {
        final _WalletSourceChoice? choice = await _pickWalletSource(
          payerId: payerId,
          remaining: remaining,
          used: used,
        );
        if (choice == null || !mounted) return null;
        final double available =
            _availableWallet(choice.sourceMemberId) -
            (used[choice.sourceMemberId] ?? 0);
        final double take = remaining < available ? remaining : available;
        if (take <= .004) return null;
        result.add(
          WalletSource(
            sourceMemberId: choice.sourceMemberId,
            payerMemberId: payerId,
            amount: take,
          ),
        );
        used.update(
          choice.sourceMemberId,
          (double value) => value + take,
          ifAbsent: () => take,
        );
        remaining -= take;
      }
    }
    return result;
  }

  double _takeAvailableWalletSource({
    required int? sourceMemberId,
    required int payerMemberId,
    required double requested,
    required Map<int?, double> used,
    required List<WalletSource> result,
  }) {
    if (requested <= .004) return 0;
    final double balance = _availableWallet(sourceMemberId);
    final double available = balance - (used[sourceMemberId] ?? 0);
    final double take = requested < available ? requested : available;
    if (take <= .004) return requested;
    result.add(
      WalletSource(
        sourceMemberId: sourceMemberId,
        payerMemberId: payerMemberId,
        amount: take,
      ),
    );
    used.update(
      sourceMemberId,
      (double value) => value + take,
      ifAbsent: () => take,
    );
    return requested - take;
  }

  Future<_WalletSourceChoice?> _pickWalletSource({
    required int payerId,
    required double remaining,
    required Map<int?, double> used,
  }) async {
    final List<LedgerMember> members = widget.controller.members
        .where((LedgerMember member) => !member.archived)
        .toList();
    final String payerName = _memberName(members, payerId);
    final List<_WalletSourceChoice> choices = <_WalletSourceChoice>[];
    final double commonAvailable = _availableWallet(null) - (used[null] ?? 0);
    if (commonAvailable > .004) {
      choices.add(
        _WalletSourceChoice(label: '公共资金', available: commonAvailable),
      );
    }
    for (final LedgerMember member in members) {
      if (member.id == payerId) continue;
      final double available =
          _availableWallet(member.id) - (used[member.id] ?? 0);
      if (available <= .004) continue;
      choices.add(
        _WalletSourceChoice(
          sourceMemberId: member.id,
          label: '${member.name}的荷包',
          available: available,
        ),
      );
    }
    if (choices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$payerName 还差 ¥${remaining.toStringAsFixed(2)}，没有可用扣款荷包',
          ),
        ),
      );
      return null;
    }
    return showModalBottomSheet<_WalletSourceChoice>(
      context: context,
      useSafeArea: true,
      builder: (BuildContext context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
            child: Text(
              '${payerName}的荷包还差 ¥${remaining.toStringAsFixed(2)}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: Text('选择实际从哪里出钱；使用其他成员荷包会产生借款'),
          ),
          ...choices.map(
            (_WalletSourceChoice choice) => ListTile(
              leading: Icon(
                choice.sourceMemberId == null
                    ? Icons.groups_outlined
                    : Icons.account_balance_wallet_outlined,
              ),
              title: Text(choice.label),
              subtitle: Text('可用 ¥${choice.available.toStringAsFixed(2)}'),
              onTap: () => Navigator.pop(context, choice),
            ),
          ),
        ],
      ),
    );
  }

  String? _validateLocalFundings(List<EntryFunding> fundings) {
    if (_type == EntryType.income) return null;
    final Map<int, double> requested = <int, double>{};
    for (final EntryFunding funding in fundings) {
      requested.update(
        funding.accountId,
        (double value) => value + funding.amount,
        ifAbsent: () => funding.amount,
      );
    }
    for (final MapEntry<int, double> item in requested.entries) {
      final LedgerAccount? account = widget.controller.accounts
          .where((LedgerAccount value) => value.id == item.key)
          .firstOrNull;
      if (account == null || account.archived) return '所选账户不可用';
      if (account.kind == AccountKind.loan) return '贷款账户不能直接用于支付';
      final double available = _availableAccount(account);
      if (item.value - available > .004) {
        return '所选账户资金不足，请调整账户或使用组合付款';
      }
    }
    return null;
  }

  String _fundingSummary(
    List<LedgerAccount> accounts,
    LedgerAccount? fallback,
  ) {
    if (_fundings.isEmpty) return fallback?.name ?? '请选择';
    String label(EntryFunding funding) {
      final String account =
          accounts
              .where((LedgerAccount item) => item.id == funding.accountId)
              .map((LedgerAccount item) => item.name)
              .firstOrNull ??
          '未知账户';
      return '$account ¥${funding.amount.toStringAsFixed(2)}';
    }

    if (_fundings.length == 1) return label(_fundings.first);
    return _fundings.map(label).join(' + ');
  }

  Future<void> _editFundings({required List<LedgerAccount> accounts}) async {
    _dismissKeyboard();
    final double? amount = evaluateAmountExpression(_amountController.text);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先输入账目金额')));
      return;
    }
    final List<EntryFunding>? result =
        await showModalBottomSheet<List<EntryFunding>>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (BuildContext context) => _FundingEditorSheet(
            total: amount,
            type: _type,
            accounts: accounts,
            initial: _fundings.isEmpty ? _suggestFundings(amount) : _fundings,
          ),
        );
    if (!mounted || result == null || result.isEmpty) return;
    setState(() {
      _fundings
        ..clear()
        ..addAll(result);
      _accountId = result.first.accountId;
    });
  }

  LedgerAccount? _findAccount(List<LedgerAccount> accounts, int? id) {
    for (final LedgerAccount account in accounts) {
      if (account.id == id) return account;
    }
    return null;
  }

  IconData _categoryIconFor(List<LedgerCategory> categories) {
    for (final LedgerCategory category in categories) {
      if (category.name == _category) {
        return _categoryIcon(category.icon, category.name);
      }
    }
    return Icons.sell_outlined;
  }

  void _changeType(EntryType value) {
    setState(() {
      if (_type != value) {
        _preserveIncomeSources = false;
        _manualWalletSource = value == EntryType.income;
        _manualWalletSourceMemberId = null;
      }
      if (_type != value) _fundings.clear();
      _type = value;
      if (_type == EntryType.transfer) {
        _recurring = false;
        if (_toAccountId == null || _toAccountId == _accountId) {
          _toAccountId = widget.controller.accounts
              .where(
                (LedgerAccount account) =>
                    !account.archived && account.id != _accountId,
              )
              .firstOrNull
              ?.id;
        }
      } else {
        final List<LedgerCategory> available = widget.controller.categoriesFor(
          _type,
          memberId: _recorders.length == 1 ? _recorders.first : null,
        );
        if (!available.any((item) => item.name == _category) &&
            available.isNotEmpty) {
          _category = available.first.name;
        }
      }
    });
  }

  Future<void> _addCategory([LedgerCategory? existing]) async {
    _dismissKeyboard();
    final TextEditingController name = TextEditingController(
      text: existing?.name ?? '',
    );
    String group = categoryIconGroups.keys.first;
    for (final MapEntry<String, List<String>> item
        in categoryIconGroups.entries) {
      if (item.value.contains(existing?.icon)) {
        group = item.key;
        break;
      }
    }
    String icon = existing?.icon ?? categoryIconGroups[group]!.first;
    int? categoryMemberId = existing?.memberId;
    final bool? save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) => FractionallySizedBox(
          heightFactor: .88,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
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
                          existing == null ? '自定义标签' : '编辑标签',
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
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: TextField(
                    controller: name,
                    autofocus: false,
                    decoration: const InputDecoration(
                      labelText: '名称',
                      hintText: '如：宠物',
                    ),
                  ),
                ),
                if (_recorders.length == 1)
                  SwitchListTile(
                    title: const Text('记录专属标签'),
                    subtitle: Text(
                      categoryMemberId == null
                          ? '所有成员都可以使用'
                          : '仅 ${_memberName(widget.controller.members, categoryMemberId)} 使用',
                    ),
                    value: categoryMemberId != null,
                    onChanged: (bool value) => update(
                      () => categoryMemberId = value ? _recorders.first : null,
                    ),
                  ),
                SizedBox(
                  height: 46,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: categoryIconGroups.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (BuildContext context, int index) {
                      final String item = categoryIconGroups.keys.elementAt(
                        index,
                      );
                      final bool selected = item == group;
                      return ChoiceChip(
                        label: Text(item),
                        selected: selected,
                        showCheckmark: false,
                        onSelected: (_) => update(() {
                          group = item;
                          final List<String> icons = categoryIconGroups[group]!;
                          if (!icons.contains(icon)) icon = icons.first;
                        }),
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 22),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 6,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                        ),
                    itemCount: categoryIconGroups[group]!.length,
                    itemBuilder: (BuildContext context, int index) {
                      final String item = categoryIconGroups[group]![index];
                      final bool selected = icon == item;
                      return InkWell(
                        onTap: () => update(() => icon = item),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          decoration: BoxDecoration(
                            color: selected
                                ? Theme.of(
                                    context,
                                  ).colorScheme.primary.withValues(alpha: .12)
                                : Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Icon(categoryIconFromKey(item), size: 22),
                        ),
                      );
                    },
                  ),
                ),
                if (existing != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: () async {
                          if (await _deleteCategory(existing)) {
                            if (context.mounted) Navigator.pop(context);
                          }
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.expense,
                        ),
                        child: const Text('删除标签'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted) _dismissKeyboard();
    final String value = name.text.trim();
    if (save != true || value.isEmpty) return;
    if (widget.controller.categories.any(
      (item) => item.name == value && item.name != existing?.name,
    )) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('标签已存在')));
      }
      return;
    }
    if (existing == null) {
      await widget.controller.addCategory(
        value,
        _type,
        icon,
        memberId: categoryMemberId,
      );
    } else {
      await widget.controller.updateCategory(
        existing.name,
        value,
        icon,
        memberId: categoryMemberId,
      );
    }
    if (mounted) setState(() => _category = value);
  }

  Future<bool> _deleteCategory(LedgerCategory category) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除标签「${category.name}」？'),
        content: const Text('已有账目仍会保留标签名称。'),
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
    if (confirmed != true) return false;
    await widget.controller.archiveCategory(category.name);
    final List<LedgerCategory> remaining = widget.controller.categoriesFor(
      _type,
    );
    if (mounted && remaining.isNotEmpty) {
      setState(() => _category = remaining.first.name);
    }
    return true;
  }

  String _memberSummary(List<LedgerMember> members) {
    final List<String> selected = members
        .where((LedgerMember member) => _members.contains(member.id))
        .map((LedgerMember member) => member.name)
        .toList();
    if (selected.isEmpty) {
      return _type == EntryType.income ? '公共资金' : '未指定';
    }
    if (selected.length == members.length) return '全体成员';
    if (selected.length <= 2) return selected.join('、');
    return '${selected.take(2).join('、')}等${selected.length}人';
  }

  Future<void> _pickDateTime() async {
    _dismissKeyboard();
    final DateTime now = DateTime.now();
    final DateTime? selectedDate = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(1970),
      lastDate: DateTime(now.year, now.month, now.day),
      initialEntryMode: DatePickerEntryMode.calendar,
      helpText: '选择日期',
      cancelText: '取消',
      confirmText: '下一步',
      switchToInputEntryModeIcon: const Icon(Icons.keyboard_alt_outlined),
    );
    if (!mounted || selectedDate == null) return;
    final TimeOfDay? selectedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
      initialEntryMode: TimePickerEntryMode.dial,
      orientation: Orientation.portrait,
      helpText: '选择时间',
      cancelText: '取消',
      confirmText: '确定',
      switchToInputEntryModeIcon: const Icon(Icons.keyboard_alt_outlined),
    );
    if (!mounted || selectedTime == null) return;
    final DateTime selected = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      selectedTime.hour,
      selectedTime.minute,
    );
    if (selected.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('时间不能超过现在')));
      return;
    }
    setState(() => _occurredAt = selected);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dismissKeyboard();
    });
  }

  void _dismissKeyboard() {
    _amountFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }
}

class _TypeTabs extends StatelessWidget {
  const _TypeTabs({required this.selected, required this.onSelected});
  final EntryType selected;
  final ValueChanged<EntryType> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    width: 300,
    margin: const EdgeInsets.symmetric(horizontal: 26),
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children:
          const <EntryType>[
                EntryType.expense,
                EntryType.income,
                EntryType.transfer,
              ]
              .map(
                (EntryType value) => Expanded(
                  child: InkWell(
                    onTap: () => onSelected(value),
                    borderRadius: BorderRadius.circular(8),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        color: selected == value
                            ? Theme.of(context).colorScheme.surface
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: selected == value
                            ? const <BoxShadow>[
                                BoxShadow(
                                  color: Color(0x16000000),
                                  blurRadius: 4,
                                  offset: Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Text(
                        switch (value) {
                          EntryType.expense => '支出',
                          EntryType.income => '收入',
                          EntryType.transfer => '转账',
                          EntryType.adjustment => '调整',
                        },
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: selected == value
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
    ),
  );
}

class _AmountBox extends StatelessWidget {
  const _AmountBox({
    required this.controller,
    required this.focusNode,
    required this.category,
    required this.icon,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final String category;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final Color accent = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.fromLTRB(17, 14, 17, 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accent),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  category,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Text(
                  '¥',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: false,
                  autocorrect: false,
                  enableSuggestions: false,
                  textAlign: TextAlign.right,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  style: const TextStyle(
                    fontSize: 38,
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: const InputDecoration(
                    hintText: '0.00',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid({
    required this.categories,
    required this.selected,
    required this.onSelected,
    required this.onAdd,
    required this.onLongPress,
  });
  final List<LedgerCategory> categories;
  final String selected;
  final ValueChanged<String> onSelected;
  final VoidCallback onAdd;
  final ValueChanged<LedgerCategory> onLongPress;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 286),
    child: GridView.builder(
      key: ValueKey<int>(categories.length),
      shrinkWrap: true,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(2, 15, 2, 8),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisExtent:
            70 +
            (MediaQuery.textScalerOf(context).scale(12) - 12).clamp(0, 100) *
                1.6,
        crossAxisSpacing: 5,
        mainAxisSpacing: 6,
      ),
      itemCount: categories.length + 1,
      itemBuilder: (BuildContext context, int index) {
        if (index == categories.length) {
          return InkWell(
            onTap: onAdd,
            borderRadius: BorderRadius.circular(14),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.add, size: 22),
                ),
                const SizedBox(height: 4),
                const Text('自定义', style: TextStyle(fontSize: 12)),
              ],
            ),
          );
        }
        final LedgerCategory category = categories[index];
        final bool active = category.name == selected;
        return InkWell(
          onTap: () => onSelected(category.name),
          onLongPress: () => onLongPress(category),
          borderRadius: BorderRadius.circular(14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: active
                      ? Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: .10)
                      : Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: active
                        ? Theme.of(context).colorScheme.primary
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Icon(
                  _categoryIcon(category.icon, category.name),
                  size: 22,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                category.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _PickerField extends StatelessWidget {
  const _PickerField({
    required this.title,
    required this.value,
    required this.onTap,
    this.helpText,
    this.showTapEffect = true,
  });
  final String title;
  final String value;
  final VoidCallback onTap;
  final String? helpText;
  final bool showTapEffect;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 8),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(14),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      overlayColor: showTapEffect
          ? null
          : const WidgetStatePropertyAll<Color>(Colors.transparent),
      splashFactory: showTapEffect ? null : NoSplash.splashFactory,
      onTap: () {
        FocusManager.instance.primaryFocus?.unfocus();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: <Widget>[
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (helpText != null) ...<Widget>[
              const SizedBox(width: 3),
              IconButton(
                tooltip: '查看$title说明',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: const EdgeInsets.all(3),
                iconSize: 17,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                icon: const Icon(Icons.help_outline_rounded),
                onPressed: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  showDialog<void>(
                    context: context,
                    builder: (BuildContext context) => AlertDialog(
                      title: Text(title),
                      content: Text(helpText!),
                      actions: <Widget>[
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('知道了'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    ),
  );
}

class _WalletSourceChoice {
  const _WalletSourceChoice({
    required this.label,
    required this.available,
    this.sourceMemberId,
  });
  final int? sourceMemberId;
  final String label;
  final double available;
}

class _WalletSourceSelection {
  const _WalletSourceSelection({required this.automatic, this.memberId});

  final bool automatic;
  final int? memberId;
}

class _PayerSplitResult {
  const _PayerSplitResult({required this.custom, required this.amounts});
  final bool custom;
  final Map<int, double> amounts;
}

class _PayerSplitSheet extends StatefulWidget {
  const _PayerSplitSheet({
    required this.title,
    required this.total,
    required this.members,
    required this.initial,
  });

  final String title;
  final double total;
  final List<LedgerMember> members;
  final Map<int, double> initial;

  @override
  State<_PayerSplitSheet> createState() => _PayerSplitSheetState();
}

class _PayerSplitSheetState extends State<_PayerSplitSheet> {
  bool _edited = false;
  final Map<int, TextEditingController> _inputs =
      <int, TextEditingController>{};

  @override
  void initState() {
    super.initState();
    for (final LedgerMember member in widget.members) {
      _inputs[member.id] = TextEditingController(
        text: (widget.initial[member.id] ?? 0).toStringAsFixed(2),
      );
    }
  }

  @override
  void dispose() {
    for (final TextEditingController input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double total = _inputs.values.fold<double>(
      0,
      (double sum, TextEditingController input) =>
          sum + (double.tryParse(input.text) ?? 0),
    );
    final bool complete =
        (total - widget.total).abs() < .005 &&
        _inputs.values.every((input) {
          final value = double.tryParse(input.text);
          return value != null &&
              value.isFinite &&
              value >= 0 &&
              (value * 100 - (value * 100).round()).abs() < .000001;
        });
    return FractionallySizedBox(
      heightFactor: .72,
      child: Column(
        children: <Widget>[
          SizedBox(
            height: 56,
            child: Row(
              children: <Widget>[
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
                Expanded(
                  child: Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: '完成',
                  onPressed: complete
                      ? () => Navigator.pop(
                          context,
                          !_edited
                              ? null
                              : _PayerSplitResult(
                                  custom: true,
                                  amounts: <int, double>{
                                    for (final MapEntry<
                                          int,
                                          TextEditingController
                                        >
                                        item
                                        in _inputs.entries)
                                      item.key:
                                          double.tryParse(item.value.text) ?? 0,
                                  },
                                ),
                        )
                      : null,
                  icon: const Icon(Icons.check),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const _PayerSplitResult(custom: false, amounts: {}),
            ),
            child: const Text('改为自动均分'),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              '分别填写每位成员的金额，合计需等于账目金额',
              style: TextStyle(fontSize: 12, color: Color(0xFF8A9099)),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              children: widget.members.map((LedgerMember member) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: _inputs[member.id],
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: member.name,
                      prefixText: '¥ ',
                    ),
                    onChanged: (_) => setState(() => _edited = true),
                  ),
                );
              }).toList(),
            ),
          ),
          if (!complete)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                '还需调整 ¥${(widget.total - total).abs().toStringAsFixed(2)}',
                style: TextStyle(color: AppTheme.ledgerOf(context).expense),
              ),
            ),
        ],
      ),
    );
  }
}

class _FundingSource {
  const _FundingSource({required this.account, required this.available});

  final LedgerAccount account;
  final double available;

  String get label => account.name;
}

class _FundingDraft {
  _FundingDraft(this.source, double amount)
    : controller = TextEditingController(text: amount.toStringAsFixed(2));

  _FundingSource source;
  final TextEditingController controller;

  double get amount => double.tryParse(controller.text) ?? 0;
  void dispose() => controller.dispose();
}

class _FundingEditorSheet extends StatefulWidget {
  const _FundingEditorSheet({
    required this.total,
    required this.type,
    required this.accounts,
    required this.initial,
  });

  final double total;
  final EntryType type;
  final List<LedgerAccount> accounts;
  final List<EntryFunding> initial;

  @override
  State<_FundingEditorSheet> createState() => _FundingEditorSheetState();
}

class _FundingEditorSheetState extends State<_FundingEditorSheet> {
  final List<_FundingDraft> _rows = <_FundingDraft>[];

  @override
  void initState() {
    super.initState();
    final List<_FundingSource> sources = _sources();
    for (final EntryFunding item in widget.initial) {
      final _FundingSource? source = sources
          .where(
            (_FundingSource candidate) =>
                candidate.account.id == item.accountId,
          )
          .firstOrNull;
      if (source != null) _rows.add(_FundingDraft(source, item.amount));
    }
    if (_rows.isEmpty && sources.isNotEmpty) {
      final double initial = widget.type == EntryType.expense
          ? widget.total.clamp(0, sources.first.available).toDouble()
          : widget.total;
      _rows.add(_FundingDraft(sources.first, initial));
    }
  }

  @override
  void dispose() {
    for (final _FundingDraft row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  List<_FundingSource> _sources() {
    final List<_FundingSource> result = <_FundingSource>[];
    for (final LedgerAccount account in widget.accounts) {
      if (widget.type == EntryType.expense &&
          account.kind == AccountKind.loan) {
        continue;
      }
      final double available = account.availableToSpend;
      if (widget.type == EntryType.expense && available <= 0) continue;
      result.add(_FundingSource(account: account, available: available));
    }
    return result;
  }

  double get _allocated => _rows.fold<double>(
    0,
    (double sum, _FundingDraft row) => sum + row.amount,
  );

  double get _remaining => widget.total - _allocated;

  Future<void> _addOrReplace({int? index}) async {
    final _FundingSource? source = await showModalBottomSheet<_FundingSource>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (BuildContext context) =>
          _FundingSourcePickerSheet(sources: _sources(), type: widget.type),
    );
    if (source == null || !mounted) return;
    setState(() {
      if (index == null) {
        final double suggested = widget.type == EntryType.expense
            ? _remaining.clamp(0, source.available).toDouble()
            : _remaining.clamp(0, widget.total).toDouble();
        _rows.add(_FundingDraft(source, suggested));
      } else {
        _rows[index].source = source;
      }
    });
  }

  void _autoFill() {
    for (final _FundingDraft row in _rows) {
      row.dispose();
    }
    _rows.clear();
    double remaining = widget.total;
    for (final _FundingSource source in _sources()) {
      final double amount = remaining.clamp(0, source.available).toDouble();
      if (amount <= 0) continue;
      _rows.add(_FundingDraft(source, amount));
      remaining -= amount;
      if (remaining <= .004) break;
    }
    setState(() {});
  }

  List<EntryFunding> _result() {
    final Map<int, double> grouped = <int, double>{};
    for (final _FundingDraft row in _rows) {
      if (row.amount <= 0) continue;
      grouped.update(
        row.source.account.id,
        (double value) => value + row.amount,
        ifAbsent: () => row.amount,
      );
    }
    return grouped.entries
        .map(
          (MapEntry<int, double> item) =>
              EntryFunding(accountId: item.key, amount: item.value),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final bool withinAvailable =
        widget.type != EntryType.expense ||
        _rows.every(
          (_FundingDraft row) => row.amount - row.source.available <= .004,
        );
    final bool complete =
        _remaining.abs() < .005 && _rows.isNotEmpty && withinAvailable;
    return FractionallySizedBox(
      heightFactor: _rows.length <= 1
          ? .58
          : _rows.length == 2
          ? .74
          : .9,
      child: Column(
        children: <Widget>[
          SizedBox(
            height: 56,
            child: Row(
              children: <Widget>[
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
                Expanded(
                  child: Text(
                    widget.type == EntryType.expense ? '选择付款账户' : '选择收款账户',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: '完成',
                  onPressed: complete
                      ? () => Navigator.pop(context, _result())
                      : null,
                  icon: const Icon(Icons.check),
                ),
              ],
            ),
          ),
          if (widget.type == EntryType.expense &&
              !complete &&
              withinAvailable &&
              _remaining > .004)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: TextButton.icon(
                onPressed: _autoFill,
                icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                label: Text('还需 ¥${_remaining.toStringAsFixed(2)} · 按账户顺序自动补足'),
              ),
            ),
          if (!(widget.type == EntryType.expense &&
              !complete &&
              withinAvailable &&
              _remaining > .004))
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: Text(
                complete
                    ? '已分配 ¥${widget.total.toStringAsFixed(2)}'
                    : !withinAvailable
                    ? '有账户超过可用余额'
                    : '已多分配 ¥${(-_remaining).toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 12,
                  color: complete
                      ? const Color(0xFF8A9099)
                      : AppTheme.ledgerOf(context).expense,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              itemCount: _rows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (BuildContext context, int index) {
                final _FundingDraft row = _rows[index];
                return Material(
                  color: Theme.of(
                    context,
                  ).colorScheme.surfaceContainerHighest.withValues(alpha: .45),
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => _addOrReplace(index: index),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 5,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      CircleAvatar(
                                        radius: 17,
                                        backgroundColor: Theme.of(context)
                                            .colorScheme
                                            .primary
                                            .withValues(alpha: .11),
                                        child: Icon(
                                          _entryAccountIcon(
                                            row.source.account.icon,
                                          ),
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.primary,
                                          size: 18,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          row.source.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right,
                                        size: 18,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.primary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (_rows.length > 1)
                              IconButton(
                                tooltip: '移除此账户',
                                onPressed: () => setState(() {
                                  _rows.removeAt(index).dispose();
                                }),
                                icon: const Icon(Icons.close, size: 20),
                              ),
                          ],
                        ),
                        if (widget.type == EntryType.expense)
                          Padding(
                            padding: const EdgeInsets.only(left: 44, top: 2),
                            child: Text(
                              '可用 ¥${row.source.available.toStringAsFixed(2)}',
                              style: TextStyle(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            Text(
                              widget.type == EntryType.expense
                                  ? '本次扣款'
                                  : '本次入账',
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            SizedBox(
                              width: 148,
                              child: TextField(
                                controller: row.controller,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                textAlign: TextAlign.end,
                                decoration: const InputDecoration(
                                  prefixText: '¥ ',
                                  isDense: true,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (_remaining > .004)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: OutlinedButton.icon(
                onPressed: _addOrReplace,
                icon: const Icon(Icons.add),
                label: const Text('添加账户'),
              ),
            ),
        ],
      ),
    );
  }
}

class _WalletSourcePickerSheet extends StatefulWidget {
  const _WalletSourcePickerSheet({
    required this.type,
    required this.members,
    required this.commonFund,
    required this.memberWallets,
    required this.automatic,
    required this.selectedMemberId,
  });

  final EntryType type;
  final List<LedgerMember> members;
  final double commonFund;
  final Map<int, double> memberWallets;
  final bool automatic;
  final int? selectedMemberId;

  @override
  State<_WalletSourcePickerSheet> createState() =>
      _WalletSourcePickerSheetState();
}

class _WalletSourcePickerSheetState extends State<_WalletSourcePickerSheet> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = _search.text.trim().toLowerCase();
    final String automaticTitle = widget.type == EntryType.expense
        ? '按支出归属自动选择'
        : '跟随收入归属';
    final bool showAutomatic =
        query.isEmpty || automaticTitle.toLowerCase().contains(query);
    final bool showCommon =
        query.isEmpty || '公共资金'.toLowerCase().contains(query);
    final List<LedgerMember> filteredMembers = widget.members
        .where(
          (LedgerMember member) =>
              member.name.toLowerCase().contains(query) ||
              '${member.name}的荷包'.toLowerCase().contains(query),
        )
        .toList();
    final bool empty = !showAutomatic && !showCommon && filteredMembers.isEmpty;
    final double height = (MediaQuery.sizeOf(context).height * .72)
        .clamp(360.0, 620.0)
        .toDouble();
    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height,
        child: Column(
          children: <Widget>[
            _PickerSheetHeader(
              title: widget.type == EntryType.expense ? '选择扣款荷包' : '选择入账荷包',
              onClose: () => Navigator.pop(context),
            ),
            _PickerSearchField(
              controller: _search,
              hintText: '搜索荷包',
              onChanged: () => setState(() {}),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: empty
                  ? const _PickerEmpty(message: '没有匹配的荷包')
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      children: <Widget>[
                        if (showAutomatic)
                          _SelectorRow(
                            icon: Icons.auto_awesome_outlined,
                            title: automaticTitle,
                            subtitle: widget.type == EntryType.expense
                                ? '单人优先成员荷包，多人或全体优先公共资金'
                                : '收入进入归属成员的荷包；未指定则进入公共资金',
                            selected: widget.automatic,
                            onTap: () => Navigator.pop(
                              context,
                              const _WalletSourceSelection(automatic: true),
                            ),
                          ),
                        if (showCommon)
                          _SelectorRow(
                            icon: Icons.groups_outlined,
                            title: '公共资金',
                            subtitle:
                                '当前 ¥${widget.commonFund.toStringAsFixed(2)}',
                            selected:
                                !widget.automatic &&
                                widget.selectedMemberId == null,
                            onTap: () => Navigator.pop(
                              context,
                              const _WalletSourceSelection(
                                automatic: false,
                                memberId: null,
                              ),
                            ),
                          ),
                        ...filteredMembers.map(
                          (LedgerMember member) => _SelectorRow(
                            color: Color(member.colorValue),
                            title: '${member.name}的荷包',
                            subtitle:
                                '当前 ¥${(widget.memberWallets[member.id] ?? 0).toStringAsFixed(2)}',
                            selected:
                                !widget.automatic &&
                                widget.selectedMemberId == member.id,
                            onTap: () => Navigator.pop(
                              context,
                              _WalletSourceSelection(
                                automatic: false,
                                memberId: member.id,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FundingSourcePickerSheet extends StatefulWidget {
  const _FundingSourcePickerSheet({required this.sources, required this.type});
  final List<_FundingSource> sources;
  final EntryType type;

  @override
  State<_FundingSourcePickerSheet> createState() =>
      _FundingSourcePickerSheetState();
}

class _FundingSourcePickerSheetState extends State<_FundingSourcePickerSheet> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = _search.text.trim().toLowerCase();
    final List<_FundingSource> filtered = widget.sources
        .where(
          (_FundingSource item) => item.label.toLowerCase().contains(query),
        )
        .toList();
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * .72).clamp(360, 620),
      child: Column(
        children: <Widget>[
          _PickerSheetHeader(
            title: '选择账户',
            onClose: () => Navigator.pop(context),
          ),
          _PickerSearchField(
            controller: _search,
            hintText: '搜索账户',
            onChanged: () => setState(() {}),
          ),
          Expanded(
            child: filtered.isEmpty
                ? const _PickerEmpty(message: '没有匹配的账户')
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                    itemCount: filtered.length,
                    itemBuilder: (BuildContext context, int index) {
                      final _FundingSource item = filtered[index];
                      return _SelectorRow(
                        icon: _entryAccountIcon(item.account.icon),
                        title: item.label,
                        subtitle: widget.type == EntryType.expense
                            ? '可用 ¥${item.available.toStringAsFixed(2)}'
                            : '收入将进入这个账户',
                        selected: false,
                        onTap: () => Navigator.pop(context, item),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _AccountPickerSheet extends StatefulWidget {
  const _AccountPickerSheet({
    required this.title,
    required this.accounts,
    required this.selectedId,
    this.excludedId,
  });

  final String title;
  final List<LedgerAccount> accounts;
  final int? selectedId;
  final int? excludedId;

  @override
  State<_AccountPickerSheet> createState() => _AccountPickerSheetState();
}

class _AccountPickerSheetState extends State<_AccountPickerSheet> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = _searchController.text.trim().toLowerCase();
    final List<LedgerAccount> filtered = widget.accounts
        .where((account) => account.name.toLowerCase().contains(query))
        .toList();
    final double height = (MediaQuery.sizeOf(context).height * .72)
        .clamp(360.0, 620.0)
        .toDouble();
    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height,
        child: Column(
          children: <Widget>[
            _PickerSheetHeader(
              title: widget.title,
              onClose: () => Navigator.pop(context),
            ),
            _PickerSearchField(
              controller: _searchController,
              hintText: '搜索账户',
              onChanged: () => setState(() {}),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: filtered.isEmpty
                  ? const _PickerEmpty(message: '没有匹配的账户')
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: filtered.length,
                      itemBuilder: (BuildContext context, int index) {
                        final LedgerAccount account = filtered[index];
                        final bool excluded = account.id == widget.excludedId;
                        return _SelectorRow(
                          icon: _entryAccountIcon(account.icon),
                          title: account.name,
                          subtitle: excluded
                              ? '已选为另一个转账账户'
                              : '余额 ¥${account.balance.toStringAsFixed(2)}',
                          selected: account.id == widget.selectedId,
                          enabled: !excluded,
                          onTap: () => Navigator.pop(context, account.id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemberPickerSheet extends StatefulWidget {
  const _MemberPickerSheet({
    required this.title,
    required this.members,
    required this.selectedIds,
    this.singleSelection = false,
  });

  final String title;
  final List<LedgerMember> members;
  final Set<int> selectedIds;
  final bool singleSelection;

  @override
  State<_MemberPickerSheet> createState() => _MemberPickerSheetState();
}

class _MemberPickerSheetState extends State<_MemberPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  late final Set<int> _selectedIds;

  @override
  void initState() {
    super.initState();
    final Set<int> activeIds = widget.members
        .map((member) => member.id)
        .toSet();
    _selectedIds = widget.selectedIds.intersection(activeIds);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String query = _searchController.text.trim().toLowerCase();
    final List<LedgerMember> filtered = widget.members
        .where((member) => member.name.toLowerCase().contains(query))
        .toList();
    final bool allSelected =
        !widget.singleSelection &&
        widget.members.isNotEmpty &&
        widget.members.every((member) => _selectedIds.contains(member.id));
    final double height = (MediaQuery.sizeOf(context).height * .78)
        .clamp(400.0, 680.0)
        .toDouble();
    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height,
        child: Column(
          children: <Widget>[
            _PickerSheetHeader(
              title: widget.title,
              onClose: () => Navigator.pop(context),
              action: IconButton(
                tooltip: _selectedIds.isEmpty
                    ? '完成'
                    : '完成，已选 ${_selectedIds.length} 人',
                onPressed: () => Navigator.pop(context, _selectedIds),
                icon: const Icon(Icons.check),
              ),
            ),
            _PickerSearchField(
              controller: _searchController,
              hintText: '搜索成员',
              onChanged: () => setState(() {}),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: <Widget>[
                  _SelectorRow(
                    icon: Icons.block_outlined,
                    title: '无选择',
                    selected: _selectedIds.isEmpty,
                    onTap: () => setState(_selectedIds.clear),
                  ),
                  if (!widget.singleSelection)
                    _SelectorRow(
                      icon: Icons.people_outline,
                      title: '全体成员',
                      subtitle: widget.members.isEmpty
                          ? '暂无可用成员'
                          : '共 ${widget.members.length} 人',
                      selected: allSelected,
                      enabled: widget.members.isNotEmpty,
                      onTap: () => setState(() {
                        if (allSelected) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(widget.members.map((member) => member.id));
                        }
                      }),
                    ),
                  if (filtered.isEmpty && query.isNotEmpty)
                    const SizedBox(
                      height: 120,
                      child: _PickerEmpty(message: '没有匹配的成员'),
                    )
                  else
                    ...filtered.map(
                      (LedgerMember member) => _SelectorRow(
                        color: Color(member.colorValue),
                        title: member.name,
                        selected: _selectedIds.contains(member.id),
                        onTap: () => setState(() {
                          if (widget.singleSelection) {
                            if (_selectedIds.contains(member.id)) {
                              _selectedIds.clear();
                            } else {
                              _selectedIds
                                ..clear()
                                ..add(member.id);
                            }
                          } else if (!_selectedIds.add(member.id)) {
                            _selectedIds.remove(member.id);
                          }
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerSheetHeader extends StatelessWidget {
  const _PickerSheetHeader({
    required this.title,
    required this.onClose,
    this.action,
  });

  final String title;
  final VoidCallback onClose;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Row(
      children: <Widget>[
        SizedBox(
          width: 64,
          child: Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              tooltip: '关闭',
              onPressed: onClose,
              icon: const Icon(Icons.close),
            ),
          ),
        ),
        Expanded(
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
        ),
        SizedBox(width: 64, child: action),
      ],
    ),
  );
}

class _PickerSearchField extends StatelessWidget {
  const _PickerSearchField({
    required this.controller,
    required this.hintText,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hintText;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: TextField(
      controller: controller,
      autofocus: false,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: hintText,
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清空',
                onPressed: () {
                  controller.clear();
                  onChanged();
                },
                icon: const Icon(Icons.close, size: 18),
              ),
        isDense: true,
      ),
      onChanged: (_) => onChanged(),
    ),
  );
}

class _PickerEmpty extends StatelessWidget {
  const _PickerEmpty({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

class _SelectorRow extends StatelessWidget {
  const _SelectorRow({
    required this.title,
    required this.selected,
    required this.onTap,
    this.icon,
    this.color,
    this.subtitle,
    this.enabled = true,
  });
  final String title;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? color;
  final String? subtitle;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    enabled: enabled,
    onTap: enabled ? onTap : null,
    leading: color == null
        ? Icon(icon, size: 20)
        : Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
    title: Text(
      title,
      style: TextStyle(fontWeight: selected ? FontWeight.w600 : null),
    ),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing: selected
        ? Icon(
            Icons.check,
            color: Theme.of(context).colorScheme.primary,
            size: 20,
          )
        : const SizedBox(width: 20),
  );
}

IconData _entryAccountIcon(String value) => switch (value) {
  'cash' => Icons.payments_outlined,
  'chat' => Icons.chat_bubble_outline,
  'bank' => Icons.account_balance_outlined,
  'card' => Icons.credit_card,
  'saving' => Icons.savings_outlined,
  'coin' => Icons.monetization_on_outlined,
  'online' => Icons.language,
  'phone' => Icons.phone_android_outlined,
  'piggy' => Icons.savings_outlined,
  'ticket' => Icons.confirmation_number_outlined,
  'investment' => Icons.trending_up,
  'loan' => Icons.request_quote_outlined,
  'house' => Icons.home_work_outlined,
  'car' => Icons.directions_car_outlined,
  'travel' => Icons.flight_takeoff_outlined,
  'digital' => Icons.cloud_outlined,
  'crypto' => Icons.currency_bitcoin,
  'insurance' => Icons.health_and_safety_outlined,
  'business' => Icons.business_center_outlined,
  _ => Icons.account_balance_wallet_outlined,
};

String _formatDateTime(DateTime value) =>
    '${value.year}年${value.month.toString().padLeft(2, '0')}月${value.day.toString().padLeft(2, '0')}日 '
    '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

const Map<String, List<String>> categoryIconGroups = <String, List<String>>{
  '娱乐': <String>[
    'game',
    'movie',
    'music',
    'theater',
    'karaoke',
    'camera',
    'sports',
    'dice',
    'tv',
    'palette',
    'soccer',
    'festival',
    'piano',
    'mic',
    'headphones',
    'puzzle',
  ],
  '饮食': <String>[
    'restaurant',
    'coffee',
    'cake',
    'bottle',
    'fastfood',
    'icecream',
    'breakfast',
    'wine',
    'grocery',
    'bakery',
    'fruit',
    'tea',
    'lunch',
    'dinner',
    'ramen',
    'bar',
  ],
  '医疗': <String>[
    'medical',
    'medicine',
    'hospital',
    'pharmacy',
    'dental',
    'healing',
    'psychology',
    'spa',
    'vaccine',
    'glasses',
    'monitor_heart',
    'blood',
    'accessible',
    'clean_hands',
    'health',
  ],
  '学习': <String>[
    'book',
    'school',
    'language',
    'calculate',
    'science',
    'edit',
    'library',
    'computer',
    'code',
    'graduation',
    'history_edu',
    'quiz',
    'draw',
    'translate',
    'architecture',
    'backpack',
  ],
  '交通': <String>[
    'car',
    'bus',
    'train',
    'subway',
    'bicycle',
    'flight',
    'ship',
    'taxi',
    'motorcycle',
    'parking',
    'walk',
    'scooter',
    'gas_station',
    'toll',
    'traffic',
    'map',
  ],
  '购物': <String>[
    'shopping',
    'cart',
    'bag',
    'store',
    'gift',
    'clothes',
    'beauty',
    'receipt',
    'electronics',
    'furniture',
    'diamond',
    'mall',
    'sell',
    'inventory',
    'redeem',
  ],
  '生活': <String>[
    'home',
    'rent',
    'phone',
    'tools',
    'repair',
    'plant',
    'pet',
    'bolt',
    'laundry',
    'water',
    'lightbulb',
    'wifi',
    'cleaning',
    'trash',
    'delivery',
    'bed',
  ],
  '个人': <String>[
    'fitness',
    'heart',
    'star',
    'child',
    'person',
    'beauty',
    'watch',
    'haircut',
    'meditation',
    'skincare',
    'shower',
    'dry_cleaning',
    'face',
    'hiking',
    'sleep',
  ],
  '家庭': <String>[
    'family',
    'baby',
    'elderly',
    'home',
    'pet',
    'child',
    'toy',
    'kitchen',
    'daycare',
    'family_meal',
    'pregnant',
    'crib',
    'stroller',
    'diversity',
    'home_health',
  ],
  '办公': <String>[
    'work',
    'briefcase',
    'computer',
    'print',
    'email',
    'folder',
    'meeting',
    'calendar',
    'document',
    'analytics',
    'badge',
    'task',
    'event_note',
    'attachment',
    'cloud_upload',
    'support',
  ],
  '金融': <String>[
    'wallet',
    'bank',
    'card',
    'savings',
    'coin',
    'chart',
    'insurance',
    'receipt',
    'red_packet',
    'salary',
    'tip',
    'reimbursement',
    'part_time',
    'currency',
    'percent',
    'paid',
    'price_check',
    'request_quote',
    'discount',
    'atm',
    'donate',
  ],
  '旅行': <String>[
    'hotel',
    'luggage',
    'beach',
    'explore',
    'attractions',
    'museum',
    'travel_explore',
    'landscape',
    'camping',
    'tour',
  ],
  '数码': <String>[
    'smartphone',
    'laptop',
    'tablet',
    'headphones',
    'mouse',
    'keyboard',
    'smartwatch',
    'router',
    'memory',
    'cable',
  ],
  '社交': <String>[
    'chat',
    'groups',
    'contacts',
    'celebration',
    'handshake',
    'forum',
    'send',
    'call',
    'video_call',
    'mood',
  ],
  '其他': <String>[
    'tag',
    'more',
    'key',
    'globe',
    'cloud',
    'repeat',
    'link',
    'flag',
    'lock',
    'bell',
    'help',
    'warning',
    'info',
    'bookmark',
    'place',
    'schedule',
    'qr_code',
  ],
};

IconData _categoryIcon(String? key, String category) =>
    key == null ? _categoryIconByName(category) : categoryIconFromKey(key);

IconData _categoryIconByName(String category) => switch (category) {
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

IconData categoryIconFromKey(String key) => switch (key) {
  'restaurant' => Icons.restaurant_outlined,
  'car' => Icons.directions_car_outlined,
  'shopping' => Icons.shopping_bag_outlined,
  'home' => Icons.home_outlined,
  'game' => Icons.sports_esports_outlined,
  'medical' => Icons.medical_services_outlined,
  'book' => Icons.menu_book_outlined,
  'flight' => Icons.flight_outlined,
  'gift' => Icons.card_giftcard_outlined,
  'salary' => Icons.payments_outlined,
  'chart' => Icons.show_chart,
  'red_packet' => Icons.wallet_giftcard_outlined,
  'tip' => Icons.volunteer_activism_outlined,
  'reimbursement' => Icons.receipt_long_outlined,
  'part_time' => Icons.work_history_outlined,
  'more' => Icons.more_horiz,
  'pet' => Icons.pets_outlined,
  'coffee' => Icons.coffee_outlined,
  'phone' => Icons.phone_android_outlined,
  'fitness' => Icons.fitness_center_outlined,
  'child' => Icons.child_care_outlined,
  'beauty' => Icons.brush_outlined,
  'tools' => Icons.handyman_outlined,
  'plant' => Icons.local_florist_outlined,
  'cake' => Icons.cake_outlined,
  'insurance' => Icons.health_and_safety_outlined,
  'rent' => Icons.key_outlined,
  'heart' => Icons.favorite_border,
  'star' => Icons.star_border,
  'key' => Icons.vpn_key_outlined,
  'bus' => Icons.directions_bus_outlined,
  'train' => Icons.train_outlined,
  'bicycle' => Icons.pedal_bike_outlined,
  'clothes' => Icons.checkroom_outlined,
  'bottle' => Icons.local_drink_outlined,
  'bolt' => Icons.bolt_outlined,
  'music' => Icons.music_note_outlined,
  'movie' => Icons.movie_outlined,
  'hotel' => Icons.hotel_outlined,
  'work' => Icons.work_outline,
  'school' => Icons.school_outlined,
  'baby' => Icons.child_friendly_outlined,
  'repair' => Icons.build_outlined,
  'theater' => Icons.theater_comedy_outlined,
  'karaoke' => Icons.mic_external_on_outlined,
  'camera' => Icons.camera_alt_outlined,
  'sports' => Icons.sports_basketball_outlined,
  'dice' => Icons.casino_outlined,
  'tv' => Icons.tv_outlined,
  'palette' => Icons.palette_outlined,
  'soccer' => Icons.sports_soccer_outlined,
  'fastfood' => Icons.fastfood_outlined,
  'icecream' => Icons.icecream_outlined,
  'breakfast' => Icons.breakfast_dining_outlined,
  'wine' => Icons.wine_bar_outlined,
  'grocery' => Icons.local_grocery_store_outlined,
  'bakery' => Icons.bakery_dining_outlined,
  'fruit' => Icons.eco_outlined,
  'medicine' => Icons.medication_outlined,
  'hospital' => Icons.local_hospital_outlined,
  'pharmacy' => Icons.local_pharmacy_outlined,
  'dental' => Icons.medical_information_outlined,
  'healing' => Icons.healing_outlined,
  'psychology' => Icons.psychology_outlined,
  'spa' => Icons.spa_outlined,
  'vaccine' => Icons.vaccines_outlined,
  'glasses' => Icons.visibility_outlined,
  'language' => Icons.language_outlined,
  'calculate' => Icons.calculate_outlined,
  'science' => Icons.science_outlined,
  'edit' => Icons.edit_outlined,
  'library' => Icons.local_library_outlined,
  'computer' => Icons.computer_outlined,
  'code' => Icons.code,
  'graduation' => Icons.workspace_premium_outlined,
  'subway' => Icons.subway_outlined,
  'ship' => Icons.directions_boat_outlined,
  'taxi' => Icons.local_taxi_outlined,
  'motorcycle' => Icons.two_wheeler_outlined,
  'parking' => Icons.local_parking,
  'cart' => Icons.shopping_cart_outlined,
  'bag' => Icons.shopping_bag_outlined,
  'store' => Icons.storefront_outlined,
  'receipt' => Icons.receipt_long_outlined,
  'electronics' => Icons.devices_other_outlined,
  'furniture' => Icons.chair_outlined,
  'person' => Icons.person_outline,
  'watch' => Icons.watch_outlined,
  'haircut' => Icons.content_cut,
  'meditation' => Icons.self_improvement,
  'skincare' => Icons.face_retouching_natural,
  'family' => Icons.family_restroom_outlined,
  'elderly' => Icons.elderly_outlined,
  'toy' => Icons.toys_outlined,
  'kitchen' => Icons.kitchen_outlined,
  'daycare' => Icons.escalator_warning_outlined,
  'family_meal' => Icons.dining_outlined,
  'briefcase' => Icons.business_center_outlined,
  'print' => Icons.print_outlined,
  'email' => Icons.email_outlined,
  'folder' => Icons.folder_outlined,
  'meeting' => Icons.groups_outlined,
  'calendar' => Icons.calendar_month_outlined,
  'document' => Icons.description_outlined,
  'analytics' => Icons.analytics_outlined,
  'wallet' => Icons.account_balance_wallet_outlined,
  'bank' => Icons.account_balance_outlined,
  'card' => Icons.credit_card_outlined,
  'savings' => Icons.savings_outlined,
  'coin' => Icons.monetization_on_outlined,
  'currency' => Icons.currency_exchange,
  'percent' => Icons.percent,
  'globe' => Icons.public_outlined,
  'cloud' => Icons.cloud_outlined,
  'repeat' => Icons.repeat,
  'link' => Icons.link,
  'flag' => Icons.flag_outlined,
  'lock' => Icons.lock_outline,
  'bell' => Icons.notifications_none,
  'laundry' => Icons.local_laundry_service_outlined,
  'water' => Icons.water_drop_outlined,
  'festival' => Icons.festival_outlined,
  'piano' => Icons.piano_outlined,
  'mic' => Icons.mic_none,
  'headphones' => Icons.headphones_outlined,
  'puzzle' => Icons.extension_outlined,
  'tea' => Icons.emoji_food_beverage_outlined,
  'lunch' => Icons.lunch_dining_outlined,
  'dinner' => Icons.dinner_dining_outlined,
  'ramen' => Icons.ramen_dining_outlined,
  'bar' => Icons.local_bar_outlined,
  'monitor_heart' => Icons.monitor_heart_outlined,
  'blood' => Icons.bloodtype_outlined,
  'accessible' => Icons.accessible_outlined,
  'clean_hands' => Icons.clean_hands_outlined,
  'health' => Icons.health_and_safety_outlined,
  'history_edu' => Icons.history_edu_outlined,
  'quiz' => Icons.quiz_outlined,
  'draw' => Icons.draw_outlined,
  'translate' => Icons.translate,
  'architecture' => Icons.architecture_outlined,
  'backpack' => Icons.backpack_outlined,
  'walk' => Icons.directions_walk_outlined,
  'scooter' => Icons.electric_scooter_outlined,
  'gas_station' => Icons.local_gas_station_outlined,
  'toll' => Icons.toll_outlined,
  'traffic' => Icons.traffic_outlined,
  'map' => Icons.map_outlined,
  'diamond' => Icons.diamond_outlined,
  'mall' => Icons.local_mall_outlined,
  'sell' => Icons.sell_outlined,
  'inventory' => Icons.inventory_2_outlined,
  'redeem' => Icons.redeem_outlined,
  'lightbulb' => Icons.lightbulb_outline,
  'wifi' => Icons.wifi,
  'cleaning' => Icons.cleaning_services_outlined,
  'trash' => Icons.delete_outline,
  'delivery' => Icons.local_shipping_outlined,
  'bed' => Icons.bed_outlined,
  'shower' => Icons.shower_outlined,
  'dry_cleaning' => Icons.dry_cleaning_outlined,
  'face' => Icons.face_outlined,
  'hiking' => Icons.hiking,
  'sleep' => Icons.bedtime_outlined,
  'pregnant' => Icons.pregnant_woman,
  'crib' => Icons.crib_outlined,
  'stroller' => Icons.stroller_outlined,
  'diversity' => Icons.diversity_1_outlined,
  'home_health' => Icons.medical_services_outlined,
  'badge' => Icons.badge_outlined,
  'task' => Icons.task_alt,
  'event_note' => Icons.event_note_outlined,
  'attachment' => Icons.attach_file,
  'cloud_upload' => Icons.cloud_upload_outlined,
  'support' => Icons.support_agent,
  'paid' => Icons.paid_outlined,
  'price_check' => Icons.price_check,
  'request_quote' => Icons.request_quote_outlined,
  'discount' => Icons.discount_outlined,
  'atm' => Icons.local_atm_outlined,
  'donate' => Icons.volunteer_activism_outlined,
  'luggage' => Icons.luggage_outlined,
  'beach' => Icons.beach_access_outlined,
  'explore' => Icons.explore_outlined,
  'attractions' => Icons.attractions_outlined,
  'museum' => Icons.museum_outlined,
  'travel_explore' => Icons.travel_explore,
  'landscape' => Icons.landscape_outlined,
  'camping' => Icons.forest_outlined,
  'tour' => Icons.tour_outlined,
  'smartphone' => Icons.smartphone,
  'laptop' => Icons.laptop_mac,
  'tablet' => Icons.tablet_mac,
  'mouse' => Icons.mouse_outlined,
  'keyboard' => Icons.keyboard_outlined,
  'smartwatch' => Icons.watch_outlined,
  'router' => Icons.router,
  'memory' => Icons.memory,
  'cable' => Icons.cable,
  'chat' => Icons.chat_bubble_outline,
  'groups' => Icons.groups_outlined,
  'contacts' => Icons.contacts_outlined,
  'celebration' => Icons.celebration_outlined,
  'handshake' => Icons.handshake_outlined,
  'forum' => Icons.forum_outlined,
  'send' => Icons.send_outlined,
  'call' => Icons.call_outlined,
  'video_call' => Icons.video_call_outlined,
  'mood' => Icons.mood_outlined,
  'help' => Icons.help_outline,
  'warning' => Icons.warning_amber,
  'info' => Icons.info_outline,
  'bookmark' => Icons.bookmark_border,
  'place' => Icons.place_outlined,
  'schedule' => Icons.schedule,
  'qr_code' => Icons.qr_code_2,
  'tag' => Icons.label_outline,
  _ => Icons.sell_outlined,
};
