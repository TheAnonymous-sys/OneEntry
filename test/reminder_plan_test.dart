import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/services/reminder_plan.dart';
import 'package:yibi/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('日历只传下一次开始时间，不写入账本或调用通知权限', () async {
    const channel = MethodChannel('com.junxu.yibi/notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return calls.length == 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final now = DateTime(2026, 12, 22, 19, 1);
    Future<bool> draft(int hour) =>
        NotificationService.openDailyCalendarDraft(hour, 40, now: now);
    expect(await draft(18), isTrue);
    expect(await draft(20), isFalse);
    expect(calls.map((call) => call.method), [
      'openDailyCalendarDraft',
      'openDailyCalendarDraft',
    ]);
    expect(calls.first.arguments, {
      'start': DateTime(2026, 12, 23, 18, 40).millisecondsSinceEpoch,
    });
    expect(calls.last.arguments, {
      'start': DateTime(2026, 12, 22, 20, 40).millisecondsSinceEpoch,
    });
  });
  final open = DateTime(2026, 12, 19, 20, 49);
  test('daily reminder keeps one identity before and after its time', () {
    final slot = ReminderPlan.daily(open, 20, 0);
    expect(slot.at, DateTime(2026, 12, 20, 20));
    expect(slot.action, 'new_entry');
    expect(slot.weekly, isFalse);
    expect(ReminderPlan.isDaily(slot.id), isTrue);
    final changed = ReminderPlan.daily(open, 21, 10);
    expect(changed.at, DateTime(2026, 12, 19, 21, 10));
    expect(changed.id, slot.id);
    expect(ReminderPlan.owns(4108), isFalse);
  });
  test('midnight and year rollover never rebook the current minute', () {
    expect(
      ReminderPlan.nextClock(DateTime(2026, 12, 31, 23, 55), 23, 55),
      DateTime(2027, 1, 1, 23, 55),
    );
    expect(ReminderPlan.nextClock(open, 0, 0), DateTime(2026, 12, 20));
  });
  test(
    'short months clamp without drifting and initial dates are respected',
    () {
      final bills = ReminderPlan.bills(open, [
        ReminderRule(12, '月租', 'month', DateTime(2027, 1, 31)),
      ]).toList();
      expect(bills.take(3).map((s) => s.at), [
        DateTime(2027, 1, 31, 8),
        DateTime(2027, 2, 28, 8),
        DateTime(2027, 3, 31, 8),
      ]);
      expect(bills.map((s) => s.id).toSet(), hasLength(ReminderPlan.horizon));
      final leap = ReminderRule(1, '年费', 'year', DateTime(2024, 2, 29));
      expect(leap.next(DateTime(2027)), DateTime(2027, 2, 28));
      expect(leap.next(DateTime(2027, 3)), DateTime(2028, 2, 29));
    },
  );
  test(
    'simultaneous bills share a notification and retain the draft target',
    () {
      final bill = ReminderPlan.bills(open, [
        ReminderRule(3, '房租', 'week', DateTime(2026, 12, 13)),
        ReminderRule(4, '车费', 'day', DateTime(2026, 12, 1)),
      ]).first;
      expect(bill.at, DateTime(2026, 12, 20, 8));
      expect(bill.body, '房租、车费');
      expect(bill.action, 'recurring_rule:3');
      expect(ReminderPlan.bills(open, []), isEmpty);
    },
  );
  test(
    'wallet reminders wait for the first due date and stop after removal',
    () {
      final future = ReminderPlan.wallets(open, [DateTime(2027, 3, 8)]).first;
      expect(future.at, DateTime(2027, 3, 8, 8));
      expect(future.weekly, isFalse);
      expect(future.action, 'wallet_allowances');
      final overdue = ReminderPlan.wallets(open, [
        DateTime(2026, 12, 1),
      ]).toList();
      expect(overdue, hasLength(7));
      expect(overdue.first.at, DateTime(2026, 12, 20, 8));
      expect(overdue.every((s) => s.weekly), isTrue);
      expect(ReminderPlan.wallets(open, []), isEmpty);
      expect(ReminderPlan.owns(3198), isFalse);
      expect(ReminderPlan.owns(3199), isFalse);
    },
  );
  test('routing ignores tests and malformed payloads', () {
    expect(
      NotificationLaunchAction.parse(
        'new_entry|Asia/Shanghai|true|w1-20-0',
      )?.type,
      'new_entry',
    );
    expect(
      NotificationLaunchAction.parse('recurring_rule:3|UTC')?.recurringRuleId,
      3,
    );
    expect(
      NotificationLaunchAction.parse('wallet_allowances|UTC')?.type,
      'wallet_allowances',
    );
    for (final raw in [
      null,
      'probe|12',
      'recurring_rule:-1',
      'recurring_rule:x',
      'unknown',
    ]) {
      expect(NotificationLaunchAction.parse(raw), isNull);
    }
  });
}
