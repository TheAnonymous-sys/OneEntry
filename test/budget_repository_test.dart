import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('总预算重复规则可被单月预算覆盖并从后续月份改写', () async {
    final Directory temp = Directory.systemTemp.createTempSync(
      'oneentry-budget-rule-',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'budget.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);

    await repository.setRecurringMonthlyBudget(DateTime(2026, 11), 3000);

    expect(
      (await repository.loadBudgetMonth(DateTime(2026, 10))).total,
      isNull,
    );
    final BudgetMonthData november = await repository.loadBudgetMonth(
      DateTime(2026, 11),
    );
    expect(november.total, 3000);
    expect(november.source, BudgetSource.recurring);
    expect(november.recurringSince, DateTime(2026, 11));
    expect((await repository.loadBudgetMonth(DateTime(2026, 12))).total, 3000);

    await repository.setMonthlyBudget(DateTime(2026, 12), 3500);
    final BudgetMonthData december = await repository.loadBudgetMonth(
      DateTime(2026, 12),
    );
    expect(december.total, 3500);
    expect(december.source, BudgetSource.monthly);
    expect((await repository.loadBudgetMonth(DateTime(2027, 1))).total, 3000);

    await repository.setRecurringMonthlyBudget(DateTime(2027, 1), 4000);
    expect((await repository.loadBudgetMonth(DateTime(2026, 12))).total, 3500);
    expect((await repository.loadBudgetMonth(DateTime(2027, 1))).total, 4000);
    expect((await repository.loadBudgetMonth(DateTime(2027, 2))).total, 4000);
  });

  test('重复预算规则会进入完整备份', () async {
    final Directory temp = Directory.systemTemp.createTempSync(
      'oneentry-budget-backup-',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'backup.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.setRecurringMonthlyBudget(DateTime(2026, 11), 3000);

    final Map<String, Object?> backup = await repository.exportBackup();
    final Map<String, Object?> tables = Map<String, Object?>.from(
      backup['tables']! as Map,
    );
    expect(tables['budget_total_rules'], isNotEmpty);
  });
}
