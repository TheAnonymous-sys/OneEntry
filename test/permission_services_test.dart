import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/services/notification_service.dart';
import 'package:yibi/services/quick_entry_bar.dart';
import 'package:yibi/models/ledger_models.dart';
import 'package:yibi/models/day_summary.dart';
import 'package:yibi/services/speech_recognition_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  const device = MethodChannel('com.junxu.yibi/notifications');
  const notifications = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const speech = MethodChannel('com.junxu.yibi/speech');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final pending = <int, Map>{};
  final calls = <String>[];
  final active = <String, int>{};
  final posted = <Map>[];
  var allowed = true;
  var exact = true;
  var refuse = false;
  int? nextClock;
  late LedgerController controller;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    controller = LedgerController(LedgerRepository(AppDatabase()));
    posted.clear();
    allowed = true;
    pending.clear();
    calls.clear();
    active.clear();
    exact = true;
    refuse = false;
    nextClock = null;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'systemTimeZone') return 'Asia/Shanghai';
      if (call.method == 'notificationDiagnostics')
        return {'active': active, 'restricted': false, 'submitted': 800};
      if (call.method == 'nextOwnAlarmClock') return nextClock;
      if (call.method == 'retireLegacyAlarms') return null;
      throw UnsupportedError(call.method);
    });
    messenger.setMockMethodCallHandler(notifications, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
        case 'requestNotificationsPermission':
          return allowed;
        case 'show':
          posted.add(call.arguments as Map);
          return null;
        case 'canScheduleExactNotifications':
          return exact;
        case 'getNotificationChannels':
          return [];
        case 'pendingNotificationRequests':
          return pending.values.toList();
        case 'cancel':
          pending.remove(call.arguments['id']);
          return null;
        case 'zonedSchedule':
          final args = call.arguments as Map;
          if (refuse &&
              args['platformSpecifics']['scheduleMode'] !=
                  'inexactAllowWhileIdle') {
            throw PlatformException(code: 'exact_alarms_not_permitted');
          }
          pending[args['id'] as int] = args;
          return null;
        case 'getNotificationAppLaunchDetails':
          return {
            'notificationLaunchedApp': true,
            'notificationResponse': {
              'notificationId': 3102,
              'notificationResponseType': 0,
              'payload': 'recurring_rule:7|UTC',
            },
          };
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(
      speech,
      (call) async => call.method == 'hasPermission',
    );
  });

  tearDown(() {
    QuickEntryBar.instance.unbind(controller);
    NotificationService.unbind(controller);
    controller.dispose();
    for (final channel in [notifications, device, speech]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('每日提醒按时间重复，修改不叠加，关闭时保留独立锁屏测试', () async {
    controller.dailyReminderEnabled = true;
    controller.dailyReminderMinute = 15;
    NotificationService.bind(controller);
    final status = await NotificationService.dailyReminderStatus();
    expect(status.error, isNull);
    expect(status.count, 1);
    expect(status.dailyMode, 'true');
    expect(status.nextAt?.minute, 15);
    expect(status.observedAt, isNull);
    for (final args in pending.values) {
      expect(args['timeZoneName'], 'Asia/Shanghai');
      expect(args['scheduledDateTime'], contains('T20:15'));
      expect(args['platformSpecifics']['scheduleMode'], 'exactAllowWhileIdle');
      expect(
        args['matchDateTimeComponents'],
        DateTimeComponents.time.index,
      );
    }
    await NotificationService.scheduleRecurringCheck();
    expect(calls.where((m) => m == 'zonedSchedule'), hasLength(1));
    controller.dailyReminderHour = 21;
    await NotificationService.scheduleRecurringCheck();
    expect(pending, hasLength(1));
    expect(pending.values.first['scheduledDateTime'], contains('T21:15'));
    await NotificationService.test(delayed: true);
    controller.dailyReminderEnabled = false;
    await NotificationService.scheduleRecurringCheck();
    expect(pending.keys, [3198]);
    expect(
      (await NotificationService.dailyReminderStatus()).probePending,
      isTrue,
    );
    active['3198'] = DateTime.now()
        .add(const Duration(minutes: 2))
        .millisecondsSinceEpoch;
    expect(
      (await NotificationService.dailyReminderStatus()).probeObserved,
      isNotNull,
    );
  });

  test('升级清理旧七天计划，不清理独立测试和其他通知', () async {
    for (final id in [4101, 4102, 4103, 4104, 4105, 4106, 4107, 3198, 5000]) {
      pending[id] = {'id': id, 'title': 'old', 'body': '', 'payload': 'old'};
    }
    controller.dailyReminderEnabled = true;
    NotificationService.bind(controller);
    final status = await NotificationService.dailyReminderStatus();
    expect(status.count, 1);
    expect(pending.keys, unorderedEquals([4100, 3198, 5000]));
    expect(calls.where((m) => m == 'cancel'), hasLength(7));
    await NotificationService.test(delayed: true);
    expect(pending[3198]!['matchDateTimeComponents'], isNull);
    expect(
      pending[4100]!['matchDateTimeComponents'],
      DateTimeComponents.time.index,
    );
  });

  test('无精确权限以及调用时权限被撤回均使用休眠可用的普通闹钟', () async {
    exact = false;
    controller.dailyReminderEnabled = true;
    NotificationService.bind(controller);
    expect((await NotificationService.dailyReminderStatus()).count, 1);
    expect(
      pending.values.first['platformSpecifics']['scheduleMode'],
      'inexactAllowWhileIdle',
    );
    exact = true;
    refuse = true;
    await NotificationService.scheduleRecurringCheck(refresh: true);
    expect((await NotificationService.dailyReminderStatus()).error, isNull);
    expect(calls.where((m) => m == 'zonedSchedule'), hasLength(3));
    expect(
      pending.values.last['platformSpecifics']['scheduleMode'],
      'inexactAllowWhileIdle',
    );
  });

  test('系统闹钟默认关闭，切换后更新每日计划，保留既有测试', () async {
    controller.dailyReminderEnabled = true;
    NotificationService.bind(controller);
    expect(
      (await NotificationService.dailyReminderStatus()).useAlarmClock,
      isFalse,
    );
    await NotificationService.test(delayed: true);
    await NotificationService.setAlarmClock(true);
    expect(
      pending[3198]!['platformSpecifics']['scheduleMode'],
      'exactAllowWhileIdle',
    );
    expect(pending[4100]!['platformSpecifics']['scheduleMode'], 'alarmClock');
    await NotificationService.test(delayed: true);
    expect(pending[3198]!['platformSpecifics']['scheduleMode'], 'alarmClock');
    final status = await NotificationService.dailyReminderStatus();
    expect(status.probeMode, 'alarmClock');
    expect(status.clockConfirmed, isFalse);
    nextClock = status.probeDue!.millisecondsSinceEpoch + 60000;
    expect(
      (await NotificationService.dailyReminderStatus()).clockConfirmed,
      isFalse,
    );
    nextClock = status.probeDue!.millisecondsSinceEpoch;
    expect(
      (await NotificationService.dailyReminderStatus()).clockConfirmed,
      isTrue,
    );
    nextClock = null;
    await NotificationService.setAlarmClock(false);
    expect(
      (await NotificationService.dailyReminderStatus()).clockConfirmed,
      isTrue,
    );
    expect(
      pending[4100]!['platformSpecifics']['scheduleMode'],
      'exactAllowWhileIdle',
    );
    expect(pending.length, 2);
  });

  test('系统闹钟调用被拒时记录真实降级，权限恢复后修复每日计划', () async {
    controller.dailyReminderEnabled = true;
    NotificationService.bind(controller);
    await NotificationService.dailyReminderStatus();
    refuse = true;
    await NotificationService.setAlarmClock(true);
    await NotificationService.test(delayed: true);
    final status = await NotificationService.dailyReminderStatus();
    expect(status.probeMode, 'inexactAllowWhileIdle');
    expect(status.dailyMode, 'false');
    expect(status.clockConfirmed, isFalse);
    expect(
      pending[4100]!['platformSpecifics']['scheduleMode'],
      'inexactAllowWhileIdle',
    );
    refuse = false;
    await NotificationService.scheduleRecurringCheck();
    expect(pending[4100]!['platformSpecifics']['scheduleMode'], 'alarmClock');
    expect(
      (await NotificationService.dailyReminderStatus()).probeMode,
      'inexactAllowWhileIdle',
    );
  });

  test('通知和麦克风权限、系统实际通知记录与冷启动路由', () async {
    expect(await NotificationService.notificationsEnabled(), isTrue);
    expect(await NotificationService.canScheduleExactAlarms(), isTrue);
    final before = await NotificationService.dailyReminderStatus();
    expect(before.submittedAt?.millisecondsSinceEpoch, 800);
    expect(before.observedAt, isNull);
    active['4100'] = 900;
    final status = await NotificationService.dailyReminderStatus();
    expect(status.observedAt?.millisecondsSinceEpoch, 900);
    final action = await NotificationService.takeLaunchAction();
    expect(action?.type, 'recurring_rule');
    expect(action?.recurringRuleId, 7);
    expect(await NotificationService.takeLaunchAction(), isNull);
    expect(await SpeechRecognitionService.hasPermission(), isTrue);
  });

  LedgerEntry entry(
    int id,
    EntryType type,
    double amount, {
    EntryVisibility visibility = EntryVisibility.all,
    DateTime? date,
  }) => LedgerEntry(
    id: id,
    type: type,
    amount: amount,
    category: '类别',
    occurredAt: date ?? DateTime.now(),
    note: '不能放在通知里的备注',
    accountId: 1,
    visibility: visibility,
  );

  test('当日收支只统计公开账目，排除转账、余额调整和跨日记录', () {
    final date = DateTime(2026, 12, 20);
    final summary = DaySummary.publicEntries([
      entry(1, EntryType.income, 12.35, date: date),
      entry(2, EntryType.expense, 4.2, date: DateTime(2026, 12, 20, 23, 59)),
      entry(3, EntryType.transfer, 67, date: date),
      entry(4, EntryType.adjustment, 81, date: date),
      entry(
        5,
        EntryType.income,
        999,
        date: date,
        visibility: EntryVisibility.private,
      ),
      entry(
        6,
        EntryType.expense,
        999,
        date: date,
        visibility: EntryVisibility.selected,
      ),
      entry(7, EntryType.expense, 999, date: DateTime(2026, 12, 21)),
      entry(8, EntryType.income, 999, date: DateTime(2026, 12, 19, 23, 59)),
    ], date);
    expect(summary.incomeCents, 1235);
    expect(summary.expenseCents, 420);
    expect(summary.label, '12月20日');
  });

  test('常驻入口默认关闭、独立静默，切换金额和取消不改变每日闹钟', () async {
    final bar = QuickEntryBar.instance;
    controller.dailyReminderEnabled = true;
    controller.entries.add(entry(1, EntryType.expense, 8.8));
    NotificationService.bind(controller);
    bar.bind(controller);
    await bar.refresh();
    await NotificationService.dailyReminderStatus();
    expect(posted, isEmpty);
    expect(pending, hasLength(1));
    expect(await bar.select(QuickEntryMode.shortcut), isTrue);
    final plain = posted.single;
    expect(plain['payload'], 'new_entry');
    expect(plain.toString(), isNot(contains('8.80')));
    expect(plain.toString(), isNot(contains('备注')));
    final config = plain['platformSpecifics'] as Map;
    expect(config['channelId'], 'ledger_quick_entry');
    expect(config['ongoing'], isTrue);
    expect(config['silent'], isTrue);
    expect(config['autoCancel'], isFalse);
    expect(config['actions'].single['cancelNotification'], isFalse);
    expect(config['actions'].single['showsUserInterface'], isTrue);
    expect(await bar.select(QuickEntryMode.amounts), isTrue);
    expect(posted.last['body'], contains('8.80'));
    expect(
      posted.last['platformSpecifics']['visibility'],
      NotificationVisibility.secret.index,
    );
    expect(posted.last['id'], plain['id']);
    expect(await bar.select(QuickEntryMode.shortcut), isTrue);
    bar.unbind(controller);
    bar.bind(controller);
    await bar.refresh();
    expect(bar.mode.value, QuickEntryMode.shortcut);
    expect(posted.last['body'], isNot(contains('8.80')));
    expect(await bar.select(QuickEntryMode.off), isTrue);
    final count = posted.length;
    await bar.refresh();
    expect(posted, hasLength(count));
    expect(pending, hasLength(1));
    expect(calls, isNot(contains('startForegroundService')));
  });

  test('拒绝通知权限不会开启常驻入口', () async {
    allowed = false;
    final bar = QuickEntryBar.instance;
    bar.bind(controller);
    expect(await bar.select(QuickEntryMode.shortcut), isFalse);
    expect(bar.mode.value, QuickEntryMode.off);
    expect(posted, isEmpty);
  });
}
