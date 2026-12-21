import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/features/settings/diagnostics_page.dart';
import 'package:yibi/services/diagnostic_log.dart';

void main() {
  tearDown(DiagnosticLog.clear);

  test('off by default, clearing stops recording', () {
    expect(DiagnosticLog.enabled, isFalse);
    DiagnosticLog.record(DiagnosticEvent.resume);
    DiagnosticLog.start();
    expect(DiagnosticLog.preview(), isNot(contains('回到前台')));
    DiagnosticLog.clear();
    DiagnosticLog.record(DiagnosticEvent.addEntry);
    expect(DiagnosticLog.preview(), isEmpty);
  });

  test('never log results, error details, arguments, or paths', () async {
    DiagnosticLog.start();
    const secret = '青苹果 /data/private.json 123.45';
    final result = await DiagnosticLog.run(
      DiagnosticEvent.load,
      () async => secret,
    );
    expect(result, secret);
    final error = PlatformException(
      code: secret,
      message: secret,
      details: secret,
    );
    await expectLater(
      DiagnosticLog.run<void>(DiagnosticEvent.backup, () async => throw error),
      throwsA(same(error)),
    );
    final all = DiagnosticLog.preview();
    expect(all, contains('读取账本'));
    expect(all, isNot(contains(secret)));
    final errors = DiagnosticLog.preview(errorsOnly: true);
    expect(errors, contains('导出流程 · 平台错误'));
    expect(errors, isNot(contains('读取账本')));
    expect(errors, isNot(contains(secret)));
  });

  test(
    'bound the buffer and discard late results from other sessions',
    () async {
      DiagnosticLog.start();
      final pending = Completer<int>();
      final task = DiagnosticLog.run(
        DiagnosticEvent.addEntry,
        () => pending.future,
      );
      DiagnosticLog.clear();
      DiagnosticLog.start();
      pending.complete(42);
      expect(await task, 42);
      expect(DiagnosticLog.preview(), isNot(contains('新增账单')));
      for (var i = 0; i < 140; i++) {
        DiagnosticLog.record(DiagnosticEvent.resume);
      }
      expect(DiagnosticLog.preview().split('\n'), hasLength(121));
      expect(DiagnosticLog.preview(), isNot(contains('开启诊断')));
    },
  );

  testWidgets('copy only the visible snapshot and expire it', (tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(const MaterialApp(home: DiagnosticsPage()));
    await tester.tap(find.text('开启 30 分钟诊断'));
    await tester.pumpAndSettle();
    final seen = DiagnosticLog.preview();
    expect(find.text(seen), findsOneWidget);
    DiagnosticLog.record(DiagnosticEvent.addEntry);
    expect(copied, isNull);
    await tester.ensureVisible(find.text('复制当前预览'));
    await tester.tap(find.text('复制当前预览'));
    await tester.pump();
    expect(copied, seen);
    await tester.pump(DiagnosticLog.lifetime);
    await tester.pumpAndSettle();
    expect(DiagnosticLog.enabled, isFalse);
    expect(find.text(seen), findsNothing);
    expect(find.text('开启 30 分钟诊断'), findsOneWidget);
  });
}
