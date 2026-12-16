part of 'ledger_repository.dart';

class WalletAllowance {
  WalletAllowance.fromRow(Map<String, Object?> row)
    : uuid = row['uuid'] as String,
      memberId = row['member_id'] as int,
      cents = row['amount_minor'] as int,
      frequency = row['frequency'] as String,
      anchor = DateTime.parse(row['anchor_date'] as String),
      due = DateTime.parse(row['next_due'] as String),
      enabled = row['enabled'] == 1,
      revision = row['revision'] as int,
      lastConfirmed = row['last_confirmed'] as String?;

  final String uuid;
  final int memberId;
  final int cents;
  final String frequency;
  final DateTime anchor;
  final DateTime due;
  final bool enabled;
  final int revision;
  final String? lastConfirmed;

  bool get pending => enabled && !due.isAfter(DateTime.now());
  String get amountLabel => '¥${(cents / 100).toStringAsFixed(2)}';
  String get dueLabel => due.toIso8601String().split('T').first;

  // Preserve the original calendar day across short months and leap years.
  static DateTime onOrAfter(DateTime anchor, String frequency, DateTime from) {
    final day = DateTime(from.year, from.month, from.day);
    if (!anchor.isBefore(day)) return anchor;
    if (frequency == 'day') return day;
    if (frequency == 'week') {
      return DateTime(
        day.year,
        day.month,
        day.day + (anchor.weekday - day.weekday) % 7,
      );
    }
    DateTime clamped(int year, int month) => DateTime(
      year,
      month,
      math.min(anchor.day, DateTime(year, month + 1, 0).day),
    );
    final yearly = frequency == 'year';
    final month = yearly ? anchor.month : day.month;
    final candidate = clamped(day.year, month);
    if (!candidate.isBefore(day)) return candidate;
    return yearly ? clamped(day.year + 1, month) : clamped(day.year, month + 1);
  }
}

extension WalletAllowanceStore on LedgerRepository {
  Future<void> addAllowance({
    required int memberId,
    required int cents,
    required String frequency,
    required DateTime start,
  }) async {
    if (cents <= 0 || cents > 99999999999) throw StateError('请填写有效金额');
    if (!const {'day', 'week', 'month', 'year'}.contains(frequency)) {
      throw StateError('请选择分配周期');
    }
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      await _requireRecipient(txn, memberId);
      final date = _dateKey(start);
      await txn.insert('wallet_allowances', {
        'uuid': _uuid('allowance', DateTime.now().millisecondsSinceEpoch),
        'member_id': memberId,
        'amount_minor': cents,
        'frequency': frequency,
        'anchor_date': date,
        'next_due': date,
      });
    });
  }

  Future<void> _requireRecipient(Transaction txn, int id) async {
    final active = await txn.query(
      'members',
      columns: ['id'],
      where: 'id = ? AND archived_at IS NULL',
      whereArgs: [id],
    );
    if (active.isEmpty) throw StateError('请先恢复或选择未归档的成员');
  }

  Future<void> toggleAllowance(WalletAllowance rule) async {
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      final today = DateTime.now();
      if (!rule.enabled) await _requireRecipient(txn, rule.memberId);
      final due = rule.enabled || rule.due.isAfter(today)
          ? rule.due
          : WalletAllowance.onOrAfter(rule.anchor, rule.frequency, today);
      final changed = await txn.update(
        'wallet_allowances',
        {
          'enabled': rule.enabled ? 0 : 1,
          'revision': rule.revision + 1,
          'next_due': _dateKey(due),
        },
        where: 'uuid = ? AND revision = ?',
        whereArgs: [rule.uuid, rule.revision],
      );
      if (changed != 1) throw StateError('计划已变更，请刷新');
    });
  }

  Future<void> deleteAllowance(WalletAllowance rule) async {
    final db = await _appDatabase.database;
    final changed = await db.delete(
      'wallet_allowances',
      where: 'uuid = ? AND revision = ?',
      whereArgs: [rule.uuid, rule.revision],
    );
    if (changed != 1) throw StateError('计划已变更，请刷新');
  }

  Future<void> confirmAllowance(WalletAllowance rule) async {
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      final now = DateTime.now();
      if (!rule.enabled || rule.due.isAfter(now)) throw StateError('当前没有待分配金额');
      await _requireRecipient(txn, rule.memberId);
      final next = WalletAllowance.onOrAfter(
        rule.anchor,
        rule.frequency,
        DateTime(now.year, now.month, now.day + 1),
      );
      // Claim exactly the displayed occurrence. All writes roll back together.
      final changed = await txn.update(
        'wallet_allowances',
        {
          'next_due': _dateKey(next),
          'last_confirmed': _dateKey(now),
          'revision': rule.revision + 1,
        },
        where:
            'uuid = ? AND revision = ? AND enabled = 1 AND next_due = ? AND member_id = ? AND amount_minor = ?',
        whereArgs: [
          rule.uuid,
          rule.revision,
          rule.dueLabel,
          rule.memberId,
          rule.cents,
        ],
      );
      if (changed != 1) throw StateError('本期已处理或计划已变更');
      final stamp = now.millisecondsSinceEpoch;
      final deducted = await txn.rawUpdate(
        'UPDATE wallet_state SET common_balance_minor = common_balance_minor - ?, updated_at = ? WHERE id = 1 AND common_balance_minor >= ?',
        [rule.cents, stamp, rule.cents],
      );
      if (deducted != 1) throw StateError('公共资金不足，本期仍待分配');
      await txn.rawInsert(
        'INSERT OR IGNORE INTO member_wallets(member_id, balance_minor, updated_at) VALUES (?, 0, ?)',
        [rule.memberId, stamp],
      );
      final added = await txn.rawUpdate(
        'UPDATE member_wallets SET balance_minor = balance_minor + ?, updated_at = ? WHERE member_id = ?',
        [rule.cents, stamp, rule.memberId],
      );
      if (added != 1) throw StateError('未找到成员荷包');
    });
  }
}
