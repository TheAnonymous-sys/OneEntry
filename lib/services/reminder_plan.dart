// Calendar arithmetic only. Keep this independent of plugins and Android clocks.
class ReminderRule {
  const ReminderRule(this.id, this.name, this.frequency, this.anchor);
  final int id;
  final String name;
  final String frequency;
  final DateTime anchor;

  DateTime next(DateTime from) {
    final start = DateTime(anchor.year, anchor.month, anchor.day);
    if (!start.isBefore(from)) return start;
    DateTime clamped(int year, int month) => DateTime(
      year,
      month,
      anchor.day.clamp(1, DateTime(year, month + 1, 0).day),
    );
    switch (frequency) {
      case 'week':
        return DateTime(
          from.year,
          from.month,
          from.day + (anchor.weekday - from.weekday) % 7,
        );
      case 'month':
        final date = clamped(from.year, from.month);
        return date.isBefore(from) ? clamped(from.year, from.month + 1) : date;
      case 'year':
        final date = clamped(from.year, anchor.month);
        return date.isBefore(from)
            ? clamped(from.year + 1, anchor.month)
            : date;
      case 'day':
        return from;
      default:
        throw ArgumentError.value(frequency);
    }
  }
}

class ReminderSlot {
  const ReminderSlot(
    this.id,
    this.at,
    this.title,
    this.body,
    this.action, {
    this.weekly = false,
  });
  final int id;
  final DateTime at;
  final String title;
  final String body;
  final String action;
  final bool weekly;
}

class ReminderPlan {
  static const dailyBase = 4100;
  static const walletBase = 4200;
  static const billsBase = 100000000;
  static const futureWalletBase = 200000000;
  static const horizon = 90;

  static bool isDaily(int id) => id > dailyBase && id <= dailyBase + 7;
  static bool owns(int id) =>
      isDaily(id) ||
      (id > walletBase && id <= walletBase + 7) ||
      (id >= billsBase && id < 300000000);

  static DateTime _day(DateTime d, [int offset = 0]) =>
      DateTime(d.year, d.month, d.day + offset);
  static int _key(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  static DateTime nextClock(DateTime now, int hour, int minute) {
    final today = DateTime(now.year, now.month, now.day, hour, minute);
    return today.isAfter(now)
        ? today
        : DateTime(now.year, now.month, now.day + 1, hour, minute);
  }

  // Seven independent weekday alarms. Missing one broadcast cannot break tomorrow.
  static List<ReminderSlot> daily(DateTime now, int hour, int minute) {
    final first = nextClock(now, hour, minute);
    return List.generate(7, (offset) {
      final d = DateTime(
        first.year,
        first.month,
        first.day + offset,
        hour,
        minute,
      );
      return ReminderSlot(
        dailyBase + d.weekday,
        d,
        '记账时间到了',
        '打开一笔，记录今天的收支吧',
        'new_entry',
        weekly: true,
      );
    });
  }

  // Use actual dates: component matching alone would fire before future anchors
  // and skip the shorter months for a 29th, 30th or 31st anchor.
  static Iterable<ReminderSlot> bills(
    DateTime now,
    List<ReminderRule> rules,
  ) sync* {
    if (rules.isEmpty) return;
    final first = _day(nextClock(now, 8, 0));
    final dates = [for (final rule in rules) rule.next(first)];
    for (var n = 0; n < horizon; n++) {
      final d = dates.reduce((a, b) => a.isBefore(b) ? a : b);
      final due = <ReminderRule>[];
      for (var i = 0; i < dates.length; i++) {
        if (dates[i] != d) continue;
        due.add(rules[i]);
        dates[i] = rules[i].next(_day(d, 1));
      }
      yield ReminderSlot(
        billsBase + _key(d),
        DateTime(d.year, d.month, d.day, 8),
        '今天有 ${due.length} 笔待记账',
        due.take(3).map((e) => e.name).join('、'),
        'recurring_rule:${due.first.id}',
      );
    }
  }

  // A pending allowance stays pending until explicitly confirmed in the app.
  static Iterable<ReminderSlot> wallets(
    DateTime now,
    List<DateTime> dueDates,
  ) sync* {
    if (dueDates.isEmpty) return;
    final first = _day(nextClock(now, 8, 0));
    final due = _day(dueDates.reduce((a, b) => a.isBefore(b) ? a : b));
    final future = due.isAfter(first);
    final start = future ? due : first;
    for (var i = 0; i < (future ? horizon : 7); i++) {
      final d = _day(start, i);
      yield ReminderSlot(
        future ? futureWalletBase + _key(d) : walletBase + d.weekday,
        DateTime(d.year, d.month, d.day, 8),
        '荷包分配待确认',
        '点击查看到期计划，确认后才会从公共资金划出',
        'wallet_allowances',
        weekly: !future,
      );
    }
  }
}
