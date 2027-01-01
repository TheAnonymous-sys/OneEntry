import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diagnostics_page.dart';
import 'repair_details.dart';
import 'balance_review_page.dart';

import '../../data/ledger_controller.dart';
import '../../data/ledger_repository.dart';
import '../../theme/app_theme.dart';
import '../categories/categories_page.dart';
import '../entry/wallet_review_page.dart';
import '../recurring/recurring_rules_page.dart';
import '../../services/backup_service.dart';
import '../../services/diagnostic_log.dart';
import '../../services/launcher_icon_service.dart';
import '../../services/notification_service.dart';
import '../../services/quick_entry_bar.dart';
import '../../services/snapshot_service.dart';
import '../../services/update_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({required this.controller, super.key});

  final LedgerController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _DataHealthPage extends StatefulWidget {
  const _DataHealthPage({required this.controller});
  final LedgerController controller;

  @override
  State<_DataHealthPage> createState() => _DataHealthPageState();
}

class _DataHealthPageState extends State<_DataHealthPage> {
  List<DataRepairRecord> _records = const <DataRepairRecord>[];
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<DataRepairRecord> records = await widget.controller
        .dataRepairRecords();
    if (mounted) setState(() => _records = records);
  }

  Future<void> _run() async {
    setState(() => _running = true);
    try {
      final DataHealthReport report = await widget.controller
          .runDataHealthCheck();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('检查完成：修复 ${report.fixed} 项，需核对 ${report.warnings} 项'),
        ),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('检查失败，未修改账本：$error')));
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('数据检查与修复')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      children: <Widget>[
        ListTile(
          leading: const Icon(Icons.account_balance_outlined),
          title: const Text('导入账户对账'),
          subtitle: const Text('核实余额、建立或撤销对账基准'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _running
              ? null
              : () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          BalanceReviewPage(controller: widget.controller),
                    ),
                  );
                  if (mounted) await _load();
                },
        ),
        ListTile(
          leading: const Icon(Icons.account_balance_wallet_outlined),
          title: const Text('核对入账荷包'),
          subtitle: const Text('查看存入成员荷包的收入和相关支出'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _running
              ? null
              : () => WalletReviewPage.open(context, widget.controller),
        ),
        FilledButton.icon(
          onPressed: _running ? null : _run,
          icon: _running
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.health_and_safety_outlined),
          label: Text(_running ? '正在检查…' : '立即检查'),
        ),
        const SizedBox(height: 12),
        const Text('检查只使用本机账本，不会向银行查询余额。能确定的错误会自动修复，建议先备份。'),
        ExpansionTile(
          title: const Text('检查哪些内容？'),
          children: const [
            ListTile(
              title: Text('账户与流水'),
              subtitle: Text(
                '按期初余额、收支、转账及余额调整推算余额。检查付款明细是否完整、合计是否一致。已校准的账户按基准和流水净变化核对。涉及导入历史或不符合账户约束时保留原余额。',
              ),
            ),
            ListTile(
              title: Text('成员与荷包'),
              subtitle: Text('核对账户总额与公共资金、成员荷包之和，检查历史删除记录。归档成员的剩余荷包会转回公共资金。'),
            ),
            ListTile(
              title: Text('预算与数据关联'),
              subtitle: Text('比较分类预算与月总额，检查孤立记录和转账角色。转账中不适用的成员角色会被清理。'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text('最近一次检查', style: TextStyle(fontWeight: FontWeight.bold)),
        if (!_records.any((r) => r.latest))
          const ListTile(
            title: Text('暂无本次记录'),
            subtitle: Text('点击「立即检查」可重新核对当前账本。'),
          ),
        ..._records.where((r) => r.latest).map(_recordTile),
        if (_records.any((r) => !r.latest))
          ExpansionTile(
            title: const Text('历史记录'),
            subtitle: const Text('仅供回顾，重复项只保留最近一次'),
            children: _records
                .where((r) => !r.latest)
                .map(_recordTile)
                .toList(),
          ),
      ],
    ),
  );
  Widget _recordTile(DataRepairRecord r) {
    final fixed = r.severity == 'fixed';
    return Card(
      child: ListTile(
        leading: Icon(
          fixed ? Icons.check_circle_outline : Icons.info_outline,
          color: fixed ? Theme.of(context).colorScheme.primary : Colors.orange,
        ),
        title: Text(repairTitle(r, widget.controller)),
        subtitle: Text(
          '${fixed ? '已自动修复' : '需核对'} · ${r.createdAt.toLocal().toString().substring(0, 16)}',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _running
            ? null
            : () async {
                await showRepairDetails(context, widget.controller, r);
                if (mounted) await _load();
              },
      ),
    );
  }
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  bool? _exactAlarmAllowed;
  List<LedgerSnapshotInfo>? _snapshots;
  DailyReminderStatus? _dailyReminderStatus;
  String _launcherIconMode = 'theme';
  AppVersionInfo? _appVersion;
  bool _checkingUpdate = false;
  String _updateStatus = '手动检查 GitHub Releases；不会后台联网';
  bool _smartRecall = true;
  Future<void> _loadRecall() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted)
      setState(() => _smartRecall = prefs.getBool('smart_recall') ?? true);
  }

  String _databasePath = '正在读取…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.changes.addListener(_refreshReminderStatus);
    _refreshExactAlarmAccess();
    _refreshSnapshots();
    _refreshReminderStatus();
    _refreshLauncherIconMode();
    _loadAppVersion();
    _loadDatabasePath();
    _loadRecall();
  }

  @override
  void dispose() {
    NotificationService.changes.removeListener(_refreshReminderStatus);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _refreshExactAlarmAccess();
    _refreshReminderStatus();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (BuildContext context, Widget? child) => Scaffold(
      body: CustomScrollView(
        slivers: <Widget>[
          const SliverAppBar(title: Text('设置'), pinned: true, floating: false),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
            sliver: SliverList.list(
              children: <Widget>[
                _Section(
                  title: '记账方式',
                  children: <Widget>[
                    SwitchListTile(
                      title: const Text('智能记忆'),
                      subtitle: const Text('新账备注相同时，推荐上次的分类、金额和账户。仅使用本机可见账目。'),
                      value: _smartRecall,
                      onChanged: (enabled) async {
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setBool('smart_recall', enabled);
                        if (mounted) setState(() => _smartRecall = enabled);
                      },
                    ),
                    ListTile(
                      title: const Text('多人金额分配'),
                      subtitle: const Text('新账默认使用，编辑时沿用原分配方式'),
                      trailing: Text(
                        widget.controller.splitMode == 'custom'
                            ? '自由填写  ›'
                            : 'AA 均摊  ›',
                      ),
                      onTap: _pickSplitMode,
                    ),
                    ListTile(
                      title: const Text('标签管理'),
                      subtitle: const Text('批量合并、移除和调整显示顺序'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              CategoriesPage(controller: widget.controller),
                        ),
                      ),
                    ),
                    ListTile(
                      title: const Text('周期账目管理'),
                      subtitle: const Text('管理重复收支与定期荷包分配'),
                      trailing: Text(
                        '${widget.controller.recurringRules.length + widget.controller.walletAllowances.length} 笔  ›',
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              RecurringRulesPage(controller: widget.controller),
                        ),
                      ),
                    ),
                    ValueListenableBuilder<QuickEntryMode>(
                      valueListenable: QuickEntryBar.instance.mode,
                      builder: (context, mode, child) => ListTile(
                        title: const Text('常驻快捷记账'),
                        subtitle: Text(switch (mode) {
                          QuickEntryMode.off => '已关闭 · 从通知栏快速记一笔',
                          QuickEntryMode.shortcut => '仅显示记账入口',
                          QuickEntryMode.amounts => '显示记账入口和当日公开收支',
                        }),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _pickQuickEntry(mode),
                      ),
                    ),
                  ],
                ),
                _Section(
                  title: '提醒',
                  children: <Widget>[
                    SwitchListTile(
                      title: const Text('每日记账提醒'),
                      subtitle: Text(_dailyReminderSubtitle()),
                      value: widget.controller.dailyReminderEnabled,
                      onChanged: _toggleDailyReminder,
                    ),
                    ListTile(
                      title: const Text('提醒时间'),
                      trailing: Text('$_reminderTime  ›'),
                      onTap: _timeOptions,
                    ),
                    if (_missing.isNotEmpty)
                      ListTile(
                        title: const Text('提醒所需权限'),
                        subtitle: Text('待开启：${_missing.join('、')}。不需要提醒可不授权。'),
                        trailing: const Icon(Icons.open_in_new),
                        onTap: _showReminderGuide,
                      ),
                  ],
                ),
                _Section(
                  title: '显示与语言',
                  children: <Widget>[
                    ListTile(
                      title: const Text('主题'),
                      trailing: Text('${_themeName()}  ›'),
                      onTap: _pickTheme,
                    ),
                    ListTile(
                      title: const Text('主题色'),
                      subtitle: const Text('按钮、选中态与重点信息'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: AppTheme.accentFor(
                                widget.controller.themeColor,
                              ).primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${AppTheme.accentFor(widget.controller.themeColor).label}  ›',
                          ),
                        ],
                      ),
                      onTap: _pickThemeColor,
                    ),
                    ListTile(
                      title: const Text('桌面图标'),
                      subtitle: const Text('可固定配色或跟随界面主题'),
                      trailing: Text('${_launcherIconModeName()}  ›'),
                      onTap: _pickLauncherIcon,
                    ),
                    const ListTile(title: Text('语言'), trailing: Text('简体中文')),
                  ],
                ),
                _Section(
                  title: '无障碍',
                  children: <Widget>[
                    ListTile(
                      title: const Text('文字大小'),
                      subtitle: const Text('调整正文与操作文字'),
                      trailing: Text('${_textScaleName()}  ›'),
                      onTap: _pickTextScale,
                    ),
                    SwitchListTile(
                      title: const Text('增强颜色对比'),
                      value: widget.controller.highContrast,
                      onChanged: (bool value) => widget.controller
                          .setPreference('high_contrast', value ? '1' : '0'),
                    ),
                    ListTile(
                      title: const Text('色觉模式'),
                      subtitle: const Text('调整收入与支出的语义配色'),
                      trailing: Text('${_colorVisionModeName()}  ›'),
                      onTap: _pickColorVisionMode,
                    ),
                  ],
                ),
                _Section(
                  title: '备份与恢复',
                  children: <Widget>[
                    ListTile(
                      title: const Text('账目回收站'),
                      subtitle: const Text('找回误删的账目或彻底删除'),
                      trailing: const Icon(Icons.delete_outline),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _TrashPage(widget.controller),
                        ),
                      ),
                    ),
                    ListTile(
                      title: const Text('数据快照'),
                      subtitle: Text(_snapshotSummary()),
                      trailing: const Icon(Icons.history_outlined),
                      onTap: _showSnapshots,
                    ),
                    ExpansionTile(
                      title: const Text('数据保存位置'),
                      children: [
                        ListTile(
                          title: SelectableText(
                            _databasePath,
                            style: const TextStyle(fontFamily: 'monospace'),
                          ),
                          trailing: IconButton(
                            tooltip: '复制路径',
                            icon: const Icon(Icons.copy_outlined),
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: _databasePath),
                              );
                              if (mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('路径已复制')),
                                );
                            },
                          ),
                        ),
                      ],
                    ),
                    ListTile(
                      title: const Text('数据导出'),
                      subtitle: Text(_backupSummary()),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _showExport,
                    ),
                    ListTile(
                      title: const Text('数据导入'),
                      subtitle: const Text('从系统文件选择器恢复'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _importBackup,
                    ),
                  ],
                ),
                _Section(
                  title: '检查与诊断',
                  children: <Widget>[
                    ListTile(
                      title: const Text('数据检查与修复'),
                      subtitle: const Text('检查资金、流水、角色和外键一致性'),
                      trailing: const Icon(Icons.health_and_safety_outlined),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              _DataHealthPage(controller: widget.controller),
                        ),
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: DiagnosticLog.active,
                      builder: (context, active, _) => ListTile(
                        leading: const Icon(Icons.bug_report_outlined),
                        title: const Text('诊断日志'),
                        subtitle: Text(
                          active ? '正在记录操作 · 查看或清除' : '操作与提醒记录 · 仅保存在本机',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DiagnosticsPage(
                              buildNumber: _appVersion?.build,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                _Section(
                  title: '重置',
                  children: <Widget>[
                    ListTile(
                      title: const Text(
                        '清除全部数据',
                        style: TextStyle(color: AppTheme.expense),
                      ),
                      subtitle: const Text('删除全部本地记账数据'),
                      trailing: const Icon(
                        Icons.chevron_right,
                        color: AppTheme.expense,
                      ),
                      onTap: _clearAllData,
                    ),
                  ],
                ),
                _Section(
                  title: '关于与更新',
                  children: <Widget>[
                    ListTile(
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          'assets/branding/oneentry_icon.png',
                          width: 42,
                          height: 42,
                          fit: BoxFit.cover,
                        ),
                      ),
                      title: const Text(
                        '一笔 OneEntry',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        _appVersion == null
                            ? '正在读取版本…'
                            : '版本 ${_appVersion!.label}',
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.forum_outlined),
                      title: const Text('一笔反馈交流群'),
                      subtitle: const Text('QQ群：1049149714'),
                      trailing: IconButton(
                        tooltip: '复制群号',
                        icon: const Icon(Icons.copy_outlined),
                        onPressed: _copyFeedbackGroup,
                      ),
                      onTap: _copyFeedbackGroup,
                    ),
                    ListTile(
                      title: const Text('检查更新'),
                      subtitle: Text(_updateStatus),
                      trailing: _checkingUpdate
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right),
                      onTap: _checkingUpdate ? null : _checkForUpdates,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  String _themeName() => switch (widget.controller.themeMode) {
    'light' => '日间',
    'dark' => '夜间',
    _ => '跟随系统',
  };

  Future<void> _loadAppVersion() async {
    final AppVersionInfo? version = await AppInfoService.currentVersion();
    if (!mounted) return;
    setState(() => _appVersion = version);
  }

  Future<void> _copyFeedbackGroup() async {
    await Clipboard.setData(const ClipboardData(text: '1049149714'));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('QQ群号已复制')));
  }

  Future<void> _loadDatabasePath() async {
    try {
      final String path = await widget.controller.databasePath();
      if (mounted) setState(() => _databasePath = path);
    } on Object {
      if (mounted) setState(() => _databasePath = '无法读取数据库路径');
    }
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    setState(() {
      _checkingUpdate = true;
      _updateStatus = '正在连接 GitHub…';
    });
    final AppVersionInfo? current =
        _appVersion ?? await AppInfoService.currentVersion();
    try {
      final GitHubReleaseInfo latest = await DiagnosticLog.run(
        DiagnosticEvent.update,
        () => UpdateService.fetchLatest(),
      );
      if (!mounted) return;
      final bool? newer = current == null
          ? null
          : UpdateService.isNewer(latest: latest, current: current);
      setState(() {
        _appVersion = current;
        _updateStatus = newer == false
            ? '当前已是最新版本'
            : newer == true
            ? '发现新版本 ${latest.label}'
            : '最新发布 ${latest.label}';
      });
      if (newer == false) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('当前已是最新版本')));
        return;
      }
      await _showUpdateDialog(current: current, latest: latest);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _updateStatus = '检查失败，请稍后重试');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('检查更新失败：$error'),
          action: SnackBarAction(
            label: '打开发布页',
            onPressed: () => _openRelease(UpdateService.releasesUrl),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _showUpdateDialog({
    required AppVersionInfo? current,
    required GitHubReleaseInfo latest,
  }) async {
    final String notes = _releaseNotes(latest.notes);
    final abi = latest.preferredAbi(current?.abis ?? const []);
    final download = latest.downloads[abi];
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(current == null ? '最新发布' : '发现新版本'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('当前版本：${current?.label ?? '无法读取'}'),
              const SizedBox(height: 6),
              Text('最新版本：${latest.label}'),
              if (download != null) Text('安装包：$abi'),
              if (notes.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                const Text(
                  '发布说明',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(notes),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('稍后再说'),
          ),
          if (download != null)
            TextButton(
              onPressed: () => _openRelease(latest.releaseUrl),
              child: const Text('发布页'),
            ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              if (download != null &&
                  await AppInfoService.openReleaseUrl(download)) {
                return;
              }
              if (mounted) await _openRelease(latest.releaseUrl);
            },
            child: Text(download == null ? '打开发布页' : '下载 APK'),
          ),
        ],
      ),
    );
  }

  String _releaseNotes(String? value) {
    if (value == null) return '';
    final String filtered = value
        .split('\n')
        .where(
          (String line) => !RegExp(
            r'^\s*(?:version|build)\s*[:：#]',
            caseSensitive: false,
          ).hasMatch(line),
        )
        .join('\n')
        .trim();
    return filtered.length <= 600 ? filtered : '${filtered.substring(0, 600)}…';
  }

  Future<void> _openRelease(String url) async {
    final bool opened = await AppInfoService.openReleaseUrl(url);
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开 GitHub 发布页')));
    }
  }

  String _textScaleName() {
    if (widget.controller.textScale >= 1.3) return '特大';
    if (widget.controller.textScale >= 1.15) return '较大';
    return '标准';
  }

  String _colorVisionModeName() => switch (widget.controller.colorVisionMode) {
    'protan' => '红色觉异常',
    'deutan' => '绿色觉异常',
    'tritan' => '蓝黄色觉异常',
    'mono' => '全色盲',
    _ => '标准',
  };

  String _snapshotSummary() {
    final List<LedgerSnapshotInfo>? snapshots = _snapshots;
    if (snapshots == null) return '正在读取…';
    if (snapshots.isEmpty) return '暂无快照';
    return '最近 ${_formatSnapshotTime(snapshots.first.createdAt)}（共 ${snapshots.length} 份）';
  }

  String _backupSummary() {
    final DateTime? lastBackup = widget.controller.lastBackupAt;
    if (lastBackup == null) return '尚未导出外部备份（JSON / ZIP / XLSX）';
    final int days = DateTime.now().difference(lastBackup).inDays;
    final String time = _formatSnapshotTime(lastBackup);
    return days >= 30 ? '上次 $time（建议重新备份）' : '上次外部备份 $time';
  }

  String _dailyReminderSubtitle() {
    if (!widget.controller.dailyReminderEnabled) {
      return '每天在设定时间提醒记账';
    }
    final DailyReminderStatus? status = _dailyReminderStatus;
    if (status == null) return '正在读取提醒状态…';
    final mode = switch (status.dailyMode) {
      'clock' => '系统闹钟',
      'true' => '精确闹钟',
      'false' => '普通闹钟',
      _ => '模式未知',
    };
    return <String>[
      if (status.enabled == false) '系统通知或记账提醒渠道已关闭',
      if (status.error != null) status.error!,
      if (status.nextAt != null && status.count == 1)
        '每天重复 · $mode · 下次计划 ${_formatSnapshotTime(status.nextAt!)}'
      else if (status.error == null)
        '未找到计划，点「提醒时间」重新安排',
    ].join('；');
  }

  Future<void> _pickQuickEntry(QuickEntryMode current) async {
    final selected = await showModalBottomSheet<QuickEntryMode>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  '常驻快捷记账',
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
                subtitle: const Text('点击通知即可记账。清除通知或重启手机后，打开一笔可恢复。'),
              ),
              for (final item in const [
                (QuickEntryMode.shortcut, '仅显示记账入口', '不在通知中显示金额'),
                (
                  QuickEntryMode.amounts,
                  '显示入口和当日收支',
                  '解锁后可见，仅汇总所有人可见的收支，不含转账和余额调整',
                ),
                (QuickEntryMode.off, '关闭', '保留每日提醒与周期账目通知'),
              ])
                ListTile(
                  title: Text(item.$2),
                  subtitle: Text(item.$3),
                  trailing: item.$1 == current
                      ? Icon(
                          Icons.check,
                          color: Theme.of(sheet).colorScheme.primary,
                        )
                      : null,
                  onTap: () => Navigator.pop(sheet, item.$1),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null) return;
    final ok = await QuickEntryBar.instance.select(selected);
    if (!mounted) return;
    final message = !ok
        ? '设置未完成，请检查系统通知和「快捷记账」渠道'
        : switch (selected) {
            QuickEntryMode.off => '已关闭常驻快捷记账',
            QuickEntryMode.shortcut => '已开启，通知中不显示金额',
            QuickEntryMode.amounts => '已开启，通知中会显示当日公开收支',
          };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleAlarmClock(bool enabled) async {
    if (enabled && _exactAlarmAllowed != true) {
      await _requestExactAlarmPermission();
      if (!mounted || _exactAlarmAllowed != true) return;
    }
    try {
      await NotificationService.setAlarmClock(enabled);
      if (mounted) await _refreshReminderStatus();
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法切换系统闹钟模式，请检查权限')));
    }
  }

  Future<void> _refreshSnapshots() async {
    try {
      final List<LedgerSnapshotInfo> snapshots = await DiagnosticLog.run(
        DiagnosticEvent.snapshotList,
        () => SnapshotService.list(),
      );
      if (mounted) setState(() => _snapshots = snapshots);
    } on Object {
      if (mounted) setState(() => _snapshots = <LedgerSnapshotInfo>[]);
    }
  }

  int _statusRequest = 0;
  Future<void> _refreshReminderStatus() async {
    final request = ++_statusRequest;
    try {
      final DailyReminderStatus status =
          await NotificationService.dailyReminderStatus();
      if (mounted && request == _statusRequest)
        setState(() => _dailyReminderStatus = status);
    } on Object {
      if (mounted && request == _statusRequest) {
        setState(
          () => _dailyReminderStatus = const DailyReminderStatus(
            error: '无法读取提醒状态',
          ),
        );
      }
    }
  }

  String _formatSnapshotTime(DateTime value) {
    final DateTime local = value.toLocal();
    return '${local.month}月${local.day}日 ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  String _formatSnapshotSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Future<void> _refreshExactAlarmAccess() async {
    bool? exactAlarm;
    try {
      exactAlarm = await NotificationService.canScheduleExactAlarms();
    } on Object {
      exactAlarm = null;
    }
    if (!mounted) return;
    setState(() => _exactAlarmAllowed = exactAlarm);
  }

  Future<void> _toggleDailyReminder(bool enabled) async {
    if (enabled && !await NotificationService.requestPermission()) {
      if (mounted) _showNotificationSettingsMessage();
      await _refreshExactAlarmAccess();
      await _refreshReminderStatus();
      return;
    }
    await _applyDailyReminder(enabled: enabled);
    await _refreshExactAlarmAccess();
    await _refreshReminderStatus();
  }

  List<String> get _missing => [
    if (_dailyReminderStatus?.enabled == false) '通知',
    if (_exactAlarmAllowed == false) '闹钟与提醒',
    if (_dailyReminderStatus?.restricted == true) '后台运行',
  ];

  Future<void> _showReminderGuide() async {
    try {
      if (_dailyReminderStatus?.enabled == false) {
        await NotificationService.openSettings();
      } else if (_exactAlarmAllowed == false) {
        await _requestExactAlarmPermission();
      } else if (_dailyReminderStatus?.restricted == true) {
        await NotificationService.openAppDetails();
      }
    } on Object {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请在手机设置中打开一笔的应用信息')));
    }
  }

  String get _reminderTime {
    final c = widget.controller;
    return '${c.dailyReminderHour.toString().padLeft(2, '0')}:${c.dailyReminderMinute.toString().padLeft(2, '0')}';
  }

  Future<void> _timeOptions() async {
    final status = _dailyReminderStatus;
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('选择时间'),
                trailing: Text('$_reminderTime  ›'),
                onTap: () => Navigator.pop(sheet, 'time'),
              ),
              if (status != null && _exactAlarmAllowed == true)
                SwitchListTile(
                  title: const Text('使用系统闹钟'),
                  subtitle: const Text('手机可能将记账提醒显示为下一次闹钟。'),
                  value: status.useAlarmClock,
                  onChanged: (v) =>
                      Navigator.pop(sheet, v ? 'clock' : 'ordinary'),
                ),
              if (widget.controller.dailyReminderEnabled &&
                  (status?.error != null || status?.count == 0))
                ListTile(
                  title: const Text('重新安排提醒'),
                  onTap: () => Navigator.pop(sheet, 'retry'),
                ),
              if (status?.manualBackground == true)
                ListTile(
                  title: const Text('后台运行设置'),
                  subtitle: const Text('若提醒延迟，可核对自启动和后台耗电。'),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => Navigator.pop(sheet, 'background'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'time':
        await _pickReminderTime();
      case 'clock':
      case 'ordinary':
        await _toggleAlarmClock(choice == 'clock');
      case 'retry':
        await NotificationService.scheduleRecurringCheck(refresh: true);
      case 'background':
        try {
          await NotificationService.openAppDetails();
        } on Object {
          if (mounted)
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('请在手机设置中打开一笔的应用信息')));
        }
    }
  }

  Future<void> _applyDailyReminder({
    required bool enabled,
    int? hour,
    int? minute,
  }) async {
    final int nextHour = hour ?? widget.controller.dailyReminderHour;
    final int nextMinute = minute ?? widget.controller.dailyReminderMinute;
    await widget.controller.setDailyReminder(
      enabled: enabled,
      hour: nextHour,
      minute: nextMinute,
    );
    await _refreshReminderStatus();
  }

  Future<void> _pickReminderTime() async {
    final TimeOfDay? selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: widget.controller.dailyReminderHour,
        minute: widget.controller.dailyReminderMinute,
      ),
    );
    if (selected == null) return;
    await _applyDailyReminder(
      enabled: widget.controller.dailyReminderEnabled,
      hour: selected.hour,
      minute: selected.minute,
    );
    await _refreshExactAlarmAccess();
  }

  Future<void> _requestExactAlarmPermission() async {
    try {
      await NotificationService.openExactAlarmSettings();
      await NotificationService.scheduleRecurringCheck(refresh: true);
      await _refreshExactAlarmAccess();
    } on Object {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法打开闹钟设置，请在系统设置中检查')));
    }
  }

  void _showNotificationSettingsMessage() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('通知权限或「记账提醒」通知渠道已关闭'),
        action: SnackBarAction(
          label: '打开设置',
          onPressed: NotificationService.openSettings,
        ),
      ),
    );
  }

  Future<void> _pickSplitMode() async {
    final String? value = await _simpleChoice(
      '多人金额分配',
      const <MapEntry<String, String>>[
        MapEntry('equal', 'AA 均摊'),
        MapEntry('custom', '自由填写金额'),
      ],
    );
    if (value != null) {
      await widget.controller.setPreference('split_mode', value);
    }
  }

  Future<void> _pickTheme() async {
    final String? value = await _simpleChoice(
      '主题',
      const <MapEntry<String, String>>[
        MapEntry('system', '跟随系统'),
        MapEntry('light', '日间'),
        MapEntry('dark', '夜间'),
      ],
    );
    if (value != null)
      await widget.controller.setPreference('theme_mode', value);
  }

  Future<void> _pickThemeColor() async {
    final String originalKey = widget.controller.themeColor;
    String selectedKey = originalKey;
    final String? next = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) {
          final AppAccent preview = AppTheme.accentFor(selectedKey);
          return FractionallySizedBox(
            heightFactor: .82,
            child: Column(
              children: <Widget>[
                SizedBox(
                  height: 52,
                  child: Row(
                    children: <Widget>[
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('取消'),
                      ),
                      const Expanded(
                        child: Text(
                          '选择主题色',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, selectedKey),
                        child: const Text('确定'),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '更换主题色后应用会退出，请重新打开。',
                      style: TextStyle(fontSize: 12, color: Color(0xFF8A9099)),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 12),
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
                        child: Container(
                          height: 82,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: <Color>[
                                preview.primary,
                                preview.secondary,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          alignment: Alignment.center,
                          child: const Text(
                            '不同的主体，各自留下清楚的一笔',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      ...AppTheme.accents.map(
                        (AppAccent accent) => ListTile(
                          leading: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: <Color>[
                                  accent.primary,
                                  accent.secondary,
                                ],
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: selectedKey == accent.key
                                ? const Icon(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 20,
                                  )
                                : null,
                          ),
                          title: Text(accent.label),
                          trailing: selectedKey == accent.key
                              ? const Icon(Icons.radio_button_checked)
                              : const Icon(Icons.radio_button_unchecked),
                          onTap: () => update(() => selectedKey = accent.key),
                        ),
                      ),
                      ListTile(
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: preview.primary,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(
                                context,
                              ).colorScheme.outlineVariant,
                            ),
                          ),
                          child: const Icon(Icons.colorize_outlined, size: 19),
                        ),
                        title: const Text('自定义颜色'),
                        subtitle: const Text('输入十六进制颜色值'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          final String? custom = await _pickCustomThemeColor(
                            preview.primary,
                          );
                          if (custom != null && context.mounted) {
                            update(() => selectedKey = custom);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (next == null || next == originalKey || !mounted) return;
    await widget.controller.setPreference('theme_color', next);
    await LauncherIconService.syncTheme(AppTheme.launcherAccentKey(next));
  }

  Future<String?> _pickCustomThemeColor(Color initial) async {
    final TextEditingController controller = TextEditingController(
      text:
          '#${(initial.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
    );
    String? error;
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) => AlertDialog(
          title: const Text('自定义主题色'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('输入 6 位十六进制颜色，系统会自动生成可读的按钮色和辅助色。'),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: '颜色值',
                  hintText: '#145C5A',
                  errorText: error,
                  prefixIcon: const Icon(Icons.palette_outlined),
                ),
                onSubmitted: (_) {},
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final String hex = controller.text
                    .trim()
                    .replaceFirst('#', '')
                    .toUpperCase();
                if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(hex)) {
                  update(() => error = '请输入 6 位十六进制颜色');
                  return;
                }
                Navigator.pop(context, 'custom:$hex');
              },
              child: const Text('使用此颜色'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _refreshLauncherIconMode() async {
    final String mode = await LauncherIconService.currentMode();
    if (!mounted) return;
    setState(() => _launcherIconMode = mode);
  }

  String _launcherIconModeName() {
    if (_launcherIconMode == 'theme') return '跟随主题';
    if (_launcherIconMode.startsWith('preset:')) {
      return AppTheme.accentFor(
        _launcherIconMode.substring('preset:'.length),
      ).label;
    }
    return '品牌默认';
  }

  Future<void> _pickLauncherIcon() async {
    final String? mode = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (BuildContext context) => RadioGroup<String>(
        groupValue: _launcherIconMode,
        onChanged: (String? value) => Navigator.pop(context, value),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 10),
              child: Text(
                '选择桌面图标',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            const RadioListTile<String>(
              value: 'brand',
              title: Text('品牌默认'),
              subtitle: Text('翡翠绿与暖白'),
            ),
            const RadioListTile<String>(
              value: 'theme',
              title: Text('跟随界面主题'),
              subtitle: Text('自定义颜色使用最接近的品牌图标'),
            ),
            const Divider(indent: 18, endIndent: 18),
            ...AppTheme.accents.map(
              (AppAccent accent) => RadioListTile<String>(
                value: 'preset:${accent.key}',
                title: Text(accent.label),
                secondary: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: accent.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text(
                '支持系统主题图标时，Android 仍可根据壁纸自动着色。部分桌面刷新图标需要几秒钟。',
                style: TextStyle(fontSize: 12, color: Color(0xFF777382)),
              ),
            ),
          ],
        ),
      ),
    );
    if (mode == null || !mounted) return;
    final bool changed = await LauncherIconService.setMode(
      mode: mode,
      themeKey: AppTheme.launcherAccentKey(widget.controller.themeColor),
    );
    if (!mounted) return;
    if (changed) {
      setState(() => _launcherIconMode = mode);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('桌面图标已更新，部分桌面可能稍后刷新')));
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('当前设备暂不支持应用内切换桌面图标')));
    }
  }

  Future<void> _pickTextScale() async {
    final String? value = await _simpleChoice(
      '文字大小',
      const <MapEntry<String, String>>[
        MapEntry('1.0', '标准'),
        MapEntry('1.15', '较大'),
        MapEntry('1.3', '特大'),
      ],
    );
    if (value != null)
      await widget.controller.setPreference('text_scale', value);
  }

  Future<void> _pickColorVisionMode() async {
    final String? value =
        await _simpleChoice('色觉模式', const <MapEntry<String, String>>[
          MapEntry('standard', '标准'),
          MapEntry('protan', '红色觉异常'),
          MapEntry('deutan', '绿色觉异常'),
          MapEntry('tritan', '蓝黄色觉异常'),
          MapEntry('mono', '全色盲'),
        ]);
    if (value != null) {
      await widget.controller.setPreference('color_vision_mode', value);
    }
  }

  Future<String?> _simpleChoice(
    String title,
    List<MapEntry<String, String>> items,
  ) => showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              title: Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ...items.map(
              (item) => ListTile(
                title: Text(item.value),
                onTap: () => Navigator.pop(context, item.key),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _showSnapshots() async {
    List<LedgerSnapshotInfo> snapshots = await DiagnosticLog.run(
      DiagnosticEvent.snapshotList,
      () => SnapshotService.list(),
    );
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext sheetContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter update) {
          Future<void> reload() async {
            snapshots = await DiagnosticLog.run(
              DiagnosticEvent.snapshotList,
              () => SnapshotService.list(),
            );
            if (sheetContext.mounted) update(() {});
            if (mounted) setState(() => _snapshots = snapshots);
          }

          Future<void> createSnapshot() async {
            await DiagnosticLog.run(
              DiagnosticEvent.snapshot,
              () => SnapshotService.create(widget.controller),
            );
            await reload();
            if (sheetContext.mounted) {
              ScaffoldMessenger.of(
                sheetContext,
              ).showSnackBar(const SnackBar(content: Text('已创建数据快照')));
            }
          }

          Future<void> restoreSnapshot(LedgerSnapshotInfo snapshot) async {
            final bool? confirmed = await showDialog<bool>(
              context: sheetContext,
              builder: (BuildContext dialogContext) => AlertDialog(
                title: const Text('恢复这份快照？'),
                content: Text(
                  '将恢复到 ${_formatSnapshotTime(snapshot.createdAt)} 的账本状态。当前数据会先自动生成一份保护快照。',
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('恢复'),
                  ),
                ],
              ),
            );
            if (confirmed != true) return;
            await DiagnosticLog.run(
              DiagnosticEvent.snapshotRestore,
              () => SnapshotService.restore(widget.controller, snapshot),
            );
            await NotificationService.scheduleRecurringCheck();
            await reload();
            if (sheetContext.mounted) Navigator.pop(sheetContext);
            if (mounted) {
              ScaffoldMessenger.of(
                this.context,
              ).showSnackBar(const SnackBar(content: Text('已恢复数据快照')));
            }
          }

          Future<void> deleteSnapshot(LedgerSnapshotInfo snapshot) async {
            final bool? confirmed = await showDialog<bool>(
              context: sheetContext,
              builder: (BuildContext dialogContext) => AlertDialog(
                title: const Text('删除这份快照？'),
                content: const Text('删除后无法恢复。'),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.expense,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('删除'),
                  ),
                ],
              ),
            );
            if (confirmed != true) return;
            await DiagnosticLog.run(
              DiagnosticEvent.snapshotDelete,
              () => SnapshotService.delete(snapshot),
            );
            await reload();
          }

          return FractionallySizedBox(
            heightFactor: .82,
            child: Column(
              children: <Widget>[
                ListTile(
                  title: const Text(
                    '数据快照',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  leading: IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close),
                  ),
                  trailing: IconButton(
                    tooltip: '创建快照',
                    onPressed: createSnapshot,
                    icon: const Icon(Icons.add_a_photo_outlined),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Text(
                    '每周自动生成，导入、恢复和清空前也会保留；最多 8 份。快照仅存在本机，不替代外部备份。',
                    textAlign: TextAlign.center,
                  ),
                ),
                Expanded(
                  child: snapshots.isEmpty
                      ? const Center(child: Text('还没有数据快照'))
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 18),
                          itemCount: snapshots.length,
                          itemBuilder: (BuildContext context, int index) {
                            final LedgerSnapshotInfo snapshot =
                                snapshots[index];
                            return ListTile(
                              leading: const Icon(Icons.history_rounded),
                              title: Text(
                                '${snapshot.reasonLabel}  ${_formatSnapshotTime(snapshot.createdAt)}',
                              ),
                              subtitle: Text(
                                _formatSnapshotSize(snapshot.size),
                              ),
                              trailing: PopupMenuButton<String>(
                                onSelected: (String value) => value == 'restore'
                                    ? restoreSnapshot(snapshot)
                                    : deleteSnapshot(snapshot),
                                itemBuilder: (_) =>
                                    const <PopupMenuEntry<String>>[
                                      PopupMenuItem(
                                        value: 'restore',
                                        child: Text('恢复'),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text('删除'),
                                      ),
                                    ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showExport() async {
    final ExportFormat? format = await showModalBottomSheet<ExportFormat>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const ListTile(
                title: Text(
                  '导出数据',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              ListTile(
                title: const Text('JSON 完整备份'),
                subtitle: const Text('最适合恢复'),
                onTap: () => Navigator.pop(context, ExportFormat.json),
              ),
              ListTile(
                title: const Text('ZIP 归档'),
                subtitle: const Text('包含 JSON 与 CSV'),
                onTap: () => Navigator.pop(context, ExportFormat.zip),
              ),
              ListTile(
                title: const Text('XLSX 表格'),
                subtitle: const Text('可用 Excel 阅读，也可原样导回'),
                onTap: () => Navigator.pop(context, ExportFormat.xlsx),
              ),
            ],
          ),
        ),
      ),
    );
    if (format == null) return;
    final bool saved = await DiagnosticLog.run(
      DiagnosticEvent.backup,
      () => BackupService.export(widget.controller, format),
    );
    if (mounted && saved) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('导出完成')));
    }
  }

  Future<void> _importBackup() async {
    final ImportSource? source = await showModalBottomSheet<ImportSource>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const ListTile(
                title: Text(
                  '选择导入来源',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '微信支付 XLSX、支付宝 CSV 或其他含日期和金额的表格',
                  textAlign: TextAlign.center,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('自动识别'),
                subtitle: const Text('抓取表头关键词；分类、账户、成员和备注均可选'),
                onTap: () => Navigator.pop(context, ImportSource.automatic),
              ),
              ListTile(
                leading: const Icon(Icons.archive_outlined),
                title: const Text('同旅'),
                subtitle: const Text('迁移 ZIP；只读取账本与成员颜色'),
                onTap: () => Navigator.pop(context, ImportSource.tonglv),
              ),
              ListTile(
                leading: const Icon(Icons.calendar_month_outlined),
                title: const Text('时光序'),
                subtitle: const Text('账本导出 ZIP / XLSX；自动读取明细表'),
                onTap: () => Navigator.pop(context, ImportSource.shiguangxu),
              ),
              ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('一笔完整备份'),
                subtitle: const Text('JSON / ZIP / XLSX，可完整覆盖恢复'),
                onTap: () => Navigator.pop(context, ImportSource.oneEntry),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !mounted) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('导入数据？'),
        content: const Text(
          '导入前建议先导出 ZIP 备份。一笔完整备份会覆盖数据库；同旅和时光序会追加账目并自动跳过重复记录。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('选择文件'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final String? message = await DiagnosticLog.run(
        DiagnosticEvent.restore,
        () => BackupService.importBackup(
          widget.controller,
          source: source,
          confirmPayment: (summary) async {
            if (!mounted) return false;
            return await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('核对账单导入范围'),
                    content: SingleChildScrollView(child: Text(summary)),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('追加流水'),
                      ),
                    ],
                  ),
                ) ??
                false;
          },
          confirmRestore: (BackupSummary summary) async {
            if (!mounted) return false;
            final String time = summary.exportedAt == null
                ? '未知'
                : _formatSnapshotTime(summary.exportedAt!.toLocal());
            final bool? accepted = await showDialog<bool>(
              context: context,
              builder: (BuildContext context) => AlertDialog(
                title: Text(summary.emptyLedger ? '确认用空账本覆盖？' : '确认恢复备份？'),
                content: Text(
                  '备份时间：$time\n账户：${summary.accounts}\n成员：${summary.members}\n账目：${summary.entries}\n预算：${summary.budgets}'
                  '${summary.emptyLedger ? '\n\n此备份不含账目和预算，将覆盖当前账本。' : ''}',
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: summary.emptyLedger
                        ? FilledButton.styleFrom(
                            backgroundColor: AppTheme.expense,
                          )
                        : null,
                    child: const Text('确认恢复'),
                  ),
                ],
              ),
            );
            return accepted == true;
          },
        ),
      );
      await NotificationService.scheduleRecurringCheck();
      if (mounted && message != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('导入失败：$error')));
      }
    }
  }

  Future<void> _clearAllData() async {
    final bool? first = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('清除全部数据？'),
        content: const Text('全部账目、账户、成员、预算和周期规则将被永久删除。建议先导出 ZIP 备份。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    if (first != true || !mounted) return;
    final bool? second = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('再次确认'),
        content: const Text('此操作无法撤销。确定永久清除全部本地数据？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.expense,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('永久清除'),
          ),
        ],
      ),
    );
    if (second != true) return;
    try {
      await DiagnosticLog.run(
        DiagnosticEvent.snapshot,
        () => SnapshotService.create(widget.controller, reason: 'before_clear'),
      );
      await _refreshSnapshots();
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('创建保护快照失败，未清空数据：$error')));
      }
      return;
    }
    await widget.controller.clearAllData();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('全部数据已清除')));
    }
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Card(
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    ),
  );
}

