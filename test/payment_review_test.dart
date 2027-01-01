import 'package:flutter/material.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/models/ledger_models.dart';
import 'package:yibi/services/tonglv_importer.dart';
import 'package:yibi/features/settings/payment_review.dart';

 No newline at end of file
void main() {
  final date = DateTime(2026, 12, 31, 23, 59);
  TonglvEntry row(String key, double amount) => TonglvEntry(
    sourceId: key,
    title: '商贸公司',
    note: '',
    amount: amount,
    occurredAt: date,
    accountSourceId: 'a',
    category: '购物',
    memberSourceIds: const [],
  );
  TonglvImportBundle bill(
    List<TonglvEntry> entries, {
    bool history = true,
    Map<String, String> links = const {},
    int account = 1,
  }) => TonglvImportBundle(
    accounts: const [TonglvAccount(sourceId: 'a', name: '支付别名')],
    members: const [],
    entries: entries,
    backupVersion: 1,
    platform: '微信支付',
    historyOnly: history,
    targets: {'a': account},
    matches: links,
  );
  testWidgets('疑似重复默认暂缓，用户确认保留手记后才写入匹配', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = LedgerController(LedgerRepository(AppDatabase()));
    addTearDown(controller.dispose);
    controller.entries.add(
      LedgerEntry(
        id: 1,
        type: EntryType.expense,
        amount: 15,
        category: '餐饮',
        occurredAt: date,
        note: '晚饭',
        accountId: 1,
        entryUuid: 'original',
      ),
    );
    TonglvImportBundle? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await reviewPaymentBill(
                  ctx,
                  controller,
                  bill([row('x', -15)]),
                  {},
                );
              },
              child: const Text('开始'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('开始'));
    await tester.pumpAndSettle();
    expect(find.textContaining('新增 0 · 匹配 0'), findsOneWidget);
    await tester.ensureVisible(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('商贸公司'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('晚饭'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('新增 0 · 匹配 1'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    await tester.tap(find.text('确认写入'));
    await tester.pumpAndSettle();
    expect(result!.entries, isEmpty);
    expect(result!.matches, {'x': 'original'});
  });
  test('跨年同额匹配不要求商户同名，排除反向和超期', () {
    final index = PaymentIndex([
      for (final day in [1, 2])
        LedgerEntry(
          id: day,
          type: EntryType.expense,
          amount: 15,
          category: '餐饮',
          occurredAt: DateTime(2027, 1, day),
          note: '晚饭',
          accountId: 1,
        ),
    ]);
    expect(index.candidates(row('x', -15), 1).single.id, 1);
    expect(index.candidates(row('x', 15), 1), isEmpty);
  });
  test('历史补录不改变余额，去重、回收站、匹配关系及映射异常回滚', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final app = AppDatabase(path: inMemoryDatabasePath);
    addTearDown(app.close);
    final db = await app.database;
    final repo = LedgerRepository(app);
    Future<List<Object?>> balances() async => [
      await db.rawQuery('select id,balance_minor from accounts'),
      await db.query('wallet_state'),
      await db.query('member_wallets'),
    ];
    final original = await repo.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 15,
        category: '餐饮',
        occurredAt: date,
        note: '晚饭',
        accountId: 1,
      ),
    );
    final before = await balances();
    final batch = bill(
      [row('x', -10), row('y', 4), row('x', -10)],
      links: {'z': original.entryUuid!},
    );
    final result = await repo.importTonglv(batch, sourceApp: 'generic_table');
    expect(result.imported, 2);
    expect(result.accounts, 0);
    expect(await balances(), before);
    expect(await repo.knownPayments(), containsAll(['x', 'y', 'z']));
    expect(
      (await repo.importTonglv(batch, sourceApp: 'generic_table')).imported,
      0,
    );
    await expectLater(
      repo.importTonglv(
        bill(
          [row('bad', -2)],
          account: 999999,
          links: {'rollback': original.entryUuid!},
        ),
        sourceApp: 'generic_table',
      ),
      throwsStateError,
    );
    expect(await repo.knownPayments(), isNot(contains('rollback')));
    final saved = await repo.exportBackup();
    await repo.replaceFromBackup(saved);
    final imported = (await repo.load()).entries.singleWhere(
      (e) => e.entryUuid == 'generic_table-transaction-x',
    );
    expect(imported.accountId, 1);
    await repo.deleteEntry(imported);
    expect(await repo.knownPayments(), containsAll(['x', 'z']));
    expect(
      (await repo.importTonglv(batch, sourceApp: 'generic_table')).imported,
      0,
    );
    final cash =
        (await db.query('accounts', where: 'id=1')).single['balance_minor']
            as int;
    await repo.importTonglv(
      bill([row('more', 4)], history: false),
      sourceApp: 'generic_table',
    );
    expect(
      (await db.query('accounts', where: 'id=1')).single['balance_minor'],
      cash + 400,
    );
  });