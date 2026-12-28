import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/features/settings/reminder_trace.dart';

void main() {
  testWidgets('提醒日志能读取、刷新和清空，不会调用通知调度接口', (tester) async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger = tester.binding.defaultBinaryMessenger;
    var lines = '16:30:00.100  每日 · 收到闹钟 · 未在前台';
    var enabled = true;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'oneEntryClearTrace') {
        enabled = false;
        lines = '';
        return null;
      }
      if (call.method == 'oneEntryTraceEnabled') return enabled;
      if (call.method == 'oneEntryStartTrace') {
        enabled = true;
        lines = '已开启';
        return null;
      }
      if (call.method == 'oneEntryReadTrace') return lines;
      throw UnsupportedError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: ReminderTracePage())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(lines), findsOneWidget);
    lines = '16:30:00.350  每日 · 通知提交已返回';
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text(lines), findsOneWidget);
    await tester.tap(find.text('停止并清空'));
    await tester.pumpAndSettle();
    expect(find.text('暂无记录'), findsOneWidget);
    expect(enabled, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('已开启'), findsOneWidget);
    expect(calls, [
      'oneEntryTraceEnabled',
      'oneEntryReadTrace',
      'oneEntryTraceEnabled',
      'oneEntryReadTrace',
      'oneEntryClearTrace',
      'oneEntryTraceEnabled',
      'oneEntryStartTrace',
      'oneEntryTraceEnabled',
      'oneEntryReadTrace',
    ]);
  });
}
