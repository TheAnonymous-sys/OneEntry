import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/models/ledger_models.dart';
import 'package:yibi/services/voice_entry_parser.dart';

void main() {
  late LedgerRepository repository;
  late LedgerController controller;
  late AppDatabase database;
  final DateTime month = DateTime(2030, 1);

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

  test('正常完整备份可往返恢复', () async {
    final Map<String, Object?> backup = await controller.exportBackup();
    await expectLater(controller.replaceFromBackup(backup), throwsStateError);
    expect(controller.accounts.single.balance, 321);
    await controller.replaceFromBackup(backup, allowEmptyOverwrite: true);
    expect(controller.accounts.length, 1);
  });

  test('不完整备份必须保留原账户', () async {
    final Map<String, Object?> backup = await controller.exportBackup();
    backup['tables'] = <String, Object?>{};
    await expectLater(
      controller.replaceFromBackup(backup),
      throwsA(isA<FormatException>()),
    );
    final Map<String, Object?> data = await repository.exportBackup();
    expect((data['tables'] as Map)['accounts'], hasLength(1));
  });

  test('全表为空的备份不能直接覆盖非空账本', () async {
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 1,
        category: '餐饮',
        occurredAt: month,
        note: '',
        accountId: controller.accounts.single.id,
      ),
    );
    final Map<String, Object?> backup = await controller.exportBackup();
    final Map<String, Object?> tables = Map<String, Object?>.from(
      backup['tables'] as Map,
    );
    for (final String key in tables.keys.toList()) {
      tables[key] = <Object?>[];
    }
    backup['tables'] = tables;
    await expectLater(
      controller.replaceFromBackup(backup),
      throwsA(isA<FormatException>()),
    );
    expect(controller.entries, hasLength(1));
  });

  test('分类预算精确等于总预算', () async {
    await controller.loadBudgetForMonth(month);
    await controller.setMonthlyBudget(month, 26.20);
    expect(await controller.setCategoryBudget(month, '餐饮', 20.10), true);
    expect(await controller.setCategoryBudget(month, '交通', 6.10), true);
  });

  test('归档账户后控制器同步公共资金', () async {
    await controller.addAccount('another', 100, 'wallet');
    final int id = controller.accounts
        .firstWhere((LedgerAccount account) => account.name == 'test')
        .id;
    await controller.setAccountArchived(id, true);
    final LedgerSnapshot state = await repository.load();
    expect(controller.commonFund, state.commonFund);
  });

  Future<LedgerEntry> makeEntry() async {
    await controller.addMember('A', 0xff225588);
    final int id = controller.members.single.id;
    await controller.setWalletBalances(
      commonFund: 221,
      memberBalances: <int, double>{id: 100},
    );
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: month,
        note: '',
        accountId: controller.accounts.single.id,
        memberIds: <int>[id],
        walletSources: <WalletSource>[
          WalletSource(amount: 30, sourceMemberId: id, payerMemberId: id),
        ],
      ),
    );
    expect(controller.memberWallets[id], 70);
    return controller.entries.single;
  }

  for (final bool batch in <bool>[false, true]) {
    test('删除支出会完整退回资金 batch=$batch', () async {
      final LedgerEntry entry = await makeEntry();
      if (batch) {
        await controller.deleteEntries(<LedgerEntry>[entry]);
      } else {
        await controller.deleteEntry(entry);
      }
      expect(controller.accounts.single.balance, 321);
      expect(controller.memberWallets.values.single, 100);
      expect(controller.commonFund, 221);
    });
  }

  test('重复删除不会多退资金', () async {
    final LedgerEntry entry = await makeEntry();
    await controller.deleteEntry(entry);
    await controller.deleteEntry(entry);
    expect((await repository.load()).accounts.single.balance, 321);
  });

  test('使用修改前旧对象删除时按数据库最新账目回滚', () async {
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: month,
        note: '旧值',
        accountId: controller.accounts.single.id,
      ),
    );
    final LedgerEntry stale = controller.entries.single;
    await controller.updateEntry(
      stale,
      LedgerEntry(
        id: stale.id,
        type: EntryType.expense,
        amount: 50,
        category: '餐饮',
        occurredAt: month,
        note: '新值',
        accountId: stale.accountId,
      ),
    );
    await controller.deleteEntry(stale);
    expect(controller.accounts.single.balance, 321);
    expect(controller.entries, isEmpty);
  });

  test('使用过期对象再次修改会被拒绝且事务回滚', () async {
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: month,
        note: '旧值',
        accountId: controller.accounts.single.id,
      ),
    );
    final LedgerEntry stale = controller.entries.single;
    await controller.updateEntry(
      stale,
      LedgerEntry(
        id: stale.id,
        type: EntryType.expense,
        amount: 50,
        category: '餐饮',
        occurredAt: month,
        note: '新值',
        accountId: stale.accountId,
      ),
    );
    await expectLater(
      controller.updateEntry(
        stale,
        LedgerEntry(
          id: stale.id,
          type: EntryType.expense,
          amount: 40,
          category: '餐饮',
          occurredAt: month,
          note: '过期修改',
          accountId: stale.accountId,
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect((await repository.load()).entries.single.amount, 50);
    expect((await repository.load()).accounts.single.balance, 271);
  });

  test('余额调整记录不能删除且余额保持不变', () async {
    final LedgerAccount account = controller.accounts.single;
    await controller.updateAccount(
      account.id,
      account.name,
      350,
      account.icon,
      kind: account.kind,
      creditLimit: account.creditLimit,
    );
    final LedgerEntry adjustment = controller.entries.singleWhere(
      (LedgerEntry entry) => entry.type == EntryType.adjustment,
    );
    await expectLater(
      controller.deleteEntry(adjustment),
      throwsA(isA<StateError>()),
    );
    expect((await repository.load()).accounts.single.balance, 350);
    expect(
      (await repository.load()).entries.any(
        (LedgerEntry entry) => entry.id == adjustment.id,
      ),
      isTrue,
    );
  });

  test('仅重复预算的当前账本不能被空账本静默覆盖', () async {
    final Map<String, Object?> emptyBackup = await controller.exportBackup();
    await controller.setRecurringMonthlyBudget(month, 3000);
    await expectLater(
      controller.replaceFromBackup(emptyBackup),
      throwsA(isA<StateError>()),
    );
    expect((await repository.loadBudgetMonth(month)).total, 3000);
  });

  test('批量删除收入会撤销账户和入账荷包', () async {
    await controller.addMember('A', 0xff225588);
    final int memberId = controller.members.single.id;
    await controller.setWalletBalances(
      commonFund: 221,
      memberBalances: <int, double>{memberId: 100},
    );
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.income,
        amount: 30,
        category: '工资',
        occurredAt: month,
        note: '',
        accountId: controller.accounts.single.id,
        memberIds: <int>[memberId],
        walletSources: <WalletSource>[
          WalletSource(
            amount: 30,
            sourceMemberId: memberId,
            payerMemberId: memberId,
          ),
        ],
      ),
    );
    await controller.deleteEntries(<LedgerEntry>[controller.entries.single]);
    expect(controller.accounts.single.balance, 321);
    expect(controller.memberWallets[memberId], 100);
    expect(controller.commonFund, 221);
  });

  test('批量删除组合付款会恢复每个账户和荷包', () async {
    await controller.addAccount('second', 100, 'wallet');
    await controller.addMember('A', 0xff225588);
    final int memberId = controller.members.single.id;
    final int firstAccountId = controller.accounts
        .firstWhere((LedgerAccount account) => account.name == 'test')
        .id;
    final int secondAccountId = controller.accounts
        .firstWhere((LedgerAccount account) => account.name == 'second')
        .id;
    await controller.setWalletBalances(
      commonFund: 321,
      memberBalances: <int, double>{memberId: 100},
    );
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: month,
        note: '',
        accountId: firstAccountId,
        memberIds: <int>[memberId],
        fundings: <EntryFunding>[
          EntryFunding(accountId: firstAccountId, amount: 10),
          EntryFunding(accountId: secondAccountId, amount: 20),
        ],
        walletSources: <WalletSource>[
          WalletSource(
            amount: 30,
            sourceMemberId: memberId,
            payerMemberId: memberId,
          ),
        ],
      ),
    );
    await controller.deleteEntries(<LedgerEntry>[controller.entries.single]);
    expect(
      controller.accounts
          .firstWhere((LedgerAccount account) => account.id == firstAccountId)
          .balance,
      321,
    );
    expect(
      controller.accounts
          .firstWhere((LedgerAccount account) => account.id == secondAccountId)
          .balance,
      100,
    );
    expect(controller.memberWallets[memberId], 100);
    expect(controller.commonFund, 321);
  });

  test('删除成员代付支出会恢复代付荷包并移除往来', () async {
    await controller.addMember('A', 0xff225588);
    await controller.addMember('B', 0xffaa7711);
    final int memberA = controller.members
        .firstWhere((LedgerMember member) => member.name == 'A')
        .id;
    final int memberB = controller.members
        .firstWhere((LedgerMember member) => member.name == 'B')
        .id;
    await controller.setWalletBalances(
      commonFund: 121,
      memberBalances: <int, double>{memberA: 100, memberB: 100},
    );
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 30,
        category: '餐饮',
        occurredAt: month,
        note: '',
        accountId: controller.accounts.single.id,
        memberIds: <int>[memberA],
        walletSources: <WalletSource>[
          WalletSource(
            amount: 30,
            sourceMemberId: memberB,
            payerMemberId: memberA,
          ),
        ],
      ),
    );
    expect(controller.memberDebts, isNotEmpty);
    await controller.deleteEntry(controller.entries.single);
    expect(controller.memberWallets[memberA], 100);
    expect(controller.memberWallets[memberB], 100);
    expect(controller.commonFund, 121);
    expect(controller.memberDebts, isEmpty);
  });

  for (final MapEntry<String, double> probe in <String, double>{
    '午餐花了三十五块五': 35.5,
    '咖啡12元5角': 12.5,
    '午餐花了十二点五元': 12.5,
    '咖啡12元5角3分': 12.53,
    '三十五块五买了午餐': 35.5,
    '午餐12块5': 12.5,
  }.entries) {
    test('语音金额 ${probe.key}', () {
      expect(parseVoiceEntry(probe.key, controller)?.amount, probe.value);
    });
  }

  test('转账批量编辑不会写入成员角色', () async {
    await controller.addAccount('second', 100, 'wallet');
    await controller.addMember('A', 0xff225588);
    final int id = controller.members.single.id;
    await controller.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.transfer,
        amount: 30,
        category: '转账',
        occurredAt: month,
        note: '',
        accountId: controller.accounts.first.id,
        toAccountId: controller.accounts.last.id,
      ),
    );
    await controller.batchUpdateEntries(
      <LedgerEntry>[...controller.entries],
      changeCategory: false,
      changeAccount: false,
      changePayers: true,
      payerIds: <int>[id],
      changeRecorders: true,
      recorderIds: <int>[id],
      changeNote: false,
    );
    final LedgerEntry entry = controller.entries.single;
    expect(entry.memberIds, isEmpty);
    expect(entry.recorderIds, isEmpty);
  });
}
