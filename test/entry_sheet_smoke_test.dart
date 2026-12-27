import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/entry/entry_sheet.dart';
import 'package:yibi/features/recurring/recurring_rules_page.dart';
import 'package:yibi/models/ledger_models.dart';

void main() {
  testWidgets('定期分配先确认，取消和打开页面均不转账', (tester) async {
    final controller = _PlanController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: RecurringRulesPage(controller: controller)),
    );
    await tester.tap(find.text('定期分配荷包'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('甲').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1.005');
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(controller.walletAllowances, isEmpty);
    await tester.enterText(find.byType(TextField), '12.34');
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(controller.walletAllowances.single.cents, 1234);
    expect(controller.walletAllowances.single.memberId, 1);
    expect(controller.confirmations, 0);
    await tester.tap(find.text('分配到荷包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.confirmations, 0);
    await tester.tap(find.text('分配到荷包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认分配'));
    await tester.pumpAndSettle();
    expect(controller.confirmations, 1);
  });

  testWidgets('记一笔页面可以正常渲染', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('记一笔'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);
    final EditableText amountInput = tester.widget<EditableText>(
      find.byType(EditableText).first,
    );
    expect(amountInput.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('收支字段使用统一名称并可查看解释', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.add(LedgerAccount(id: 1, name: '支付宝', balance: 20))
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: 'A', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: 'B', colorValue: 0xFFF5A623),
          ])
          ..commonFund = 20;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('支出归属'), findsOneWidget);
    expect(find.text('扣款荷包'), findsOneWidget);
    expect(find.text('付款账户'), findsOneWidget);
    expect(find.byTooltip('保存'), findsOneWidget);
    expect(find.text('保存'), findsNothing);
    await tester.tap(find.byTooltip('查看支出归属说明'));
    await tester.pumpAndSettle();
    expect(find.textContaining('计入哪些成员的支出统计'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('更多信息'));
    await tester.pumpAndSettle();
    final InkWell moreInfo = tester.widget<InkWell>(
      find
          .ancestor(of: find.text('更多信息'), matching: find.byType(InkWell))
          .first,
    );
    expect(moreInfo.splashFactory, NoSplash.splashFactory);
    expect(find.text('发起者'), findsOneWidget);
    expect(find.text('记录者'), findsOneWidget);

    await tester.tap(find.text('发起者'));
    await tester.pumpAndSettle();
    final Finder memberSearch = find.byWidgetPredicate(
      (Widget widget) =>
          widget is TextField && widget.decoration?.hintText == '搜索成员',
    );
    expect(find.text('选择发起者'), findsOneWidget);
    expect(memberSearch, findsOneWidget);
    expect(find.text('无选择'), findsOneWidget);
    expect(find.text('全体成员'), findsNothing);
    await tester.enterText(memberSearch, 'B');
    await tester.pump();
    final Finder filteredMember = find.descendant(
      of: find.byType(ListView).last,
      matching: find.text('B'),
    );
    expect(filteredMember, findsOneWidget);
    await tester.tap(filteredMember);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 1 人'));
    await tester.pumpAndSettle();
    expect(find.text('B'), findsOneWidget);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.text('收入归属'), findsOneWidget);
    expect(find.text('入账荷包'), findsOneWidget);
    expect(find.text('收款账户'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭键盘后只有点击金额框才会再次唤起', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    controller.members.add(
      LedgerMember(id: 1, name: '我', colorValue: 0xFF2E7CF6),
    );
    controller.members.add(
      LedgerMember(id: 2, name: '小明', colorValue: 0xFFF5A623),
    );
    controller.currentMemberId = 1;
    controller.memberWallets[1] = 5;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    await tester.pump();
    final Finder amountInput = find.byType(EditableText).first;
    expect(tester.widget<EditableText>(amountInput).focusNode.hasFocus, isTrue);
    tester.testTextInput.hide();
    await tester.pump();

    await tester.tap(find.text('支出归属'));
    await tester.pumpAndSettle();
    expect(find.text('选择支出归属'), findsOneWidget);
    Navigator.of(tester.element(find.text('选择支出归属'))).pop();
    await tester.pumpAndSettle();

    expect(
      tester.widget<EditableText>(amountInput).focusNode.hasFocus,
      isFalse,
    );
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.scrollUntilVisible(
      find.text('更多信息'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('更多信息'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(amountInput).focusNode.hasFocus,
      isFalse,
    );
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.scrollUntilVisible(
      amountInput,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(amountInput);
    await tester.pump();
    expect(tester.widget<EditableText>(amountInput).focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('选择时间前会清除输入框焦点', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    final Finder noteField = find.byType(TextField).last;
    final Finder noteInput = find.descendant(
      of: noteField,
      matching: find.byType(EditableText),
    );

    await tester.tap(noteField);
    await tester.pump();
    expect(tester.widget<EditableText>(noteInput).focusNode.hasFocus, isTrue);
    tester.testTextInput.hide();
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('时间'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('时间'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(find.text('选择日期'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_alt_outlined), findsOneWidget);
    Navigator.of(tester.element(find.byType(DatePickerDialog))).pop();
    await tester.pumpAndSettle();

    expect(tester.widget<EditableText>(noteInput).focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('日期选择可切换键盘自由输入', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    await tester.tap(find.text('时间'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_alt_outlined));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.byType(TextField),
      ),
      findsWidgets,
    );
  });

  testWidgets('时间选择可切换键盘自由输入', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    await tester.tap(find.text('时间'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();

    expect(find.byType(TimePickerDialog), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_alt_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_alt_outlined));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(TimePickerDialog),
        matching: find.byType(TextField),
      ),
      findsWidgets,
    );
  });

  testWidgets('支出可以打开组合付款并标记预算外', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    controller.accounts.add(
      LedgerAccount(
        id: 1,
        name: '支付宝',
        balance: 6,
        funds: const <AccountFund>[
          AccountFund(accountId: 1, balance: 1),
          AccountFund(accountId: 1, memberId: 1, balance: 5),
        ],
      ),
    );
    controller.members.add(
      LedgerMember(id: 1, name: '我', colorValue: 0xFF2E7CF6),
    );
    controller.members.add(
      LedgerMember(id: 2, name: '小明', colorValue: 0xFFF5A623),
    );
    controller.currentMemberId = 1;
    controller.memberWallets[1] = 5;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '2');
    expect(find.text('预算外花销'), findsOneWidget);
    await tester.tap(find.text('付款账户'));
    await tester.pumpAndSettle();

    expect(find.text('选择付款账户'), findsOneWidget);
    expect(find.text('已分配 ¥2.00'), findsOneWidget);
    expect(find.text('添加账户'), findsNothing);
    expect(find.text('更换'), findsNothing);
    expect(find.byTooltip('关闭'), findsOneWidget);
    expect(find.text('取消'), findsNothing);
  });

  testWidgets('组合付款可自动补足并保存预算外账目', (WidgetTester tester) async {
    final LedgerController controller = LedgerController(
      LedgerRepository(AppDatabase()),
    );
    controller.accounts.add(
      LedgerAccount(
        id: 1,
        name: '支付宝',
        balance: 6,
        funds: const <AccountFund>[
          AccountFund(accountId: 1, balance: 1),
          AccountFund(accountId: 1, memberId: 1, balance: 5),
        ],
      ),
    );
    controller.members.add(
      LedgerMember(id: 1, name: '我', colorValue: 0xFF2E7CF6),
    );
    controller.members.add(
      LedgerMember(id: 2, name: '小明', colorValue: 0xFFF5A623),
    );
    controller.currentMemberId = 1;
    controller.memberWallets[1] = 5;
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '2');

    await tester.tap(find.text('支出归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我').last);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 1 人'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('付款账户'));
    await tester.pumpAndSettle();
    expect(find.text('有一项超过可用资金'), findsNothing);
    await tester.tap(find.byTooltip('完成'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('预算外花销'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('预算外花销'));
    await tester.pump();
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.outsideBudget, isTrue);
    expect(saved!.recordedByMemberId, isNull);
    expect(saved!.fundings, hasLength(1));
    expect(
      saved!.fundings.fold<double>(0, (sum, item) => sum + item.amount),
      2,
    );
  });

  testWidgets('只有一个成员时保持普通个人记账界面', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..currentMemberId = 1
          ..members.add(LedgerMember(id: 1, name: '我', colorValue: 0xFF2E7CF6));
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: EntrySheet(controller: controller)),
    );
    await tester.pump();

    expect(find.text('支出归属'), findsNothing);
    expect(find.text('更多信息'), findsNothing);
    expect(find.text('可见范围'), findsNothing);
  });

  testWidgets('账户自动补足且成员荷包不足时回退公共资金', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.addAll(<LedgerAccount>[
            LedgerAccount(
              id: 1,
              name: '支付宝',
              balance: 1,
              funds: const <AccountFund>[AccountFund(accountId: 1, balance: 1)],
            ),
            LedgerAccount(
              id: 2,
              name: '银行卡',
              balance: 9,
              funds: const <AccountFund>[AccountFund(accountId: 2, balance: 9)],
            ),
          ])
          ..members.add(LedgerMember(id: 1, name: '我', colorValue: 0xFF2E7CF6))
          ..commonFund = 10;
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '2');
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.fundings, hasLength(2));
    expect(saved!.fundings[0].accountId, 1);
    expect(saved!.fundings[0].amount, 1);
    expect(saved!.fundings[1].accountId, 2);
    expect(saved!.fundings[1].amount, 1);
    expect(saved!.walletSources, hasLength(1));
    expect(saved!.walletSources.single.common, isTrue);
  });

  testWidgets('成员荷包不足时选择其他成员会记录代付来源', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.add(LedgerAccount(id: 1, name: '现金', balance: 10))
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: '我', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: '小明', colorValue: 0xFFF5A623),
          ])
          ..memberWallets[1] = 0
          ..memberWallets[2] = 10;
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '2');
    await tester.tap(find.text('支出归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我').last);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 1 人'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(find.text('我的荷包还差 ¥2.00'), findsOneWidget);
    await tester.tap(find.text('小明的荷包'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.walletSources, hasLength(1));
    expect(saved!.walletSources.single.sourceMemberId, 2);
    expect(saved!.walletSources.single.payerMemberId, 1);
    expect(saved!.walletSources.single.amount, 2);
  });

  testWidgets('多名付款成员可以在单笔账内选择自定义金额', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.add(LedgerAccount(id: 1, name: '现金', balance: 20))
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: 'A', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: 'B', colorValue: 0xFFF5A623),
          ])
          ..splitMode = 'custom'
          ..memberWallets[1] = 10
          ..memberWallets[2] = 10;
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '10');
    await tester.tap(find.text('支出归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.tap(find.text('B').last);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 2 人'));
    await tester.pumpAndSettle();

    expect(find.text('分摊金额'), findsWidgets);
    final Finder splitInputs = find.descendant(
      of: find.byType(FractionallySizedBox),
      matching: find.byType(TextField),
    );
    expect(splitInputs, findsNWidgets(2));
    await tester.enterText(splitInputs.at(0), '3');
    await tester.enterText(splitInputs.at(1), '7');
    await tester.pump();
    await tester.tap(find.byTooltip('完成'));
    await tester.pumpAndSettle();
    expect(find.text('自由填写'), findsOneWidget);

    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.memberShares, hasLength(2));
    expect(saved!.customSplit, isTrue);
    expect(saved!.memberShares[0].amount, 3);
    expect(saved!.memberShares[1].amount, 7);
    expect(saved!.walletSources, hasLength(2));
    expect(saved!.walletSources[0].amount, 3);
    expect(saved!.walletSources[1].amount, 7);
  });

  group('编辑多人分摊', () {
    Future<void> open(
      WidgetTester tester,
      List<double> amounts,
      ValueChanged<LedgerEntry> onSaved, {
      bool? custom,
    }) async {
      final controller = LedgerController(LedgerRepository(AppDatabase()))
        ..accounts.add(LedgerAccount(id: 1, name: '现金', balance: 2))
        ..commonFund = 2
        ..splitMode = 'equal';
      addTearDown(controller.dispose);
      for (var i = 1; i <= 3; i++) {
        controller.members.add(
          LedgerMember(id: i, name: '成员$i', colorValue: i),
        );
      }
      final total =
          amounts.fold<int>(0, (sum, a) => sum + (a * 100).round()) / 100;
      final initial = LedgerEntry(
        id: 7,
        type: EntryType.expense,
        amount: total,
        category: '餐饮',
        occurredAt: DateTime(2026, 12, 22),
        note: '',
        accountId: 1,
        memberIds: const [1, 2, 3],
        customSplit: custom,
        memberShares: [
          for (var i = 0; i < 3; i++)
            MemberShare(memberId: i + 1, amount: amounts[i]),
        ],
        walletSources: [
          for (var i = 0; i < 3; i++)
            WalletSource(payerMemberId: i + 1, amount: amounts[i]),
        ],
        fundings: [EntryFunding(accountId: 1, amount: total)],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: _EntryHarness(
            controller: controller,
            initial: initial,
            onSaved: onSaved,
          ),
        ),
      );
      await tester.tap(find.text('打开记账'));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester, String amount) async {
      await tester.enterText(find.byType(TextField).first, amount);
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
    }

    testWidgets('三人全体旧账直接从 12 改为 11，公共扣款同步更新', (tester) async {
      LedgerEntry? saved;
      await open(tester, [4, 4, 4], (e) => saved = e);
      await save(tester, '11');
      expect(saved!.id, 7);
      expect(saved!.memberIds, [1, 2, 3]);
      expect(saved!.customSplit, isFalse);
      expect(saved!.amount, 11);
      expect(saved!.memberShares.map((s) => s.amount), [3.67, 3.67, 3.66]);
      expect(saved!.walletSources.map((s) => s.amount), [3.67, 3.67, 3.66]);
      expect(saved!.walletSources.every((s) => s.common), isTrue);
      expect(saved!.fundings.single.amount, 11);
    });

    testWidgets('旧版尾差集中给一人，原金额保存不重排', (tester) async {
      LedgerEntry? saved;
      await open(tester, [3.66, 3.68, 3.66], (e) => saved = e);
      await save(tester, '11');
      expect(saved!.customSplit, isFalse);
      expect(saved!.memberShares.map((s) => s.amount), [3.66, 3.68, 3.66]);
    });

    testWidgets('旧版尾差分配也可继续自动均分', (tester) async {
      LedgerEntry? saved;
      await open(tester, [3.66, 3.67, 3.67], (e) => saved = e);
      await save(tester, '12');
      expect(saved!.memberShares.map((s) => s.amount), [4, 4, 4]);
    });

    testWidgets('旧账手动分摊不被改写，可以主动切换为均分', (tester) async {
      LedgerEntry? saved;
      await open(tester, [2, 4, 6], (e) => saved = e);
      await save(tester, '11');
      expect(saved, isNull);
      expect(find.text('自定义分摊金额合计必须等于账目金额'), findsOneWidget);
      await tester.ensureVisible(find.text('分摊金额'));
      await tester.tap(find.text('分摊金额'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('改为自动均分'));
      await tester.pumpAndSettle();
      await save(tester, '11');
      expect(saved!.customSplit, isFalse);
      expect(saved!.memberShares.map((s) => s.amount), [3.67, 3.67, 3.66]);
    });

    testWidgets('明确手填的 4/4/4 仍按手动分摊校验', (tester) async {
      LedgerEntry? saved;
      await open(tester, [4, 4, 4], (e) => saved = e, custom: true);
      await save(tester, '11');
      expect(saved, isNull);
      expect(find.text('自定义分摊金额合计必须等于账目金额'), findsOneWidget);
    });

    testWidgets('不能超过原支出加剩余余额', (tester) async {
      LedgerEntry? saved;
      await open(tester, [4, 4, 4], (e) => saved = e);
      await save(tester, '14.01');
      expect(saved, isNull);
      expect(find.text('所选账户资金不足，请调整账户或使用组合付款'), findsOneWidget);
    });
  });

  testWidgets('全局 AA 设置会直接均分多人账目', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.add(LedgerAccount(id: 1, name: '现金', balance: 20))
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: 'A', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: 'B', colorValue: 0xFFF5A623),
          ])
          ..splitMode = 'equal'
          ..memberWallets[1] = 10
          ..memberWallets[2] = 10;
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '10');
    await tester.tap(find.text('支出归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.tap(find.text('B').last);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 2 人'));
    await tester.pumpAndSettle();

    expect(find.text('分摊金额'), findsNothing);
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.customSplit, isFalse);
    expect(saved!.memberShares.map((item) => item.amount), <double>[5, 5]);
  });

  testWidgets('全体成员支出可按规则优先扣公共资金', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.add(LedgerAccount(id: 1, name: '现金', balance: 40))
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: 'A', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: 'B', colorValue: 0xFFF5A623),
          ])
          ..commonFund = 20
          ..memberWallets[1] = 10
          ..memberWallets[2] = 10;
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '10');
    await tester.tap(find.text('支出归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.tap(find.text('B').last);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 2 人'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.walletSources, hasLength(2));
    expect(saved!.walletSources.every((source) => source.common), isTrue);
    expect(
      saved!.walletSources.fold<double>(0, (sum, item) => sum + item.amount),
      10,
    );
  });

  testWidgets('公共收入隐藏归属金额，切换后支持自由填写和关闭', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..splitMode = 'custom'
          ..accounts.add(LedgerAccount(id: 1, name: '银行卡', balance: 0))
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: 'A', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: 'B', colorValue: 0xFFF5A623),
          ]);
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '10');
    await tester.tap(find.text('收入归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.tap(find.text('B').last);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 2 人'));
    await tester.pumpAndSettle();
    expect(find.text('公共资金'), findsOneWidget);
    expect(find.text('归属金额'), findsNothing);
    await tester.tap(find.text('入账荷包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跟随收入归属'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('归属金额')).dy,
      greaterThan(tester.getTopLeft(find.text('入账荷包')).dy),
    );
    await tester.ensureVisible(find.text('归属金额'));
    await tester.tap(find.text('归属金额'));
    await tester.pumpAndSettle();
    expect(find.text('取消'), findsNothing);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('入账荷包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('公共资金').last);
    await tester.pumpAndSettle();
    expect(find.text('归属金额'), findsNothing);
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(saved!.walletSources.every((item) => item.common), isTrue);
    expect(saved!.memberShares, hasLength(2));
  });

  testWidgets('收入归属与入账荷包可以分别选择', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.add(LedgerAccount(id: 1, name: '银行卡', balance: 0))
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: 'A', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: 'B', colorValue: 0xFFF5A623),
          ]);
    addTearDown(controller.dispose);
    LedgerEntry? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '10');
    await tester.tap(find.text('收入归属'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pump();
    await tester.tap(find.byTooltip('完成，已选 1 人'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('入账荷包'));
    await tester.pumpAndSettle();
    expect(find.text('选择入账荷包'), findsOneWidget);
    expect(find.widgetWithText(TextField, '搜索荷包'), findsOneWidget);
    await tester.tap(find.text('公共资金').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.memberIds, <int>[1]);
    expect(saved!.walletSources.single.common, isTrue);
    expect(saved!.walletSources.single.payerMemberId, 1);
  });

  testWidgets('从收支切到转账不会保存隐藏的成员角色', (WidgetTester tester) async {
    final LedgerController controller =
        LedgerController(LedgerRepository(AppDatabase()))
          ..accounts.addAll(<LedgerAccount>[
            LedgerAccount(id: 1, name: '支付宝', balance: 20),
            LedgerAccount(id: 2, name: '银行卡', balance: 20),
          ])
          ..members.addAll(<LedgerMember>[
            LedgerMember(id: 1, name: 'A', colorValue: 0xFF2E7CF6),
            LedgerMember(id: 2, name: 'B', colorValue: 0xFFF5A623),
          ]);
    addTearDown(controller.dispose);
    final LedgerEntry previous = LedgerEntry(
      id: 7,
      type: EntryType.expense,
      amount: 10,
      category: '餐饮',
      occurredAt: DateTime.now(),
      note: '',
      accountId: 1,
      memberIds: const <int>[1],
      initiatedByMemberId: 1,
      recorderIds: const <int>[2],
      recordedByMemberId: 2,
    );
    LedgerEntry? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: _EntryHarness(
          controller: controller,
          initial: previous,
          onSaved: (LedgerEntry value) => saved = value,
        ),
      ),
    );
    await tester.tap(find.text('打开记账'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('转账'));
    await tester.pumpAndSettle();
    expect(find.text('支出归属'), findsNothing);
    expect(find.text('更多信息'), findsNothing);
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.memberIds, isEmpty);
    expect(saved!.memberShares, isEmpty);
    expect(saved!.recorderIds, isEmpty);
    expect(saved!.recordedByMemberId, isNull);
    expect(saved!.initiatedByMemberId, isNull);
  });

  for (final outcome in ['写入失败', '刷新失败', '正常']) {
    testWidgets('三人两分收入换账户保存 · $outcome', (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 930));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = _ReceiptRepository(outcome);
      final controller = _ReceiptController(repo);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => EntrySheet.open(
                  Navigator.of(context),
                  controller: controller,
                ),
                child: const Text('打开记账'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开记账'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收入'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '0.02');
      await tester.tap(find.text('收入归属'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全体成员').last);
      await tester.pump();
      await tester.tap(find.byTooltip('完成，已选 3 人'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收款账户'));
      await tester.pumpAndSettle();
      expect(find.text('备用账户'), findsNothing);
      await tester.tap(find.text('原账户').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('备用账户').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('完成'));
      await tester.pumpAndSettle();
      final button = find.byKey(const Key('commit-entry'));
      final save = tester.widget<IconButton>(button).onPressed!;
      save();
      save();
      await tester.pumpAndSettle();
      expect(repo.writes, 1);
      expect(repo.value.accountId, 2);
      expect(repo.value.fundings.single.amount, .02);
      expect(repo.value.memberShares.map((s) => s.amount), [.01, .01, 0]);
      expect(repo.value.walletSources.map((s) => s.amount), [.01, .01]);
      expect(find.textContaining('private-data'), findsNothing);
      if (outcome == '写入失败') {
        expect(find.text('未能确认保存结果'), findsOneWidget);
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();
        expect(find.byType(EntrySheet), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          '0.02',
        );
        expect(find.textContaining('备用账户'), findsOneWidget);
        expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      } else if (outcome == '刷新失败') {
        expect(find.text('账目已写入'), findsOneWidget);
        expect(find.byType(EntrySheet), findsNothing);
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();
        expect(repo.writes, 1);
      } else {
        expect(find.textContaining('收入已保存'), findsOneWidget);
        expect(find.textContaining('备用账户'), findsOneWidget);
        expect(find.byType(EntrySheet), findsNothing);
      }
    });
  }
}

class _ReceiptRepository extends LedgerRepository {
  _ReceiptRepository(this.outcome) : super(AppDatabase());
  final String outcome;
  int writes = 0;
  late LedgerEntry value;

  @override
  Future<LedgerEntry> addEntry(LedgerEntry draft) async {
    writes++;
    value = draft;
    if (outcome == '写入失败') throw const FormatException('private-data');
    return draft;
  }
}

class _ReceiptController extends LedgerController {
  _ReceiptController(this.repo) : super(repo) {
    accounts.addAll([
      LedgerAccount(id: 1, name: '原账户', balance: .01),
      LedgerAccount(id: 2, name: '备用账户', balance: 10),
    ]);
    for (var i = 1; i <= 3; i++) {
      members.add(LedgerMember(id: i, name: '成员$i', colorValue: 1));
    }
  }
  final _ReceiptRepository repo;
  @override
  Future<void> initialize() async {
    if (repo.outcome == '刷新失败') throw StateError('private-data');
    entries.add(repo.value);
  }
}

class _EntryHarness extends StatelessWidget {
  const _EntryHarness({
    required this.controller,
    required this.onSaved,
    this.initial,
  });

  final LedgerController controller;
  final ValueChanged<LedgerEntry> onSaved;
  final LedgerEntry? initial;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: FilledButton(
        onPressed: () async {
          final LedgerEntry? result = await Navigator.of(context)
              .push<LedgerEntry>(
                MaterialPageRoute<LedgerEntry>(
                  builder: (_) =>
                      EntrySheet(controller: controller, initial: initial),
                ),
              );
          if (result != null) onSaved(result);
        },
        child: const Text('打开记账'),
      ),
    ),
  );
}

class _PlanController extends LedgerController {
  _PlanController() : super(LedgerRepository(AppDatabase())) {
    members.add(LedgerMember(id: 1, name: '甲', colorValue: 1));
  }

  int confirmations = 0;

  @override
  Future<void> addAllowance({
    required int memberId,
    required int cents,
    required String frequency,
    required DateTime start,
  }) async {
    final date = start.toIso8601String().split('T').first;
    walletAllowances.add(
      WalletAllowance.fromRow({
        'uuid': 'test',
        'member_id': memberId,
        'amount_minor': cents,
        'frequency': frequency,
        'anchor_date': date,
        'next_due': date,
        'enabled': 1,
        'revision': 0,
      }),
    );
    notifyListeners();
  }

  @override
  Future<bool> confirmAllowance(WalletAllowance rule) async {
    confirmations++;
    return true;
  }
}
