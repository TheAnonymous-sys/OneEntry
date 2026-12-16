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
}
