import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/ledger_controller.dart';
import '../models/day_summary.dart';
import 'notification_service.dart';

enum QuickEntryMode { off, shortcut, amounts }

/// One silent ongoing notification. No service, wake lock or periodic polling.
class QuickEntryBar {
  QuickEntryBar._();
  static final instance = QuickEntryBar._();
  static const _pref = 'quick_entry.mode.v1';
  static const _id = 3200;
  static const _channel = AndroidNotificationChannel(
    'ledger_quick_entry',
    '快捷记账',
    description: '通知栏记账入口',
    importance: Importance.low,
    playSound: false,
    enableVibration: false,
    showBadge: false,
  );
  final _plugin = FlutterLocalNotificationsPlugin();
  final _mode = ValueNotifier(QuickEntryMode.off);
  ValueListenable<QuickEntryMode> get mode => _mode;
  LedgerController? _controller;
  Timer? _midnight;
  Future<void>? _queue;
  String? _last;

  void bind(LedgerController controller) {
    _controller?.removeListener(_changed);
    _controller = controller;
    controller.addListener(_changed);
    unawaited(
      _serial(() async {
        final name = (await SharedPreferences.getInstance()).getString(_pref);
        if (!identical(_controller, controller)) return;
        _mode.value =
            QuickEntryMode.values.where((m) => m.name == name).firstOrNull ??
            QuickEntryMode.off;
        if (_mode.value != QuickEntryMode.off) await _publish(force: true);
      }),
    );
  }

  void unbind(LedgerController controller) {
    controller.removeListener(_changed);
    if (!identical(controller, _controller)) return;
    _controller = null;
    _midnight?.cancel();
    _last = null;
    _mode.value = QuickEntryMode.off;
  }

  // Edits, preference changes and resume callbacks must never publish stale
  // amounts after the user hides or disables the bar.
  Future<void> _serial(Future<void> Function() operation) {
    final task = (_queue ?? Future<void>.value())
        .then((_) => operation())
        .catchError((Object error) {
          debugPrint('Quick entry refresh unavailable: $error');
        });
    _queue = task;
    return task.whenComplete(() {
      if (identical(_queue, task)) _queue = null;
    });
  }

  void _changed() {
    if (_mode.value == QuickEntryMode.amounts)
      unawaited(_serial(() => _publish()));
  }

  Future<void> refresh() => _serial(() async {
    if (_mode.value != QuickEntryMode.off) await _publish(force: true);
  });

  Future<bool> select(QuickEntryMode next) async {
    var saved = false;
    await _serial(() async {
      if (_controller == null) return;
      final prefs = await SharedPreferences.getInstance();
      await NotificationService.initialize();
      if (next != QuickEntryMode.off) {
        final android = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        if (android == null) return;
        if (await android.areNotificationsEnabled() != true) {
          await android.requestNotificationsPermission();
          if (await android.areNotificationsEnabled() != true) return;
        }
        await android.createNotificationChannel(_channel);
        final channels = await android.getNotificationChannels();
        if (channels?.any(
              (c) => c.id == _channel.id && c.importance == Importance.none,
            ) ==
            true)
          return;
      }
      if (_controller == null) return;
      if (next == QuickEntryMode.off ||
          _mode.value == QuickEntryMode.amounts &&
              next != QuickEntryMode.amounts) {
        await _plugin.cancel(_id);
        _midnight?.cancel();
        _last = null;
      }
      if (!await prefs.setString(_pref, next.name)) return;
      _mode.value = next;
      if (next != QuickEntryMode.off) await _publish(force: true);
      saved = true;
    });
    return saved;
  }

  Future<void> _publish({bool force = false}) async {
    final controller = _controller;
    if (controller == null || _mode.value == QuickEntryMode.off) return;
    await NotificationService.initialize();
    if (!identical(controller, _controller)) return;
    final now = DateTime.now();
    final summary = _mode.value == QuickEntryMode.amounts
        ? DaySummary.publicEntries(controller.visibleEntries, now)
        : null;
    final title = summary == null ? '快捷记账' : '快捷记账 · ${summary.label}';
    final body = summary?.amounts ?? '点此记录一笔收支';
    final stamp = '$title|$body';
    if (!force && stamp == _last) return;
    _midnight?.cancel();
    if (summary != null) {
      // If Android suspends Dart, keep the date visible and refresh on resume.
      final tomorrow = DateTime(now.year, now.month, now.day + 1);
      _midnight = Timer(tomorrow.difference(now), () => unawaited(refresh()));
    }
    final android = AndroidNotificationDetails(
      _channel.id,
      _channel.name,
      channelDescription: _channel.description,
      importance: Importance.low,
      priority: Priority.low,
      icon: 'ic_notification',
      ongoing: true,
      autoCancel: false,
      silent: true,
      playSound: false,
      enableVibration: false,
      onlyAlertOnce: true,
      showWhen: false,
      channelShowBadge: false,
      visibility: summary == null
          ? NotificationVisibility.private
          : NotificationVisibility.secret,
      actions: const [
        AndroidNotificationAction(
          'quick_add',
          '记一笔',
          showsUserInterface: true,
          cancelNotification: false,
        ),
      ],
    );
    await _plugin.show(
      _id,
      title,
      body,
      NotificationDetails(android: android),
      payload: 'new_entry',
    );
    _last = stamp;
  }
}
