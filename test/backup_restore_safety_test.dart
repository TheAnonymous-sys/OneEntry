import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Map<String, Object?>> v9Backup(
    LedgerRepository repository, {
    required int first,
    required int second,
  }) async {
    final Map<String, Object?> backup = await repository.exportBackup();
    backup['schemaVersion'] = 9;
    final Map<String, Object?> tables =
        Map<String, Object?>.from(backup['tables'] as Map)
          ..remove('budget_total_rules')
          ..remove('data_repair_runs')
          ..remove('data_repair_records');
    final int now = DateTime.now().millisecondsSinceEpoch;
    tables['budgets'] = <Map<String, Object?>>[
      <String, Object?>{
        'id': 1,
        'period': '2029-08',
        'category_id': null,
        'amount_minor': first,
        'created_at': now - 1,
        'updated_at': now - 1,
      },
      <String, Object?>{
        'id': 2,
        'period': '2029-08',
        'category_id': null,
        'amount_minor': second,
        'created_at': now,
        'updated_at': now,
      },
    ];
    backup['tables'] = tables;
    return backup;
  }

  test('v9相同重复总预算恢复到v11时安全去重', () async {
    final Directory temp = Directory.systemTemp.createTempSync('backup_same_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase sourceDb = AppDatabase(
      path: p.join(temp.path, 'source.db'),
      seedOnCreate: false,
    );
    final LedgerRepository source = LedgerRepository(sourceDb);
    await source.addAccount(name: '现金', openingBalance: 100);
    final Map<String, Object?> backup = await v9Backup(
      source,
      first: 80000,
      second: 80000,
    );
    await sourceDb.close();

    final AppDatabase targetDb = AppDatabase(
      path: p.join(temp.path, 'target.db'),
      seedOnCreate: false,
    );
    addTearDown(targetDb.close);
    final LedgerRepository target = LedgerRepository(targetDb);
    await target.replaceFromBackup(backup);

    expect((await target.loadBudgetMonth(DateTime(2029, 8))).total, 800);
    final Database db = await targetDb.database;
    expect(
      Sqflite.firstIntValue(
        await db.rawQuery(
          "SELECT COUNT(*) FROM budgets WHERE period = '2029-08' AND category_id IS NULL",
        ),
      ),
      1,
    );
  });

  test('v9冲突重复总预算拒绝恢复且保留原账本', () async {
    final Directory temp = Directory.systemTemp.createTempSync(
      'backup_conflict_',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'target.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.addAccount(name: '原账户', openingBalance: 123);
    final Map<String, Object?> backup = await v9Backup(
      repository,
      first: 80000,
      second: 90000,
    );

    await expectLater(
      repository.replaceFromBackup(backup),
      throwsA(isA<FormatException>()),
    );
    expect((await repository.load()).accounts.single.name, '原账户');
    expect((await repository.load()).accounts.single.balance, 123);
  });
}
