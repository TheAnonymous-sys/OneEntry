import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/models/ledger_models.dart';

class _FailedRefresh extends LedgerController {
  _FailedRefresh(LedgerRepository repository) : super(repository);

  @override
  Future<void> initialize() async => throw StateError('刷新失败');
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late LedgerRepository repo;
  late int member;
  late int other;
  late int account;
  late Database db;
  setUp(() async {
    final app = AppDatabase(path: inMemoryDatabasePath, seedOnCreate: false);
    addTearDown(app.close);
    repo = LedgerRepository(app);
    db = await app.database;
    await repo.addAccount(name: '现金', openingBalance: 10);
    await repo.addMember(name: '甲', colorValue: 1);
    await repo.addMember(name: '乙', colorValue: 2);
    final data = await repo.load();
    member = data.members.first.id;
    other = data.members.last.id;
    account = data.accounts.single.id;
  });

  Future<WalletAllowance> add(int cents, {DateTime? start}) async {
    await repo.addAllowance(
      memberId: member,
      cents: cents,
      frequency: 'month',
      start: start ?? DateTime(2020, 1, 31),
    );
    return (await repo.load()).walletAllowances.single;
  }

  test('旧版账目升级保留分摊，手动模式经修改和备份恢复仍可识别', () async {
    final dir = await Directory.systemTemp.createTemp('aa_upgrade');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/old.db';
    final old = AppDatabase(path: path, version: 12, seedOnCreate: false);
    final original = LedgerRepository(old);
    await original.addAccount(name: '现金', openingBalance: 14);
    for (var i = 1; i <= 3; i++) {
      await original.addMember(name: '成员$i', colorValue: i);
    }
    LedgerEntry entry(bool? custom, {double amount = 12}) => LedgerEntry(
      id: 1,
      type: EntryType.expense,
      amount: amount,
      category: '餐饮',
      occurredAt: DateTime(2026, 12, 22),
      note: '',
      accountId: 1,
      memberIds: const [1, 2, 3],
      memberShares: equalMemberShares([1, 2, 3], (amount * 100).round()),
      customSplit: custom,
      walletSources: [
        for (final part in equalMemberShares([1, 2, 3], (amount * 100).round()))
          WalletSource(payerMemberId: part.memberId, amount: part.amount),
      ],
    );
    await original.addEntry(entry(null));
    await old.close();
    final upgraded = AppDatabase(path: path, seedOnCreate: false);
    addTearDown(upgraded.close);
    final store = LedgerRepository(upgraded);
    Future<LedgerEntry> read() async => (await store.load()).entries
        .singleWhere((e) => e.type == EntryType.expense);
    final legacy = await read();
    expect(legacy.customSplit, isNull);
    expect(legacy.usesCustomSplit, isFalse);
    await store.updateEntry(legacy, entry(false, amount: 11));
    final changed = await read();
    expect(changed.customSplit, isFalse);
    expect(changed.memberShares.map((s) => s.amount), [3.67, 3.67, 3.66]);
    expect((await store.load()).accounts.single.balance, 3);
    expect((await store.load()).commonFund, 3);
    await store.updateEntry(changed, entry(true));
    await store.replaceFromBackup(await store.exportBackup());
    expect((await read()).usesCustomSplit, isTrue);
  });

  test('升级只建空计划，不改原荷包', () async {
    final dir = await Directory.systemTemp.createTemp('wallet_upgrade');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/old.db';
    final old = AppDatabase(path: path, version: 11, seedOnCreate: false);
    final existing = LedgerRepository(old);
    await existing.addAccount(name: '测试', openingBalance: 30);
    await existing.addMember(name: '测试', colorValue: 1);
    final id =
        (await (await old.database).query('members')).single['id'] as int;
    await existing.setWalletBalances(commonFund: 20, memberBalances: {id: 10});
    await old.close();
    final upgraded = AppDatabase(path: path);
    addTearDown(upgraded.close);
    final data = await LedgerRepository(upgraded).load();
    expect(data.walletAllowances, isEmpty);
    expect(data.commonFund, 20);
    expect(data.memberWallets[id], 10);
  });

  test('逾期只发一份，备份保留进度，重复确认无效', () async {
    final plan = await add(345);
    expect(plan.pending, isTrue);
    expect((await repo.load()).commonFund, 10);
    await repo.confirmAllowance(plan);
    await expectLater(repo.confirmAllowance(plan), throwsStateError);
    final backup = await repo.exportBackup();
    await repo.deleteAllowance((await repo.load()).walletAllowances.single);
    await expectLater(repo.replaceFromBackup(backup), throwsStateError);
    expect((await repo.load()).commonFund, 6.55);
    await repo.replaceFromBackup(backup, allowEmptyOverwrite: true);
    final data = await repo.load();
    expect(data.walletAllowances.single.pending, isFalse);
    expect(data.walletAllowances.single.lastConfirmed, isNotNull);
    expect(data.commonFund, 6.55);
    expect(data.memberWallets[member], 3.45);
    expect(data.memberWallets[other], 0);
    expect(data.accounts.single.balance, 10);
    expect(data.entries, isEmpty);
    expect(data.memberDebts, isEmpty);
    await expectLater(repo.confirmAllowance(plan), throwsStateError);
    final tables = backup['tables'] as Map;
    tables.remove('wallet_allowances');
    backup['schemaVersion'] = 11;
    await repo.replaceFromBackup(backup, allowEmptyOverwrite: true);
    expect((await repo.load()).walletAllowances, isEmpty);
    expect((await repo.load()).memberWallets[member], 3.45);
  });

