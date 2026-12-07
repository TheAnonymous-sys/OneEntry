import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/statistics/statistics_page.dart';

void main() {
  testWidgets('统计页支持日统计', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);
    final DateTime now = DateTime.now();

    await tester.pumpWidget(
      MaterialApp(home: StatisticsPage(controller: controller)),
    );
    expect(find.text('日'), findsOneWidget);
    await tester.tap(find.text('日'));
    await tester.pump();

    expect(find.text('${now.year}年${now.month}月${now.day}日'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
