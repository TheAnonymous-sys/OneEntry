import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/settings/repair_details.dart';

void main() {
  testWidgets('导入账户核对展示检查时余额和带方向的差额，历史账户不跳转', (tester) async {
    final controller = LedgerController(LedgerRepository(AppDatabase()));
    addTearDown(controller.dispose);
    final record = DataRepairRecord(
      severity: 'warning',
      issueCode: 'account_rebuild_invalid',
      entityType: 'account',
      entityId: '900',
      action: 'needs_review',
      reason: '导入流水',
      before: '{"balance_minor":1250,"rebuilt_minor":1750}',
      after: null,
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRepairDetails(context, controller, record),
              child: const Text('查看'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.textContaining('¥12.50'), findsOneWidget);
    expect(find.textContaining('¥17.50'), findsOneWidget);
    expect(find.textContaining('¥-5.00'), findsOneWidget);
    expect(find.text('查看账户流水'), findsNothing);
  });
}
