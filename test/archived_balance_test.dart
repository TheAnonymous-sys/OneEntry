import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/models/ledger_models.dart';

void main() {
  test('归档期间调余额保留流水，恢复时只计入最新余额一次', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final app = AppDatabase(path: inMemoryDatabasePath, seedOnCreate: false);
    addTearDown(app.close);
    final repository = LedgerRepository(app);
    final db = await app.database;
    Future<int> common() async {
      final row = (await db.query('wallet_state')).single;
      return row['common_balance_minor'] as int;
    }

    await repository.addAccount(name: '测试', openingBalance: 100);
    final id = (await db.query('accounts')).single['id'] as int;
    await repository.setAccountArchived(id, true);
    expect(await common(), 0);
    Future<void> edit(double balance) => repository.updateAccount(
      id,
      name: '测试',
      icon: 'wallet',
      kind: AccountKind.asset,
      creditLimit: 0,
      balance: balance,
    );

    await edit(20.01);
    await edit(20.01);
    expect(await common(), 0);
    final row = (await db.query('transactions')).single;
    expect(row['type'], 'adjustment');
    expect(row['adjustment_delta_minor'], -7999);
    await repository.runDataHealthCheck();
    expect((await db.query('accounts')).single['balance_minor'], 2001);
    await repository.setAccountArchived(id, false);
    expect(await common(), 2001);
    await edit(22.02);
    expect(await common(), 2202);
    expect(await db.query('transactions'), hasLength(2));
  });
}
