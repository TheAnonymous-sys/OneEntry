import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yibi/services/notification_service.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_controller.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/features/settings/settings_page.dart';

class _ReminderRepository extends LedgerRepository {
  _ReminderRepository() : super(AppDatabase());

  bool? enabled;

  @override
  Future<void> setDailyReminder({
    required bool enabled,
    required int hour,
    required int minute,
  }) async {
    this.enabled = enabled;
  }
}

void main() {
  testWidgets('没有精确闹钟权限也能开启每日提醒', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({});
    const device = MethodChannel('com.junxu.yibi/notifications');
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var exact = false;
    var allowed = true;
    final log = <String>[];
    final scheduled = <int, Map>{};
    messenger.setMockMethodCallHandler(device, (call) async {
      log.add(call.method);
      if (call.method == 'systemTimeZone') return 'Asia/Shanghai';
      if (call.method == 'notificationDiagnostics')
        return {'active': {}, 'restricted': false, 'manualBackground': true};
      return null;
    });
    messenger.setMockMethodCallHandler(plugin, (call) async {
      log.add(call.method);
      if (call.method == 'initialize') return true;
      if (call.method == 'areNotificationsEnabled') return allowed;
      if (call.method == 'getNotificationChannels') return [];
      if (call.method == 'canScheduleExactNotifications') return exact;
      if (call.method == 'pendingNotificationRequests')
        return scheduled.values.toList();
      if (call.method == 'zonedSchedule') {
        final args = call.arguments as Map;
        scheduled[args['id'] as int] = args;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(plugin, null);
      messenger.setMockMethodCallHandler(device, null);
    });
    final _ReminderRepository repository = _ReminderRepository();
    final LedgerController controller = LedgerController(repository);
    addTearDown(controller.dispose);
    NotificationService.bind(controller);
    addTearDown(() => NotificationService.unbind(controller));

    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(find.text('提醒时间'), findsOneWidget);
    expect(find.text('使用系统闹钟'), findsNothing);
    expect(find.textContaining('不需要提醒可不授权'), findsOneWidget);
    await tester.tap(find.text('每日记账提醒'));
    await tester.pumpAndSettle();

    expect(repository.enabled, isTrue);
    expect(scheduled, hasLength(1), reason: log.join(', '));
    for (final args in scheduled.values) {
      expect(args['matchDateTimeComponents'], DateTimeComponents.time.index);
      expect(
        args['platformSpecifics']['scheduleMode'],
        'inexactAllowWhileIdle',
      );
    }
    expect(find.textContaining('每天重复 · 普通闹钟'), findsOneWidget);
    expect(find.text('通知与锁屏测试'), findsNothing);
    expect(find.text('添加到系统日历'), findsNothing);
    expect(find.text('高级提醒设置'), findsNothing);
    expect(find.text('提醒所需权限'), findsOneWidget);
    expect(controller.dailyReminderEnabled, isTrue);
    final alarmGuide = find.text('提醒所需权限');
    await tester.ensureVisible(alarmGuide);
    await tester.pumpAndSettle();
    await tester.tap(alarmGuide);
    await tester.pumpAndSettle();
    expect(log.any((method) => method.startsWith('requestExact')), isTrue);
    exact = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('提醒所需权限'), findsNothing);
    expect(find.text('使用系统闹钟'), findsNothing);
    expect(find.text('提醒时间'), findsOneWidget);
    allowed = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final guide = find.text('提醒所需权限');
    await tester.ensureVisible(guide);
    await tester.pumpAndSettle();
    await tester.tap(guide);
    await tester.pumpAndSettle();
    expect(log, contains('openNotificationSettings'));
  });
}
