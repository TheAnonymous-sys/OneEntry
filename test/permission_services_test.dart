import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/services/notification_service.dart';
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
  var exact = true;
  var refuse = false;
  late LedgerController controller;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    controller = LedgerController(LedgerRepository(AppDatabase()));
    pending.clear();
    calls.clear();
    active.clear();
    exact = true;
    refuse = false;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'systemTimeZone') return 'Asia/Shanghai';
      if (call.method == 'notificationDiagnostics')
        return {'active': active, 'restricted': false};
      if (call.method == 'retireLegacyAlarms') return null;
      throw UnsupportedError(call.method);
    });
    messenger.setMockMethodCallHandler(notifications, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'initialize':
        case 'areNotificationsEnabled':
          return true;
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
              args['platformSpecifics']['scheduleMode'] ==
                  'exactAllowWhileIdle') {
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
    NotificationService.unbind(controller);
    controller.dispose();
    for (final channel in [notifications, device, speech]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('每日提醒分七天预排，修改不叠加，关闭时保留独立锁屏测试', () async {
    controller.dailyReminderEnabled = true;
    controller.dailyReminderMinute = 15;
    NotificationService.bind(controller);
    final status = await NotificationService.dailyReminderStatus();
    expect(status.error, isNull);
    expect(status.count, 7);
    expect(status.nextAt?.minute, 15);
    expect(status.observedAt, isNull);
    for (final args in pending.values) {
      expect(args['timeZoneName'], 'Asia/Shanghai');
      expect(args['scheduledDateTime'], contains('T20:15'));
      expect(args['platformSpecifics']['scheduleMode'], 'exactAllowWhileIdle');
      expect(
        args['matchDateTimeComponents'],
        DateTimeComponents.dayOfWeekAndTime.index,
      );
    }
    await NotificationService.scheduleRecurringCheck();
    expect(calls.where((m) => m == 'zonedSchedule'), hasLength(7));
    controller.dailyReminderHour = 21;
    await NotificationService.scheduleRecurringCheck();
    expect(pending, hasLength(7));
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

  test('无精确权限以及调用时权限被撤回均使用休眠可用的普通闹钟', () async {
    exact = false;
    controller.dailyReminderEnabled = true;
    NotificationService.bind(controller);
    expect((await NotificationService.dailyReminderStatus()).count, 7);
    expect(
      pending.values.first['platformSpecifics']['scheduleMode'],
      'inexactAllowWhileIdle',
    );
    exact = true;
    refuse = true;
    await NotificationService.scheduleRecurringCheck(refresh: true);
    expect((await NotificationService.dailyReminderStatus()).error, isNull);
    expect(calls.where((m) => m == 'zonedSchedule'), hasLength(21));
    expect(
      pending.values.last['platformSpecifics']['scheduleMode'],
      'inexactAllowWhileIdle',
    );
  });

  test('通知和麦克风权限、系统实际通知记录与冷启动路由', () async {
    expect(await NotificationService.notificationsEnabled(), isTrue);
    expect(await NotificationService.canScheduleExactAlarms(), isTrue);
    active['4101'] = 900;
    final status = await NotificationService.dailyReminderStatus();
    expect(status.observedAt?.millisecondsSinceEpoch, 900);
    final action = await NotificationService.takeLaunchAction();
    expect(action?.type, 'recurring_rule');
    expect(action?.recurringRuleId, 7);
    expect(await NotificationService.takeLaunchAction(), isNull);
    expect(await SpeechRecognitionService.hasPermission(), isTrue);
  });
}