  test('确认后刷新失败仍只分配一次', () async {
    final controller = _FailedRefresh(repo);
    addTearDown(controller.dispose);
    final plan = await add(345);
    expect(await controller.confirmAllowance(plan), isFalse);
    await expectLater(controller.confirmAllowance(plan), throwsStateError);
    final data = await repo.load();
    expect(data.commonFund, 6.55);
    expect(data.memberWallets[member], 3.45);
  });

  test('余额不足可重试，暂停和归档后拒绝旧确认', () async {
    final plan = await add(1001);
    await expectLater(repo.confirmAllowance(plan), throwsStateError);
    expect((await repo.load()).walletAllowances.single.revision, 0);
    expect((await repo.load()).commonFund, 10);
    await repo.addAccount(name: '备用', openingBalance: 1);
    await repo.confirmAllowance(plan);
    expect((await repo.load()).commonFund, 0.99);
    await repo.deleteAllowance((await repo.load()).walletAllowances.single);
    final small = await add(1);
    await repo.toggleAllowance(small);
    await expectLater(repo.confirmAllowance(small), throwsStateError);
    await repo.toggleAllowance((await repo.load()).walletAllowances.single);
    await repo.setMemberArchived(member, true);
    final paused = (await repo.load()).walletAllowances.single;
    expect(paused.enabled, isFalse);
    await expectLater(repo.toggleAllowance(paused), throwsStateError);
    await expectLater(repo.confirmAllowance(small), throwsStateError);
    expect((await repo.load()).commonFund, 11);
  });

  test('未到期不发，月末与闰日按原始日期恢复', () async {
    final future = await add(
      10,
      start: DateTime.now().add(const Duration(days: 2)),
    );
    await expectLater(repo.confirmAllowance(future), throwsStateError);
    const next = WalletAllowance.onOrAfter;
    expect(
      next(DateTime(2024, 1, 31), 'month', DateTime(2024, 2, 1)),
      DateTime(2024, 2, 29),
    );
    expect(
      next(DateTime(2024, 1, 31), 'month', DateTime(2024, 3, 1)),
      DateTime(2024, 3, 31),
    );
    expect(
      next(DateTime(2024, 2, 29), 'year', DateTime(2025, 1)),
      DateTime(2025, 2, 28),
    );
    expect(
      next(DateTime(2024, 1, 1), 'week', DateTime(2024, 1, 2)),
      DateTime(2024, 1, 8),
    );
    expect(
      next(DateTime(2024, 1, 1), 'day', DateTime(2024, 1, 2)),
      DateTime(2024, 1, 2),
    );
  });

  LedgerEntry entry(
    EntryType type,
    double amount, {
    List<WalletSource> wallets = const [],
    String note = '',
  }) => LedgerEntry(
    id: 0,
    type: type,
    amount: amount,
    category: '其他',
    occurredAt: DateTime(2025),
    note: note,
    accountId: account,
    memberIds: [member, other],
    walletSources: wallets,
  );

  test('多人新收入进公共资金，批量改归属不转移余额', () async {
    await repo.addEntry(entry(EntryType.income, 10));
    final data = await repo.load();
    expect(data.commonFund, 20);
    await repo.batchUpdateEntries(
      data.entries,
      changeCategory: false,
      changeAccount: false,
      changePayers: true,
      payerIds: [other],
      changeRecorders: false,
      changeNote: false,
    );
    final result = await repo.load();
    expect(result.commonFund, 20);
    expect(result.memberWallets[other], 0);
    final sources = result.entries.single.walletSources;
    expect(sources.every((s) => s.common && s.payerMemberId == other), isTrue);
    expect(sources.fold<double>(0, (sum, s) => sum + s.amount), 10);
    expect(result.entries.single.memberIds, [other]);
  });

  test('已花去部分收入仍能改备注，实际撤回超额则整笔回滚', () async {
    final wallets = [
      WalletSource(sourceMemberId: member, amount: 15),
      WalletSource(sourceMemberId: other, amount: 15),
    ];
    await repo.addEntry(entry(EntryType.income, 30, wallets: wallets));
    await repo.addEntry(
      entry(
        EntryType.expense,
        12,
        wallets: [WalletSource(sourceMemberId: member, amount: 12)],
      ),
    );
    Future<LedgerEntry> income() async => (await repo.load()).entries
        .firstWhere((item) => item.type == EntryType.income);
    await repo.updateEntry(
      await income(),
      entry(EntryType.income, 30, note: '修订'),
    );
    expect((await income()).note, '修订');
    await expectLater(
      repo.updateEntry(
        await income(),
        entry(EntryType.income, 30, wallets: const [WalletSource(amount: 30)]),
      ),
      throwsStateError,
    );
    expect((await income()).note, '修订');
    expect((await repo.load()).memberWallets[member], 3);
    expect((await repo.load()).commonFund, 10);
    expect((await db.query('accounts')).single['balance_minor'], 2800);
  });
}
