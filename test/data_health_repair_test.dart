import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/models/ledger_models.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('v10错误账户升级前保留副本并按流水安全修复', () async {
    final Directory temp = Directory.systemTemp.createTempSync('repair_v10_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final String path = p.join(temp.path, 'oneentry.db');
    final AppDatabase oldDatabase = AppDatabase(
      path: path,
      version: 10,
      seedOnCreate: false,
    );
    final LedgerRepository oldRepository = LedgerRepository(oldDatabase);
    await oldRepository.addAccount(name: '现金', openingBalance: 321);
    final Database oldDb = await oldDatabase.database;
    await oldDb.update('accounts', <String, Object?>{'balance_minor': 35100});
    await oldDb.update('wallet_state', <String, Object?>{
      'common_balance_minor': 35100,
    }, where: 'id = 1');
    await oldDatabase.close();

    final AppDatabase upgraded = AppDatabase(path: path, seedOnCreate: false);
    addTearDown(upgraded.close);
    final LedgerController controller = LedgerController(
      LedgerRepository(upgraded),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(controller.accounts.single.balance, 321);
    expect(controller.commonFund, 321);
    expect(
      (await controller.dataRepairRecords()).any(
        (DataRepairRecord record) =>
            record.issueCode == 'account_rebuild' && record.severity == 'fixed',
      ),
      isTrue,
    );
    final Directory protection = Directory(
      p.join(temp.path, 'oneentry_upgrade_backups'),
    );
    expect(await protection.exists(), isTrue);
    expect(
      await protection.list().where((entity) => entity is File).isEmpty,
      isFalse,
    );
  });

  test('证据不足的历史荷包归属只提示且重复检查幂等', () async {
    final Directory temp = Directory.systemTemp.createTempSync(
      'repair_wallet_',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'oneentry.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.addAccount(name: '现金', openingBalance: 321);
    await repository.addMember(name: 'A', colorValue: 0xff225588);
    final LedgerSnapshot snapshot = await repository.load();
    final int memberId = snapshot.members.single.id;
    await repository.setWalletBalances(
      commonFund: 251,
      memberBalances: <int, double>{memberId: 70},
    );
    final Database db = await database.database;
    await db.insert('entry_history', <String, Object?>{
      'transaction_id': null,
      'transaction_uuid': 'deleted-old-entry',
      'action': 'deleted',
      'actor_member_id': memberId,
      'summary': '批量删除账目 ¥30.00',
      'occurred_at': DateTime.now().millisecondsSinceEpoch,
    });

    final DataHealthReport first = await repository.runDataHealthCheck();
    final int recordCount = (await repository.dataRepairRecords()).length;
    final DataHealthReport second = await repository.runDataHealthCheck();
    final LedgerSnapshot after = await repository.load();

    expect(first.warnings, greaterThanOrEqualTo(1));
    expect(second.fixed, 0);
    expect(second.warnings, first.warnings);
    expect(
      second.records.where((r) => r.latest && r.severity == 'warning'),
      hasLength(second.warnings),
    );
    expect((await repository.dataRepairRecords()).length, recordCount);
    expect(after.memberWallets[memberId], 70);
    expect(after.commonFund, 251);
  });

  test('修复事务中断时原始余额和修复记录均回滚', () async {
    final Directory temp = Directory.systemTemp.createTempSync('repair_abort_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'oneentry.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.addAccount(name: '现金', openingBalance: 321);
    final Database db = await database.database;
    await db.update('accounts', <String, Object?>{'balance_minor': 35100});
    await db.execute('''
      CREATE TRIGGER abort_repair BEFORE UPDATE OF balance_minor ON accounts
      BEGIN SELECT RAISE(ABORT, 'simulated repair failure'); END
    ''');

    await expectLater(repository.runDataHealthCheck(), throwsA(anything));
    expect((await db.query('accounts')).single['balance_minor'], 35100);
    expect(await repository.dataRepairRecords(), isEmpty);
    expect(await db.query('data_repair_runs'), isEmpty);
  });

  test('孤立付款账户只记录警告且不阻止加载或改写余额', () async {
    final Directory temp = Directory.systemTemp.createTempSync(
      'repair_orphan_',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'oneentry.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.addAccount(name: '现金', openingBalance: 100);
    final int accountId = (await repository.load()).accounts.single.id;
    await repository.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: DateTime(2029, 1, 1),
        note: '',
        accountId: accountId,
      ),
    );
    final Database db = await database.database;
    final int transactionId =
        (await db.query('transactions', columns: <String>['id'])).single['id']
            as int;
    await db.execute('PRAGMA foreign_keys = OFF');
    await db.delete(
      'transaction_fundings',
      where: 'transaction_id = ?',
      whereArgs: <Object?>[transactionId],
    );
    await db.insert('transaction_fundings', <String, Object?>{
      'transaction_id': transactionId,
      'account_id': 999,
      'member_id': null,
      'amount_minor': 3000,
      'sort_order': 0,
    });
    await db.execute('PRAGMA foreign_keys = ON');

    final DataHealthReport report = await repository.runDataHealthCheck();
    final LedgerSnapshot loaded = await repository.load();
    expect(report.warnings, greaterThanOrEqualTo(1));
    expect(loaded.accounts.single.balance, 70);
    expect(loaded.entries, hasLength(1));
  });

  test('组合付款仅缺部分明细时保留所有账户余额', () async {
    final Directory temp = Directory.systemTemp.createTempSync('repair_split_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'oneentry.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.addAccount(name: 'A', openingBalance: 100);
    await repository.addAccount(name: 'B', openingBalance: 100);
    final List<LedgerAccount> accounts = (await repository.load()).accounts;
    await repository.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: DateTime(2029, 1, 1),
        note: '',
        accountId: accounts.first.id,
        fundings: <EntryFunding>[
          EntryFunding(accountId: accounts.first.id, amount: 10),
          EntryFunding(accountId: accounts.last.id, amount: 20),
        ],
      ),
    );
    final Database db = await database.database;
    await db.delete(
      'transaction_fundings',
      where: 'account_id = ?',
      whereArgs: <Object?>[accounts.last.id],
    );
    await db.delete(
      'settings',
      where: 'key = ?',
      whereArgs: <Object?>['data_health_v11_completed'],
    );
    final LedgerSnapshot loaded = await repository.load();
    expect(
      <String, double>{
        for (final account in loaded.accounts) account.name: account.balance,
      },
      <String, double>{'A': 90, 'B': 80},
    );
  });

  test('组合付款全部缺失明细时保留所有账户余额', () async {
    final Directory temp = Directory.systemTemp.createTempSync(
      'repair_split_all_missing_',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'oneentry.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.addAccount(name: 'A', openingBalance: 100);
    await repository.addAccount(name: 'B', openingBalance: 100);
    final List<LedgerAccount> accounts = (await repository.load()).accounts;
    await repository.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: DateTime(2029, 1, 1),
        note: '',
        accountId: accounts.first.id,
        fundings: <EntryFunding>[
          EntryFunding(accountId: accounts.first.id, amount: 10),
          EntryFunding(accountId: accounts.last.id, amount: 20),
        ],
      ),
    );
    final Database db = await database.database;
    await db.delete('transaction_fundings');
    await db.delete(
      'settings',
      where: 'key = ?',
      whereArgs: <Object?>['data_health_v11_completed'],
    );
    final LedgerSnapshot loaded = await repository.load();
    expect(
      <String, double>{
        for (final account in loaded.accounts) account.name: account.balance,
      },
      <String, double>{'A': 90, 'B': 80},
    );
    expect(
      (await repository.dataRepairRecords()).any(
        (DataRepairRecord record) =>
            record.issueCode == 'missing_transaction_funding',
      ),
      isTrue,
    );
  });

  test('孤立转账付款账户同时保护来源与目标余额', () async {
    final Directory temp = Directory.systemTemp.createTempSync(
      'repair_transfer_orphan_',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase(
      path: p.join(temp.path, 'oneentry.db'),
      seedOnCreate: false,
    );
    addTearDown(database.close);
    final LedgerRepository repository = LedgerRepository(database);
    await repository.addAccount(name: 'A', openingBalance: 100);
    await repository.addAccount(name: 'B', openingBalance: 100);
    final List<LedgerAccount> accounts = (await repository.load()).accounts;
    await repository.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.transfer,
        amount: 30,
        category: '转账',
        occurredAt: DateTime(2029, 1, 1),
        note: '',
        accountId: accounts.first.id,
        toAccountId: accounts.last.id,
      ),
    );
    final Database db = await database.database;
    await db.execute('PRAGMA foreign_keys = OFF');
    await db.update('transaction_fundings', <String, Object?>{
      'account_id': 999,
    });
    await db.execute('PRAGMA foreign_keys = ON');
    await db.delete(
      'settings',
      where: 'key = ?',
      whereArgs: <Object?>['data_health_v11_completed'],
    );
    final LedgerSnapshot loaded = await repository.load();
    expect(
      <String, double>{
        for (final account in loaded.accounts) account.name: account.balance,
      },
      <String, double>{'A': 70, 'B': 130},
    );
  });
}
