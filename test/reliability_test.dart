import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yibi/features/home/home_page.dart';
import 'package:yibi/services/backup_service.dart';

void main() {
  test('金额按分匹配，兼容货币符号和千分位', () {
    expect(searchAmount('10'), 1000);
    expect(searchAmount('￥ 1,200.5'), 120050);
    expect(searchAmount('¥0.02'), 2);
    expect(searchAmount('1,20'), isNull);
    expect(searchAmount('2026-12'), isNull);
    expect(normalizeSearch(' A\n  B '), 'a b');
  });

  test('CSV 的名称、金额和备注均来自备份快照', () {
    final csv = utf8.decode(
      BackupService.csvFromBackup({
        'tables': {
          'accounts': [
            {'id': 1, 'name': '现金'},
          ],
          'members': [
            {'id': 2, 'name': '甲'},
          ],
          'categories': [
            {'id': 3, 'name': '早餐'},
          ],
          'transaction_members': [
            {'transaction_id': 4, 'member_id': 2},
          ],
          'transactions': [
            {
              'id': 4,
              'account_id': 1,
              'category_id': 3,
              'amount_minor': 2,
              'occurred_at': 0,
              'type': 'expense',
              'note': '备份时的备注',
            },
          ],
        },
      }),
    );
    for (final value in ['早餐', '现金', '甲', '0.02', '备份时的备注']) {
      expect(csv, contains(value));
    }
  });
}
