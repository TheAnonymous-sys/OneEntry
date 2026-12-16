import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/budget/budget_page.dart';
import 'package:yibi/models/ledger_models.dart';

class _BudgetPageRepository extends LedgerRepository {
  _BudgetPageRepository({required this.data}) : super(AppDatabase());

  final BudgetMonthData Function(DateTime month) data;

  @override
  Future<BudgetMonthData> loadBudgetMonth(DateTime month) async => data(month);
}

void main() {
  testWidgets('预算页在手机宽度和 200% 字号下不溢出', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final LedgerController controller =
        LedgerController(
            _BudgetPageRepository(
              data: (DateTime value) => BudgetMonthData(
                month: DateTime(value.year, value.month),
                total: 12345,
                categories: const <String, double>{'一项名称比较长的分类预算': 6789},
                members: const <int, double>{},
                source: BudgetSource.monthly,
              ),
            ),
          )
          ..entries.addAll(<LedgerEntry>[
            LedgerEntry(
              id: 1,
              type: EntryType.expense,
              amount: 4321,
              category: '一项名称比较长的分类预算',
              occurredAt: DateTime(2026, 11, 3),
              note: '',
              accountId: 1,
            ),
            LedgerEntry(
              id: 2,
              type: EntryType.expense,
              amount: 987,
              category: '旅行',
              occurredAt: DateTime(2026, 11, 5),
              note: '',
              accountId: 1,
              outsideBudget: true,
            ),
          ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: BudgetPage(controller: controller, month: DateTime(2026, 11)),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('未设置预算时显示空态而不是已超支', (WidgetTester tester) async {
    final DateTime month = DateTime(2026, 11);
    final LedgerController controller =
        LedgerController(
            _BudgetPageRepository(
              data: (DateTime value) => BudgetMonthData(
                month: DateTime(value.year, value.month),
                total: null,
                categories: const <String, double>{},
                members: const <int, double>{},
                source: BudgetSource.unset,
              ),
            ),
          )
          ..entries.add(
            LedgerEntry(
              id: 1,
              type: EntryType.expense,
              amount: 80,
              category: '餐饮',
              occurredAt: DateTime(2026, 11, 3),
              note: '',
              accountId: 1,
            ),
          );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: BudgetPage(controller: controller, month: month),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('该月未设置预算'), findsOneWidget);
    expect(find.text('设置预算'), findsNothing);
    expect(find.text('已超支'), findsNothing);
    expect(find.textContaining('预算已使用'), findsNothing);
  });

  testWidgets('非法预算金额会显示错误并保留编辑弹层', (WidgetTester tester) async {
    final DateTime month = DateTime(2026, 11);
    final LedgerController controller = LedgerController(
      _BudgetPageRepository(
        data: (DateTime value) => BudgetMonthData(
          month: DateTime(value.year, value.month),
          total: null,
          categories: const <String, double>{},
          members: const <int, double>{},
          source: BudgetSource.unset,
        ),
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: BudgetPage(controller: controller, month: month),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑预算'));
    await tester.pump();
    await tester.tap(find.text('该月未设置预算'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pump();

    expect(find.textContaining('请输入有效金额'), findsOneWidget);
    expect(find.text('11 月总预算'), findsOneWidget);
  });

  testWidgets('历史月份保留有预算的归档成员', (WidgetTester tester) async {
    final DateTime month = DateTime(2026, 9);
    final LedgerController controller =
        LedgerController(
            _BudgetPageRepository(
              data: (DateTime value) => BudgetMonthData(
                month: DateTime(value.year, value.month),
                total: 3000,
                categories: const <String, double>{},
                members: const <int, double>{7: 800},
                source: BudgetSource.monthly,
              ),
            ),
          )
          ..members.add(
            LedgerMember(
              id: 7,
              name: '旧成员',
              colorValue: 0xFF2E7CF6,
              archived: true,
            ),
          );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: BudgetPage(controller: controller, month: month),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('旧成员 · 已归档'), findsOneWidget);
  });

  testWidgets('编辑空预算列表时只显示添加入口', (WidgetTester tester) async {
    final DateTime month = DateTime(2026, 11);
    final LedgerController controller = LedgerController(
      _BudgetPageRepository(
        data: (DateTime value) => BudgetMonthData(
          month: DateTime(value.year, value.month),
          total: 3000,
          categories: const <String, double>{},
          members: const <int, double>{},
          source: BudgetSource.recurring,
          recurringSince: DateTime(2026, 10),
        ),
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: BudgetPage(controller: controller, month: month),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('仅此月'), findsNothing);
    expect(find.textContaining('每月重复'), findsNothing);
    expect(find.text('修改预算'), findsNothing);
    await tester.tap(find.byTooltip('编辑预算'));
    await tester.pump();

    expect(find.text('成员分类'), findsOneWidget);
    expect(find.text('分类预算'), findsOneWidget);
    expect(find.textContaining('（可选）'), findsNothing);
    expect(find.text('添加成员分类'), findsOneWidget);
    expect(find.text('添加消费分类'), findsOneWidget);
    expect(find.text('还没有分类预算'), findsNothing);
    expect(find.text('当月预算 ›'), findsNothing);
  });
}