class _TrashPage extends StatefulWidget {
  const _TrashPage(this.controller);
  final LedgerController controller;

  @override
  State<_TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<_TrashPage> {
  late var entries = widget.controller.trashEntries();
  bool busy = false;

  Future<void> act(Map<String, Object?> row, bool restore) async {
    if (busy) return;
    final action = restore ? '恢复' : '彻底删除';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${action}这笔账目？'),
        content: Text(
          restore ? '将按原记账日期重新计入余额和统计。' : '无法从回收站找回。已有操作历史和旧备份仍会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => busy = true);
    try {
      await widget.controller.resolveTrash(
        row['id'] as int,
        row['deleted_at'] as int,
        restore: restore,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError ? error.message : '操作失败，请检查原账户、成员和分类是否仍可用',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          entries = widget.controller.trashEntries();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('账目回收站')),
    body: Column(
      children: [
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('这里的账目不计入余额和统计，不自动过期。仅在本机保留，清空账本或覆盖恢复时会清除。'),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, Object?>>>(
            future: entries,
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Center(child: Text('无法读取回收站'));
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              final rows = snapshot.requireData;
              if (rows.isEmpty) return const Center(child: Text('回收站是空的'));
              return ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final amount = ((row['amount_minor'] as int) / 100)
                      .toStringAsFixed(2);
                  final date = DateTime.fromMillisecondsSinceEpoch(
                    row['deleted_at'] as int,
                  );
                  final type = switch (row['type']) {
                    'income' => '收入',
                    'transfer' => '转账',
                    _ => '支出',
                  };
                  return ListTile(
                    title: Text('$type ¥$amount  ${row['label']}'),
                    subtitle: Text(
                      "记账 ${row['local_date']}\n删除 ${date.toString().substring(0, 16)}",
                    ),
                    isThreeLine: true,
                    trailing: PopupMenuButton<bool>(
                      enabled: !busy,
                      onSelected: (restore) => act(row, restore),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: true, child: Text('恢复')),
                        PopupMenuItem(value: false, child: Text('彻底删除')),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}
