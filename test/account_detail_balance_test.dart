import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/accounts/accounts_page.dart';
import 'package:yibi/models/ledger_models.dart';

void main() {
  testWidgets('账户详情会显示每笔账目发生后的余额', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.add(LedgerAccount(id: 1, name: '现金', balance: 80))
          ..entries.addAll(<LedgerEntry>[
            LedgerEntry(
              id: 2,
              type: EntryType.expense,
              amount: 30,
              category: '购物',
              occurredAt: DateTime(2026, 12, 2),
              note: '',
              accountId: 1,
              fundings: const <EntryFunding>[
                EntryFunding(accountId: 1, amount: 30),
              ],
            ),
            LedgerEntry(
              id: 1,
              type: EntryType.income,
              amount: 10,
              category: '工资',
              occurredAt: DateTime(2026, 12, 1),
              note: '',
              accountId: 1,
              fundings: const <EntryFunding>[
                EntryFunding(accountId: 1, amount: 10),
              ],
            ),
          ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: AccountsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('现金').first);
    await tester.pumpAndSettle();

    expect(find.text('余额 ¥80.00'), findsOneWidget);
    expect(find.text('余额 ¥110.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final id in [1, 2]) {
    testWidgets('账户 $id 的组合付款与转账方向和逐笔余额一致', (tester) async {
      final controller = LedgerController(LedgerRepository(AppDatabase()));
      addTearDown(controller.dispose);
      controller.accounts.add(
        LedgerAccount(id: id, name: '测试账户', balance: id == 1 ? 55 : 45),
      );
      controller.entries.addAll([
        LedgerEntry(
          id: 3,
          type: EntryType.transfer,
          amount: 5,
          category: '转账',
          occurredAt: DateTime(2026, 12, 3),
          note: '',
          accountId: 1,
          toAccountId: 2,
        ),
        LedgerEntry(
          id: 2,
          type: EntryType.expense,
          amount: 100,
          category: '购物',
          occurredAt: DateTime(2026, 12, 2),
          note: '',
          accountId: 1,
          fundings: const [
            EntryFunding(accountId: 1, amount: 40),
            EntryFunding(accountId: 2, amount: 60),
          ],
        ),
        LedgerEntry(
          id: 1,
          type: EntryType.adjustment,
          amount: 3,
          adjustmentDelta: -3,
          category: '余额调整',
          occurredAt: DateTime(2026, 12, 1),
          note: '',
          accountId: id,
        ),
      ]);
      await _open(tester, controller);
      expect(find.text(id == 1 ? '-¥40.00' : '-¥60.00'), findsOneWidget);
      expect(find.text(id == 1 ? '-¥5.00' : '+¥5.00'), findsOneWidget);
      expect(find.text('-¥100.00'), findsNothing);
      expect(find.text('余额 ¥100.00'), findsOneWidget);
      expect(find.text(id == 1 ? '余额 ¥60.00' : '余额 ¥40.00'), findsOneWidget);
    });
  }

  testWidgets('逐笔抵消角分后不会显示负零', (tester) async {
    final controller = LedgerController(LedgerRepository(AppDatabase()));
    addTearDown(controller.dispose);
    controller.accounts.add(LedgerAccount(id: 1, name: '测试账户', balance: .3));
    for (final i in [3, 2, 1]) {
      controller.entries.add(
        LedgerEntry(
          id: i,
          type: i == 1 ? EntryType.expense : EntryType.income,
          amount: i == 2 ? .2 : .1,
          category: '测试',
          occurredAt: DateTime(2026, 12, i),
          note: '',
          accountId: 1,
        ),
      );
    }
    await _open(tester, controller);
    expect(find.text('余额 ¥0.00'), findsOneWidget);
    expect(find.text('余额 ¥-0.00'), findsNothing);
  });
}

Future<void> _open(WidgetTester tester, LedgerController controller) async {
  await tester.pumpWidget(MaterialApp(home: AccountsPage(controller: controller)));
  await tester.pumpAndSettle();
  await tester.tap(find.text('测试账户').first);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}
