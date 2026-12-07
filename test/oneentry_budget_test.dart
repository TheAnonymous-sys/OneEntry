import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';

void main() {
  late LedgerRepository repository;
  late LedgerController controller;
  late AppDatabase database;
  final DateTime january = DateTime(2030, 1);
  final DateTime february = DateTime(2030, 2);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final Directory temporary = Directory.systemTemp.createTempSync('audit_');
    addTearDown(() => temporary.deleteSync(recursive: true));
    database = AppDatabase(
      path: '${temporary.path}/test.db',
      seedOnCreate: false,
    );
    addTearDown(database.close);
    repository = LedgerRepository(database);
    controller = LedgerController(repository);
    addTearDown(controller.dispose);
    await repository.addAccount(name: 'test', openingBalance: 321);
    await controller.initialize();
  });

  test('恢复备份后预算缓存失效', () async {
    await controller.setMonthlyBudget(january, 800);
    final Map<String, Object?> backup = await controller.exportBackup();
    await controller.setMonthlyBudget(january, 1500);
    await controller.replaceFromBackup(backup);
    expect((await repository.loadBudgetMonth(january)).total, 800);
    expect((await controller.loadBudgetMonth(january)).total, 800);
  });

  test('清空账本后预算缓存失效', () async {
    await controller.setMonthlyBudget(january, 1500);
    await controller.clearAllData();
    expect((await repository.loadBudgetMonth(january)).total, isNull);
    expect((await controller.loadBudgetMonth(january)).total, isNull);
  });

  test('重复总预算变更不能破坏后续分类预算', () async {
    await controller.setRecurringMonthlyBudget(january, 3000);
    expect(await controller.setCategoryBudget(february, '餐饮', 2000), true);
    await expectLater(
      controller.setRecurringMonthlyBudget(january, 1000),
      throwsA(isA<StateError>()),
    );
    final BudgetMonthData data = await repository.loadBudgetMonth(february);
    expect(data.total, greaterThanOrEqualTo(data.categories['餐饮']!));
  });

  test('重复预算重新初始化后仍同步导出字段', () async {
    await controller.setRecurringMonthlyBudget(controller.budgetMonth, 3000);
    expect(controller.monthlyBudget, 3000);
    await controller.initialize();
    expect(
      (await repository.loadBudgetMonth(controller.budgetMonth)).total,
      3000,
    );
    expect(controller.monthlyBudget, 3000);
  });

  test('重新初始化后保留已查看的非当前月份预算缓存', () async {
    final DateTime august = DateTime(2029, 8);
    await controller.setMonthlyBudget(august, 500);
    expect((await controller.loadBudgetMonth(august)).total, 500);
    await controller.addAccount('another', 100, 'wallet');
    expect(controller.budgetForMonth(august)?.total, 500);
  });
}
