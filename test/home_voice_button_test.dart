import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/home/home_page.dart';
import 'package:yibi/models/ledger_models.dart';
import 'package:yibi/theme/app_theme.dart';

class _HomeBudgetRepository extends LedgerRepository {
  _HomeBudgetRepository() : super(AppDatabase());

  @override
  Future<BudgetMonthData> loadBudgetMonth(DateTime month) async =>
      BudgetMonthData(
        month: DateTime(month.year, month.month),
        total: 5000,
        categories: const <String, double>{},
        members: const <int, double>{},
        source: BudgetSource.monthly,
      );
}

void main() {
  testWidgets('首页只显示手动记账按钮', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          onAddEntry: () {},
          onEditEntry: (_) {},
          onDeleteEntry: (_) {},
          onOpenStatistics: () {},
          onOpenSettings: () {},
          onOpenAccounts: () {},
          onOpenMembers: () {},
          onOpenBudget: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
    expect(find.text('记一笔'), findsOneWidget);
    final Finder entryInk = find
        .ancestor(of: find.text('记一笔'), matching: find.byType(Ink))
        .first;
    final LinearGradient gradient =
        (tester.widget<Ink>(entryInk).decoration as BoxDecoration).gradient!
            as LinearGradient;
    expect(gradient.colors, const <Color>[AppTheme.green, AppTheme.greenLight]);
    expect(tester.widget<Scaffold>(find.byType(Scaffold)).extendBody, isTrue);
    expect(tester.widget<AppBar>(find.byType(AppBar)).centerTitle, isFalse);
  });

  testWidgets('搜索不受当前时间范围限制', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);
    controller.entries.addAll(<LedgerEntry>[
      LedgerEntry(
        id: 1,
        type: EntryType.expense,
        amount: 18,
        category: '旅行',
        occurredAt: DateTime(2000, 1, 2),
        note: '跨年搜索目标',
        accountId: 1,
      ),
      LedgerEntry(
        id: 2,
        type: EntryType.income,
        amount: 200,
        category: '其他',
        occurredAt: DateTime(2001, 2, 3),
        note: '另一笔历史账目',
        accountId: 1,
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          onAddEntry: () {},
          onEditEntry: (_) {},
          onDeleteEntry: (_) {},
          onOpenStatistics: () {},
          onOpenSettings: () {},
          onOpenAccounts: () {},
          onOpenMembers: () {},
          onOpenBudget: (_) {},
        ),
      ),
    );

    expect(find.text('跨年搜索目标'), findsNothing);
    expect(
      tester.getCenter(find.byTooltip('搜索')).dx,
      lessThan(tester.getCenter(find.byTooltip('多选')).dx),
    );
    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    expect(find.text('共 2 笔'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '￥18.00');
    await tester.pump();
    expect(find.text('跨年搜索目标'), findsOneWidget);
    expect(find.text('共 1 笔'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '20');
    await tester.pump();
    expect(find.text('全部账目中没有匹配结果'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2001-02');
    await tester.pump();
    expect(find.text('另一笔历史账目'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '跨年搜索目标');
    await tester.pump();

    expect(
      find.descendant(of: find.byType(ListTile), matching: find.text('跨年搜索目标')),
      findsOneWidget,
    );
    expect(find.text('共 1 笔'), findsOneWidget);
    expect(find.byTooltip('多选'), findsOneWidget);
    await tester.tap(find.byTooltip('多选'));
    await tester.pump();
    await tester.tap(find.text('跨年搜索目标'));
    await tester.pump();
    expect(find.text('已选 1 笔'), findsOneWidget);
  });

  testWidgets('首页有明确的多选图标入口', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          onAddEntry: () {},
          onEditEntry: (_) {},
          onDeleteEntry: (_) {},
          onOpenStatistics: () {},
          onOpenSettings: () {},
          onOpenAccounts: () {},
          onOpenMembers: () {},
          onOpenBudget: (_) {},
        ),
      ),
    );

    expect(find.byTooltip('多选'), findsOneWidget);
    await tester.tap(find.byTooltip('多选'));
    await tester.pumpAndSettle();

    expect(find.text('条件'), findsNothing);
    expect(find.byTooltip('按条件筛选'), findsOneWidget);
    expect(find.text('全选'), findsOneWidget);
    expect(find.text('本月预算 ¥0.00'), findsNothing);
    final Object? layoutException = tester.takeException();
    expect(
      layoutException,
      isNull,
      reason: layoutException is FlutterError
          ? layoutException.toStringDeep()
          : '$layoutException',
    );
  });

  testWidgets('四位数月预算在手机宽度下不溢出', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final LedgerController controller = LedgerController(
      _HomeBudgetRepository(),
    )..initialized = true;
    addTearDown(controller.dispose);
    final DateTime now = DateTime.now();
    controller.entries.add(
      LedgerEntry(
        id: 1,
        type: EntryType.expense,
        amount: 502.6,
        category: '购物',
        occurredAt: now,
        note: '',
        accountId: 1,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          onAddEntry: () {},
          onEditEntry: (_) {},
          onDeleteEntry: (_) {},
          onOpenStatistics: () {},
          onOpenSettings: () {},
          onOpenAccounts: () {},
          onOpenMembers: () {},
          onOpenBudget: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('${now.month}月预算 ¥5000.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('余额调整记录不能滑动删除或加入批量选择', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..entries.add(
            LedgerEntry(
              id: 99,
              type: EntryType.adjustment,
              amount: 50,
              category: '调整',
              occurredAt: DateTime.now(),
              note: '余额调整',
              accountId: 1,
              adjustmentDelta: 50,
            ),
          );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          onAddEntry: () {},
          onEditEntry: (_) {},
          onDeleteEntry: (_) {},
          onOpenStatistics: () {},
          onOpenSettings: () {},
          onOpenAccounts: () {},
          onOpenMembers: () {},
          onOpenBudget: (_) {},
        ),
      ),
    );
    await tester.longPress(find.text('余额调整').first);
    await tester.pump();
    expect(find.textContaining('不能删除或批量修改'), findsOneWidget);
    expect(find.textContaining('已选'), findsNothing);
  });
}
