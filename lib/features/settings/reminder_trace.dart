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
  bool _enabled = false;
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

  Future<void> _load({bool clear = false, bool start = false}) async {
    final request = ++_request;
    try {
      if (clear) await _channel.invokeMethod<void>('oneEntryClearTrace');
      if (start) await _channel.invokeMethod<void>('oneEntryStartTrace');
      final enabled = await _channel.invokeMethod<bool>('oneEntryTraceEnabled');
      final text = enabled == true
          ? await _channel.invokeMethod<String>('oneEntryReadTrace')
          : '';
      if (!mounted || request != _request) return;
      setState(() {
        _enabled = enabled == true;
        _error = null;
        _lines = text ?? '';
      });
    } on Object {
      if (!mounted || request != _request) return;
      setState(() => _error = '无法读取记录，请确认使用的是一笔跨天测试版');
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
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('跨天记录 48 小时'),
            subtitle: const Text('关闭会清空。到期停止记录，下次访问时清除。'),
            value: _enabled,
            onChanged: (value) => _load(start: value, clear: !value),
          ),
          const Text('本机保留最近 64 条提醒、开关界面和系统状态记录，包含时间，不含账目。分享前请检查。'),
          const SizedBox(height: 8),
          const Text('恢复重排表示系统要求重新安排。启动后补发不能算作准时送达。最新记录在上。'),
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
                child: const Text('停止并清空'),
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
