import 'dart:io';
import 'package:archive/archive.dart' show Archive, ArchiveFile, ZipEncoder;
import 'dart:convert';
import 'dart:typed_data';
import 'package:yibi/services/generic_table_importer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yibi/data/app_database.dart';
import 'package:yibi/data/ledger_repository.dart';
import 'package:yibi/models/ledger_models.dart';

void main() {
  test('升级 v13 保留流水与余额并允许补录', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('oneentry-recovery');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/upgrade.db';
    final old = AppDatabase(path: path, version: 13);
    final oldDb = await old.database;
    final before = await oldDb.rawQuery(
      'SELECT id,uuid,amount_minor FROM transactions ORDER BY id',
    );
    final money = await oldDb.rawQuery(
      'SELECT id,balance_minor FROM accounts ORDER BY id',
    );
    await old.close();
    final app = AppDatabase(path: path);
    addTearDown(app.close);
    final db = await app.database;
    expect(await db.getVersion(), AppDatabase.schemaVersion);
    expect(
      await db.rawQuery(
        'SELECT id,uuid,amount_minor FROM transactions ORDER BY id',
      ),
      before,
    );
    expect(
      await db.rawQuery('SELECT id,balance_minor FROM accounts ORDER BY id'),
      money,
    );
    expect(
      await db.rawQuery(
        'SELECT id FROM transactions WHERE recovery_for IS NOT NULL',
      ),
      isEmpty,
    );
    final repo = LedgerRepository(app);
    final origin = (await repo.load()).entries.firstWhere(
      (e) => e.type == EntryType.expense,
    );
    await repo.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.income,
        amount: 0.01,
        category: '退款',
        occurredAt: DateTime.now(),
        note: '',
        accountId: 1,
        recoveryFor: origin.entryUuid,
        recoveryKind: '退款',
      ),
    );
    expect(
      (await repo.load()).entries
          .firstWhere((e) => e.id == origin.id)
          .recoveredMinor,
      1,
    );
  });
  test('微信工作簿中 Excel 日期保持本地时刻，长交易号不转浮点且重复导入跳过', () async {
    final zip = Archive();
    void add(String path, String content) {
      final bytes = utf8.encode(content);
      zip.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    add('[Content_Types].xml', '<Types/>');
    add('xl/workbook.xml', '<workbook/>');
    const order = '00123456789012345678901234567890123456789';
    final strings = [
      '交易时间',
      '交易类型',
      '收/支',
      '金额(元)',
      '支付方式',
      '当前状态',
      '交易单号',
      '商户消费',
      '支出',
      '零钱',
      '支付成功',
      order,
    ];
    add(
      'xl/sharedStrings.xml',
      '<sst>${strings.map((s) => '<si><t>$s</t></si>').join()}</sst>',
    );
    add(
      'xl/worksheets/sheet1.xml',
      '<worksheet><sheetData><row r="18">${List.generate(7, (i) => '<c t="s"><v>$i</v></c>').join()}</row><row r="19"><c><v>44197.5</v></c><c t="s"><v>7</v></c><c t="s"><v>8</v></c><c><v>9</v></c><c t="s"><v>9</v></c><c t="s"><v>10</v></c><c t="s"><v>11</v></c></row></sheetData></worksheet>',
    );
    final bill = GenericTableImporter.parse(
      Uint8List.fromList(ZipEncoder().encode(zip)),
      'wx.xlsx',
    );
    expect(bill.entries.single.sourceId, 'wx-$order');
    expect(bill.entries.single.occurredAt, DateTime(2021, 1, 1, 12));
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final app = AppDatabase(path: inMemoryDatabasePath);
    addTearDown(app.close);
    final repo = LedgerRepository(app);
    expect(
      (await repo.importTonglv(bill, sourceApp: 'generic_table')).imported,
      1,
    );
    expect(
      (await repo.importTonglv(bill, sourceApp: 'generic_table')).skipped,
      1,
    );
  });

  test('跨月部分退款、已有报销关联、超额回滚与备份', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final app = AppDatabase(path: inMemoryDatabasePath);
    addTearDown(app.close);
    final repo = LedgerRepository(app);
    final db = await app.database;
    Future<int> cash() async =>
        (await db.rawQuery(
              'SELECT balance_minor FROM accounts WHERE id=1',
            )).single['balance_minor']
            as int;
    final initial = await cash();
    LedgerEntry draft(double value, {String? target}) => LedgerEntry(
      id: 0,
      type: value < 0 ? EntryType.expense : EntryType.income,
      amount: value.abs(),
      category: value < 0 ? '购物' : '退款',
      occurredAt: value < 0 ? DateTime(2026, 12) : DateTime(2027),
      note: 'test',
      accountId: 1,
      memberIds: [1],
      walletSources: [WalletSource(amount: value.abs())],
      recoveryFor: target,
      recoveryKind: target == null ? null : '退款',
    );
    final origin = await repo.addEntry(draft(-20));
    final uuid = origin.entryUuid!;
    final paid = await repo.addEntry(draft(7, target: uuid));
    final existing = await repo.addEntry(draft(5));
    await repo.linkRecovery(uuid, existing.id, '报销', unlink: false);
    expect(await cash(), initial - 800);
    await expectLater(repo.addEntry(draft(9, target: uuid)), throwsStateError);
    await expectLater(
      repo.linkRecovery(uuid, existing.id, '报销', unlink: false),
      throwsStateError,
    );
    await expectLater(repo.deleteEntry(origin), throwsStateError);
    expect(await cash(), initial - 800);
    await repo.replaceFromBackup(await repo.exportBackup());
    final entries = (await repo.load()).entries;
    expect(entries.singleWhere((e) => e.id == origin.id).netAmount, 8);
    expect(entries.singleWhere((e) => e.id == paid.id).netAmount, 0);
    await repo.linkRecovery(uuid, existing.id, '报销', unlink: true);
    expect(await cash(), initial - 800);
    expect(
      (await repo.load()).entries
          .singleWhere((e) => e.id == origin.id)
          .netAmount,
      13,
    );
  });
  test('平台表头前言、排除非收支、退款及跨文件去重键', () {
    const head = '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注';
    const body =
        '44197.5,商户消费,甲,乙,支出,9,零钱,支付成功,wx001,1,/\n44197.5,零钱充值,甲,乙,/,20,零钱,充值完成,wx002,1,/\n44197.5,商户消费,甲,乙,支出,2,零钱,已全额退款,wx003,1,/';
    final bill = GenericTableImporter.parse(
      Uint8List.fromList(utf8.encode('标题\n$head\n$body')),
      'wx.csv',
    );
    expect(bill.entries.single.amount, -9);
    expect(bill.entries.single.occurredAt, DateTime(2021, 1, 1, 12));
    expect(bill.exclusions.length, 2);
    const ali =
        '交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,\n2020-12-01 15:03:57,餐饮美食,甲,/,茶,支出,1.09,余额,交易成功,1234567\t,1,,';
    final a = GenericTableImporter.parse(
      Uint8List.fromList(utf8.encode(ali)),
      'a.csv',
    );
    expect(a.entries.single.sourceId, 'ali-1234567');
    expect(a.entries.single.amount, -1.09);
  });

  test('删除、恢复和彻底删除不会重复扣款', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final app = AppDatabase(path: inMemoryDatabasePath);
    addTearDown(app.close);
    final repo = LedgerRepository(app);
    final db = await app.database;
    Future<int> cash() async =>
        (await db.rawQuery(
              'SELECT balance_minor FROM accounts WHERE id = 1',
            )).single['balance_minor']
            as int;

    final initial = await cash();
    final entry = await repo.addEntry(
      LedgerEntry(
        id: 0,
        type: EntryType.expense,
        amount: 12.34,
        category: '餐饮',
        occurredAt: DateTime.now(),
        note: '午餐',
        accountId: 1,
        memberIds: [1],
        walletSources: [WalletSource(sourceMemberId: null, amount: 12.34)],
      ),
    );
    expect(await cash(), initial - 1234);
    await repo.deleteEntries([entry, entry]);
    expect(await cash(), initial);
    final stamp = (await repo.trashEntries()).single['deleted_at'] as int;
    await db.update('accounts', {'archived_at': 1}, where: 'id = 1');
    await expectLater(
      repo.resolveTrash(entry.id, stamp, restore: true),
      throwsStateError,
    );
    expect(await repo.trashEntries(), hasLength(1));
    await db.update('accounts', {'archived_at': null}, where: 'id = 1');
    await repo.resolveTrash(entry.id, stamp, restore: true);
    await repo.resolveTrash(entry.id, stamp, restore: true);
    expect(await cash(), initial - 1234);
    expect(await repo.trashEntries(), isEmpty);
    await repo.deleteEntry(entry);
    final next = (await repo.trashEntries()).single['deleted_at'] as int;
    await repo.resolveTrash(entry.id, next, restore: false);
    expect(await cash(), initial);
    expect(await repo.trashEntries(), isEmpty);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });
}
