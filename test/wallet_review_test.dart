import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/entry/wallet_review_page.dart';
import 'package:yibi/models/ledger_models.dart';

LedgerEntry item(
  EntryType type,
  int amount, {
  int id = 0,
  int recipient = 1,
  int? payer,
  DateTime? date,
}) => LedgerEntry(
  id: id,
  type: type,
  amount: amount.toDouble(),
  category: '其他',
  occurredAt: date ?? DateTime(2024, 5, 1),
  note: type == EntryType.income ? '旧收入' : '旧支出',
  accountId: 1,
  memberIds: [payer ?? recipient],
  walletSources: [
    WalletSource(
      amount: amount.toDouble(),
      sourceMemberId: recipient,
      payerMemberId: payer ?? recipient,
    ),
  ],
);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  for (final cents in [1, 2, 3, 11]) {
    for (final legacy in [true, false]) {
      test('三人收入 ${cents} 分，保留全体归属，只写正数流水，旧版来源 $legacy', () async {
        final app = AppDatabase(
          path: inMemoryDatabasePath,
          seedOnCreate: false,
        );
        addTearDown(app.close);
        final repo = LedgerRepository(app);
        await repo.addAccount(name: '原账户', openingBalance: 0);
        await repo.addAccount(name: '收款账户', openingBalance: 0);
        for (final name in ['甲', '乙', '丙']) {
          await repo.addMember(name: name, colorValue: 1);
        }
        const ids = [1, 2, 3];
        final shares = legacy
            ? [
                for (final id in ids)
                  MemberShare(
                    memberId: id,
                    amount: (cents ~/ 3 + (id == 3 ? cents % 3 : 0)) / 100,
                  ),
              ]
            : equalMemberShares(ids, cents);
        final saved = await repo.addEntry(
          LedgerEntry(
            id: 0,
            type: EntryType.income,
            amount: cents / 100,
            category: '其他收入',
            occurredAt: DateTime.now(),
            note: '',
            accountId: 2,
            memberIds: ids,
            memberShares: shares,
            walletSources: [
              if (legacy)
                for (final share in shares)
                  WalletSource(
                    amount: share.amount,
                    sourceMemberId: share.memberId,
                    payerMemberId: share.memberId,
                  ),
            ],
          ),
        );
        final data = await repo.load();
        final income = data.entries.singleWhere(
          (e) => e.type == EntryType.income,
        );
        expect(income.id, saved.id);
        expect(income.memberIds, ids);
        expect(
          income.memberShares.map((s) => s.amount),
          shares.map((s) => s.amount),
        );
        expect(income.walletSources.every((s) => s.amount > 0), isTrue);
        expect(
          income.walletSources.fold<int>(
            0,
            (a, s) => a + (s.amount * 100).round(),
          ),
          cents,
        );
        expect(data.accounts.singleWhere((a) => a.id == 1).balance, 0);
        expect(
          data.accounts.singleWhere((a) => a.id == 2).balance,
          cents / 100,
        );
        expect(
          (data.commonFund * 100).round() +
              data.memberWallets.values.fold<int>(
                0,
                (a, v) => a + (v * 100).round(),
              ),
          cents,
        );
        await repo.deleteEntry(income);
        final after = await repo.load();
        expect(after.accounts.every((a) => a.balance == 0), isTrue);
        expect(after.memberWallets.values.every((v) => v == 0), isTrue);
        expect(after.commonFund, 0);
      });
    }
  }

  group('旧账核对', () {
    late LedgerRepository repo;
    late Database db;
    setUp(() async {
      final app = AppDatabase(path: inMemoryDatabasePath, seedOnCreate: false);
      addTearDown(app.close);
      db = await app.database;
      repo = LedgerRepository(app);
      await repo.addAccount(name: '现金', openingBalance: 0);
      await repo.addMember(name: '甲', colorValue: 1);
      await repo.addMember(name: '乙', colorValue: 2);
      await repo.addEntry(item(EntryType.income, 40));
      await repo.addEntry(item(EntryType.expense, 9));
      await repo.addEntry(
        item(EntryType.expense, 6, date: DateTime(2024, 4, 1)),
      );
    });
    Future<WalletReview> build() async {
      final data = await repo.load();
      return WalletReview(
        data.entries.singleWhere((e) => e.type == EntryType.income),
        data.entries.where((e) => e.type == EntryType.expense),
        {1: 2500, 2: 0},
        0,
      );
    }

    test('旧备份恢复后提示，按最终余额整组转回，原账户和归属不动', () async {
      final backup = await repo.exportBackup();
      (backup['tables'] as Map).remove('wallet_allowances');
      backup['schemaVersion'] = 11;
      await repo.replaceFromBackup(backup);
      final c = LedgerController(repo);
      addTearDown(c.dispose);
      await c.initialize();
      expect(c.legacyWalletIncomes, hasLength(1));
      final plan = await build();
      expect(plan.valid, isTrue);
      expect(plan.nextCommon, 2500);
      await c.moveIncomeToCommon(plan);
      expect(c.legacyWalletIncomes, isEmpty);
      expect(c.accounts.single.balance, 25);
      expect(c.commonFund, 25);
      expect(c.memberWallets[1], 0);
      expect(
        c.entries.every(
          (e) => e.walletSources.single.common && e.memberIds.single == 1,
        ),
        isTrue,
      );
      expect(
        (await repo.entryHistory(
          plan.income.id,
        )).any((h) => h.summary.contains('核对荷包')),
        isTrue,
      );
      await expectLater(repo.moveIncomeToCommon(plan), throwsStateError);
    });

    test('不够转回、重复支出、无关成员和代付均不会误改', () async {
      final p = await build();
      final partial = WalletReview(
        p.income,
        p.expenses.take(1),
        p.balances,
        p.common,
      );
      expect(partial.valid, isFalse);
      await expectLater(repo.moveIncomeToCommon(partial), throwsStateError);
      expect(
        () => WalletReview(
          p.income,
          [...p.expenses, ...p.expenses],
          p.balances,
          p.common,
        ),
        throwsStateError,
      );
      expect(
        WalletReview.canInclude(
          p.income,
          item(EntryType.expense, 1, recipient: 2),
        ),
        isFalse,
      );
      expect(
        WalletReview.canInclude(p.income, item(EntryType.expense, 1, payer: 2)),
        isFalse,
      );
      expect((await repo.load()).memberWallets[1], 25);
      expect(
        (await repo.load()).entries.every(
          (e) => !e.walletSources.single.common,
        ),
        isTrue,
      );
    });

    test('预览后手动分配，拒绝过时的修改', () async {
      final p = await build();
      await repo.setWalletBalances(
        commonFund: 1,
        memberBalances: {1: 24, 2: 0},
      );
      await expectLater(repo.moveIncomeToCommon(p), throwsStateError);
      expect((await repo.load()).commonFund, 1);
    });

    test('中途写入失败，余额和历史回滚', () async {
      final p = await build();
      await db.execute(
        """CREATE TRIGGER fail_review BEFORE UPDATE OF source_member_id ON transaction_wallet_sources
        WHEN OLD.transaction_id = ${p.expenses.last.id} BEGIN SELECT RAISE(ABORT, 'rollback'); END""",
      );
      await expectLater(
        repo.moveIncomeToCommon(p),
        throwsA(isA<DatabaseException>()),
      );
      final data = await repo.load();
      expect(data.memberWallets[1], 25);
      expect(data.entries.every((e) => !e.walletSources.single.common), isTrue);
      expect((await repo.entryHistory(p.income.id)), hasLength(1));
    });

    test('有导入来源时，即使重算金额为正也不覆盖余额', () async {
      await db.rawUpdate(
        "UPDATE transactions SET source_app='legacy' WHERE type='income'",
      );
      await db.rawUpdate('UPDATE accounts SET balance_minor=2600 WHERE id=1');
      final report = await repo.runDataHealthCheck();
      expect(report.records.any((r) => r.reason.contains('导入流水')), isTrue);
      expect((await repo.load()).accounts.single.balance, 26);
    });

    test('导入基准仅影响核对，能撤销、备份和发现新增差额', () async {
      await db.rawUpdate(
        "UPDATE transactions SET source_app='legacy' WHERE type='income'",
      );
      await db.rawUpdate('UPDATE accounts SET balance_minor=2600 WHERE id=1');
      await repo.runDataHealthCheck();
      final preview = (await repo.balanceReviews()).single;
      expect(preview.raw, 2500);
      final accounts = await db.query('accounts');
      final entries = await db.query('transactions');
      final wallets = await db.query('wallet_state');
      await repo.changeBalanceBase(preview, remove: false);
      expect(await db.query('accounts'), accounts);
      expect(await db.query('transactions'), entries);
      expect(await db.query('wallet_state'), wallets);
      expect(
        (await repo.dataRepairRecords()).where(
          (r) => r.entityType == 'account' && r.latest,
        ),
        isEmpty,
      );
      await expectLater(
        repo.changeBalanceBase(preview, remove: false),
        throwsStateError,
      );
      final backup = await repo.exportBackup();
      await repo.replaceFromBackup(backup);
      expect((await repo.balanceReviews()).single.base!.actual, 2600);
      await repo.addEntry(item(EntryType.expense, 1));
      final checked = await repo.runDataHealthCheck();
      expect(
        checked.records.where((r) => r.latest && r.entityType == 'account'),
        isEmpty,
      );
      final stale = (await repo.balanceReviews()).single;
      await db.rawUpdate(
        'UPDATE accounts SET balance_minor=balance_minor+1 WHERE id=1',
      );
      await expectLater(
        repo.changeBalanceBase(stale, remove: true),
        throwsStateError,
      );
      final drift = await repo.runDataHealthCheck();
      expect(
        drift.records.any((r) => r.latest && r.reason.contains('新差额')),
        isTrue,
      );
      final active = (await repo.balanceReviews()).single;
      await repo.changeBalanceBase(active, remove: true);
      expect((await repo.balanceReviews()).single.base, isNull);
      await db.rawUpdate(
        'UPDATE accounts SET balance_minor=balance_minor+1 WHERE id=1',
      );
      await expectLater(
        repo.changeBalanceBase(preview, remove: false),
        throwsStateError,
      );
    });
    test('同额调减与成员收入各自保留，改去向不改变调整', () async {
      await repo.addEntry(item(EntryType.income, 3, recipient: 2));
      await repo.addAccount(name: '备用', openingBalance: 5);
      await repo.updateAccount(
        1,
        name: '现金',
        icon: 'cash',
        balance: 25,
        kind: AccountKind.asset,
        creditLimit: 0,
      );
      final data = await repo.load();
      final income = data.entries.singleWhere(
        (e) => e.type == EntryType.income && e.amount == 3,
      );
      final plan = WalletReview(income, [], {1: 2500, 2: 300}, 200);
      await repo.moveIncomeToCommon(plan);
      final result = await repo.load();
      expect(result.memberWallets[2], 0);
      expect(result.commonFund, 5);
      expect(
        result.entries
            .singleWhere((e) => e.type == EntryType.adjustment)
            .adjustmentDelta,
        -3,
      );
      expect(result.accounts.singleWhere((a) => a.id == 1).balance, 25);
    });
  });

  testWidgets('支出必须主动勾选，取消确认不改账', (tester) async {
    final c = LedgerController(LedgerRepository(AppDatabase()))
      ..members.add(LedgerMember(id: 1, name: '甲', colorValue: 1))
      ..memberWallets[1] = 31
      ..entries.addAll([
        item(EntryType.income, 40, id: 1),
        item(EntryType.expense, 9, id: 2),
      ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(home: WalletReviewPage(controller: c)));
    await tester.tap(find.textContaining('旧收入'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(c.memberWallets[1], 31);
    expect(c.entries.first.walletSources.single.common, isFalse);
  });
}
