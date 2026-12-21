import 'dart:async';
import 'dart:collection';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum DiagnosticEvent {
  load('读取账本'),
  loadBudgetMonth('读取预算'),
  runDataHealthCheck('数据检查'),
  replaceFromBackup('恢复数据'),
  importTonglv('导入记录'),
  addEntry('新增账单'),
  updateEntry('编辑账单'),
  deleteEntry('删除账单'),
  setAccountArchived('账户归档设置'),
  reorderAccounts('账户排序'),
  deleteAccount('删除账户'),
  setMemberArchived('成员归档设置'),
  reorderMembers('成员排序'),
  deleteMember('删除成员'),
  setMonthlyBudget('月预算'),
  setRecurringMonthlyBudget('重复预算'),
  setMemberBudget('成员预算'),
  settleMemberDebt('结算'),
  setWalletBalances('调整荷包'),
  setDailyReminder('保存提醒设置'),
  setCategoryBudget('分类预算'),
  addAccount('新增账户'),
  updateAccount('编辑账户'),
  addCategory('新增分类'),
  archiveCategory('归档分类'),
  updateCategory('编辑分类'),
  reorderCategories('分类排序'),
  archiveCategories('批量归档分类'),
  mergeCategories('合并分类'),
  batchUpdateEntries('批量编辑账单'),
  deleteEntries('批量删除账单'),
  addMember('新增成员'),
  updateMember('编辑成员'),
  addAllowance('新增划拨规则'),
  toggleAllowance('切换划拨规则'),
  deleteAllowance('删除划拨规则'),
  confirmAllowance('确认划拨'),
  saveRecurringRule('保存周期账单'),
  deleteRecurringRule('删除周期账单'),
  clearAllData('清空数据'),
  setPreference('保存偏好'),
  moveIncomeToCommon('调整收入归属'),
  exportBackup('生成备份'),
  dataRepairRecords('读取修复记录'),
  entryHistory('读取变更记录'),
  backup('导出流程'),
  restore('导入流程'),
  update('检查更新'),
  snapshot('创建快照'),
  snapshotList('读取快照列表'),
  snapshotRestore('还原快照'),
  snapshotDelete('删除快照'),
  sync('检查提醒计划'),
  test('提交测试通知'),
  alarm('已安排系统闹钟'),
  exact('已安排精确闹钟'),
  inexact('已安排普通闹钟'),
  speech('语音识别'),
  session('开启诊断'),
  resume('回到前台'),
  pause('进入后台'),
  framework('界面异常'),
  unhandled('异步异常');

  const DiagnosticEvent(this.label);
  final String label;
}

enum DiagnosticResult {
  observed('记录'),
  started('开始'),
  completed('返回'),
  timeout('超时'),
  format('格式错误'),
  argument('参数错误'),
  state('状态错误'),
  platform('平台错误'),
  failed('其他错误');

  const DiagnosticResult(this.label);
  final String label;

  bool get isError => switch (this) {
    DiagnosticResult.observed ||
    DiagnosticResult.started ||
    DiagnosticResult.completed => false,
    _ => true,
  };

  static DiagnosticResult classify(Object error) => switch (error) {
    TimeoutException() => timeout,
    FormatException() => format,
    ArgumentError() => argument,
    StateError() => state,
    PlatformException() => platform,
    _ => failed,
  };
}

// No free-form input, wall-clock timestamps, identifiers or serialized errors.
typedef _Row = ({int ms, DiagnosticEvent event, DiagnosticResult result});

class DiagnosticLog {
  DiagnosticLog._();

  static const limit = 120;
  static const lifetime = Duration(minutes: 30);
  static final _active = ValueNotifier(false);
  static ValueListenable<bool> get active => _active;
  static final _rows = Queue<_Row>();
  static Stopwatch? _clock;
  static Timer? _expiry;

  static bool get enabled {
    final clock = _clock;
    return clock != null && clock.elapsed < lifetime;
  }

  static void start() {
    if (enabled) return;
    clear();
    _clock = Stopwatch()..start();
    _expiry = Timer(lifetime, clear);
    record(DiagnosticEvent.session);
    _active.value = true;
  }

  static void clear() {
    _expiry?.cancel();
    _expiry = null;
    _clock = null;
    _rows.clear();
    _active.value = false;
  }

  static void record(
    DiagnosticEvent event, [
    DiagnosticResult result = DiagnosticResult.observed,
  ]) {
    if (!enabled) return;
    if (_rows.length == limit) _rows.removeFirst();
    _rows.add((ms: _clock!.elapsedMilliseconds, event: event, result: result));
  }

  static Future<T> run<T>(DiagnosticEvent event, Future<T> Function() work) {
    if (!enabled) return work();
    return _run(event, work, _clock!);
  }

  static Future<T> _run<T>(
    DiagnosticEvent event,
    Future<T> Function() work,
    Stopwatch session,
  ) async {
    record(event, DiagnosticResult.started);
    try {
      final result = await work();
      if (identical(session, _clock)) {
        record(event, DiagnosticResult.completed);
      }
      return result;
    } catch (error) {
      if (identical(session, _clock)) {
        record(event, DiagnosticResult.classify(error));
      }
      rethrow;
    }
  }

  static String preview({bool errorsOnly = false, int? build}) {
    if (!enabled) return '';
    final lines = <String>[
      for (final row in _rows)
        if (!errorsOnly || row.result.isError)
          '+${row.ms}ms  ${row.event.label} · ${row.result.label}',
    ];
    if (lines.isEmpty) return '';
    final version = build == null ? '' : ' · Build $build';
    return ['一笔诊断$version', ...lines].join('\n');
  }

  // Preserve existing handlers and their disposition of each error.
  static void installErrorHooks() {
    final flutter = FlutterError.onError;
    FlutterError.onError = (details) {
      if (enabled) {
        record(
          DiagnosticEvent.framework,
          DiagnosticResult.classify(details.exception),
        );
      }
      flutter?.call(details);
    };
    final dispatcher = PlatformDispatcher.instance;
    final previous = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      if (enabled) {
        record(DiagnosticEvent.unhandled, DiagnosticResult.classify(error));
      }
      return previous?.call(error, stack) ?? false;
    };
  }
}
