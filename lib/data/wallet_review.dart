part of 'ledger_repository.dart';

/// A proposed change of wallet ownership, independent of bank transactions.
/// Matching expenses are possibilities only. Money is fungible.
class WalletReview {
  WalletReview(
    this.income,
    Iterable<LedgerEntry> expenses,
    this.balances,
    this.common,
  ) : expenses = List.unmodifiable(expenses) {
    if (!hasMemberIncome(income)) throw StateError('请选择存入成员荷包的收入');
    final ids = <int>{};
    for (final entry in [income, ...this.expenses]) {
      if (!ids.add(entry.id) ||
          (entry != income && !canInclude(income, entry))) {
        throw StateError('请核对所选支出，代付和无关荷包不能一起修改');
      }
      var total = 0;
      for (final source in entry.walletSources) {
        final cents = (source.amount * 100).round();
        if (cents <= 0) throw StateError('荷包明细金额无效');
        total += cents;
        final id = source.sourceMemberId;
        if (id == null) continue;
        if (!balances.containsKey(id)) throw StateError('请先核对已归档成员');
        deltas[id] = (deltas[id] ?? 0) + (entry == income ? -cents : cents);
      }
      if (total != (entry.amount * 100).round())
        throw StateError('荷包明细不完整，请先核对原账');
    }
  }

  final LedgerEntry income;
  final List<LedgerEntry> expenses;
  final Map<int, int> balances;
  final int common;
  final deltas = <int, int>{};
  int get nextCommon =>
      common - deltas.values.fold<int>(0, (sum, value) => sum + value);
  int after(int id) => balances[id]! + deltas[id]!;
  bool get valid =>
      nextCommon >= 0 && deltas.keys.every((id) => after(id) >= 0);

  static bool hasMemberIncome(LedgerEntry e) =>
      e.type == EntryType.income && e.walletSources.any((s) => !s.common);

  static bool canInclude(LedgerEntry income, LedgerEntry expense) {
    if (expense.type != EntryType.expense) return false;
    // A late entry can have a much earlier accounting date.
    if (expense.occurredAt.isBefore(income.occurredAt) &&
        (expense.enteredAt ?? expense.occurredAt).isBefore(
          income.enteredAt ?? income.occurredAt,
        ))
      return false;
    final targets = income.walletSources.map((s) => s.sourceMemberId).toSet();
    final personal = expense.walletSources.where((s) => !s.common);
    return personal.isNotEmpty &&
        personal.every(
          (s) =>
              targets.contains(s.sourceMemberId) &&
              (s.payerMemberId == null || s.sourceMemberId == s.payerMemberId),
        );
  }
}

extension WalletReviewStore on LedgerRepository {
  Future<void> moveIncomeToCommon(WalletReview preview) async {
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      final current = <LedgerEntry>[];
      for (final expected in [preview.income, ...preview.expenses]) {
        final entry = await _entryById(txn, expected.id);
        if (entry == null ||
            !_sameEntryVersion(expected, entry) ||
            (expected.entryUuid != null &&
                entry.entryUuid != expected.entryUuid)) {
          throw StateError('账目已变化，请返回后重新核对');
        }
        if ((await txn.query(
          'member_debts',
          where: 'transaction_id = ?',
          whereArgs: [entry.id],
          limit: 1,
        )).isNotEmpty) {
          throw StateError('包含成员代付，请单独核对');
        }
        current.add(entry);
      }
      final balances = <int, int>{
        for (final row in await txn.rawQuery('''
          SELECT w.member_id, w.balance_minor FROM member_wallets w
          JOIN members m ON m.id = w.member_id WHERE m.archived_at IS NULL
        '''))
          row['member_id'] as int: row['balance_minor'] as int,
      };
      final common = Sqflite.firstIntValue(
        await txn.rawQuery(
          'SELECT common_balance_minor FROM wallet_state WHERE id = 1',
        ),
      );
      if (common == null || common != preview.common)
        throw StateError('公共资金已变化，请重新核对');
      final check = WalletReview(
        current.first,
        current.skip(1),
        balances,
        common,
      );
      for (final id in check.deltas.keys) {
        if (balances[id] != preview.balances[id])
          throw StateError('荷包余额已变化，请重新核对');
      }
      if (!check.valid) throw StateError('变更后余额不足，未修改任何账目');
      final activeTotal = Sqflite.firstIntValue(
        await txn.rawQuery(
          'SELECT COALESCE(SUM(balance_minor),0) FROM accounts WHERE archived_at IS NULL',
        ),
      );
      if (balances.values.fold<int>(common, (sum, c) => sum + c) !=
          activeTotal) {
        throw StateError('账户与荷包合计不一致，请先检查数据');
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final id in check.deltas.keys) {
        await txn.update(
          'member_wallets',
          {'balance_minor': check.after(id), 'updated_at': now},
          where: 'member_id = ?',
          whereArgs: [id],
        );
      }
      await txn.update('wallet_state', {
        'common_balance_minor': check.nextCommon,
        'updated_at': now,
      }, where: 'id = 1');
      for (final entry in current) {
        final changed = await txn.update(
          'transaction_wallet_sources',
          {'source_member_id': null},
          where: 'transaction_id = ? AND source_member_id IS NOT NULL',
          whereArgs: [entry.id],
        );
        if (changed == 0) throw StateError('荷包来源已变化，请重新核对');
        await txn.update(
          'transactions',
          {'updated_at': now},
          where: 'id = ?',
          whereArgs: [entry.id],
        );
        await _insertHistory(
          txn,
          transactionId: entry.id,
          transactionUuid: entry.entryUuid!,
          action: 'updated',
          actorMemberId: entry.recordedByMemberId,
          summary: entry.type == EntryType.income
              ? '核对荷包：收入转入公共资金，同步修改 ${check.expenses.length} 笔支出'
              : '核对荷包：改用公共资金支付',
          occurredAt: now,
        );
      }
    });
  }
}
