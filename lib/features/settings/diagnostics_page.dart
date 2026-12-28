import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/diagnostic_log.dart';
import 'reminder_trace.dart';

class DiagnosticsPage extends StatelessWidget {
  const DiagnosticsPage({super.key, this.buildNumber});
  final int? buildNumber;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('诊断日志')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('操作记录', style: TextStyle(fontWeight: FontWeight.bold)),
            const Text(
              '遇到问题时开启，返回应用复现问题，再来这里预览。'
              '仅记录操作类型、相对时间和结果类别，不记录金额、姓名、备注、语音、文件路径或报错原文。',
            ),
            const SizedBox(height: 12),
            const Text(
              '仅在内存保留最近 120 条，不写入备份，不自动上传。'
              '开启 30 分钟后或应用进程结束时清空。操作顺序也可能涉及隐私，分享前请检查。',
            ),
            const SizedBox(height: 16),
            ValueListenableBuilder<bool>(
              valueListenable: DiagnosticLog.active,
              builder: (context, active, _) => active
                  ? _Preview(buildNumber: buildNumber)
                  : FilledButton(
                      onPressed: DiagnosticLog.start,
                      child: const Text('开启 30 分钟诊断'),
                    ),
            ),
            if (const bool.fromEnvironment('ONEENTRY_TRACE')) ...[
              const Divider(height: 32),
              const ReminderTracePage(),
            ],
          ],
        ),
      ),
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview({this.buildNumber});
  final int? buildNumber;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  bool _errorsOnly = false;
  late String _preview;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _preview = DiagnosticLog.preview(
      errorsOnly: _errorsOnly,
      build: widget.buildNumber,
    );
  }

  Future<void> _copy() async {
    if (!DiagnosticLog.enabled || _preview.isEmpty) return;
    var message = '已复制预览内容';
    try {
      // Never re-query here. New events have not been reviewed.
      await Clipboard.setData(ClipboardData(text: _preview));
    } catch (_) {
      message = '无法复制，请检查剪贴板设置';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton(
          onPressed: DiagnosticLog.clear,
          child: const Text('停止并清空日志'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('只看错误'),
          value: _errorsOnly,
          onChanged: (value) => setState(() {
            _errorsOnly = value;
            _refresh();
          }),
        ),
        const Text('复制后内容将进入系统剪贴板，清空日志不会删除已复制的内容。'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          children: [
            FilledButton(
              onPressed: _preview.isEmpty ? null : _copy,
              child: const Text('复制当前预览'),
            ),
            TextButton(
              onPressed: () => setState(_refresh),
              child: const Text('刷新预览'),
            ),
          ],
        ),
        const Divider(),
        const Text('“返回”仅表示操作已返回，不能证明通知已送达。'),
        const SizedBox(height: 8),
        Text(_preview.isEmpty ? '暂无符合条件的日志' : _preview),
      ],
    );
  }
}
