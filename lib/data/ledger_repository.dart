import 'dart:convert';
import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../models/ledger_models.dart';
import '../services/tonglv_importer.dart';
import '../utils/member_debt_calculator.dart';
import 'app_database.dart';

part 'wallet_allowances.dart';
part 'wallet_review.dart';

enum BudgetSource { unset, monthly, recurring }

class BudgetMonthData {
  const BudgetMonthData({
    required this.month,
    required this.total,
    required this.categories,
    required this.members,
    required this.source,
    this.recurringSince,
  });

  final DateTime month;
  final double? total;
  final Map<String, double> categories;
  final Map<int, double> members;
  final BudgetSource source;
  final DateTime? recurringSince;

  bool get isSet => total != null && total! > 0;
}

class DataRepairRecord {
  const DataRepairRecord({
    this.latest = true,
    required this.severity,
    required this.issueCode,
    required this.entityType,
    required this.entityId,
    required this.action,
    required this.reason,
    required this.before,
    required this.after,
    required this.createdAt,
  });
  final bool latest;
  final String severity;
  final String issueCode;
  final String entityType;
  final String? entityId;
  final String action;
  final String reason;
  final String? before;
  final String? after;
  final DateTime createdAt;
}

class DataHealthReport {
  const DataHealthReport({
    required this.fixed,
    required this.warnings,
    required this.records,
  });
  final int fixed;
  final int warnings;
  final List<DataRepairRecord> records;
}

class BackupSummary {
  const BackupSummary({
    required this.accounts,
    required this.members,
    required this.entries,
    required this.budgets,
    required this.exportedAt,
    required this.emptyLedger,
  });
  final int accounts;
  final int members;
  final int entries;
  final int budgets;
  final DateTime? exportedAt;
  final bool emptyLedger;
}

class LedgerSnapshot {
  const LedgerSnapshot({
    required this.accounts,
    required this.members,
    required this.memberDebts,
    required this.debtSettlements,
    required this.entries,
    required this.budgetData,
    required this.monthlyBudget,
    required this.dailyReminderEnabled,
    required this.dailyReminderHour,
    required this.dailyReminderMinute,
    required this.categoryBudgets,
    required this.memberBudgets,
    required this.recurringRules,
    this.legacyWalletThrough = 0,
    this.walletAllowances = const <WalletAllowance>[],
    required this.categories,
    required this.multiEnabled,
    required this.currentMemberId,
    required this.memberWallets,
    required this.commonFund,
    required this.splitMode,
    required this.themeMode,
    required this.themeColor,
    required this.voiceEnabled,
    required this.textScale,
    required this.highContrast,
    required this.colorVisionMode,
    required this.readerHints,
    required this.haptics,
    required this.lastBackupAt,
  });

  final List<LedgerAccount> accounts;
  final List<LedgerMember> members;
  final List<MemberDebt> memberDebts;
  final List<MemberDebtSettlement> debtSettlements;
  final List<LedgerEntry> entries;
  final BudgetMonthData budgetData;
  final double monthlyBudget;
  final bool dailyReminderEnabled;
  final int dailyReminderHour;
  final int dailyReminderMinute;
  final Map<String, double> categoryBudgets;
  final Map<int, double> memberBudgets;
  final List<RecurringRule> recurringRules;
  final int legacyWalletThrough;
  final List<WalletAllowance> walletAllowances;
  final List<LedgerCategory> categories;
  final bool multiEnabled;
  final int? currentMemberId;
  final Map<int, double> memberWallets;
  final double commonFund;
  final String splitMode;
  final String themeMode;
  final String themeColor;
  final bool voiceEnabled;
  final double textScale;
  final bool highContrast;
  final String colorVisionMode;
  final bool readerHints;
  final bool haptics;
  final DateTime? lastBackupAt;
}

typedef BalanceBase = ({int actual, int raw, int time, int run});
typedef BalanceReview = ({
  int id,
  String uuid,
  String name,
  bool archived,
  int actual,
  int raw,
  BalanceBase? base,
  bool blocked,
});
typedef _Audit = ({
  List<Map<String, Object?>> accounts,
  Map<int, int> expected,
  Set<int> imported,
  Set<int> unreliable,
  Map<String, BalanceBase> bases,
});

class LedgerRepository {
  LedgerRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<String> databasePath() => _appDatabase.databasePath;

