import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as data;
import 'package:timezone/timezone.dart' as tz;

import '../data/ledger_controller.dart';
import 'diagnostic_log.dart';
import 'reminder_plan.dart';

class NotificationLaunchAction {
  const NotificationLaunchAction({required this.type, this.recurringRuleId});
  final String type;
  final int? recurringRuleId;

  static NotificationLaunchAction? parse(String? payload) {
    final raw = payload?.split('|').first;
    if (raw == 'new_entry' || raw == 'wallet_allowances') {
      return NotificationLaunchAction(type: raw!);
    }
    if (raw == null || !raw.startsWith('recurring_rule:')) return null;
    final id = int.tryParse(raw.substring('recurring_rule:'.length));
    return id == null || id <= 0
        ? null
        : NotificationLaunchAction(type: 'recurring_rule', recurringRuleId: id);
  }
}

class DailyReminderStatus {
  const DailyReminderStatus({
    this.nextAt,
    this.observedAt,
    this.submittedAt,
    this.manualBackground = false,
    this.probeDue,
    this.probeObserved,
    this.probePending = false,
    this.useAlarmClock = false,
    this.probeMode,
    this.dailyMode,
    this.clockConfirmed = false,
    this.enabled,
    this.restricted,
    this.importance,
    this.count = 0,
    this.error,
  });
  final bool manualBackground;
  final DateTime? submittedAt;
  final DateTime? nextAt, observedAt, probeDue, probeObserved;
  final bool probePending, useAlarmClock, clockConfirmed;
  final String? probeMode, dailyMode;
  final bool? enabled, restricted;
  final Importance? importance;
  String? get channelLabel => switch (importance) {
    Importance.none => '提醒渠道已关闭',
    Importance.min || Importance.low => '提醒渠道为静默级别',
    Importance.defaultImportance => '提醒渠道为默认级别，可能不悬浮',
    Importance.high || Importance.max => '提醒渠道为高优先级',
    _ => null,
  };
  final int count;
  final String? error;
}

class NotificationService {
  NotificationService._();

