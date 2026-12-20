import 'ledger_models.dart';

/// A dated snapshot for surfaces outside the ledger, such as a notification
/// or home-screen widget. No account, member, note or category data leaves here.
class DaySummary {
  const DaySummary._(this.day, this.incomeCents, this.expenseCents);
  final DateTime day;
  final int incomeCents;
  final int expenseCents;

  factory DaySummary.publicEntries(
    Iterable<LedgerEntry> entries,
    DateTime now,
  ) {
    final date = now.toLocal();
    var income = 0;
    var expense = 0;
    for (final entry in entries) {
      if (entry.visibility != EntryVisibility.all) continue;
      final d = entry.occurredAt.toLocal();
      if (d.year != date.year || d.month != date.month || d.day != date.day)
        continue;
      if (entry.type == EntryType.income)
        income += (entry.amount * 100).round();
      if (entry.type == EntryType.expense)
        expense += (entry.amount * 100).round();
    }
    return DaySummary._(
      DateTime(date.year, date.month, date.day),
      income,
      expense,
    );
  }

  String get label => '${day.month}月${day.day}日';
  String get amounts =>
      '收入 ¥${(incomeCents / 100).toStringAsFixed(2)}    支出 ¥${(expenseCents / 100).toStringAsFixed(2)}';
}