  Future<DataHealthReport> ensureDataHealthChecked() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.query(
      'settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>['data_health_v11_completed'],
      limit: 1,
    );
    if (rows.isNotEmpty && rows.first['value'] == '1') {
      return DataHealthReport(
        fixed: 0,
        warnings: 0,
        records: await dataRepairRecords(),
      );
    }
    return runDataHealthCheck(automatic: true);
  }

  Future<_Audit> _reconstruct(
    Transaction txn, {
    Future<void> Function({
      required String severity,
      required String code,
      required String entityType,
      String? entityId,
      required String action,
      required String reason,
      Object? before,
      Object? after,
    })?
    record,
  }) async {
    final List<Map<String, Object?>> accounts = await txn.query(
      'accounts',
      columns: <String>[
        'id',
        'name',
        'uuid',
        'kind',
        'opening_balance_minor',
        'balance_minor',
        'credit_limit_minor',
        'archived_at',
      ],
    );
    final Map<int, int> expected = <int, int>{
      for (final Map<String, Object?> account in accounts)
        account['id'] as int: account['opening_balance_minor'] as int,
    };
    // Imported history may cover only part of a bank account's lifetime.
    final imported = (await txn.rawQuery('''
          SELECT account_id AS id FROM transactions WHERE source_app IS NOT NULL
          UNION SELECT to_account_id FROM transactions WHERE source_app IS NOT NULL
          UNION SELECT f.account_id FROM transaction_fundings f
          JOIN transactions t ON f.transaction_id = t.id WHERE t.source_app IS NOT NULL
          UNION SELECT id FROM accounts WHERE uuid LIKE 'tonglv-account-%'
        ''')).map((row) => row['id']).whereType<int>().toSet();
    final Set<int> unreliableAccounts = <int>{};
    final List<Map<String, Object?>> reconstructionRows = await txn.rawQuery('''
          SELECT t.type, t.account_id, t.to_account_id,
                 t.adjustment_delta_minor, f.account_id AS funding_account_id,
                 f.amount_minor, t.amount_minor AS transaction_amount_minor,
                 t.id AS transaction_id
          FROM transactions t
          LEFT JOIN transaction_fundings f ON f.transaction_id = t.id
          ORDER BY t.id, f.sort_order
        ''');
    final Map<int, List<Map<String, Object?>>> rowsByTransaction =
        <int, List<Map<String, Object?>>>{};
    for (final Map<String, Object?> row in reconstructionRows) {
      rowsByTransaction
          .putIfAbsent(
            row['transaction_id'] as int,
            () => <Map<String, Object?>>[],
          )
          .add(row);
    }
    for (final List<Map<String, Object?>> transactionRows
        in rowsByTransaction.values) {
      final Map<String, Object?> row = transactionRows.first;
      final String type = row['type'] as String;
      if (type == 'adjustment') {
        final int accountId = row['account_id'] as int;
        if (expected.containsKey(accountId)) {
          expected.update(
            accountId,
            (int value) =>
                value + ((row['adjustment_delta_minor'] as int?) ?? 0),
          );
        } else {
          unreliableAccounts.add(accountId);
        }
        continue;
      }
      final List<Map<String, Object?>> fundingRows = transactionRows
          .where(
            (Map<String, Object?> item) => item['funding_account_id'] != null,
          )
          .toList();
      if (fundingRows.isEmpty) {
        final int source = row['account_id'] as int;
        if (type == 'transfer' &&
            expected.containsKey(source) &&
            row['to_account_id'] is int &&
            expected.containsKey(row['to_account_id'] as int)) {
          final int amount = row['transaction_amount_minor'] as int;
          expected[source] = expected[source]! - amount;
          final int target = row['to_account_id'] as int;
          expected[target] = expected[target]! + amount;
        } else {
          unreliableAccounts.addAll(expected.keys);
          await record?.call(
            severity: 'warning',
            code: 'missing_transaction_funding',
            entityType: 'transaction',
            entityId: '${row['transaction_id']}',
            action: 'needs_review',
            reason: '账目缺少付款明细，已排除相关账户的自动余额重建',
            before: row,
          );
        }
        continue;
      }
      final int fundingTotal = fundingRows.fold<int>(
        0,
        (int sum, Map<String, Object?> item) =>
            sum + (item['amount_minor'] as int),
      );
      if (fundingTotal != row['transaction_amount_minor']) {
        unreliableAccounts.addAll(expected.keys);
        await record?.call(
          severity: 'warning',
          code: 'incomplete_transaction_funding',
          entityType: 'transaction',
          entityId: '${row['transaction_id']}',
          action: 'needs_review',
          reason: '付款明细合计与账目金额不一致，无法判断缺失资金来自哪个账户，已跳过自动余额重建',
          before: <String, Object?>{
            'transaction': row,
            'funding_total_minor': fundingTotal,
          },
        );
        continue;
      }
      bool invalidReference = false;
      for (final Map<String, Object?> funding in fundingRows) {
        final int source = funding['funding_account_id'] as int;
        if (!expected.containsKey(source)) {
          invalidReference = true;
          continue;
        }
        final int amount = funding['amount_minor'] as int;
        if (type == 'expense') expected[source] = expected[source]! - amount;
        if (type == 'income') expected[source] = expected[source]! + amount;
        if (type == 'transfer') {
          expected[source] = expected[source]! - amount;
          final int? target = row['to_account_id'] as int?;
          if (target != null && expected.containsKey(target)) {
            expected[target] = expected[target]! + amount;
          } else {
            invalidReference = true;
          }
        }
      }
      if (invalidReference) {
        unreliableAccounts.addAll(expected.keys);
        await record?.call(
          severity: 'warning',
          code: 'orphan_transaction_funding',
          entityType: 'transaction',
          entityId: '${row['transaction_id']}',
          action: 'needs_review',
          reason: '付款明细引用不存在的账户，已保护该笔交易涉及的全部现存账户',
          before: transactionRows,
        );
      }
    }

    final bases = <String, BalanceBase>{};
    for (final row in await txn.query(
      'settings',
      where: 'key GLOB ?',
      whereArgs: ['balance.base.*'],
    )) {
      final uuid = (row['key'] as String).substring('balance.base.'.length);
      final data = jsonDecode(row['value'] as String) as Map;
      bases[uuid] = (
        actual: data['actual'] as int,
        raw: data['raw'] as int,
        time: row['updated_at'] as int,
        run: data['run'] as int,
      );
    }
    return (
      accounts: accounts,
      expected: expected,
      imported: imported,
      unreliable: unreliableAccounts,
      bases: bases,
    );
  }

  Future<List<BalanceReview>> balanceReviews() async {
    final db = await _appDatabase.database;
    return db.transaction((txn) => _reviews(txn));
  }

  Future<List<BalanceReview>> _reviews(Transaction txn) async {
    final audit = await _reconstruct(txn);
    final reviews = <BalanceReview>[];
    for (final a in audit.accounts) {
      final id = a['id'] as int;
      final uuid = a['uuid'] as String;
      final base = audit.bases[uuid];
      final actual = a['balance_minor'] as int;
      final raw = audit.expected[id]!;
      final blocked = audit.unreliable.contains(id);
      if (base == null &&
          (blocked || !audit.imported.contains(id) || actual == raw))
        continue;
      reviews.add((
        id: id,
        uuid: uuid,
        name: a['name'] as String,
        archived: a['archived_at'] != null,
        actual: actual,
        raw: raw,
        base: base,
        blocked: blocked,
      ));
    }
    return reviews;
  }

  Future<void> changeBalanceBase(
    BalanceReview preview, {
    required bool remove,
  }) async {
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      final fresh = (await _reviews(
        txn,
      )).where((r) => r.uuid == preview.uuid).firstOrNull;
      if (fresh == null ||
          fresh != preview ||
          remove != (fresh.base != null) ||
          (!remove && fresh.blocked)) {
        throw StateError('账户或流水已变化，请重新核对');
      }
      final key = 'balance.base.${fresh.uuid}';
      if (remove) {
        await txn.delete('settings', where: 'key = ?', whereArgs: [key]);
        return;
      }
      final run =
          Sqflite.firstIntValue(
            await txn.rawQuery('SELECT MAX(id) FROM data_repair_runs'),
          ) ??
          0;
      await txn.insert('settings', {
        'key': key,
        'value': jsonEncode({
          'actual': fresh.actual,
          'raw': fresh.raw,
          'run': run,
        }),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      });
    });
  }

  Future<DataHealthReport> runDataHealthCheck({bool automatic = false}) async {
    final Database db = await _appDatabase.database;
    final int started = DateTime.now().millisecondsSinceEpoch;
    int fixed = 0;
    int warnings = 0;
    try {
      await db.transaction((Transaction txn) async {
        final int runId = await txn
            .insert('data_repair_runs', <String, Object?>{
              'started_at': started,
              'status': 'running',
              'automatic': automatic ? 1 : 0,
              'summary': '',
            });
        Future<void> record({
          required String severity,
          required String code,
          required String entityType,
          String? entityId,
          required String action,
          required String reason,
          Object? before,
          Object? after,
        }) async {
          final String beforeJson = jsonEncode(before);
          final String fingerprint = '$code|$entityType|$entityId|$beforeJson';
          final values = <String, Object?>{
            'run_id': runId,
            'fingerprint': fingerprint,
            'severity': severity,
            'issue_code': code,
            'entity_type': entityType,
            'entity_id': entityId,
            'action': action,
            'reason': reason,
            'before_json': before == null ? null : beforeJson,
            'after_json': after == null ? null : jsonEncode(after),
            'created_at': DateTime.now().millisecondsSinceEpoch,
          };
          // Keep one row per fingerprint while counting recurring findings on each run.
          final updated = await txn.update(
            'data_repair_records',
            values,
            where: 'fingerprint = ? AND run_id <> ?',
            whereArgs: [fingerprint, runId],
          );
          if (updated == 0) {
            final inserted = await txn.insert(
              'data_repair_records',
              values,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            if (inserted <= 0) return;
          }
          if (severity == 'fixed') {
            fixed++;
          } else {
            warnings++;
          }
        }

        final List<Map<String, Object?>> foreignKeys = await txn.rawQuery(
          'PRAGMA foreign_key_check',
        );
        for (final Map<String, Object?> issue in foreignKeys) {
          await record(
            severity: 'warning',
            code: 'foreign_key',
            entityType: '${issue['table']}',
            entityId: '${issue['rowid']}',
            action: 'needs_review',
            reason: '发现孤立记录，未自动删除以避免丢失历史数据',
            before: issue,
          );
        }

        final List<Map<String, Object?>> transfers = await txn.rawQuery('''
          SELECT t.id,
            (SELECT COUNT(*) FROM transaction_members m WHERE m.transaction_id = t.id) AS member_count,
            (SELECT COUNT(*) FROM transaction_recorders r WHERE r.transaction_id = t.id) AS recorder_count,
            t.initiated_by_member_id, t.recorded_by_member_id
          FROM transactions t
          WHERE t.type = 'transfer' AND (
            t.initiated_by_member_id IS NOT NULL OR
            t.recorded_by_member_id IS NOT NULL OR
            EXISTS (SELECT 1 FROM transaction_members m WHERE m.transaction_id = t.id) OR
            EXISTS (SELECT 1 FROM transaction_recorders r WHERE r.transaction_id = t.id)
          )
        ''');
        for (final Map<String, Object?> transfer in transfers) {
          final int id = transfer['id'] as int;
          await txn.delete(
            'transaction_members',
            where: 'transaction_id = ?',
            whereArgs: <Object?>[id],
          );
          await txn.delete(
            'transaction_recorders',
            where: 'transaction_id = ?',
            whereArgs: <Object?>[id],
          );
          await txn.update(
            'transactions',
            <String, Object?>{
              'initiated_by_member_id': null,
              'recorded_by_member_id': null,
            },
            where: 'id = ?',
            whereArgs: <Object?>[id],
          );
          await record(
            severity: 'fixed',
            code: 'transfer_roles',
            entityType: 'transaction',
            entityId: '$id',
            action: 'cleared_roles',
            reason: '转账不适用成员归属与记录者角色',
            before: transfer,
            after: <String, Object?>{'member_count': 0, 'recorder_count': 0},
          );
        }

        final audit = await _reconstruct(txn, record: record);
        final accounts = audit.accounts;
        final expected = audit.expected;
        final imported = audit.imported;
        final unreliableAccounts = audit.unreliable;
        for (final Map<String, Object?> account in accounts) {
          final int id = account['id'] as int;
          if (unreliableAccounts.contains(id)) continue;
          final int actual = account['balance_minor'] as int;
          final base = audit.bases[account['uuid']];
          final int rebuilt =
              expected[id]! + (base == null ? 0 : base.actual - base.raw);
          if (actual == rebuilt) continue;
          final AccountKind kind = AccountKind.values.byName(
            account['kind'] as String? ?? 'asset',
          );
          final int limit = (account['credit_limit_minor'] as int?) ?? 0;
          final bool valid =
              (kind != AccountKind.asset || rebuilt >= 0) &&
              (kind != AccountKind.loan || rebuilt <= 0) &&
              (kind != AccountKind.credit || rebuilt >= -limit);
          if (valid && !imported.contains(id) && base == null) {
            await txn.update(
              'accounts',
              <String, Object?>{
                'balance_minor': rebuilt,
                'updated_at': DateTime.now().millisecondsSinceEpoch,
              },
              where: 'id = ?',
              whereArgs: <Object?>[id],
            );
            await record(
              severity: 'fixed',
              code: 'account_rebuild',
              entityType: 'account',
              entityId: '$id',
              action: 'set_rebuilt_balance',
              reason: '账户余额与开户余额、调整记录及现存流水不一致',
              before: <String, Object?>{'balance_minor': actual},
              after: <String, Object?>{'balance_minor': rebuilt},
            );
          } else {
            await record(
              severity: 'warning',
              code: 'account_rebuild_invalid',
              entityType: 'account',
              entityId: '$id',
              action: 'needs_review',
              reason: base != null
                  ? '从已确认的对账基准推算后仍有新差额，已保留当前余额'
                  : imported.contains(id)
                  ? '账户包含导入流水，期初金额或历史可能不完整，已保留当前余额'
                  : '按流水重建的余额不符合账户类型约束，未自动修改',
              before: <String, Object?>{
                'balance_minor': actual,
                'rebuilt_minor': rebuilt,
                if (base != null) 'baseline_minor': base.actual,
                if (imported.contains(id) && base == null)
                  'can_calibrate': true,
                'kind': kind.name,
              },
            );
          }
        }

        final List<Map<String, Object?>> archivedWallets = await txn.rawQuery(
          '''
          SELECT w.member_id, w.balance_minor
          FROM member_wallets w JOIN members m ON m.id = w.member_id
          WHERE m.archived_at IS NOT NULL AND w.balance_minor != 0
        ''',
        );
        for (final Map<String, Object?> wallet in archivedWallets) {
          final int memberId = wallet['member_id'] as int;
          final int balance = wallet['balance_minor'] as int;
          await txn.update(
            'member_wallets',
            <String, Object?>{
              'balance_minor': 0,
              'updated_at': DateTime.now().millisecondsSinceEpoch,
            },
            where: 'member_id = ?',
            whereArgs: <Object?>[memberId],
          );
          await txn.rawUpdate(
            'UPDATE wallet_state SET common_balance_minor = common_balance_minor + ?, updated_at = ? WHERE id = 1',
            <Object?>[balance, DateTime.now().millisecondsSinceEpoch],
          );
          await record(
            severity: 'fixed',
            code: 'archived_member_wallet',
            entityType: 'member',
            entityId: '$memberId',
            action: 'moved_to_common',
            reason: '归档成员不能继续持有荷包余额，已按既有归档规则转回公共资金',
            before: <String, Object?>{'balance_minor': balance},
            after: <String, Object?>{'balance_minor': 0},
          );
        }

        final List<Map<String, Object?>> budgetPeriods = await txn.rawQuery('''
          SELECT DISTINCT period FROM budgets WHERE category_id IS NOT NULL
        ''');
        for (final Map<String, Object?> row in budgetPeriods) {
          final DateTime month = _monthFromPeriod(row['period'] as String);
          final BudgetMonthData data = await _loadBudgetMonth(txn, month);
          final int categoryTotal = data.categories.values.fold<int>(
            0,
            (int sum, double amount) => sum + _minor(amount),
          );
          if (categoryTotal > _minor(data.total ?? 0)) {
            await record(
              severity: 'warning',
              code: 'budget_category_over_total',
              entityType: 'budget',
              entityId: row['period'] as String,
              action: 'needs_review',
              reason: '分类预算合计高于该月有效总预算，存在多种修复方式，未自动修改',
              before: <String, Object?>{
                'total_minor': _minor(data.total ?? 0),
                'category_total_minor': categoryTotal,
              },
            );
          }
        }

        final int activeTotal =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COALESCE(SUM(balance_minor), 0) FROM accounts WHERE archived_at IS NULL',
              ),
            ) ??
            0;
        final int memberTotal =
            Sqflite.firstIntValue(
              await txn.rawQuery('''
                SELECT COALESCE(SUM(w.balance_minor), 0)
                FROM member_wallets w JOIN members m ON m.id = w.member_id
                WHERE m.archived_at IS NULL
              '''),
            ) ??
            0;
        final int common =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT common_balance_minor FROM wallet_state WHERE id = 1',
              ),
            ) ??
            0;
        if (memberTotal + common != activeTotal) {
          await record(
            severity: 'warning',
            code: 'wallet_ownership',
            entityType: 'wallet_state',
            entityId: '1',
            action: 'needs_review',
            reason: '账户总额与成员荷包、公共资金不一致；缺少历史荷包来源，未自动挪动用户资金',
            before: <String, Object?>{
              'account_total_minor': activeTotal,
              'member_total_minor': memberTotal,
              'common_minor': common,
            },
          );
        }
        final int detachedDeletes =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                "SELECT COUNT(*) FROM entry_history WHERE action = 'deleted' AND transaction_id IS NULL",
              ),
            ) ??
            0;
        if (detachedDeletes > 0 && memberTotal > 0) {
          await record(
            severity: 'warning',
            code: 'historical_wallet_attribution',
            entityType: 'wallet_state',
            entityId: '1',
            action: 'needs_review',
            reason: '历史删除记录已失去原始荷包来源，无法唯一判断成员荷包是否应退回资金',
            before: <String, Object?>{
              'detached_deleted_entries': detachedDeletes,
              'member_total_minor': memberTotal,
              'common_minor': common,
            },
          );
        }

        await txn.insert('settings', <String, Object?>{
          'key': 'data_health_v11_completed',
          'value': '1',
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.update(
          'data_repair_runs',
          <String, Object?>{
            'completed_at': DateTime.now().millisecondsSinceEpoch,
            'status': 'completed',
            'summary': '自动修复 $fixed 项，需核对 $warnings 项',
          },
          where: 'id = ?',
          whereArgs: <Object?>[runId],
        );
      });
    } catch (_) {
      rethrow;
    }
    return DataHealthReport(
      fixed: fixed,
      warnings: warnings,
      records: await dataRepairRecords(),
    );
  }

  Future<List<DataRepairRecord>> dataRepairRecords() async {
    final Database db = await _appDatabase.database;
    final rows = await db.rawQuery('''
      SELECT r.*, s.value AS base_value, r.run_id = (SELECT MAX(id) FROM data_repair_runs WHERE status = 'completed') AS latest
      FROM data_repair_records r
      LEFT JOIN accounts a ON r.issue_code='account_rebuild_invalid' AND CAST(a.id AS TEXT)=r.entity_id
      LEFT JOIN settings s ON s.key='balance.base.' || a.uuid
      ORDER BY r.created_at DESC, r.id DESC
    ''');
    return rows
        .map(
          (Map<String, Object?> row) => DataRepairRecord(
            latest:
                row['latest'] == 1 &&
                (row['base_value'] == null ||
                    (jsonDecode(row['base_value'] as String)['run'] as int) <
                        (row['run_id'] as int)),
            severity: row['severity'] as String,
            issueCode: row['issue_code'] as String,
            entityType: row['entity_type'] as String,
            entityId: row['entity_id'] as String?,
            action: row['action'] as String,
            reason: row['reason'] as String,
            before: row['before_json'] as String?,
            after: row['after_json'] as String?,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              row['created_at'] as int,
            ),
          ),
        )
        .toList();
  }

  static const List<String> backupTables = <String>[
    'accounts',
    'members',
    'wallet_allowances',
    'categories',
    'recurring_rules',
    'transactions',
    'transaction_members',
    'transaction_fundings',
    'account_funds',
    'member_debts',
    'transaction_visible_members',
    'member_budgets',
    'member_debt_settlements',
    'entry_history',
    'member_wallets',
    'wallet_state',
    'transaction_wallet_sources',
    'transaction_recorders',
    'budget_total_rules',
    'budgets',
    'data_repair_runs',
    'data_repair_records',
    'settings',
    'import_jobs',
  ];

  Future<LedgerSnapshot> load({DateTime? budgetMonth}) async {
    await ensureDataHealthChecked();
    final Database db = await _appDatabase.database;
    await _reconcileWalletTotal(db);
    final List<LedgerAccount> accounts = (await db.query(
      'accounts',
      orderBy: 'sort_order, id',
    )).map(_accountFromRow).toList();
    final Map<int, LedgerAccount> accountById = <int, LedgerAccount>{
      for (final LedgerAccount account in accounts) account.id: account,
    };
    for (final Map<String, Object?> row in await db.query(
      'account_funds',
      orderBy: 'account_id, member_id',
    )) {
      final int accountId = row['account_id'] as int;
      final LedgerAccount? account = accountById[accountId];
      if (account == null) continue;
      account.funds = <AccountFund>[
        ...account.funds,
        AccountFund(
          accountId: accountId,
          memberId: row['member_id'] as int?,
          balance: (row['balance_minor'] as int) / 100,
        ),
      ];
    }
    final List<LedgerMember> members = (await db.query(
      'members',
      orderBy: 'sort_order, id',
    )).map(_memberFromRow).toList();
    final List<Map<String, Object?>> transactionRows = await db.rawQuery('''
SELECT t.*, c.name AS category_name, r.frequency AS recurring_frequency,
(SELECT SUM(x.amount_minor) FROM transactions x WHERE x.recovery_for=t.uuid) AS recovered_minor
      FROM transactions t
      LEFT JOIN categories c ON c.id = t.category_id
      LEFT JOIN recurring_rules r ON r.id = t.recurring_rule_id
      ORDER BY t.occurred_at DESC, t.id DESC
    ''');
    final List<Map<String, Object?>> memberRows = await db.query(
      'transaction_members',
      orderBy: 'transaction_id, member_id',
    );
    final Map<int, List<int>> transactionMembers = <int, List<int>>{};
    final Map<int, List<MemberShare>> transactionMemberShares =
        <int, List<MemberShare>>{};
    for (final Map<String, Object?> row in memberRows) {
      final int transactionId = row['transaction_id'] as int;
      final int memberId = row['member_id'] as int;
      transactionMembers
          .putIfAbsent(transactionId, () => <int>[])
          .add(memberId);
      transactionMemberShares
          .putIfAbsent(transactionId, () => <MemberShare>[])
          .add(
            MemberShare(
              memberId: memberId,
              amount: ((row['share_minor'] as int?) ?? 0) / 100,
            ),
          );
    }
    final Map<int, List<EntryFunding>> transactionFundings =
        <int, List<EntryFunding>>{};
    for (final Map<String, Object?> row in await db.query(
      'transaction_fundings',
      orderBy: 'transaction_id, sort_order, id',
    )) {
      transactionFundings
          .putIfAbsent(row['transaction_id'] as int, () => <EntryFunding>[])
          .add(
            EntryFunding(
              accountId: row['account_id'] as int,
              memberId: row['member_id'] as int?,
              amount: (row['amount_minor'] as int) / 100,
            ),
          );
    }
    final Map<int, List<WalletSource>> transactionWalletSources =
        <int, List<WalletSource>>{};
    for (final Map<String, Object?> row in await db.query(
      'transaction_wallet_sources',
      orderBy: 'transaction_id, sort_order, id',
    )) {
      transactionWalletSources
          .putIfAbsent(row['transaction_id'] as int, () => <WalletSource>[])
          .add(
            WalletSource(
              sourceMemberId: row['source_member_id'] as int?,
              payerMemberId: row['payer_member_id'] as int?,
              amount: (row['amount_minor'] as int) / 100,
            ),
          );
    }
    final Map<int, List<int>> transactionRecorders = <int, List<int>>{};
    for (final Map<String, Object?> row in await db.query(
      'transaction_recorders',
      orderBy: 'transaction_id, member_id',
    )) {
      transactionRecorders
          .putIfAbsent(row['transaction_id'] as int, () => <int>[])
          .add(row['member_id'] as int);
    }
    final Map<int, List<int>> transactionVisibleMembers = <int, List<int>>{};
    for (final Map<String, Object?> row in await db.query(
      'transaction_visible_members',
      orderBy: 'transaction_id, member_id',
    )) {
      transactionVisibleMembers
          .putIfAbsent(row['transaction_id'] as int, () => <int>[])
          .add(row['member_id'] as int);
    }
    final List<LedgerEntry> entries = transactionRows
        .map(
          (Map<String, Object?> row) => _entryFromRow(
            row,
            transactionMembers[row['id'] as int] ?? const <int>[],
            transactionMemberShares[row['id'] as int] ?? const <MemberShare>[],
            transactionFundings[row['id'] as int] ?? const <EntryFunding>[],
            transactionVisibleMembers[row['id'] as int] ?? const <int>[],
            transactionWalletSources[row['id'] as int] ??
                const <WalletSource>[],
            transactionRecorders[row['id'] as int] ?? const <int>[],
          ),
        )
        .toList();
    final List<MemberDebtSettlement> debtSettlements =
        (await db.query('member_debt_settlements', orderBy: 'occurred_at, id'))
            .map(
              (Map<String, Object?> row) => MemberDebtSettlement(
                creditorMemberId: row['creditor_member_id'] as int,
                debtorMemberId: row['debtor_member_id'] as int,
                amount: (row['amount_minor'] as int) / 100,
                occurredAt: DateTime.fromMillisecondsSinceEpoch(
                  row['occurred_at'] as int,
                ),
                note: row['note'] as String? ?? '',
              ),
            )
            .toList();
    final List<MemberDebt> memberDebts =
        (await db.query('member_debts', orderBy: 'id'))
            .map(
              (Map<String, Object?> row) => MemberDebt(
                transactionId: row['transaction_id'] as int,
                creditorMemberId: row['creditor_member_id'] as int,
                debtorMemberId: row['debtor_member_id'] as int,
                amount: (row['amount_minor'] as int) / 100,
              ),
            )
            .toList();
    final DateTime now = budgetMonth ?? DateTime.now();
    final BudgetMonthData budgetData = await _loadBudgetMonth(
      db,
      DateTime(now.year, now.month),
    );
    final Map<String, String> settings = <String, String>{
      for (final Map<String, Object?> row in await db.query('settings'))
        row['key'] as String: row['value'] as String,
    };
    final Map<int, double> memberWallets = <int, double>{
      for (final Map<String, Object?> row in await db.query('member_wallets'))
        row['member_id'] as int: (row['balance_minor'] as int) / 100,
    };
    final List<Map<String, Object?>> walletRows = await db.query(
      'wallet_state',
      columns: <String>['common_balance_minor'],
      where: 'id = 1',
      limit: 1,
    );
    final double commonFund = walletRows.isEmpty
        ? 0
        : (walletRows.first['common_balance_minor'] as int) / 100;
    final List<Map<String, Object?>> categoryRows = await db.query(
      'categories',
      columns: <String>['uuid', 'name', 'type', 'icon', 'member_id'],
      where: 'archived_at IS NULL',
      orderBy: 'sort_order, id',
    );
    final List<Map<String, Object?>> ruleRows = await db.rawQuery('''
      SELECT r.*, c.name AS category_name
      FROM recurring_rules r
      LEFT JOIN categories c ON c.id = r.category_id
      ORDER BY r.enabled DESC, r.id DESC
    ''');
    return LedgerSnapshot(
      accounts: accounts,
      members: members,
      memberDebts: memberDebts,
      debtSettlements: debtSettlements,
      entries: entries,
      budgetData: budgetData,
      monthlyBudget: budgetData.total ?? 0,
      dailyReminderEnabled: settings['daily_reminder_enabled'] == '1',
      dailyReminderHour:
          int.tryParse(settings['daily_reminder_hour'] ?? '') ?? 20,
      dailyReminderMinute:
          int.tryParse(settings['daily_reminder_minute'] ?? '') ?? 0,
      categoryBudgets: budgetData.categories,
      memberBudgets: budgetData.members,
      legacyWalletThrough:
          int.tryParse(settings['legacy_wallet_through'] ?? '') ?? 0,
      walletAllowances: (await db.query(
        'wallet_allowances',
        orderBy: 'enabled DESC, next_due, uuid',
      )).map(WalletAllowance.fromRow).toList(),
      recurringRules: ruleRows.map(_ruleFromRow).toList(),
      categories: categoryRows.map(_categoryFromRow).toList(),
      multiEnabled: settings['multi_enabled'] != '0',
      currentMemberId: int.tryParse(settings['current_member_id'] ?? ''),
      memberWallets: memberWallets,
      commonFund: commonFund,
      splitMode: settings['split_mode'] ?? 'equal',
      themeMode: settings['theme_mode'] ?? 'system',
      themeColor: settings['theme_color'] ?? 'green',
      voiceEnabled: settings['voice_enabled'] != '0',
      textScale: double.tryParse(settings['text_scale'] ?? '') ?? 1,
      highContrast: settings['high_contrast'] == '1',
      colorVisionMode: settings['color_vision_mode'] ?? 'standard',
      readerHints: settings['reader_hints'] != '0',
      haptics: settings['haptics'] != '0',
      lastBackupAt: _dateTimeFromMilliseconds(settings['last_backup_at']),
    );
  }

  /// Keeps the ownership ledger tied to the active account total.
  ///
  /// Older imports and a few pre-wallet code paths could update account
  /// balances without updating [wallet_state]. Archived accounts are excluded;
  /// member allocations are kept intact and the remainder becomes common funds.
  Future<void> _reconcileWalletTotal(Database db) async {
    await db.transaction((Transaction txn) async {
      final int now = DateTime.now().millisecondsSinceEpoch;
      await txn.rawUpdate(
        '''
        UPDATE member_wallets
        SET balance_minor = 0, updated_at = ?
        WHERE balance_minor != 0 AND member_id IN (
          SELECT id FROM members WHERE archived_at IS NOT NULL
        )
        ''',
        <Object?>[now],
      );
      final int accountTotal =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COALESCE(SUM(balance_minor), 0) FROM accounts WHERE archived_at IS NULL',
            ),
          ) ??
          0;
      final int memberTotal =
          Sqflite.firstIntValue(
            await txn.rawQuery('''
              SELECT COALESCE(SUM(w.balance_minor), 0)
              FROM member_wallets w
              JOIN members m ON m.id = w.member_id
              WHERE m.archived_at IS NULL
              '''),
          ) ??
          0;
      final int expectedCommon = accountTotal - memberTotal;
      if (expectedCommon < 0) return;
      final int currentCommon =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT common_balance_minor FROM wallet_state WHERE id = 1',
            ),
          ) ??
          0;
      if (currentCommon == expectedCommon) return;
      await txn.insert('wallet_state', <String, Object?>{
        'id': 1,
        'common_balance_minor': expectedCommon,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<({double total, Map<String, double> categories})> loadBudget(
    DateTime month,
  ) async {
    final BudgetMonthData data = await loadBudgetMonth(month);
    return (total: data.total ?? 0, categories: data.categories);
  }

  Future<BudgetMonthData> loadBudgetMonth(DateTime month) async {
    final Database db = await _appDatabase.database;
    final DateTime normalized = DateTime(month.year, month.month);
    return db.transaction(
      (Transaction txn) => _loadBudgetMonth(txn, normalized),
    );
  }

  Future<BudgetMonthData> _loadBudgetMonth(
    DatabaseExecutor db,
    DateTime month,
  ) async {
    final String period = _period(month);
    final List<Map<String, Object?>> totalRows = await db.query(
      'budgets',
      columns: <String>['amount_minor'],
      where: 'period = ? AND category_id IS NULL',
      whereArgs: <Object?>[period],
      orderBy: 'id DESC',
      limit: 1,
    );
    double? total;
    BudgetSource source = BudgetSource.unset;
    DateTime? recurringSince;
    if (totalRows.isNotEmpty) {
      final int amount = totalRows.first['amount_minor'] as int;
      if (amount > 0) {
        total = amount / 100;
        source = BudgetSource.monthly;
      }
    } else {
      final List<Map<String, Object?>> ruleRows = await db.query(
        'budget_total_rules',
        columns: <String>['start_period', 'amount_minor'],
        where: 'start_period <= ?',
        whereArgs: <Object?>[period],
        orderBy: 'start_period DESC',
        limit: 1,
      );
      if (ruleRows.isNotEmpty) {
        total = (ruleRows.first['amount_minor'] as int) / 100;
        source = BudgetSource.recurring;
        recurringSince = _monthFromPeriod(
          ruleRows.first['start_period'] as String,
        );
      }
    }
    final List<Map<String, Object?>> categoryRows = await db.rawQuery(
      '''
      SELECT c.name, b.amount_minor
      FROM budgets b
      JOIN categories c ON c.id = b.category_id
      WHERE b.period = ?
      ORDER BY c.sort_order, c.id
      ''',
      <Object?>[period],
    );
    final Map<int, double> members = <int, double>{
      for (final Map<String, Object?> row in await db.query(
        'member_budgets',
        columns: <String>['member_id', 'amount_minor'],
        where: 'period = ?',
        whereArgs: <Object?>[period],
      ))
        row['member_id'] as int: (row['amount_minor'] as int) / 100,
    };
    return BudgetMonthData(
      month: month,
      total: total,
      categories: <String, double>{
        for (final Map<String, Object?> row in categoryRows)
          row['name'] as String: (row['amount_minor'] as int) / 100,
      },
      members: members,
      source: source,
      recurringSince: recurringSince,
    );
  }

  Future<Map<int, double>> loadMemberBudgets(DateTime month) async {
    final Database db = await _appDatabase.database;
    final String period =
        '${month.year}-${month.month.toString().padLeft(2, '0')}';
    return <int, double>{
      for (final Map<String, Object?> row in await db.query(
        'member_budgets',
        columns: <String>['member_id', 'amount_minor'],
        where: 'period = ?',
        whereArgs: <Object?>[period],
      ))
        row['member_id'] as int: (row['amount_minor'] as int) / 100,
    };
  }

  Future<void> setMemberBudget(
    DateTime month,
    int memberId,
    double amount,
  ) async {
    final Database db = await _appDatabase.database;
    final String period =
        '${month.year}-${month.month.toString().padLeft(2, '0')}';
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'member_budgets',
        where: 'period = ? AND member_id = ?',
        whereArgs: <Object?>[period, memberId],
      );
      if (amount > 0) {
        await txn.insert('member_budgets', <String, Object?>{
          'period': period,
          'member_id': memberId,
          'amount_minor': _minor(amount),
          'created_at': now,
          'updated_at': now,
        });
      }
    });
  }

  Future<void> settleMemberDebt({
    required int creditorMemberId,
    required int debtorMemberId,
    required double amount,
    String note = '',
  }) async {
    if (amount <= 0) throw StateError('结算金额必须大于 0');
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('member_debt_settlements', <String, Object?>{
      'creditor_member_id': creditorMemberId,
      'debtor_member_id': debtorMemberId,
      'amount_minor': _minor(amount),
      'occurred_at': now,
      'note': note,
      'created_at': now,
    });
  }

  Future<void> setWalletBalances({
    required double commonFund,
    required Map<int, double> memberBalances,
  }) async {
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      final int currentCommon =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT common_balance_minor FROM wallet_state WHERE id = 1',
            ),
          ) ??
          0;
      final int currentMembers =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COALESCE(SUM(balance_minor), 0) FROM member_wallets',
            ),
          ) ??
          0;
      final int nextCommon = _minor(commonFund);
      final int nextMembers = memberBalances.values.fold<int>(
        0,
        (int sum, double amount) => sum + _minor(amount),
      );
      if (nextCommon < 0 || memberBalances.values.any((value) => value < 0)) {
        throw StateError('荷包金额不能为负数');
      }
      if (currentCommon + currentMembers != nextCommon + nextMembers) {
        throw StateError('荷包与公共资金合计必须保持不变');
      }
      final int now = DateTime.now().millisecondsSinceEpoch;
      await txn.update('wallet_state', <String, Object?>{
        'common_balance_minor': nextCommon,
        'updated_at': now,
      }, where: 'id = 1');
      for (final MapEntry<int, double> item in memberBalances.entries) {
        await txn.insert('member_wallets', <String, Object?>{
          'member_id': item.key,
          'balance_minor': _minor(item.value),
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<List<EntryHistory>> entryHistory(int transactionId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> transactionRows = await db.query(
      'transactions',
      columns: <String>['uuid'],
      where: 'id = ?',
      whereArgs: <Object?>[transactionId],
      limit: 1,
    );
    if (transactionRows.isEmpty) return const <EntryHistory>[];
    final String uuid = transactionRows.first['uuid'] as String;
    return (await db.query(
          'entry_history',
          where: 'transaction_uuid = ?',
          whereArgs: <Object?>[uuid],
          orderBy: 'occurred_at DESC, id DESC',
        ))
        .map(
          (Map<String, Object?> row) => EntryHistory(
            action: row['action'] as String,
            occurredAt: DateTime.fromMillisecondsSinceEpoch(
              row['occurred_at'] as int,
            ),
            summary: row['summary'] as String? ?? '',
            actorMemberId: row['actor_member_id'] as int?,
          ),
        )
        .toList();
  }

  Future<void> _validateRecovery(
    Transaction txn,
    String uuid,
    String kind,
    int cents,
  ) async {
    if (!const ['退款', '报销'].contains(kind) || cents <= 0)
      throw StateError('请输入有效到账金额');
    final rows = await txn.rawQuery(
      """SELECT amount_minor - COALESCE((SELECT SUM(amount_minor) FROM transactions WHERE recovery_for=?),0) AS remaining FROM transactions WHERE uuid=? AND type='expense'""",
      [uuid, uuid],
    );
    if (rows.isEmpty || cents > (rows.single['remaining'] as int))
      throw StateError('原支出不存在或累计到账超过原金额');
  }

  Future<void> linkRecovery(
    String expenseUuid,
    int id,
    String kind, {
    required bool unlink,
  }) async {
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      final entry = await _entryById(txn, id);
      if (entry == null ||
          entry.type != EntryType.income ||
          (unlink
              ? entry.recoveryFor != expenseUuid
              : entry.recoveryFor != null))
        throw StateError('所选到账流水已变化');
      if (!unlink)
        await _validateRecovery(txn, expenseUuid, kind, _minor(entry.amount));
      await txn.update(
        'transactions',
        {
          'recovery_for': unlink ? null : expenseUuid,
          'recovery_kind': unlink ? null : kind,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id=?',
        whereArgs: [id],
      );
      await _insertHistory(
        txn,
        transactionId: id,
        transactionUuid: entry.entryUuid!,
        action: 'updated',
        actorMemberId: null,
        summary: unlink ? '解除到账关联' : '关联$kind',
        occurredAt: DateTime.now().millisecondsSinceEpoch,
      );
    });
  }

  Future<bool> _hasRecovery(Transaction txn, LedgerEntry entry) async =>
      entry.recoveryFor != null ||
      (await txn.query(
        'transactions',
        columns: ['id'],
        where: 'recovery_for=?',
        whereArgs: [entry.entryUuid],
        limit: 1,
      )).isNotEmpty;

  Future<LedgerEntry> addEntry(LedgerEntry draft) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    return db.transaction((Transaction txn) async {
      if (draft.recoveryFor != null) {
        if (draft.type != EntryType.income || draft.recurring)
          throw StateError('到账必须为一次性入账');
        await _validateRecovery(
          txn,
          draft.recoveryFor!,
          draft.recoveryKind ?? '',
          _minor(draft.amount),
        );
      }
      final List<EntryFunding> fundings = await _resolveFundings(txn, draft);
      final List<MemberShare> memberShares = _resolvedMemberShares(draft);
      final walletSources = _walletSourcesForWrite(draft, memberShares);
      final int? categoryId = draft.type == EntryType.transfer
          ? null
          : await _categoryId(txn, draft.category, now, type: draft.type);
      int? recurringRuleId;
      if (draft.recurring && draft.type != EntryType.transfer) {
        recurringRuleId = await txn.insert('recurring_rules', <String, Object?>{
          'uuid': _uuid('rule', now),
          'name': draft.note.isEmpty ? draft.category : draft.note,
          'type': draft.type.name,
          'amount_minor': _minor(draft.amount),
          'account_id': draft.accountId,
          'category_id': categoryId,
          'frequency': draft.recurringFrequency,
          'anchor_date': _dateKey(draft.occurredAt),
          'reminder_hour': draft.occurredAt.hour,
          'reminder_minute': draft.occurredAt.minute,
          'created_at': now,
          'updated_at': now,
        });
      }
      final String transactionUuid = _uuid('transaction', now);
      final int transactionId = await txn.insert(
        'transactions',
        <String, Object?>{
          'uuid': transactionUuid,
          'type': draft.type.name,
          if (draft.recoveryFor != null) ...{
            'recovery_for': draft.recoveryFor,
            'recovery_kind': draft.recoveryKind,
          },
          'amount_minor': _minor(draft.amount),
          'account_id': draft.accountId,
          'to_account_id': draft.type == EntryType.transfer
              ? draft.toAccountId
              : null,
          'category_id': categoryId,
          'occurred_at': draft.occurredAt.millisecondsSinceEpoch,
          'local_date': _dateKey(draft.occurredAt),
          'timezone': draft.occurredAt.timeZoneName,
          'note': draft.note,
          if (draft.customSplit != null)
            'custom_split': draft.customSplit! ? 1 : 0,
          'outside_budget': draft.outsideBudget ? 1 : 0,
          'initiated_by_member_id': draft.initiatedByMemberId,
          'recorded_by_member_id': draft.recordedByMemberId,
          'visibility': draft.visibility.name,
          'recurring_rule_id': recurringRuleId,
          'created_at': now,
          'updated_at': now,
        },
      );
      await _insertMembers(
        txn,
        transactionId,
        draft.memberIds,
        _minor(draft.amount),
        shares: memberShares,
      );
      await _insertFundings(txn, transactionId, fundings);
      await _applyBalance(txn, draft, 1, fundings: fundings);
      await _insertWalletSources(txn, transactionId, walletSources);
      await _insertRecorders(txn, transactionId, draft.recorderIds);
      await _applyWalletBalances(txn, draft.type, walletSources, 1);
      await _insertDebts(txn, transactionId, draft.type, walletSources);
      await _insertVisibleMembers(txn, transactionId, draft.visibleMemberIds);
      await _insertHistory(
        txn,
        transactionId: transactionId,
        transactionUuid: transactionUuid,
        action: 'created',
        actorMemberId: draft.recordedByMemberId,
        summary: '创建账目 ¥${draft.amount.toStringAsFixed(2)}',
        occurredAt: now,
      );
      return LedgerEntry(
        entryUuid: transactionUuid,
        recoveryFor: draft.recoveryFor,
        recoveryKind: draft.recoveryKind,
        id: transactionId,
        type: draft.type,
        amount: draft.amount,
        category: draft.category,
        occurredAt: draft.occurredAt,
        note: draft.note,
        accountId: draft.accountId,
        toAccountId: draft.toAccountId,
        memberIds: List<int>.from(draft.memberIds),
        memberShares: memberShares,
        customSplit: draft.customSplit,
        fundings: fundings,
        outsideBudget: draft.outsideBudget,
        initiatedByMemberId: draft.initiatedByMemberId,
        recordedByMemberId: draft.recordedByMemberId,
        visibility: draft.visibility,
        visibleMemberIds: List<int>.from(draft.visibleMemberIds),
        walletSources: walletSources,
        recorderIds: List<int>.from(draft.recorderIds),
        recurring: draft.recurring,
        recurringFrequency: draft.recurringFrequency,
      );
    });
  }

  Future<void> updateEntry(LedgerEntry previous, LedgerEntry next) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((Transaction txn) async {
      final LedgerEntry? current = await _entryById(txn, previous.id);
      if (current == null) throw StateError('账目已被删除，请刷新后重试');
      if ((current.type != next.type ||
              _minor(current.amount) != _minor(next.amount)) &&
          await _hasRecovery(txn, current))
        throw StateError('修改金额或类型前请先解除退款或报销关联');
      if (current.type == EntryType.adjustment ||
          next.type == EntryType.adjustment) {
        throw StateError('余额调整请通过账户余额更正');
      }
      if (!_sameEntryVersion(previous, current)) {
        throw StateError('账目已在其他位置被修改，请刷新后重试');
      }
      final editingIncome =
          current.type == EntryType.income && next.type == EntryType.income;
      if (!editingIncome) {
        await _applyBalance(txn, current, -1);
        await _applyWalletBalances(
          txn,
          current.type,
          current.walletSources,
          -1,
        );
      }
      final List<EntryFunding> fundings = await _resolveFundings(txn, next);
      final List<MemberShare> memberShares = _resolvedMemberShares(next);
      final walletSources = _walletSourcesForWrite(
        next,
        memberShares,
        previous: current,
      );
      final int? categoryId = next.type == EntryType.transfer
          ? null
          : await _categoryId(txn, next.category, now, type: next.type);
      await txn.update(
        'transactions',
        <String, Object?>{
          'type': next.type.name,
          'amount_minor': _minor(next.amount),
          'account_id': next.accountId,
          'to_account_id': next.type == EntryType.transfer
              ? next.toAccountId
              : null,
          'category_id': categoryId,
          'occurred_at': next.occurredAt.millisecondsSinceEpoch,
          'local_date': _dateKey(next.occurredAt),
          'timezone': next.occurredAt.timeZoneName,
          'note': next.note,
          'custom_split': next.usesCustomSplit ? 1 : 0,
          'outside_budget': next.outsideBudget ? 1 : 0,
          'initiated_by_member_id': next.initiatedByMemberId,
          'recorded_by_member_id': next.recordedByMemberId,
          'visibility': next.visibility.name,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: <Object?>[previous.id],
      );
      await txn.delete(
        'transaction_members',
        where: 'transaction_id = ?',
        whereArgs: <Object?>[previous.id],
      );
      await txn.delete(
        'transaction_fundings',
        where: 'transaction_id = ?',
        whereArgs: <Object?>[previous.id],
      );
      await txn.delete(
        'member_debts',
        where: 'transaction_id = ?',
        whereArgs: <Object?>[previous.id],
      );
      await txn.delete(
        'transaction_visible_members',
        where: 'transaction_id = ?',
        whereArgs: <Object?>[previous.id],
      );
      await txn.delete(
        'transaction_wallet_sources',
        where: 'transaction_id = ?',
        whereArgs: <Object?>[previous.id],
      );
      await txn.delete(
        'transaction_recorders',
        where: 'transaction_id = ?',
        whereArgs: <Object?>[previous.id],
      );
      await _insertMembers(
        txn,
        previous.id,
        next.memberIds,
        _minor(next.amount),
        shares: memberShares,
      );
      await _insertFundings(txn, previous.id, fundings);
      if (editingIncome) {
        await _applyIncomeChanges(txn, current, fundings, walletSources);
      } else {
        await _applyBalance(txn, next, 1, fundings: fundings);
        await _applyWalletBalances(txn, next.type, walletSources, 1);
      }
      await _insertWalletSources(txn, previous.id, walletSources);
      await _insertRecorders(txn, previous.id, next.recorderIds);
      await _insertDebts(txn, previous.id, next.type, walletSources);
      await _insertVisibleMembers(txn, previous.id, next.visibleMemberIds);
      final List<Map<String, Object?>> uuidRows = await txn.query(
        'transactions',
        columns: <String>['uuid'],
        where: 'id = ?',
        whereArgs: <Object?>[previous.id],
        limit: 1,
      );
      await _insertHistory(
        txn,
        transactionId: previous.id,
        transactionUuid: uuidRows.first['uuid'] as String,
        action: 'updated',
        actorMemberId: next.recordedByMemberId,
        summary: _entryUpdateSummary(current, next, walletSources),
        occurredAt: now,
      );
    });
  }

  static const _trashChildren = [
    'transaction_members',
    'transaction_fundings',
    'transaction_recorders',
    'transaction_wallet_sources',
    'transaction_visible_members',
    'member_debts',
  ];

  Future<void> _ensureTrash(DatabaseExecutor db) => db.execute('''
    CREATE TABLE IF NOT EXISTS entry_trash (
      id INTEGER PRIMARY KEY, label TEXT NOT NULL, type TEXT NOT NULL,
      amount_minor INTEGER NOT NULL, local_date TEXT NOT NULL,
      deleted_at INTEGER NOT NULL, payload TEXT NOT NULL
    )
  ''');

  Future<List<Map<String, Object?>>> trashEntries() async {
    final db = await _appDatabase.database;
    await _ensureTrash(db);
    return db.query(
      'entry_trash',
      columns: [
        'id',
        'label',
        'type',
        'amount_minor',
        'local_date',
        'deleted_at',
      ],
      orderBy: 'deleted_at DESC, id DESC',
    );
  }

  Future<void> resolveTrash(
    int id,
    int deletedAt, {
    required bool restore,
  }) async {
    final db = await _appDatabase.database;
    await db.transaction((txn) async {
      const filter = 'id = ? AND deleted_at = ?';
      final args = [id, deletedAt];
      final rows = await txn.query(
        'entry_trash',
        where: filter,
        whereArgs: args,
      );
      if (rows.isEmpty) return;
      if (restore) {
        final data =
            jsonDecode(rows.single['payload'] as String)
                as Map<String, dynamic>;
        for (final table in ['transactions', ..._trashChildren]) {
          for (final row in data[table] as List) {
            await txn.insert(table, Map<String, Object?>.from(row as Map));
          }
        }
        final entry = (await _entryById(txn, id))!;
        final fundings = await _resolveFundings(txn, entry);
        if (entry.toAccountId != null) {
          await _validateFundingAccount(
            txn,
            EntryType.income,
            entry.toAccountId!,
          );
        }
        await _applyBalance(txn, entry, 1, fundings: fundings);
        await _applyWalletBalances(
          txn,
          entry.type,
          entry.walletSources.isNotEmpty
              ? entry.walletSources
              : _resolvedWalletSources(entry, _resolvedMemberShares(entry)),
          1,
        );
        final uuid = data['transactions'][0]['uuid'] as String;
        await txn.update(
          'entry_history',
          {'transaction_id': id},
          where: 'transaction_uuid = ?',
          whereArgs: [uuid],
        );
        await _insertHistory(
          txn,
          transactionId: id,
          transactionUuid: uuid,
          action: 'restored',
          actorMemberId: null,
          summary: '从回收站恢复',
          occurredAt: DateTime.now().millisecondsSinceEpoch,
        );
      }
      await txn.delete('entry_trash', where: filter, whereArgs: args);
    });
  }

  Future<void> deleteEntry(LedgerEntry entry) async {
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      await _deleteEntryInTransaction(txn, entry, summaryPrefix: '删除账目');
    });
  }

  Future<bool> _deleteEntryInTransaction(
    Transaction txn,
    LedgerEntry entry, {
    required String summaryPrefix,
  }) async {
    final List<Map<String, Object?>> rows = await txn.query(
      'transactions',
      where: 'id = ?',
      whereArgs: <Object?>[entry.id],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    final LedgerEntry current = (await _entryById(txn, entry.id))!;
    if (await _hasRecovery(txn, current))
      throw StateError('请先在原支出详情中解除退款或报销关联');
    if (current.type == EntryType.adjustment) {
      throw StateError('余额调整记录用于保持账户历史一致，不能删除');
    }
    final List<WalletSource> walletSources = current.walletSources.isNotEmpty
        ? current.walletSources
        : _resolvedWalletSources(current, _resolvedMemberShares(current));
    await _ensureTrash(txn);
    final snapshot = <String, Object?>{'transactions': rows};
    for (final table in _trashChildren) {
      snapshot[table] = await txn.query(
        table,
        where: 'transaction_id = ?',
        whereArgs: [entry.id],
      );
    }
    await txn.insert('entry_trash', {
      'id': entry.id,
      'label': current.note.trim().isEmpty ? current.category : current.note,
      'type': rows.first['type'],
      'amount_minor': rows.first['amount_minor'],
      'local_date': rows.first['local_date'],
      'deleted_at': DateTime.now().millisecondsSinceEpoch,
      'payload': jsonEncode(snapshot),
    });
    await _applyBalance(txn, current, -1);
    await _applyWalletBalances(txn, current.type, walletSources, -1);
    await _insertHistory(
      txn,
      transactionId: entry.id,
      transactionUuid: rows.first['uuid'] as String,
      action: 'deleted',
      actorMemberId: current.recordedByMemberId,
      summary: '$summaryPrefix ¥${current.amount.toStringAsFixed(2)}',
      occurredAt: DateTime.now().millisecondsSinceEpoch,
    );
    await txn.delete(
      'transactions',
      where: 'id = ?',
      whereArgs: <Object?>[entry.id],
    );
    return true;
  }

  Future<void> setAccountArchived(int id, bool archived) async {
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      final List<Map<String, Object?>> rows = await txn.query(
        'accounts',
        columns: <String>['balance_minor', 'archived_at'],
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final bool currentlyArchived = rows.first['archived_at'] != null;
      if (currentlyArchived == archived) return;
      final int balance = rows.first['balance_minor'] as int;
      final int walletDelta = archived ? -balance : balance;
      final int common =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT common_balance_minor FROM wallet_state WHERE id = 1',
            ),
          ) ??
          0;
      if (common + walletDelta < 0) {
        throw StateError('公共资金不足，请先重新分配成员荷包再归档账户');
      }
      final int now = DateTime.now().millisecondsSinceEpoch;
      await txn.update('wallet_state', <String, Object?>{
        'common_balance_minor': common + walletDelta,
        'updated_at': now,
      }, where: 'id = 1');
      await txn.update(
        'accounts',
        <String, Object?>{
          'archived_at': archived ? now : null,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
  }

  Future<void> reorderAccounts(List<int> ids) async {
    final Database db = await _appDatabase.database;
    final Batch batch = db.batch();
    for (int index = 0; index < ids.length; index++) {
      batch.update(
        'accounts',
        <String, Object?>{
          'sort_order': index,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: <Object?>[ids[index]],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> deleteAccount(int id) async {
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      final List<Map<String, Object?>> accountRows = await txn.query(
        'accounts',
        columns: <String>['balance_minor', 'archived_at'],
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (accountRows.isEmpty) return;
      if ((accountRows.first['balance_minor'] as int) != 0) {
        throw StateError('请先把账户余额调整为 0，再永久删除');
      }
      final int transactionCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              '''
              SELECT COUNT(*) FROM transactions
              WHERE account_id = ? OR to_account_id = ? OR id IN (
                SELECT transaction_id FROM transaction_fundings
                WHERE account_id = ?
              )
              ''',
              <Object?>[id, id, id],
            ),
          ) ??
          0;
      if (transactionCount > 0) {
        throw StateError('账户已有历史账目，请改用归档以保留账本一致性');
      }
      await txn.update(
        'recurring_rules',
        <String, Object?>{'account_id': null},
        where: 'account_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.rawDelete(
        "DELETE FROM settings WHERE key='balance.base.' || (SELECT uuid FROM accounts WHERE id=?)",
        [id],
      );
      await txn.delete('accounts', where: 'id = ?', whereArgs: <Object?>[id]);
    });
  }

  Future<void> setMemberArchived(int id, bool archived) async {
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      final List<Map<String, Object?>> memberRows = await txn.query(
        'members',
        columns: <String>['archived_at'],
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (memberRows.isEmpty) return;
      final bool currentlyArchived = memberRows.first['archived_at'] != null;
      if (currentlyArchived == archived) return;
      final int now = DateTime.now().millisecondsSinceEpoch;
      if (archived) {
        await txn.rawUpdate(
          'UPDATE wallet_allowances SET enabled = 0, revision = revision + 1 WHERE member_id = ?',
          [id],
        );
        final int walletBalance =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT balance_minor FROM member_wallets WHERE member_id = ?',
                <Object?>[id],
              ),
            ) ??
            0;
        if (walletBalance != 0) {
          await txn.update(
            'member_wallets',
            <String, Object?>{'balance_minor': 0, 'updated_at': now},
            where: 'member_id = ?',
            whereArgs: <Object?>[id],
          );
          await txn.rawUpdate(
            'UPDATE wallet_state SET common_balance_minor = common_balance_minor + ?, updated_at = ? WHERE id = 1',
            <Object?>[walletBalance, now],
          );
        }
      }
      await txn.update(
        'members',
        <String, Object?>{
          'archived_at': archived ? now : null,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
  }

  Future<void> reorderMembers(List<int> ids) async {
    final Database db = await _appDatabase.database;
    final Batch batch = db.batch();
    for (int index = 0; index < ids.length; index++) {
      batch.update(
        'members',
        <String, Object?>{
          'sort_order': index,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: <Object?>[ids[index]],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> deleteMember(int id) async {
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      final int now = DateTime.now().millisecondsSinceEpoch;
      final int walletBalance =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT balance_minor FROM member_wallets WHERE member_id = ?',
              <Object?>[id],
            ),
          ) ??
          0;
      await txn.rawUpdate(
        'UPDATE wallet_state SET common_balance_minor = common_balance_minor + ?, updated_at = ? WHERE id = 1',
        <Object?>[walletBalance, now],
      );
      final List<Map<String, Object?>> funds = await txn.query(
        'account_funds',
        columns: <String>['account_id', 'balance_minor'],
        where: 'member_id = ?',
        whereArgs: <Object?>[id],
      );
      for (final Map<String, Object?> fund in funds) {
        final int accountId = fund['account_id'] as int;
        final int amount = fund['balance_minor'] as int;
        final int updated = await txn.rawUpdate(
          '''
          UPDATE account_funds
          SET balance_minor = balance_minor + ?, updated_at = ?
          WHERE account_id = ? AND member_id IS NULL
          ''',
          <Object?>[amount, now, accountId],
        );
        if (updated == 0) {
          await txn.insert('account_funds', <String, Object?>{
            'account_id': accountId,
            'member_id': null,
            'balance_minor': amount,
            'created_at': now,
            'updated_at': now,
          });
        }
      }
      await txn.update(
        'transaction_fundings',
        <String, Object?>{'member_id': null},
        where: 'member_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.update(
        'transaction_wallet_sources',
        <String, Object?>{'source_member_id': null},
        where: 'source_member_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.update(
        'transaction_wallet_sources',
        <String, Object?>{'payer_member_id': null},
        where: 'payer_member_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.delete(
        'member_debts',
        where: 'creditor_member_id = ? OR debtor_member_id = ?',
        whereArgs: <Object?>[id, id],
      );
      await txn.delete(
        'member_debt_settlements',
        where: 'creditor_member_id = ? OR debtor_member_id = ?',
        whereArgs: <Object?>[id, id],
      );
      await txn.update(
        'transactions',
        <String, Object?>{'recorded_by_member_id': null},
        where: 'recorded_by_member_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.update(
        'transactions',
        <String, Object?>{'initiated_by_member_id': null},
        where: 'initiated_by_member_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.update(
        'categories',
        <String, Object?>{'member_id': null},
        where: 'member_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.delete(
        'transaction_members',
        where: 'member_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.delete('members', where: 'id = ?', whereArgs: <Object?>[id]);
    });
  }

  Future<void> setMonthlyBudget(DateTime month, double amount) async {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError.value(amount, 'amount', '预算必须大于 0');
    }
    final Database db = await _appDatabase.database;
    final String period =
        '${month.year}-${month.month.toString().padLeft(2, '0')}';
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'budgets',
        where: 'period = ? AND category_id IS NULL',
        whereArgs: <Object?>[period],
      );
      await txn.insert('budgets', <String, Object?>{
        'period': period,
        'category_id': null,
        'amount_minor': _minor(amount),
        'created_at': now,
        'updated_at': now,
      });
    });
  }

  Future<void> setRecurringMonthlyBudget(DateTime month, double amount) async {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError.value(amount, 'amount', '预算必须大于 0');
    }
    final Database db = await _appDatabase.database;
    final String period = _period(month);
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((Transaction txn) async {
      final int categoryTotal =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              '''
              SELECT COALESCE(SUM(amount_minor), 0)
              FROM budgets
              WHERE period = ? AND category_id IS NOT NULL
              ''',
              <Object?>[period],
            ),
          ) ??
          0;
      if (categoryTotal > _minor(amount)) {
        throw StateError('总预算不能小于该月分类预算合计');
      }
      final List<Map<String, Object?>> conflicts = await txn.rawQuery(
        '''
        SELECT b.period, SUM(b.amount_minor) AS category_total
        FROM budgets b
        WHERE b.category_id IS NOT NULL
          AND b.period > ?
          AND NOT EXISTS (
            SELECT 1 FROM budgets explicit_total
            WHERE explicit_total.period = b.period
              AND explicit_total.category_id IS NULL
          )
        GROUP BY b.period
        HAVING SUM(b.amount_minor) > ?
        ORDER BY b.period
        LIMIT 1
        ''',
        <Object?>[period, _minor(amount)],
      );
      if (conflicts.isNotEmpty) {
        throw StateError('${conflicts.first['period']} 的分类预算合计超过新的重复总预算');
      }
      await txn.delete(
        'budget_total_rules',
        where: 'start_period >= ?',
        whereArgs: <Object?>[period],
      );
      await txn.insert('budget_total_rules', <String, Object?>{
        'start_period': period,
        'amount_minor': _minor(amount),
        'created_at': now,
        'updated_at': now,
      });
      await txn.delete(
        'budgets',
        where: 'period = ? AND category_id IS NULL',
        whereArgs: <Object?>[period],
      );
    });
  }

  Future<void> setCategoryBudget(
    DateTime month,
    String category,
    double amount,
  ) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int categoryId = await _categoryId(db, category, now);
    final String period =
        '${month.year}-${month.month.toString().padLeft(2, '0')}';
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'budgets',
        where: 'period = ? AND category_id = ?',
        whereArgs: <Object?>[period, categoryId],
      );
      if (amount > 0) {
        await txn.insert('budgets', <String, Object?>{
          'period': period,
          'category_id': categoryId,
          'amount_minor': _minor(amount),
          'created_at': now,
          'updated_at': now,
        });
      }
    });
  }

  Future<void> addAccount({
    required String name,
    required double openingBalance,
    String icon = 'wallet',
    AccountKind kind = AccountKind.asset,
    double creditLimit = 0,
  }) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int order =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(MAX(sort_order), -1) + 1 FROM accounts',
          ),
        ) ??
        0;
    _validateAccountBalance(kind, openingBalance, creditLimit);
    await db.transaction((Transaction txn) async {
      final int accountId = await txn.insert('accounts', <String, Object?>{
        'uuid': _uuid('account', now),
        'name': name,
        'type': 'wallet',
        'icon': icon,
        'kind': kind.name,
        'credit_limit_minor': _minor(creditLimit),
        'opening_balance_minor': _minor(openingBalance),
        'balance_minor': _minor(openingBalance),
        'sort_order': order,
        'created_at': now,
        'updated_at': now,
      });
      await txn.insert('account_funds', <String, Object?>{
        'account_id': accountId,
        'member_id': null,
        'balance_minor': _minor(openingBalance),
        'created_at': now,
        'updated_at': now,
      });
      await txn.rawUpdate(
        'UPDATE wallet_state SET common_balance_minor = common_balance_minor + ?, updated_at = ? WHERE id = 1',
        <Object?>[_minor(openingBalance), now],
      );
    });
  }

  Future<void> updateAccount(
    int id, {
    required String name,
    required String icon,
    required double balance,
    required AccountKind kind,
    required double creditLimit,
  }) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    _validateAccountBalance(kind, balance, creditLimit);
    await db.transaction((Transaction txn) async {
      final List<Map<String, Object?>> rows = await txn.query(
        'accounts',
        columns: <String>['balance_minor', 'archived_at'],
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final int oldMinor = rows.first['balance_minor'] as int;
      final bool active = rows.first['archived_at'] == null;
      final int nextMinor = _minor(balance);
      await txn.update(
        'accounts',
        <String, Object?>{
          'name': name,
          'icon': icon,
          'kind': kind.name,
          'credit_limit_minor': _minor(creditLimit),
          'balance_minor': nextMinor,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      final int delta = nextMinor - oldMinor;
      if (delta == 0) return;
      if (active) {
        final List<Map<String, Object?>> walletRows = await txn.query(
          'wallet_state',
          columns: <String>['common_balance_minor'],
          where: 'id = 1',
          limit: 1,
        );
        final int common = walletRows.first['common_balance_minor'] as int;
        if (common + delta < 0) throw StateError('公共资金不足，无法减少账户余额');
        await txn.update('wallet_state', <String, Object?>{
          'common_balance_minor': common + delta,
          'updated_at': now,
        }, where: 'id = 1');
      }
      // Archived balances stay outside the wallet, but must remain rebuildable.
      await txn.insert('transactions', <String, Object?>{
        'uuid': _uuid('adjustment', now),
        'type': EntryType.adjustment.name,
        'amount_minor': delta.abs(),
        'adjustment_delta_minor': delta,
        'account_id': id,
        'occurred_at': now,
        'local_date': _dateKey(DateTime.now()),
        'timezone': DateTime.now().timeZoneName,
        'note':
            '$name账户余额由 ¥${(oldMinor / 100).toStringAsFixed(2)} 变更为 ¥${balance.toStringAsFixed(2)}',
        'created_at': now,
        'updated_at': now,
      });
    });
  }

  void _validateAccountBalance(
    AccountKind kind,
    double balance,
    double creditLimit,
  ) {
    if (creditLimit < 0) throw StateError('信用额度不能为负数');
    if (kind == AccountKind.asset && balance < 0) {
      throw StateError('资产账户余额不能小于 0');
    }
    if (kind == AccountKind.credit && balance < -creditLimit) {
      throw StateError('信用账户余额不能低于信用额度');
    }
    if (kind == AccountKind.loan && balance > 0) {
      throw StateError('贷款账户请用负数表示尚未偿还的金额');
    }
  }

  Future<void> addCategory({
    required String name,
    required EntryType type,
    required String icon,
    int? memberId,
  }) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int order =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(MAX(sort_order), -1) + 1 FROM categories',
          ),
        ) ??
        0;
    await db.insert('categories', <String, Object?>{
      'uuid': _uuid('custom-category', now),
      'name': name,
      'type': type.name,
      'icon': icon,
      'member_id': memberId,
      'sort_order': order,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> archiveCategory(String name) async {
    final Database db = await _appDatabase.database;
    await db.update(
      'categories',
      <String, Object?>{
        'archived_at': DateTime.now().millisecondsSinceEpoch,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'name = ?',
      whereArgs: <Object?>[name],
    );
  }

  Future<void> updateCategory({
    required String originalName,
    required String name,
    required String icon,
    int? memberId,
  }) async {
    final Database db = await _appDatabase.database;
    await db.update(
      'categories',
      <String, Object?>{
        'name': name,
        'icon': icon,
        'member_id': memberId,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'name = ?',
      whereArgs: <Object?>[originalName],
    );
  }

  Future<void> reorderCategories(List<String> names) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final Batch batch = db.batch();
    for (int index = 0; index < names.length; index++) {
      batch.update(
        'categories',
        <String, Object?>{'sort_order': index, 'updated_at': now},
        where: 'name = ?',
        whereArgs: <Object?>[names[index]],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> archiveCategories(List<String> names) async {
    if (names.isEmpty) return;
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'categories',
      <String, Object?>{'archived_at': now, 'updated_at': now},
      where: 'name IN (${List<String>.filled(names.length, '?').join(',')})',
      whereArgs: names,
    );
  }

  Future<void> mergeCategories(
    List<String> sourceNames,
    String targetName,
  ) async {
    final List<String> sources = sourceNames
        .where((name) => name != targetName)
        .toSet()
        .toList();
    if (sources.isEmpty) return;
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((Transaction txn) async {
      final List<Map<String, Object?>> targetRows = await txn.query(
        'categories',
        columns: <String>['id'],
        where: 'name = ?',
        whereArgs: <Object?>[targetName],
        limit: 1,
      );
      if (targetRows.isEmpty) throw StateError('找不到目标标签');
      final int targetId = targetRows.first['id'] as int;
      for (final String sourceName in sources) {
        final List<Map<String, Object?>> sourceRows = await txn.query(
          'categories',
          columns: <String>['id'],
          where: 'name = ?',
          whereArgs: <Object?>[sourceName],
          limit: 1,
        );
        if (sourceRows.isEmpty) continue;
        final int sourceId = sourceRows.first['id'] as int;
        await txn.update(
          'transactions',
          <String, Object?>{'category_id': targetId, 'updated_at': now},
          where: 'category_id = ?',
          whereArgs: <Object?>[sourceId],
        );
        await txn.update(
          'recurring_rules',
          <String, Object?>{'category_id': targetId, 'updated_at': now},
          where: 'category_id = ?',
          whereArgs: <Object?>[sourceId],
        );
        final List<Map<String, Object?>> sourceBudgets = await txn.query(
          'budgets',
          where: 'category_id = ?',
          whereArgs: <Object?>[sourceId],
        );
        for (final Map<String, Object?> budget in sourceBudgets) {
          final List<Map<String, Object?>> targetBudgets = await txn.query(
            'budgets',
            columns: <String>['id', 'amount_minor'],
            where: 'period = ? AND category_id = ?',
            whereArgs: <Object?>[budget['period'], targetId],
            limit: 1,
          );
          if (targetBudgets.isEmpty) {
            await txn.update(
              'budgets',
              <String, Object?>{'category_id': targetId, 'updated_at': now},
              where: 'id = ?',
              whereArgs: <Object?>[budget['id']],
            );
          } else {
            await txn.update(
              'budgets',
              <String, Object?>{
                'amount_minor':
                    (targetBudgets.first['amount_minor'] as int) +
                    (budget['amount_minor'] as int),
                'updated_at': now,
              },
              where: 'id = ?',
              whereArgs: <Object?>[targetBudgets.first['id']],
            );
            await txn.delete(
              'budgets',
              where: 'id = ?',
              whereArgs: <Object?>[budget['id']],
            );
          }
        }
        await txn.delete(
          'categories',
          where: 'id = ?',
          whereArgs: <Object?>[sourceId],
        );
      }
    });
  }

  Future<void> batchUpdateEntries(
    List<LedgerEntry> entries, {
    required bool changeCategory,
    String? category,
    required bool changeAccount,
    int? accountId,
    required bool changePayers,
    List<int> payerIds = const <int>[],
    required bool changeRecorders,
    List<int> recorderIds = const <int>[],
    required bool changeNote,
    String note = '',
  }) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((Transaction txn) async {
      final List<LedgerEntry> currentEntries = <LedgerEntry>[];
      for (final LedgerEntry requested in entries) {
        final LedgerEntry? current = await _entryById(txn, requested.id);
        if (current == null) throw StateError('部分账目已被删除，请刷新后重试');
        if (!_sameEntryVersion(requested, current)) {
          throw StateError('部分账目已被修改，请刷新后重试');
        }
        currentEntries.add(current);
      }
      final List<EntryType> editableTypes = currentEntries
          .where(
            (entry) =>
                entry.type == EntryType.expense ||
                entry.type == EntryType.income,
          )
          .map((entry) => entry.type)
          .toList();
      final int? replacementCategoryId = changeCategory && category != null
          ? await _categoryId(
              txn,
              category,
              now,
              type: editableTypes.isEmpty
                  ? EntryType.expense
                  : editableTypes.first,
            )
          : null;
      for (final LedgerEntry entry in currentEntries) {
        final bool rolesSupported =
            entry.type == EntryType.expense || entry.type == EntryType.income;
        final bool updatePayers = changePayers && rolesSupported;
        final bool updateRecorders = changeRecorders && rolesSupported;
        final Map<String, Object?> values = <String, Object?>{
          'updated_at': now,
        };
        if (replacementCategoryId != null &&
            entry.type != EntryType.transfer &&
            entry.type != EntryType.adjustment) {
          values['category_id'] = replacementCategoryId;
        }
        if (changeAccount &&
            accountId != null &&
            entry.type != EntryType.transfer &&
            entry.type != EntryType.adjustment &&
            accountId != entry.accountId) {
          await _applyBalance(txn, entry, -1);
          values['account_id'] = accountId;
          final LedgerEntry moved = LedgerEntry(
            id: entry.id,
            type: entry.type,
            amount: entry.amount,
            category: entry.category,
            occurredAt: entry.occurredAt,
            note: entry.note,
            accountId: accountId,
            toAccountId: entry.toAccountId,
            memberIds: entry.memberIds,
            memberShares: entry.memberShares,
            customSplit: entry.customSplit,
            outsideBudget: entry.outsideBudget,
            recurring: entry.recurring,
            recurringFrequency: entry.recurringFrequency,
            adjustmentDelta: entry.adjustmentDelta,
          );
          final List<EntryFunding> movedFundings = await _resolveFundings(
            txn,
            moved,
          );
          await txn.delete(
            'transaction_fundings',
            where: 'transaction_id = ?',
            whereArgs: <Object?>[entry.id],
          );
          await txn.delete(
            'member_debts',
            where: 'transaction_id = ?',
            whereArgs: <Object?>[entry.id],
          );
          await _insertFundings(txn, entry.id, movedFundings);
          await _applyBalance(txn, moved, 1, fundings: movedFundings);
          await _insertDebts(txn, entry.id, moved.type, entry.walletSources);
        }
        if (updatePayers) values['custom_split'] = 0;
        if (changeNote) values['note'] = note;
        if (values.length > 1) {
          await txn.update(
            'transactions',
            values,
            where: 'id = ?',
            whereArgs: <Object?>[entry.id],
          );
        }
        if (updatePayers) {
          final List<MemberShare> payerShares = equalMemberShares(
            payerIds,
            _minor(entry.amount),
          );
          await txn.delete(
            'transaction_members',
            where: 'transaction_id = ?',
            whereArgs: <Object?>[entry.id],
          );
          await _insertMembers(
            txn,
            entry.id,
            payerIds,
            _minor(entry.amount),
            shares: payerShares,
          );
          final List<WalletSource> existingSources =
              entry.walletSources.isNotEmpty
              ? entry.walletSources
              : _resolvedWalletSources(entry, _resolvedMemberShares(entry));
          // Batch attribution changes never select a new wallet.
          final nextSources = _retargetWalletSources(
            existingSources,
            payerShares,
          );
          if (entry.type == EntryType.income ||
              entry.type == EntryType.expense) {
            await txn.delete(
              'transaction_wallet_sources',
              where: 'transaction_id = ?',
              whereArgs: <Object?>[entry.id],
            );
            await _insertWalletSources(txn, entry.id, nextSources);
          }
          await txn.delete(
            'member_debts',
            where: 'transaction_id = ?',
            whereArgs: <Object?>[entry.id],
          );
          await _insertDebts(txn, entry.id, entry.type, nextSources);
        }
        if (updateRecorders) {
          await txn.delete(
            'transaction_recorders',
            where: 'transaction_id = ?',
            whereArgs: <Object?>[entry.id],
          );
          await _insertRecorders(txn, entry.id, recorderIds);
          await txn.update(
            'transactions',
            <String, Object?>{
              'recorded_by_member_id': recorderIds.firstOrNull,
              'updated_at': now,
            },
            where: 'id = ?',
            whereArgs: <Object?>[entry.id],
          );
        }
        if (values.length > 1 || updatePayers || updateRecorders) {
          final List<Map<String, Object?>> uuidRows = await txn.query(
            'transactions',
            columns: <String>['uuid'],
            where: 'id = ?',
            whereArgs: <Object?>[entry.id],
            limit: 1,
          );
          if (uuidRows.isNotEmpty) {
            await _insertHistory(
              txn,
              transactionId: entry.id,
              transactionUuid: uuidRows.first['uuid'] as String,
              action: 'updated',
              actorMemberId: entry.recordedByMemberId,
              summary: '批量修改账目',
              occurredAt: now,
            );
          }
        }
      }
    });
  }

  Future<void> deleteEntries(List<LedgerEntry> entries) async {
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      for (final LedgerEntry entry in entries) {
        await _deleteEntryInTransaction(txn, entry, summaryPrefix: '批量删除账目');
      }
    });
  }

  Future<void> addMember({
    required String name,
    required int colorValue,
  }) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int order =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(MAX(sort_order), -1) + 1 FROM members',
          ),
        ) ??
        0;
    await db.transaction((Transaction txn) async {
      final int memberId = await txn.insert('members', <String, Object?>{
        'uuid': _uuid('member', now),
        'name': name,
        'color_value': colorValue,
        'sort_order': order,
        'created_at': now,
        'updated_at': now,
      });
      await txn.insert('member_wallets', <String, Object?>{
        'member_id': memberId,
        'balance_minor': 0,
        'updated_at': now,
      });
    });
  }

  Future<void> updateMember(
    int id, {
    required String name,
    required int colorValue,
  }) async {
    final Database db = await _appDatabase.database;
    await db.update(
      'members',
      <String, Object?>{
        'name': name,
        'color_value': colorValue,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  Future<void> saveRecurringRule(RecurringRule rule) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int categoryId = await _categoryId(
      db,
      rule.category,
      now,
      type: rule.type,
    );
    final Map<String, Object?> values = <String, Object?>{
      'name': rule.name,
      'type': rule.type.name,
      'amount_minor': _minor(rule.amount),
      'account_id': rule.accountId,
      'category_id': categoryId,
      'frequency': rule.frequency,
      'anchor_date': _dateKey(rule.anchorDate),
      'enabled': rule.enabled ? 1 : 0,
      'updated_at': now,
    };
    if (rule.id == 0) {
      await db.insert('recurring_rules', <String, Object?>{
        ...values,
        'uuid': _uuid('rule', now),
        'created_at': now,
      });
    } else {
      await db.update(
        'recurring_rules',
        values,
        where: 'id = ?',
        whereArgs: <Object?>[rule.id],
      );
    }
  }

  Future<void> deleteRecurringRule(int id) async {
    final Database db = await _appDatabase.database;
    await db.delete(
      'recurring_rules',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  Future<void> clearAllData() async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((Transaction txn) async {
      await txn.execute('DROP TABLE IF EXISTS entry_trash');
      for (final String table in <String>[
        'transaction_recorders',
        'data_repair_records',
        'data_repair_runs',
        'budget_total_rules',
        'transaction_wallet_sources',
        'entry_history',
        'transaction_visible_members',
        'member_debt_settlements',
        'member_budgets',
        'member_debts',
        'transaction_fundings',
        'transaction_members',
        'transactions',
        'budgets',
        'recurring_rules',
        'import_jobs',
        'categories',
        'account_funds',
        'member_wallets',
        'wallet_state',
        'wallet_allowances',
        'members',
        'accounts',
        'settings',
      ]) {
        await txn.delete(table);
      }
      final int accountId = await txn.insert('accounts', <String, Object?>{
        'uuid': _uuid('account', now),
        'name': '现金',
        'type': 'cash',
        'icon': 'cash',
        'opening_balance_minor': 0,
        'balance_minor': 0,
        'sort_order': 0,
        'created_at': now,
        'updated_at': now,
      });
      await txn.insert('account_funds', <String, Object?>{
        'account_id': accountId,
        'member_id': null,
        'balance_minor': 0,
        'created_at': now,
        'updated_at': now,
      });
      await txn.insert('wallet_state', <String, Object?>{
        'id': 1,
        'common_balance_minor': 0,
        'updated_at': now,
      });
      final int memberId = await txn.insert('members', <String, Object?>{
        'uuid': _uuid('member', now),
        'name': '我',
        'color_value': 0xFF2E7CF6,
        'sort_order': 0,
        'created_at': now,
        'updated_at': now,
      });
      await txn.insert('member_wallets', <String, Object?>{
        'member_id': memberId,
        'balance_minor': 0,
        'updated_at': now,
      });
      await txn.insert('settings', <String, Object?>{
        'key': 'current_member_id',
        'value': '$memberId',
        'updated_at': now,
      });
      const List<(String, String, String)> defaults =
          <(String, String, String)>[
            ('餐饮', 'expense', 'restaurant'),
            ('交通', 'expense', 'car'),
            ('购物', 'expense', 'shopping'),
            ('住房', 'expense', 'home'),
            ('娱乐', 'expense', 'game'),
            ('医疗', 'expense', 'medical'),
            ('学习', 'expense', 'book'),
            ('旅行', 'expense', 'flight'),
            ('通讯', 'expense', 'phone'),
            ('健身', 'expense', 'fitness'),
            ('美妆', 'expense', 'beauty'),
            ('服饰', 'expense', 'clothes'),
            ('红包', 'income', 'red_packet'),
            ('工资', 'income', 'salary'),
            ('理财', 'income', 'chart'),
            ('打赏', 'income', 'tip'),
            ('报销', 'income', 'reimbursement'),
            ('礼物', 'income', 'gift'),
            ('兼职', 'income', 'part_time'),
            ('其他', 'both', 'more'),
          ];
      for (int index = 0; index < defaults.length; index++) {
        await txn.insert('categories', <String, Object?>{
          'uuid': 'default-category-${index + 1}-$now',
          'name': defaults[index].$1,
          'type': defaults[index].$2,
          'icon': defaults[index].$3,
          'sort_order': index,
          'created_at': now,
          'updated_at': now,
        });
      }
    });
  }

  Future<void> setPreference(String key, String value) async {
    final Database db = await _appDatabase.database;
    await db.insert('settings', <String, Object?>{
      'key': key,
      'value': value,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> setDailyReminder({
    required bool enabled,
    required int hour,
    required int minute,
  }) async {
    final Database db = await _appDatabase.database;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final Batch batch = db.batch();
    for (final MapEntry<String, String> entry in <String, String>{
      'daily_reminder_enabled': enabled ? '1' : '0',
      'daily_reminder_hour': '${hour.clamp(0, 23)}',
      'daily_reminder_minute': '${minute.clamp(0, 59)}',
    }.entries) {
      batch.insert('settings', <String, Object?>{
        'key': entry.key,
        'value': entry.value,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<Map<String, Object?>> exportBackup() async {
    final Database db = await _appDatabase.database;
    final Map<String, Object?> tables = <String, Object?>{};
    for (final String table in backupTables) {
      tables[table] = await db.query(table);
    }
    return <String, Object?>{
      'format': 'oneentry-backup',
      'schemaVersion': AppDatabase.schemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'tables': tables,
    };
  }

  BackupSummary inspectBackup(Map<String, Object?> backup) {
    if (backup['format'] != 'oneentry-backup') {
      throw const FormatException('不是一笔的完整备份');
    }
    final int sourceVersion = (backup['schemaVersion'] as num?)?.toInt() ?? 0;
    if (sourceVersion < 1 || sourceVersion > AppDatabase.schemaVersion) {
      throw const FormatException('备份数据库版本无效');
    }
    final Object? rawTables = backup['tables'];
    if (rawTables is! Map) throw const FormatException('备份缺少数据表');
    final Map<String, Object?> tables = Map<String, Object?>.from(rawTables);
    _validateBackupTables(tables, sourceVersion);
    if (tables.values.every(
      (Object? value) => value is List && value.isEmpty,
    )) {
      throw const FormatException('备份中的所有数据表均为空，可能已损坏或被截断');
    }
    _normalizeBudgetTotalsForRestore(tables);
    int count(String table) => (tables[table] as List?)?.length ?? 0;
    final int entries = count('transactions');
    final int budgets = count('budgets') + count('budget_total_rules');
    return BackupSummary(
      accounts: count('accounts'),
      members: count('members'),
      entries: entries,
      budgets: budgets,
      exportedAt: DateTime.tryParse('${backup['exportedAt'] ?? ''}'),
      emptyLedger: entries == 0 && budgets == 0,
    );
  }

  Future<void> replaceFromBackup(
    Map<String, Object?> backup, {
    bool allowEmptyOverwrite = false,
  }) async {
    if (backup['format'] != 'oneentry-backup') {
      throw const FormatException('不是一笔的完整备份');
    }
    final int sourceVersion = (backup['schemaVersion'] as num?)?.toInt() ?? 0;
    if (sourceVersion < 1) {
      throw const FormatException('备份缺少有效的数据库版本');
    }
    if (sourceVersion > AppDatabase.schemaVersion) {
      throw FormatException(
        '备份版本 $sourceVersion 高于当前数据库版本 ${AppDatabase.schemaVersion}',
      );
    }
    final Object? rawTables = backup['tables'];
    if (rawTables is! Map) {
      throw const FormatException('备份缺少数据表');
    }
    final Map<String, Object?> tables = Map<String, Object?>.from(rawTables);
    _validateBackupTables(tables, sourceVersion);
    _normalizeBudgetTotalsForRestore(tables);
    final Database db = await _appDatabase.database;
    final BackupSummary summary = inspectBackup(backup);
    final int currentContent =
        (Sqflite.firstIntValue(
              await db.rawQuery('SELECT COUNT(*) FROM transactions'),
            ) ??
            0) +
        (Sqflite.firstIntValue(
              await db.rawQuery('SELECT COUNT(*) FROM budgets'),
            ) ??
            0) +
        (Sqflite.firstIntValue(
              await db.rawQuery('SELECT COUNT(*) FROM budget_total_rules'),
            ) ??
            0);
    if (summary.emptyLedger && currentContent > 0 && !allowEmptyOverwrite) {
      throw StateError('空账本将覆盖当前数据，需要再次确认');
    }
    await db.transaction((Transaction txn) async {
      await txn.execute('DROP TABLE IF EXISTS entry_trash');
      for (final String table in <String>[
        'transaction_recorders',
        'data_repair_records',
        'data_repair_runs',
        'budget_total_rules',
        'transaction_wallet_sources',
        'entry_history',
        'transaction_visible_members',
        'member_debt_settlements',
        'member_budgets',
        'member_debts',
        'transaction_fundings',
        'transaction_members',
        'transactions',
        'budgets',
        'recurring_rules',
        'import_jobs',
        'categories',
        'account_funds',
        'member_wallets',
        'wallet_state',
        'wallet_allowances',
        'members',
        'accounts',
        'settings',
      ]) {
        await txn.delete(table);
      }
      for (final String table in backupTables) {
        final List<Object?> rows = List<Object?>.from(
          tables[table] as List? ?? const <Object?>[],
        );
        for (final Object? value in rows) {
          await txn.insert(table, Map<String, Object?>.from(value as Map));
        }
      }
      if (sourceVersion < 6) await _backfillV6Tables(txn);
      if (sourceVersion < 7) await _backfillV7Tables(txn);
      if (sourceVersion < 8) await _backfillV8Tables(txn);
      if (sourceVersion < 12) await AppDatabase.markLegacyWalletEntries(txn);
    });
  }

  void _normalizeBudgetTotalsForRestore(Map<String, Object?> tables) {
    final List<Object?>? rawBudgets = tables['budgets'] as List<Object?>?;
    if (rawBudgets == null) return;
    final Map<String, List<Map<String, Object?>>> totals =
        <String, List<Map<String, Object?>>>{};
    for (final Object? raw in rawBudgets) {
      final Map<String, Object?> row = Map<String, Object?>.from(raw as Map);
      if (row['category_id'] != null) continue;
      totals
          .putIfAbsent(row['period'] as String, () => <Map<String, Object?>>[])
          .add(row);
    }
    final Set<Object?> removeIds = <Object?>{};
    for (final MapEntry<String, List<Map<String, Object?>>> item
        in totals.entries) {
      if (item.value.length <= 1) continue;
      final Set<int> amounts = item.value
          .map((Map<String, Object?> row) => row['amount_minor'] as int)
          .toSet();
      if (amounts.length > 1) {
        throw FormatException('${item.key} 存在冲突的多条总预算，未恢复任何数据');
      }
      item.value.sort(
        (Map<String, Object?> a, Map<String, Object?> b) =>
            ((b['updated_at'] as int?) ?? (b['id'] as int?) ?? 0).compareTo(
              (a['updated_at'] as int?) ?? (a['id'] as int?) ?? 0,
            ),
      );
      removeIds.addAll(item.value.skip(1).map((row) => row['id']));
    }
    if (removeIds.isNotEmpty) {
      tables['budgets'] = rawBudgets.where((Object? raw) {
        final Map row = raw as Map;
        return !removeIds.contains(row['id']);
      }).toList();
    }
  }

  void _validateBackupTables(Map<String, Object?> tables, int sourceVersion) {
    final Set<String> required = <String>{
      'accounts',
      'members',
      'categories',
      'transactions',
      'transaction_members',
      'budgets',
      'settings',
      if (sourceVersion >= 2) ...<String>['recurring_rules', 'import_jobs'],
      if (sourceVersion >= 6) ...<String>[
        'account_funds',
        'transaction_fundings',
        'member_debts',
      ],
      if (sourceVersion >= 7) ...<String>[
        'transaction_visible_members',
        'member_budgets',
        'member_debt_settlements',
        'entry_history',
      ],
      if (sourceVersion >= 8) ...<String>[
        'member_wallets',
        'wallet_state',
        'transaction_wallet_sources',
        'transaction_recorders',
      ],
      if (sourceVersion >= 12) 'wallet_allowances',
      if (sourceVersion >= 10) 'budget_total_rules',
      if (sourceVersion >= 11) ...<String>[
        'data_repair_runs',
        'data_repair_records',
      ],
    };
    for (final String table in required) {
      if (!tables.containsKey(table) || tables[table] is! List) {
        throw FormatException('备份缺少必需数据表：$table');
      }
    }
    const Map<String, Set<String>> requiredColumns = <String, Set<String>>{
      'accounts': <String>{'id', 'uuid', 'name', 'balance_minor'},
      'members': <String>{'id', 'uuid', 'name'},
      'categories': <String>{'id', 'uuid', 'name', 'type'},
      'wallet_allowances': <String>{
        'uuid',
        'member_id',
        'amount_minor',
        'frequency',
        'anchor_date',
        'next_due',
        'enabled',
        'revision',
      },
      'transactions': <String>{
        'id',
        'uuid',
        'type',
        'amount_minor',
        'account_id',
        'occurred_at',
      },
      'transaction_members': <String>{'transaction_id', 'member_id'},
      'budgets': <String>{'period', 'amount_minor'},
      'settings': <String>{'key', 'value'},
    };
    for (final MapEntry<String, Object?> table in tables.entries) {
      final Object? value = table.value;
      if (value is! List) {
        throw FormatException('备份数据表格式错误：${table.key}');
      }
      for (final Object? rawRow in value) {
        if (rawRow is! Map) {
          throw FormatException('备份数据行格式错误：${table.key}');
        }
        if (table.key == 'wallet_allowances') {
          WalletAllowance.fromRow(Map<String, Object?>.from(rawRow));
        }
        final Set<String>? columns = requiredColumns[table.key];
        if (columns != null &&
            !columns.every((String column) => rawRow.containsKey(column))) {
          throw FormatException('备份数据表缺少字段：${table.key}');
        }
      }
    }
    if (sourceVersion >= 6) {
      final Set<int> accountIds = (tables['accounts'] as List)
          .map((Object? row) => (row as Map)['id'] as int)
          .toSet();
      final Map<int, List<Map<String, Object?>>> fundings =
          <int, List<Map<String, Object?>>>{};
      for (final Object? raw in tables['transaction_fundings'] as List) {
        final Map<String, Object?> row = Map<String, Object?>.from(raw as Map);
        fundings
            .putIfAbsent(
              row['transaction_id'] as int,
              () => <Map<String, Object?>>[],
            )
            .add(row);
      }
      for (final Object? raw in tables['transactions'] as List) {
        final Map<String, Object?> row = Map<String, Object?>.from(raw as Map);
        final String type = row['type'] as String;
        if (type == 'adjustment') continue;
        final int transactionId = row['id'] as int;
        final List<Map<String, Object?>> rows =
            fundings[transactionId] ?? const <Map<String, Object?>>[];
        if (rows.isEmpty && type == 'transfer') {
          final int? source = row['account_id'] as int?;
          final int? target = row['to_account_id'] as int?;
          if (source == null ||
              target == null ||
              !accountIds.contains(source) ||
              !accountIds.contains(target)) {
            throw FormatException('转账 $transactionId 缺少有效的来源或目标账户');
          }
          continue;
        }
        if (rows.isEmpty) {
          throw FormatException('账目 $transactionId 缺少付款明细');
        }
        final int total = rows.fold<int>(
          0,
          (int sum, Map<String, Object?> funding) =>
              sum + (funding['amount_minor'] as int),
        );
        if (total != row['amount_minor']) {
          throw FormatException('账目 $transactionId 的付款明细金额不完整');
        }
        if (rows.any(
          (Map<String, Object?> funding) =>
              !accountIds.contains(funding['account_id']),
        )) {
          throw FormatException('账目 $transactionId 的付款明细引用不存在的账户');
        }
      }
    }
  }

  Future<void> _backfillV6Tables(DatabaseExecutor db) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.execute(
      '''
      INSERT INTO account_funds (
        account_id, member_id, balance_minor, created_at, updated_at
      )
      SELECT id, NULL, balance_minor, ?, ? FROM accounts
      WHERE NOT EXISTS (
        SELECT 1 FROM account_funds f WHERE f.account_id = accounts.id
      )
    ''',
      <Object?>[now, now],
    );
    await db.execute('''
      INSERT INTO transaction_fundings (
        transaction_id, account_id, member_id, amount_minor, sort_order
      )
      SELECT id, account_id, NULL, amount_minor, 0
      FROM transactions
      WHERE type IN ('expense', 'income', 'transfer')
        AND account_id IS NOT NULL
        AND NOT EXISTS (
          SELECT 1 FROM transaction_fundings f
          WHERE f.transaction_id = transactions.id
        )
    ''');
  }

  Future<void> _backfillV7Tables(DatabaseExecutor db) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final List<Map<String, Object?>> members = await db.query(
      'members',
      columns: <String>['id'],
      where: 'archived_at IS NULL',
      orderBy: 'sort_order, id',
      limit: 1,
    );
    if (members.isNotEmpty) {
      await db.insert('settings', <String, Object?>{
        'key': 'current_member_id',
        'value': '${members.first['id']}',
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future<void> _backfillV8Tables(DatabaseExecutor db) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.execute(
      '''
      INSERT INTO member_wallets(member_id, balance_minor, updated_at)
      SELECT m.id, COALESCE(SUM(f.balance_minor), 0), ?
      FROM members m
      LEFT JOIN account_funds f ON f.member_id = m.id
      GROUP BY m.id
    ''',
      <Object?>[now],
    );
    final int common =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(SUM(balance_minor), 0) FROM account_funds WHERE member_id IS NULL',
          ),
        ) ??
        0;
    await db.insert('wallet_state', <String, Object?>{
      'id': 1,
      'common_balance_minor': common,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await db.execute('''
      INSERT INTO transaction_wallet_sources(
        transaction_id, source_member_id, payer_member_id, amount_minor, sort_order
      )
      SELECT transaction_id, member_id, member_id, SUM(amount_minor), MIN(sort_order)
      FROM transaction_fundings
      GROUP BY transaction_id, member_id
    ''');
    await db.execute('''
      INSERT INTO transaction_recorders(transaction_id, member_id)
      SELECT id, recorded_by_member_id FROM transactions
      WHERE recorded_by_member_id IS NOT NULL
    ''');
  }

  Future<Set<String>> knownPayments() async {
    final db = await _appDatabase.database;
    await _ensureTrash(db);
    return _knownPayments(db);
  }

  Future<Set<String>> _knownPayments(DatabaseExecutor db) async {
    final known = <String>{};
    final active = <String>{};
    for (final row in await db.query('transactions', columns: ['uuid'])) {
      active.add(row['uuid'] as String);
    }
    for (final row in await db.query('entry_trash', columns: ['payload'])) {
      final data = jsonDecode(row['payload'] as String);
      active.add(data['transactions'][0]['uuid'] as String);
    }
    const prefix = 'generic_table-transaction-';
    for (final id in active.where((s) => s.startsWith(prefix))) {
      known.add(id.substring(prefix.length));
    }
    for (final row in await db.query(
      'settings',
      where: "key GLOB 'payment.match.*'",
    )) {
      if (active.contains(row['value']))
        known.add((row['key'] as String).substring('payment.match.'.length));
    }
    return known;
  }

  Future<({int imported, int skipped, int members, int accounts})> importTonglv(
    TonglvImportBundle bundle, {
    String sourceApp = 'tonglv',
    String sourceLabel = '同旅迁移备份',
  }) async {
    final Database db = await _appDatabase.database;
    return db.transaction((Transaction txn) async {
      final int now = DateTime.now().millisecondsSinceEpoch;
      final payment = bundle.platform != null && sourceApp == 'generic_table';
      final known = <String>{};
      if (payment) {
        await _ensureTrash(txn);
        known.addAll(await _knownPayments(txn));
        final used = <String>{};
        for (final match in bundle.matches.entries) {
          if (known.contains(match.key)) continue;
          final row = await txn.query(
            'transactions',
            columns: ['uuid'],
            where: 'uuid=?',
            whereArgs: [match.value],
          );
          if (row.isEmpty || !used.add(match.value))
            throw StateError('匹配账目已变化，请重新核对');
          await txn.insert('settings', {
            'key': 'payment.match.${match.key}',
            'value': match.value,
            'updated_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          known.add(match.key);
        }
      }
      final requiredAccounts = payment
          ? bundle.entries
                .where((e) => !known.contains(e.sourceId))
                .map((e) => e.accountSourceId)
                .toSet()
          : null;
      final Map<String, int> memberIds = <String, int>{};
      int newMembers = 0;
      for (final TonglvMember member in bundle.members) {
        final List<Map<String, Object?>> rows = await txn.query(
          'members',
          columns: <String>['id'],
          where: 'name = ?',
          whereArgs: <Object?>[member.name],
          limit: 1,
        );
        final int localId;
        if (rows.isNotEmpty) {
          localId = rows.first['id'] as int;
          await txn.update(
            'members',
            <String, Object?>{
              'color_value': member.colorValue,
              'archived_at': member.archived ? now : null,
              'updated_at': now,
            },
            where: 'id = ?',
            whereArgs: <Object?>[localId],
          );
        } else {
          localId = await txn.insert('members', <String, Object?>{
            'uuid': 'tonglv-member-${member.sourceId}',
            'name': member.name,
            'color_value': member.colorValue,
            'sort_order': memberIds.length,
            'archived_at': member.archived ? now : null,
            'created_at': now,
            'updated_at': now,
          });
          newMembers++;
        }
        await txn.insert('member_wallets', <String, Object?>{
          'member_id': localId,
          'balance_minor': 0,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        memberIds[member.sourceId] = localId;
      }

      final Map<String, int> accountIds = <String, int>{};
      int newAccounts = 0;
      for (final TonglvAccount account in bundle.accounts) {
        if (requiredAccounts != null &&
            !requiredAccounts.contains(account.sourceId))
          continue;
        final mapped = bundle.targets[account.sourceId];
        if (payment && mapped != null) {
          if ((await txn.query(
            'accounts',
            columns: ['id'],
            where: 'id=? AND archived_at IS NULL',
            whereArgs: [mapped],
          )).isEmpty)
            throw StateError('所选账户已不可用');
          accountIds[account.sourceId] = mapped;
          continue;
        }
        final List<Map<String, Object?>> rows = await txn.query(
          'accounts',
          columns: <String>['id', 'archived_at'],
          where: 'name = ?',
          whereArgs: <Object?>[account.name],
          limit: 1,
        );
        final int localId;
        if (rows.isNotEmpty) {
          if (payment && rows.first['archived_at'] != null)
            throw StateError('同名账户已归档，请映射到其他账户');
          localId = rows.first['id'] as int;
        } else {
          localId = await txn.insert('accounts', <String, Object?>{
            'uuid': payment
                ? _uuid('payment-account-${account.sourceId}', now)
                : 'tonglv-account-${account.sourceId}',
            'name': account.name,
            'type': 'wallet',
            'icon': 'wallet',
            'opening_balance_minor': 0,
            'balance_minor': 0,
            'sort_order': accountIds.length,
            'created_at': now,
            'updated_at': now,
          });
          await txn.insert('account_funds', <String, Object?>{
            'account_id': localId,
            'member_id': null,
            'balance_minor': 0,
            'created_at': now,
            'updated_at': now,
          });
          newAccounts++;
        }
        accountIds[account.sourceId] = localId;
      }
      final int fallbackAccountId = accountIds.values.isNotEmpty
          ? accountIds.values.first
          : payment
          ? -1
          : ((await txn.query(
                  'accounts',
                  columns: <String>['id'],
                  where: 'archived_at IS NULL',
                  orderBy: 'sort_order, id',
                  limit: 1,
                )).first['id']
                as int);

      final Set<String> activeCategoryNames = (await txn.query(
        'categories',
        columns: <String>['name'],
        where: 'archived_at IS NULL',
      )).map((row) => row['name'] as String).toSet();

      int imported = 0;
      int skipped = 0;
      for (final TonglvEntry entry in bundle.entries) {
        if (payment && !known.add(entry.sourceId)) {
          skipped++;
          continue;
        }
        if (payment && !accountIds.containsKey(entry.accountSourceId))
          throw StateError('未映射支付账户');
        final int duplicate =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COUNT(*) FROM transactions WHERE source_app = ? AND source_row_key = ?',
                <Object?>[sourceApp, entry.sourceId],
              ),
            ) ??
            0;
        if (duplicate > 0) {
          skipped++;
          continue;
        }
        final EntryType entryType = entry.amount < 0
            ? EntryType.expense
            : EntryType.income;
        String category = entry.category;
        String importedNote = <String>[
          entry.title,
          entry.note,
        ].where((value) => value.isNotEmpty).join(' · ');
        if (sourceApp == 'generic_table') {
          final List<String> candidates = <String>[
            entry.category,
            entry.secondaryCategory,
          ].where((value) => value.isNotEmpty).toSet().toList();
          category = candidates.firstWhere(
            activeCategoryNames.contains,
            orElse: () => '其他',
          );
          final List<String> unmatched = candidates
              .where((value) => value != category)
              .toList();
          if (unmatched.isNotEmpty) {
            importedNote = <String>[
              importedNote,
              '原分类：${unmatched.join(' / ')}',
            ].where((value) => value.isNotEmpty).join(' · ');
          }
        }
        final int categoryId = await _categoryId(
          txn,
          category,
          now,
          type: entryType,
        );
        final int accountId =
            accountIds[entry.accountSourceId] ?? fallbackAccountId;
        final String type = entryType.name;
        final int amountMinor = _minor(entry.amount.abs());
        final int transactionId = await txn
            .insert('transactions', <String, Object?>{
              'uuid': '$sourceApp-transaction-${entry.sourceId}',
              'type': type,
              'amount_minor': amountMinor,
              'account_id': accountId,
              'category_id': categoryId,
              'occurred_at': entry.occurredAt.millisecondsSinceEpoch,
              'local_date': _dateKey(entry.occurredAt),
              'timezone': entry.occurredAt.timeZoneName,
              'note': importedNote,
              'source_app': sourceApp,
              'source_row_key': entry.sourceId,
              'created_at': now,
              'updated_at': now,
            });
        final List<int> linkedMembers = entry.memberSourceIds
            .map((sourceId) => memberIds[sourceId])
            .whereType<int>()
            .toList();
        await _insertMembers(txn, transactionId, linkedMembers, amountMinor);
        await txn.insert('transaction_fundings', <String, Object?>{
          'transaction_id': transactionId,
          'account_id': accountId,
          'member_id': null,
          'amount_minor': amountMinor,
          'sort_order': 0,
        });
        await txn.insert('transaction_wallet_sources', <String, Object?>{
          'transaction_id': transactionId,
          'source_member_id': null,
          'payer_member_id': null,
          'amount_minor': amountMinor,
          'sort_order': 0,
        });
        final int delta = type == 'expense' ? -amountMinor : amountMinor;
        if (payment && bundle.historyOnly) {
          await txn.rawUpdate(
            'UPDATE accounts SET opening_balance_minor=opening_balance_minor-?,updated_at=? WHERE id=?',
            [delta, now, accountId],
          );
          imported++;
          continue;
        }
        await txn.rawUpdate(
          'UPDATE accounts SET balance_minor = balance_minor + ?, updated_at = ? WHERE id = ?',
          <Object?>[delta, now, accountId],
        );
        await txn.rawUpdate(
          'UPDATE wallet_state SET common_balance_minor = common_balance_minor + ?, updated_at = ? WHERE id = 1',
          <Object?>[delta, now],
        );
        await txn.rawUpdate(
          '''
          UPDATE account_funds
          SET balance_minor = balance_minor + ?, updated_at = ?
          WHERE account_id = ? AND member_id IS NULL
          ''',
          <Object?>[delta, now, accountId],
        );
        imported++;
      }
      final String signature =
          'v${bundle.backupVersion}-${bundle.entries.length}-${bundle.entries.isEmpty ? 'empty' : bundle.entries.first.sourceId}';
      await txn.insert('import_jobs', <String, Object?>{
        'uuid': _uuid('import', now),
        'source_app': sourceApp,
        'file_name': sourceLabel,
        'file_hash': signature,
        'status': 'complete',
        'summary_json': '{"imported":$imported,"skipped":$skipped}',
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      return (
        imported: imported,
        skipped: skipped,
        members: newMembers,
        accounts: newAccounts,
      );
    });
  }

  LedgerAccount _accountFromRow(Map<String, Object?> row) => LedgerAccount(
    id: row['id'] as int,
    name: row['name'] as String,
    balance: (row['balance_minor'] as int) / 100,
    icon: row['icon'] as String? ?? 'wallet',
    kind: AccountKind.values.byName(row['kind'] as String? ?? 'asset'),
    creditLimit: ((row['credit_limit_minor'] as int?) ?? 0) / 100,
    archived: row['archived_at'] != null,
  );

  LedgerCategory _categoryFromRow(Map<String, Object?> row) {
    final String rawType = row['type'] as String? ?? 'expense';
    final String name = row['name'] as String;
    final EntryType type =
        rawType == 'income' ||
            (rawType == 'both' &&
                <String>[
                  '工资',
                  '红包',
                  '理财',
                  '打赏',
                  '报销',
                  '礼物',
                  '兼职',
                ].contains(name))
        ? EntryType.income
        : rawType == 'transfer'
        ? EntryType.transfer
        : EntryType.expense;
    return LedgerCategory(
      name: name,
      type: type,
      icon: row['icon'] as String? ?? 'tag',
      custom: (row['uuid'] as String? ?? '').startsWith('custom-category-'),
      both: rawType == 'both',
      memberId: row['member_id'] as int?,
    );
  }

  LedgerMember _memberFromRow(Map<String, Object?> row) => LedgerMember(
    id: row['id'] as int,
    name: row['name'] as String,
    colorValue: row['color_value'] as int,
    archived: row['archived_at'] != null,
  );

  RecurringRule _ruleFromRow(Map<String, Object?> row) => RecurringRule(
    id: row['id'] as int,
    name: row['name'] as String,
    type: EntryType.values.byName(row['type'] as String),
    amount: (row['amount_minor'] as int) / 100,
    frequency: row['frequency'] as String,
    anchorDate: DateTime.parse(row['anchor_date'] as String),
    accountId: row['account_id'] as int?,
    category: (row['category_name'] as String?) ?? '其他',
    enabled: (row['enabled'] as int) == 1,
  );

  LedgerEntry _entryFromRow(
    Map<String, Object?> row,
    List<int> memberIds,
    List<MemberShare> memberShares,
    List<EntryFunding> fundings,
    List<int> visibleMemberIds,
    List<WalletSource> walletSources,
    List<int> recorderIds,
  ) {
    final EntryType type = EntryType.values.byName(row['type'] as String);
    return LedgerEntry(
      id: row['id'] as int,
      recoveryFor: row['recovery_for'] as String?,
      recoveryKind: row['recovery_kind'] as String?,
      recoveredMinor: row['recovered_minor'] as int? ?? 0,
      type: type,
      amount: (row['amount_minor'] as int) / 100,
      category:
          (row['category_name'] as String?) ??
          (type == EntryType.transfer ? '转账' : '其他'),
      occurredAt: DateTime.fromMillisecondsSinceEpoch(
        row['occurred_at'] as int,
      ),
      note: row['note'] as String,
      accountId: row['account_id'] as int,
      toAccountId: row['to_account_id'] as int?,
      memberIds: memberIds,
      memberShares: memberShares,
      fundings: fundings,
      customSplit: row['custom_split'] == null
          ? null
          : row['custom_split'] == 1,
      outsideBudget: ((row['outside_budget'] as int?) ?? 0) == 1,
      initiatedByMemberId: row['initiated_by_member_id'] as int?,
      recordedByMemberId: row['recorded_by_member_id'] as int?,
      visibility: EntryVisibility.values.byName(
        row['visibility'] as String? ?? 'all',
      ),
      visibleMemberIds: visibleMemberIds,
      walletSources: walletSources,
      recorderIds: recorderIds,
      recurring: row['recurring_rule_id'] != null,
      recurringFrequency: (row['recurring_frequency'] as String?) ?? 'month',
      enteredAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      entryUuid: row['uuid'] as String,
      adjustmentDelta: ((row['adjustment_delta_minor'] as int?) ?? 0) / 100,
    );
  }

  Future<LedgerEntry?> _entryById(DatabaseExecutor db, int id) async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '''
      SELECT t.*, c.name AS category_name, r.frequency AS recurring_frequency
      FROM transactions t
      LEFT JOIN categories c ON c.id = t.category_id
      LEFT JOIN recurring_rules r ON r.id = t.recurring_rule_id
      WHERE t.id = ?
      LIMIT 1
      ''',
      <Object?>[id],
    );
    if (rows.isEmpty) return null;
    final List<Map<String, Object?>> memberRows = await db.query(
      'transaction_members',
      where: 'transaction_id = ?',
      whereArgs: <Object?>[id],
      orderBy: 'member_id',
    );
    final List<int> memberIds = memberRows
        .map((Map<String, Object?> row) => row['member_id'] as int)
        .toList();
    final List<MemberShare> memberShares = memberRows
        .map(
          (Map<String, Object?> row) => MemberShare(
            memberId: row['member_id'] as int,
            amount: ((row['share_minor'] as int?) ?? 0) / 100,
          ),
        )
        .toList();
    final List<EntryFunding> fundings =
        (await db.query(
          'transaction_fundings',
          where: 'transaction_id = ?',
          whereArgs: <Object?>[id],
          orderBy: 'sort_order, id',
        )).map((Map<String, Object?> row) {
          return EntryFunding(
            accountId: row['account_id'] as int,
            memberId: row['member_id'] as int?,
            amount: (row['amount_minor'] as int) / 100,
          );
        }).toList();
    final List<int> visibleMemberIds = (await db.query(
      'transaction_visible_members',
      where: 'transaction_id = ?',
      whereArgs: <Object?>[id],
      orderBy: 'member_id',
    )).map((Map<String, Object?> row) => row['member_id'] as int).toList();
    final List<WalletSource> walletSources =
        (await db.query(
          'transaction_wallet_sources',
          where: 'transaction_id = ?',
          whereArgs: <Object?>[id],
          orderBy: 'sort_order, id',
        )).map((Map<String, Object?> row) {
          return WalletSource(
            sourceMemberId: row['source_member_id'] as int?,
            payerMemberId: row['payer_member_id'] as int?,
            amount: (row['amount_minor'] as int) / 100,
          );
        }).toList();
    final List<int> recorderIds = (await db.query(
      'transaction_recorders',
      where: 'transaction_id = ?',
      whereArgs: <Object?>[id],
      orderBy: 'member_id',
    )).map((Map<String, Object?> row) => row['member_id'] as int).toList();
    return _entryFromRow(
      rows.first,
      memberIds,
      memberShares,
      fundings,
      visibleMemberIds,
      walletSources,
      recorderIds,
    );
  }

  bool _sameEntryVersion(LedgerEntry expected, LedgerEntry actual) {
    bool sameInts(List<int> a, List<int> b) =>
        a.length == b.length && a.toSet().containsAll(b);
    bool sameFundings(List<EntryFunding> a, List<EntryFunding> b) {
      if (a.length != b.length) return false;
      for (int index = 0; index < a.length; index++) {
        if (a[index].accountId != b[index].accountId ||
            a[index].memberId != b[index].memberId ||
            _minor(a[index].amount) != _minor(b[index].amount)) {
          return false;
        }
      }
      return true;
    }

    bool sameWallets(List<WalletSource> a, List<WalletSource> b) {
      if (a.length != b.length) return false;
      for (int index = 0; index < a.length; index++) {
        if (a[index].sourceMemberId != b[index].sourceMemberId ||
            a[index].payerMemberId != b[index].payerMemberId ||
            _minor(a[index].amount) != _minor(b[index].amount)) {
          return false;
        }
      }
      return true;
    }

    return expected.id == actual.id &&
        expected.type == actual.type &&
        _minor(expected.amount) == _minor(actual.amount) &&
        expected.category == actual.category &&
        expected.occurredAt == actual.occurredAt &&
        expected.note == actual.note &&
        expected.accountId == actual.accountId &&
        expected.toAccountId == actual.toAccountId &&
        expected.outsideBudget == actual.outsideBudget &&
        expected.initiatedByMemberId == actual.initiatedByMemberId &&
        expected.recordedByMemberId == actual.recordedByMemberId &&
        expected.visibility == actual.visibility &&
        sameInts(expected.memberIds, actual.memberIds) &&
        sameInts(expected.visibleMemberIds, actual.visibleMemberIds) &&
        sameInts(expected.recorderIds, actual.recorderIds) &&
        sameFundings(expected.fundings, actual.fundings) &&
        sameWallets(expected.walletSources, actual.walletSources);
  }

  Future<int> _categoryId(
    DatabaseExecutor db,
    String name,
    int now, {
    EntryType type = EntryType.expense,
    String icon = 'tag',
  }) async {
    final String normalizedName = name == '教育'
        ? '学习'
        : name == '居住'
        ? '住房'
        : name;
    final List<Map<String, Object?>> rows = await db.query(
      'categories',
      columns: <String>['id'],
      where: 'name = ?',
      whereArgs: <Object?>[normalizedName],
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first['id'] as int;
    return db.insert('categories', <String, Object?>{
      'uuid': _uuid('category', now),
      'name': normalizedName,
      'type': type.name,
      'icon': icon,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> _insertMembers(
    DatabaseExecutor db,
    int transactionId,
    List<int> memberIds,
    int amountMinor, {
    List<MemberShare> shares = const <MemberShare>[],
  }) async {
    final List<MemberShare> resolved = shares.isNotEmpty
        ? shares
        : equalMemberShares(memberIds, amountMinor);
    if (resolved.isEmpty) return;
    for (final MemberShare item in resolved) {
      final int share = _minor(item.amount);
      await db.insert('transaction_members', <String, Object?>{
        'transaction_id': transactionId,
        'member_id': item.memberId,
        'share_minor': share,
        'share_ratio': amountMinor == 0 ? 0 : share / amountMinor,
      });
    }
  }

  List<MemberShare> _resolvedMemberShares(LedgerEntry entry) {
    final int amountMinor = _minor(entry.amount);
    if (entry.memberShares.isNotEmpty) {
      final int total = entry.memberShares.fold<int>(
        0,
        (int sum, MemberShare share) => sum + _minor(share.amount),
      );
      if (total == amountMinor) return entry.memberShares;
      if (total != 0) {
        throw StateError('支出归属或收入归属金额合计必须等于账目金额');
      }
    }
    return equalMemberShares(entry.memberIds, amountMinor);
  }

  Future<List<EntryFunding>> _resolveFundings(
    DatabaseExecutor db,
    LedgerEntry entry,
  ) async {
    if (entry.type == EntryType.adjustment) return const <EntryFunding>[];
    final int amountMinor = _minor(entry.amount);
    if (amountMinor <= 0) throw StateError('账目金额至少为 0.01 元');
    if (entry.fundings.isNotEmpty) {
      final int total = entry.fundings.fold<int>(
        0,
        (int sum, EntryFunding funding) => sum + _minor(funding.amount),
      );
      if (total != amountMinor) {
        throw StateError('支付明细合计必须等于账目金额');
      }
      for (final EntryFunding funding in entry.fundings) {
        if (_minor(funding.amount) <= 0) throw StateError('账户分配金额至少为 0.01 元');
        await _validateFundingAccount(db, entry.type, funding.accountId);
      }
      return entry.fundings;
    }

    await _validateFundingAccount(db, entry.type, entry.accountId);
    if (entry.type == EntryType.income) {
      return <EntryFunding>[
        EntryFunding(accountId: entry.accountId, amount: entry.amount),
      ];
    }

    final List<Map<String, Object?>> accountRows = await db.query(
      'accounts',
      columns: <String>['kind', 'balance_minor', 'credit_limit_minor'],
      where: 'id = ?',
      whereArgs: <Object?>[entry.accountId],
      limit: 1,
    );
    if (accountRows.isEmpty) throw StateError('账户不存在');
    final Map<String, Object?> account = accountRows.first;
    final AccountKind kind = AccountKind.values.byName(
      account['kind'] as String? ?? 'asset',
    );
    final int available = kind == AccountKind.credit
        ? (account['balance_minor'] as int) +
              (account['credit_limit_minor'] as int)
        : account['balance_minor'] as int;
    if (available < amountMinor) {
      throw StateError('账户中的可用资金不足，请使用组合付款或明确借用其他成员资金');
    }
    return <EntryFunding>[
      EntryFunding(accountId: entry.accountId, amount: entry.amount),
    ];
  }

  Future<void> _validateFundingAccount(
    DatabaseExecutor db,
    EntryType type,
    int accountId,
  ) async {
    final List<Map<String, Object?>> rows = await db.query(
      'accounts',
      columns: <String>['kind', 'archived_at'],
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('账户不存在');
    if (rows.first['archived_at'] != null) throw StateError('归档账户不能用于新账目');
    final AccountKind kind = AccountKind.values.byName(
      rows.first['kind'] as String? ?? 'asset',
    );
    if ((type == EntryType.expense || type == EntryType.transfer) &&
        kind == AccountKind.loan) {
      throw StateError('贷款账户不能直接用于支付');
    }
  }

  Future<void> _insertFundings(
    DatabaseExecutor db,
    int transactionId,
    List<EntryFunding> fundings,
  ) async {
    for (int index = 0; index < fundings.length; index++) {
      final EntryFunding funding = fundings[index];
      await db.insert('transaction_fundings', <String, Object?>{
        'transaction_id': transactionId,
        'account_id': funding.accountId,
        'member_id': null,
        'amount_minor': _minor(funding.amount),
        'sort_order': index,
      });
    }
  }

  Future<void> _insertVisibleMembers(
    DatabaseExecutor db,
    int transactionId,
    List<int> memberIds,
  ) async {
    for (final int memberId in memberIds.toSet()) {
      await db.insert('transaction_visible_members', <String, Object?>{
        'transaction_id': transactionId,
        'member_id': memberId,
      });
    }
  }

  List<WalletSource> _walletSourcesForWrite(
    LedgerEntry entry,
    List<MemberShare> shares, {
    LedgerEntry? previous,
  }) {
    if (entry.type != EntryType.income || entry.walletSources.isNotEmpty) {
      return _resolvedWalletSources(entry, shares);
    }
    int? target;
    if (previous != null && previous.type == EntryType.income) {
      final original = _resolvedWalletSources(
        previous,
        _resolvedMemberShares(previous),
      );
      if (_minor(previous.amount) == _minor(entry.amount)) {
        return _retargetWalletSources(original, shares);
      }
      final ids = original.map((source) => source.sourceMemberId).toSet();
      if (ids.length > 1) throw StateError('修改金额时请重新选择入账荷包');
      target = ids.firstOrNull;
    }
    return _retargetWalletSources([
      WalletSource(sourceMemberId: target, amount: entry.amount),
    ], shares);
  }

  List<WalletSource> _resolvedWalletSources(
    LedgerEntry entry,
    List<MemberShare> memberShares,
  ) {
    if (entry.type == EntryType.transfer ||
        entry.type == EntryType.adjustment) {
      return const <WalletSource>[];
    }
    if (entry.walletSources.isNotEmpty) {
      final int total = entry.walletSources.fold<int>(
        0,
        (int sum, WalletSource source) => sum + _minor(source.amount),
      );
      if (total != _minor(entry.amount)) {
        throw StateError('荷包金额合计必须等于账目金额');
      }
      if (entry.walletSources.any((source) => source.amount < 0)) {
        throw StateError('荷包金额不能为负数');
      }
      // Zero shares still identify participants, but never move any money.
      return entry.walletSources
          .where((source) => _minor(source.amount) > 0)
          .toList();
    }
    if (memberShares.isEmpty) {
      return <WalletSource>[WalletSource(amount: entry.amount)];
    }
    return memberShares
        .where((share) => _minor(share.amount) != 0)
        .map(
          (MemberShare share) => WalletSource(
            sourceMemberId: share.memberId,
            payerMemberId: share.memberId,
            amount: share.amount,
          ),
        )
        .toList();
  }

  List<WalletSource> _retargetWalletSources(
    List<WalletSource> sources,
    List<MemberShare> payerShares,
  ) {
    if (payerShares.isEmpty) {
      return sources
          .map(
            (WalletSource source) => WalletSource(
              sourceMemberId: source.sourceMemberId,
              amount: source.amount,
            ),
          )
          .toList();
    }
    final List<(int, int)> remaining = payerShares
        .map((MemberShare share) => (share.memberId, _minor(share.amount)))
        .toList();
    final List<WalletSource> result = <WalletSource>[];
    int payerIndex = 0;
    for (final WalletSource source in sources) {
      int sourceRemaining = _minor(source.amount);
      while (sourceRemaining > 0 && payerIndex < remaining.length) {
        final (int memberId, int payerRemaining) = remaining[payerIndex];
        if (payerRemaining <= 0) {
          payerIndex++;
          continue;
        }
        final int allocated = math.min(sourceRemaining, payerRemaining);
        result.add(
          WalletSource(
            sourceMemberId: source.sourceMemberId,
            payerMemberId: memberId,
            amount: allocated / 100,
          ),
        );
        sourceRemaining -= allocated;
        remaining[payerIndex] = (memberId, payerRemaining - allocated);
      }
    }
    return result;
  }

  Future<void> _insertWalletSources(
    DatabaseExecutor db,
    int transactionId,
    List<WalletSource> sources,
  ) async {
    for (int index = 0; index < sources.length; index++) {
      final WalletSource source = sources[index];
      await db.insert('transaction_wallet_sources', <String, Object?>{
        'transaction_id': transactionId,
        'source_member_id': source.sourceMemberId,
        'payer_member_id': source.payerMemberId,
        'amount_minor': _minor(source.amount),
        'sort_order': index,
      });
    }
  }

  Future<void> _insertRecorders(
    DatabaseExecutor db,
    int transactionId,
    List<int> recorderIds,
  ) async {
    for (final int memberId in recorderIds.toSet()) {
      await db.insert('transaction_recorders', <String, Object?>{
        'transaction_id': transactionId,
        'member_id': memberId,
      });
    }
  }

  // Only withdraw the actual decrease. A receipt may already have been spent.
  Future<void> _applyIncomeChanges(
    Transaction txn,
    LedgerEntry current,
    List<EntryFunding> fundings,
    List<WalletSource> sources,
  ) async {
    final accounts = <int, int>{};
    final wallets = <int?, int>{};
    final previous = current.fundings.isEmpty
        ? [EntryFunding(accountId: current.accountId, amount: current.amount)]
        : current.fundings;
    for (final item in previous) {
      accounts[item.accountId] =
          (accounts[item.accountId] ?? 0) - _minor(item.amount);
    }
    for (final item in fundings) {
      accounts[item.accountId] =
          (accounts[item.accountId] ?? 0) + _minor(item.amount);
    }
    for (final delta in accounts.entries) {
      if (delta.value != 0)
        await _changeAccountFund(txn, delta.key, delta.value);
    }
    final before = _resolvedWalletSources(
      current,
      _resolvedMemberShares(current),
    );
    for (final item in before) {
      wallets[item.sourceMemberId] =
          (wallets[item.sourceMemberId] ?? 0) - _minor(item.amount);
    }
    for (final item in sources) {
      wallets[item.sourceMemberId] =
          (wallets[item.sourceMemberId] ?? 0) + _minor(item.amount);
    }
    for (final delta in wallets.entries) {
      if (delta.value == 0) continue;
      await _applyWalletBalances(txn, EntryType.income, [
        WalletSource(
          sourceMemberId: delta.key,
          amount: delta.value.abs() / 100,
        ),
      ], delta.value.sign);
    }
  }

  Future<void> _applyWalletBalances(
    DatabaseExecutor db,
    EntryType type,
    List<WalletSource> sources,
    int direction,
  ) async {
    if (type == EntryType.transfer || type == EntryType.adjustment) return;
    final int sign = type == EntryType.expense ? -direction : direction;
    final int now = DateTime.now().millisecondsSinceEpoch;
    for (final WalletSource source in sources) {
      final int delta = _minor(source.amount) * sign;
      if (source.sourceMemberId == null) {
        final List<Map<String, Object?>> rows = await db.query(
          'wallet_state',
          columns: <String>['common_balance_minor'],
          where: 'id = 1',
          limit: 1,
        );
        final int current = rows.isEmpty
            ? 0
            : rows.first['common_balance_minor'] as int;
        if (current + delta < 0) throw StateError('公共资金不足');
        await db.update('wallet_state', <String, Object?>{
          'common_balance_minor': current + delta,
          'updated_at': now,
        }, where: 'id = 1');
      } else {
        final List<Map<String, Object?>> rows = await db.query(
          'member_wallets',
          columns: <String>['balance_minor'],
          where: 'member_id = ?',
          whereArgs: <Object?>[source.sourceMemberId],
          limit: 1,
        );
        final int current = rows.isEmpty
            ? 0
            : rows.first['balance_minor'] as int;
        if (current + delta < 0) throw StateError('成员荷包余额不足');
        await db.insert('member_wallets', <String, Object?>{
          'member_id': source.sourceMemberId,
          'balance_minor': current + delta,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
  }

  Future<void> _insertHistory(
    DatabaseExecutor db, {
    required int transactionId,
    required String transactionUuid,
    required String action,
    required int? actorMemberId,
    required String summary,
    required int occurredAt,
  }) async {
    await db.insert('entry_history', <String, Object?>{
      'transaction_id': transactionId,
      'transaction_uuid': transactionUuid,
      'action': action,
      'actor_member_id': actorMemberId,
      'summary': summary,
      'occurred_at': occurredAt,
    });
  }

  String _entryUpdateSummary(
    LedgerEntry previous,
    LedgerEntry next,
    List<WalletSource> sources,
  ) {
    final List<String> changes = <String>[];
    if (_minor(previous.amount) != _minor(next.amount)) changes.add('金额');
    if (previous.category != next.category) changes.add('分类');
    if (previous.memberIds
            .toSet()
            .difference(next.memberIds.toSet())
            .isNotEmpty ||
        next.memberIds
            .toSet()
            .difference(previous.memberIds.toSet())
            .isNotEmpty) {
      changes.add('支出／收入归属');
    }
    if (previous.fundings.length != next.fundings.length ||
        previous.accountId != next.accountId) {
      changes.add('账户');
    }
    Map<int?, int> totals(List<WalletSource> sources) {
      final values = <int?, int>{};
      for (final s in sources) {
        values[s.sourceMemberId] =
            (values[s.sourceMemberId] ?? 0) + _minor(s.amount);
      }
      return values;
    }

    final before = totals(previous.walletSources);
    final after = totals(sources);
    if (before.length != after.length ||
        before.keys.any((id) => before[id] != after[id])) {
      changes.add('荷包来源');
    }
    if (previous.initiatedByMemberId != next.initiatedByMemberId) {
      changes.add('发起者');
    }
    if (previous.note != next.note) changes.add('备注');
    return changes.isEmpty ? '保存账目' : '修改${changes.join('、')}';
  }

  Future<void> _insertDebts(
    DatabaseExecutor db,
    int transactionId,
    EntryType type,
    List<WalletSource> walletSources,
  ) async {
    if (type != EntryType.expense) return;
    for (final MemberDebt debt in calculateMemberDebts(
      walletSources: walletSources,
    )) {
      await db.insert('member_debts', <String, Object?>{
        'transaction_id': transactionId,
        'creditor_member_id': debt.creditorMemberId,
        'debtor_member_id': debt.debtorMemberId,
        'amount_minor': _minor(debt.amount),
      });
    }
  }

  Future<void> _applyBalance(
    DatabaseExecutor db,
    LedgerEntry entry,
    int direction, {
    List<EntryFunding>? fundings,
  }) async {
    if (entry.type == EntryType.adjustment) return;
    final List<EntryFunding> resolved =
        fundings ??
        (entry.fundings.isNotEmpty
            ? entry.fundings
            : await _resolveFundings(db, entry));
    if (entry.type == EntryType.transfer) {
      if (entry.toAccountId == null) throw StateError('请选择转入账户');
      for (final EntryFunding funding in resolved) {
        final int amount = _minor(funding.amount) * direction;
        await _changeAccountFund(db, funding.accountId, -amount);
        await _changeAccountFund(db, entry.toAccountId!, amount);
      }
    } else {
      for (final EntryFunding funding in resolved) {
        final int amount = _minor(funding.amount) * direction;
        final int delta = entry.type == EntryType.expense ? -amount : amount;
        await _changeAccountFund(db, funding.accountId, delta);
      }
    }
  }

  Future<void> _changeAccountFund(
    DatabaseExecutor db,
    int accountId,
    int deltaMinor,
  ) async {
    final List<Map<String, Object?>> accountRows = await db.query(
      'accounts',
      columns: <String>['balance_minor', 'kind', 'credit_limit_minor'],
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
      limit: 1,
    );
    if (accountRows.isEmpty) throw StateError('账户不存在');
    final Map<String, Object?> account = accountRows.first;
    final AccountKind kind = AccountKind.values.byName(
      account['kind'] as String? ?? 'asset',
    );
    final int nextBalance = (account['balance_minor'] as int) + deltaMinor;
    if (kind == AccountKind.asset && nextBalance < 0) {
      throw StateError('资产账户余额不足');
    }
    if (kind == AccountKind.credit &&
        nextBalance < -(account['credit_limit_minor'] as int)) {
      throw StateError('已超过信用账户额度');
    }

    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'accounts',
      <String, Object?>{'balance_minor': nextBalance, 'updated_at': now},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  int _minor(double amount) => (amount * 100).round();
  String _period(DateTime month) =>
      '${month.year}-${month.month.toString().padLeft(2, '0')}';
  DateTime _monthFromPeriod(String period) {
    final List<String> parts = period.split('-');
    return DateTime(int.parse(parts[0]), int.parse(parts[1]));
  }

  String _dateKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  String _uuid(String prefix, int timestamp) =>
      '$prefix-$timestamp-${DateTime.now().microsecondsSinceEpoch}';

  static DateTime? _dateTimeFromMilliseconds(String? value) {
    final int? milliseconds = int.tryParse(value ?? '');
    return milliseconds == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }
}
