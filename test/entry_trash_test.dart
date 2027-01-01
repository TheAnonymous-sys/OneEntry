import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/models/ledger_models.dart';

void main() {
  test('删除、恢复和彻底删除不会重复扣款', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final app = AppDatabase(path: inMemoryDatabasePath);
    addTearDown(app.close);
    final repo = LedgerRepository(app);
    final db = await app.database;
    Future<int> cash() async =>
        (await db.rawQuery(
              'SELECT balance_minor FROM accounts WHERE id = 1',
            )).single['balance_minor']
            as int;

    final initial = await cash();
    final entry = await repo.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 12.34,
        category: '餐饮',
        occurredAt: DateTime.now(),
        note: '午餐',
        accountId: 1,
        memberIds: [1],
        walletSources: [WalletSource(sourceMemberId: null, amount: 12.34)],
      ),
    );
    expect(await cash(), initial - 1234);
    await repo.deleteEntries([entry, entry]);
    expect(await cash(), initial);
    final stamp = (await repo.trashEntries()).single['deleted_at'] as int;
    await db.update('accounts', {'archived_at': 1}, where: 'id = 1');
    await expectLater(
      repo.resolveTrash(entry.id, stamp, restore: true),
      throwsStateError,
    );
    expect(await repo.trashEntries(), hasLength(1));
    await db.update('accounts', {'archived_at': null}, where: 'id = 1');
    await repo.resolveTrash(entry.id, stamp, restore: true);
    await repo.resolveTrash(entry.id, stamp, restore: true);
    expect(await cash(), initial - 1234);
    expect(await repo.trashEntries(), isEmpty);
    await repo.deleteEntry(entry);
    final next = (await repo.trashEntries()).single['deleted_at'] as int;
    await repo.resolveTrash(entry.id, next, restore: false);
    expect(await cash(), initial);
    expect(await repo.trashEntries(), isEmpty);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });
}