  static const _device = MethodChannel('com.junxu.yibi/notifications');
  static final _plugin = FlutterLocalNotificationsPlugin();
  static AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  static const _channel = AndroidNotificationChannel(
    'ledger_reminders',
    '记账提醒',
    description: '每日记账与周期账目提醒',
    importance: Importance.high,
  );
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'ledger_reminders',
      '记账提醒',
      channelDescription: '每日记账与周期账目提醒',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
      icon: 'ic_notification',
      timeoutAfter: 20 * 60 * 60 * 1000,
    ),
  );
  static const _probe = 3198;
  static const _instant = 3199;
  static const _probeDue = 'reminder.probeDue';
  static const _clock = 'reminder.useAlarmClock';
  static const _probeMode = 'reminder.probeMode';
  static const _confirmedDue = 'reminder.confirmedDue';
  static const _probeSeen = 'reminder.probeSeen';
  static const _lastSeen = 'reminder.dailySeen';
  static final _launchEvents =
      StreamController<NotificationLaunchAction>.broadcast();
  static Stream<NotificationLaunchAction> get launchEvents =>
      _launchEvents.stream;
  static Future<void>? _init;
  static bool _launchRead = false;
  static Future<void>? _tail;
  static LedgerController? _controller;
  static String? _lastInputs;
  static String? _problem;
  static bool _refreshDaily = true;
  static final changes = ValueNotifier<int>(0);
  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> initialize() => _init ??= _initialize();
  static Future<void> _initialize() async {
    if (!_supported) return;
    try {
      data.initializeTimeZones();
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('ic_notification'),
        ),
        onDidReceiveNotificationResponse: (response) {
          final action = _consume(response);
          if (action != null) _launchEvents.add(action);
        },
      );
      await _android!.createNotificationChannel(_channel);
      await _device.invokeMethod<void>('retireLegacyAlarms');
    } catch (_) {
      _init = null;
      rethrow;
    }
  }

  static NotificationLaunchAction? _consume(NotificationResponse? response) {
    if (response?.payload?.startsWith('probe|') == true) {
      unawaited(_rememberProbeTap(response!.payload!));
    }
    return NotificationLaunchAction.parse(response?.payload);
  }

  static Future<void> _rememberProbeTap(String payload) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final due = int.tryParse(payload.split('|').last);
      if (due == null || due != prefs.getInt(_probeDue)) return;
      if (!prefs.containsKey(_probeSeen)) {
        await prefs.setInt(_probeSeen, DateTime.now().millisecondsSinceEpoch);
      }
      changes.value++;
    } on Object catch (e) {
      debugPrint('Reminder test observation unavailable: $e');
    }
  }

  static Future<NotificationLaunchAction?> takeLaunchAction() async {
    if (!_supported || _launchRead) return null;
    await initialize();
    if (_launchRead) return null;
    _launchRead = true;
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true
        ? _consume(launch?.notificationResponse)
        : null;
  }

  static Future<Importance?> _importance() async {
    final channels = await _android?.getNotificationChannels();
    return channels?.where((c) => c.id == _channel.id).firstOrNull?.importance;
  }

  static Future<bool> notificationsEnabled() async {
    await initialize();
    return await _android?.areNotificationsEnabled() == true &&
        await _importance() != Importance.none;
  }

  static Future<bool> requestPermission() async {
    try {
      await initialize();
      if (await _android?.areNotificationsEnabled() != true) {
        await _android?.requestNotificationsPermission();
      }
      return await notificationsEnabled();
    } on Object catch (e) {
      debugPrint('Notification permission check failed: $e');
      return false;
    }
  }

  static Future<bool> canScheduleExactAlarms() async {
    await initialize();
    return await _android?.canScheduleExactNotifications() == true;
  }

  static Future<bool> openDailyCalendarDraft(
    int hour,
    int minute, {
    DateTime? now,
  }) async {
    final at = ReminderPlan.nextClock(now ?? DateTime.now(), hour, minute);
    try {
      return await _device.invokeMethod<bool>('openDailyCalendarDraft', {
            'start': at.millisecondsSinceEpoch,
          }) ==
          true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> openAppDetails() =>
      _device.invokeMethod<void>('openAppDetails');

  static Future<void> openSettings() =>
      _device.invokeMethod<void>('openNotificationSettings');

  static Future<void> openExactAlarmSettings() async {
    await initialize();
    await _android?.requestExactAlarmsPermission();
  }

  static Future<void> _updateZone() async {
    final zone = await _device.invokeMethod<String>('systemTimeZone');
    if (zone == null) throw StateError('系统时区不可用');
    try {
      tz.setLocalLocation(tz.getLocation(zone));
    } on tz.LocationNotFoundException {
      // Custom Android GMT offsets are not necessarily IANA identifiers.
      if (!RegExp(r'^GMT[+-]\d\d:\d\d$').hasMatch(zone)) rethrow;
      final offset = DateTime.now().timeZoneOffset.inMilliseconds;
      tz.setLocalLocation(
        tz.Location(zone, [], [], [
          tz.TimeZone(offset, isDst: false, abbreviation: zone),
        ]),
      );
    }
  }

  static void bind(LedgerController controller) {
    _controller?.removeListener(_changed);
    _controller = controller;
    _lastInputs = null;
    _refreshDaily = true;
    controller.addListener(_changed);
    _changed();
  }

  static void unbind(LedgerController controller) {
    controller.removeListener(_changed);
    if (identical(controller, _controller)) _controller = null;
  }

  static void _changed() {
    final c = _controller;
    if (c == null || !_supported) return;
    final state = jsonEncode([
      c.dailyReminderEnabled,
      c.dailyReminderHour,
      c.dailyReminderMinute,
      for (final r in c.recurringRules)
        [r.id, r.enabled, r.name, r.frequency, r.anchorDate.toIso8601String()],
      for (final w in c.walletAllowances)
        [w.uuid, w.enabled, w.memberId, w.dueLabel],
      for (final m in c.members) [m.id, m.archived],
    ]);
    if (_lastInputs == state) return;
    _lastInputs = state;
    unawaited(scheduleRecurringCheck());
  }

  static Future<void> scheduleRecurringCheck({bool refresh = false}) {
    if (!_supported || _controller == null) return Future.value();
    // Serialize changes, including edits made while a permission dialog was open.
    final task = (_tail ?? Future<void>.value()).then((_) async {
      try {
        await initialize();
        await _updateZone();
        final controller = _controller;
        if (controller == null) return;
        await DiagnosticLog.run(
          DiagnosticEvent.sync,
          () => _sync(controller, refresh),
        );
        _refreshDaily = false;
        _problem = null;
      } on Object catch (e) {
        _lastInputs = null;
        _problem = '部分提醒未能安排，请重新检查';
        debugPrint('Reminder sync failed: $e');
      } finally {
        changes.value++;
      }
    });
    _tail = task;
    return task.whenComplete(() {
      if (identical(_tail, task)) _tail = null;
    });
  }

  static Future<void> setAlarmClock(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_clock, enabled)) {
      throw StateError('无法保存闹钟模式');
    }
    await scheduleRecurringCheck();
  }

  static Future<void> _sync(LedgerController c, bool refresh) async {
    final exact = await canScheduleExactAlarms();
    final prefs = await SharedPreferences.getInstance();
    final clock = exact && prefs.getBool(_clock) == true;
    final pending = {
      for (final request in await _plugin.pendingNotificationRequests())
        if (ReminderPlan.owns(request.id)) request.id: request,
    };
    final now = DateTime.now();
    final members = {
      for (final m in c.members)
        if (!m.archived) m.id,
    };
    final rules = [
      for (final r in c.recurringRules)
        if (r.enabled &&
            const {'day', 'week', 'month', 'year'}.contains(r.frequency))
          ReminderRule(r.id, r.name, r.frequency, r.anchorDate),
    ];
    final due = [
      for (final w in c.walletAllowances)
        if (w.enabled && members.contains(w.memberId)) w.due,
    ];
    final plan = [
      if (c.dailyReminderEnabled)
        ReminderPlan.daily(now, c.dailyReminderHour, c.dailyReminderMinute),
      ...ReminderPlan.bills(now, rules),
      ...ReminderPlan.wallets(now, due),
    ];
    final wanted = plan.map((s) => s.id).toSet();
    for (final id in pending.keys.where((id) => !wanted.contains(id))) {
      // A due one-shot may still be waiting for Android's idle delivery window.
      // Do not erase it just because the user reopened the app after 08:00.
      final old = pending[id]!;
      final millis = int.tryParse((old.payload ?? '').split('|').last);
      final age = millis == null
          ? null
          : now.difference(DateTime.fromMillisecondsSinceEpoch(millis));
      if (age != null &&
          !age.isNegative &&
          age < const Duration(hours: 1) &&
          ((id >= ReminderPlan.futureWalletBase &&
                  due.any((d) => !d.isAfter(now))) ||
              (id >= ReminderPlan.billsBase &&
                  id < ReminderPlan.futureWalletBase &&
                  rules.any(
                    (r) =>
                        old.payload?.startsWith('recurring_rule:${r.id}|') ==
                        true,
                  ))))
        continue;
      await _plugin.cancel(id);
    }
    Object? firstError;
    for (final s in plan) {
      final old = pending[s.id];
      final daily = ReminderPlan.isDaily(s.id);
      final time = '${s.at.hour}-${s.at.minute}';
      var stamp = s.at.millisecondsSinceEpoch.toString();
      if (daily) stamp = 'd$time';
      if (s.weekly) stamp = 'w${s.at.weekday}-$time';
      final useClock = clock && daily;
      final mode = useClock ? 'clock' : exact.toString();
      final payload = '${s.action}|${tz.local.name}|$mode|$stamp';
      // Repair lost repeats on cold start without replacing a delayed alarm
      // during the first hour after its deadline.
      final todayAt = DateTime(
        now.year,
        now.month,
        now.day,
        s.at.hour,
        s.at.minute,
      );
      final since = now.difference(todayAt);
      final settling =
          (daily || (s.weekly && s.at.weekday == now.weekday)) &&
          !since.isNegative &&
          since < const Duration(hours: 1);
      if (!refresh &&
          !(_refreshDaily && (daily || s.weekly) && !settling) &&
          old?.payload == payload &&
          old?.title == s.title &&
          old?.body == s.body)
        continue;
      try {
        await _schedule(
          s.id,
          s.at,
          s.title,
          s.body,
          payload,
          exact,
          weekly: s.weekly,
          useClock: useClock,
        );
      } on Object catch (e) {
        firstError ??= e;
        // Avoid a long sequence of identical platform errors for a large ledger.
        if (!daily && !s.weekly) break;
      }
    }
    if (firstError != null) throw firstError;
  }

  static Future<AndroidScheduleMode> _schedule(
    int id,
    DateTime at,
    String title,
    String body,
    String payload,
    bool exact, {
    bool weekly = false,
    bool useClock = false,
  }) async {
    final date = id == _probe
        ? tz.TZDateTime.from(at, tz.local)
        : tz.TZDateTime(
            tz.local,
            at.year,
            at.month,
            at.day,
            at.hour,
            at.minute,
          );
    DateTimeComponents? repeat;
    if (ReminderPlan.isDaily(id)) repeat = DateTimeComponents.time;
    if (weekly) repeat = DateTimeComponents.dayOfWeekAndTime;
    Future<void> send(AndroidScheduleMode mode) => _plugin.zonedSchedule(
      id,
      title,
      body,
      date,
      _details,
      androidScheduleMode: mode,
      payload: mode == AndroidScheduleMode.inexactAllowWhileIdle && exact
          ? payload.replaceFirst(RegExp(r'\|(true|clock)\|'), '|false|')
          : payload,
      matchDateTimeComponents: repeat,
    );
    if (exact) {
      try {
        final mode = useClock
            ? AndroidScheduleMode.alarmClock
            : AndroidScheduleMode.exactAllowWhileIdle;
        await send(mode);
        DiagnosticLog.record(
          useClock ? DiagnosticEvent.alarm : DiagnosticEvent.exact,
        );
        return mode;
      } on PlatformException catch (e) {
        if (e.code != 'exact_alarms_not_permitted') rethrow;
      }
    }
    await send(AndroidScheduleMode.inexactAllowWhileIdle);
    DiagnosticLog.record(DiagnosticEvent.inexact);
    return AndroidScheduleMode.inexactAllowWhileIdle;
  }

  static Future<void> test({required bool delayed}) async {
    await initialize();
    if (!delayed) {
      await _plugin.show(_instant, '即时测试通知', '此测试只检查通知显示，不验证定时触发', _details);
      return;
    }
    await _updateZone();
    final prefs = await SharedPreferences.getInstance();
    final exact = await canScheduleExactAlarms();
    final clock = prefs.getBool(_clock) == true;
    final at = DateTime.now().add(const Duration(minutes: 2));
    await _plugin.cancel(_probe);
    await prefs.remove(_probeDue);
    await prefs.remove(_probeSeen);
    await prefs.remove(_probeMode);
    await prefs.remove(_confirmedDue);
    final mode = await _schedule(
      _probe,
      at,
      '锁屏测试通知',
      '系统已触发一笔的定时测试',
      'probe|${at.millisecondsSinceEpoch}',
      exact,
      useClock: clock,
    );
    await prefs.setString(_probeMode, mode.name);
    await prefs.setInt(_probeDue, at.millisecondsSinceEpoch);
    if (mode == AndroidScheduleMode.alarmClock) {
      await _checkClock(prefs);
    }
  }

  // Android exposes only the next alarm. A different or absent result is
  // inconclusive. Keep a positive match so it survives the scheduled time.
  static Future<void> _checkClock(SharedPreferences prefs) async {
    final due = prefs.getInt(_probeDue);
    if (due == null || prefs.getInt(_confirmedDue) == due) return;
    try {
      final next = await _device.invokeMethod<int>('nextOwnAlarmClock');
      if (next != null && (next - due).abs() < 1000) {
        await prefs.setInt(_confirmedDue, due);
      }
    } on Object catch (e) {
      debugPrint('Alarm clock verification unavailable: $e');
    }
  }

  static Future<DailyReminderStatus> dailyReminderStatus() async {
    await _tail;
    await initialize();
    final prefs = await SharedPreferences.getInstance();
    final pending = await _plugin.pendingNotificationRequests();
    final diagnostics = await _device.invokeMapMethod<String, dynamic>(
      'notificationDiagnostics',
    );
    final submitted = diagnostics?['submitted'] as int? ?? 0;
    final active = diagnostics?['active'] as Map? ?? const {};
    for (final entry in active.entries) {
      final id = int.tryParse(entry.key.toString());
      final stamp = entry.value as int;
      if (id != null &&
          ReminderPlan.isDaily(id) &&
          stamp > (prefs.getInt(_lastSeen) ?? 0)) {
        await prefs.setInt(_lastSeen, stamp);
      }
      if (id == _probe && stamp >= (prefs.getInt(_probeDue) ?? 0) - 1000) {
        await prefs.setInt(_probeSeen, stamp);
      }
    }
    DateTime? read(String key) {
      final ms = prefs.getInt(key);
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    }

    final mode = prefs.getString(_probeMode);
    if (mode == AndroidScheduleMode.alarmClock.name) {
      await _checkClock(prefs);
    }
    final c = _controller;
    final daily = pending.where((r) => ReminderPlan.isDaily(r.id));
    final parts = daily.firstOrNull?.payload?.split('|');
    return DailyReminderStatus(
      dailyMode: parts != null && parts.length == 4 ? parts[2] : null,
      useAlarmClock: prefs.getBool(_clock) == true,
      probeMode: mode,
      clockConfirmed:
          mode == AndroidScheduleMode.alarmClock.name &&
          prefs.containsKey(_probeDue) &&
          prefs.getInt(_probeDue) == prefs.getInt(_confirmedDue),
      nextAt: c == null || !c.dailyReminderEnabled
          ? null
          : ReminderPlan.nextClock(
              DateTime.now(),
              c.dailyReminderHour,
              c.dailyReminderMinute,
            ),
      observedAt: read(_lastSeen),
      submittedAt: submitted > 0
          ? DateTime.fromMillisecondsSinceEpoch(submitted)
          : null,
      probeDue: read(_probeDue),
      probeObserved: read(_probeSeen),
      probePending: pending.any((r) => r.id == _probe),
      count: daily.length,
      manualBackground: diagnostics?['manualBackground'] == true,
      restricted: diagnostics?['restricted'] as bool?,
      importance: await _importance(),
      enabled: await notificationsEnabled(),
      error: _problem,
    );
  }
}
