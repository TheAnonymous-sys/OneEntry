import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ReminderTracePage extends StatefulWidget {
  const ReminderTracePage({super.key});

  @override
  State<ReminderTracePage> createState() => _ReminderTracePageState();
}

class _ReminderTracePageState extends State<ReminderTracePage>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  String _lines = '';
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load({bool clear = false}) async {
    final request = ++_request;
    try {
      if (clear) await _channel.invokeMethod<void>('oneEntryClearTrace');
      final text = await _channel.invokeMethod<String>('oneEntryReadTrace');
      if (!mounted || request != _request) return;
      setState(() {
        _error = null;
        _lines = text ?? '';
      });
    } on Object {
      if (!mounted || request != _request) return;
      setState(() => _error = '无法读取记录，请确认使用的是一笔日志测试版');
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _lines));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制提醒日志')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('提醒日志'),
      actions: [
        IconButton(
          tooltip: '刷新',
          onPressed: () => _load(),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('最新记录在上。本机保留最近 64 条，不记录账目内容。'),
          const SizedBox(height: 8),
          const Text('收到闹钟表示应用接到回调。提交返回后，仍需查看手机是否显示通知。'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            children: [
              FilledButton(
                onPressed: _lines.isEmpty || _error != null ? null : _copy,
                child: const Text('复制日志'),
              ),
              TextButton(
                onPressed: () => _load(clear: true),
                child: const Text('清空记录'),
              ),
            ],
          ),
          const Divider(height: 32),
          SelectableText(
            _error ?? (_lines.isEmpty ? '暂无记录' : _lines),
            style: const TextStyle(height: 1.65),
          ),
        ],
      ),
    ),
  );
}
