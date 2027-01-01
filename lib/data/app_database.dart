import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class AppDatabase {
  static const int schemaVersion = 14;
  static Future<void> _migrate13To14(DatabaseExecutor db) async {
    await db.execute('ALTER TABLE transactions ADD COLUMN recovery_for TEXT');
    await db.execute(
      "ALTER TABLE transactions ADD COLUMN recovery_kind TEXT CHECK(recovery_kind IN ('退款','报销'))",
    );
    await db.execute(
      'CREATE INDEX idx_recovery_for ON transactions(recovery_for)',
    );
  }

  static const String fileName = 'oneentry.db';

  AppDatabase({
    String? path,
    int version = schemaVersion,
    bool seedOnCreate = true,
  }) : _path = path,
       _version = version,
       _seedOnCreate = seedOnCreate;

  final String? _path;
  final int _version;
  final bool _seedOnCreate;

  Database? _database;

  Future<Database> get database async => _database ??= await _open();

  Future<String> get databasePath async => (await database).path;

  Future<Database> _open() async {
    final String path = _path ?? p.join(await getDatabasesPath(), fileName);
    await _createUpgradeProtection(path);
    return openDatabase(
      path,
      version: _version,
      onConfigure: (Database db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (Database db, int version) async {
        await _createVersion1(db);
        if (version >= 2) await _migrate1To2(db);
        if (version >= 3) await _migrate2To3(db);
        if (version >= 4) await _migrate3To4(db);
        if (version >= 5) await _migrate4To5(db);
        if (version >= 6) await _migrate5To6(db);
        if (version >= 7) await _migrate6To7(db);
        if (version >= 8) await _migrate7To8(db);
        if (version >= 9) await _migrate8To9(db);
        if (version >= 10) await _migrate9To10(db);
        if (version >= 11) await _migrate10To11(db);
        if (version >= 12) await _migrate11To12(db);
        if (version >= 13) await _migrate12To13(db);
        if (version >= 14) await _migrate13To14(db);
        if (_seedOnCreate) await _seed(db);
      },
      onUpgrade: (Database db, int oldVersion, int newVersion) async {
        await db.transaction((Transaction txn) async {
          int version = oldVersion;
          if (version < 2 && newVersion >= 2) {
            await _migrate1To2(txn);
            version = 2;
          }
          if (version < 3 && newVersion >= 3) {
            await _migrate2To3(txn);
            version = 3;
          }
          if (version < 4 && newVersion >= 4) {
            await _migrate3To4(txn);
            version = 4;
          }
          if (version < 5 && newVersion >= 5) {
            await _migrate4To5(txn);
            version = 5;
          }
          if (version < 6 && newVersion >= 6) {
            await _migrate5To6(txn);
            version = 6;
          }
          if (version < 7 && newVersion >= 7) {
            await _migrate6To7(txn);
            version = 7;
          }
          if (version < 8 && newVersion >= 8) {
            await _migrate7To8(txn);
            version = 8;
          }
          if (version < 9 && newVersion >= 9) {
            await _migrate8To9(txn);
            version = 9;
          }
          if (version < 10 && newVersion >= 10) {
            await _migrate9To10(txn);
            version = 10;
          }
          if (version < 11 && newVersion >= 11) {
            await _migrate10To11(txn);
            version = 11;
          }
          if (version < 12 && newVersion >= 12) {
            await _migrate11To12(txn);
            version = 12;
          }
          if (version < 13 && newVersion >= 13) {
            await _migrate12To13(txn);
            version = 13;
          }
          if (version < 14 && newVersion >= 14) {
            await _migrate13To14(txn);
            version = 14;
          }
          if (version != newVersion) {
            throw StateError(
              'Missing database migration: $version → $newVersion',
            );
          }
        });
      },
    );
  }

  Future<void> close() async {
    final Database? db = _database;
    _database = null;
    await db?.close();
  }

  Future<void> _createUpgradeProtection(String path) async {
    if (!await databaseExists(path)) return;
    Database? probe;
    try {
      probe = await openReadOnlyDatabase(path);
      final int oldVersion = await probe.getVersion();
      if (oldVersion < 1 || oldVersion >= _version) return;
      await probe.close();
      probe = null;
      final Directory directory = Directory(
        p.join(p.dirname(path), 'oneentry_upgrade_backups'),
      );
      await directory.create(recursive: true);
      final String stem =
          'before_v${oldVersion}_to_v${_version}_${DateTime.now().millisecondsSinceEpoch}';
      for (final String suffix in <String>['', '-wal', '-shm']) {
        final File source = File('$path$suffix');
        if (await source.exists()) {
          await source.copy(p.join(directory.path, '$stem.db$suffix'));
        }
      }
    } finally {
      await probe?.close();
    }
  }

  Future<void> _createVersion1(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE accounts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'cash',
        icon TEXT NOT NULL DEFAULT 'cash',
        opening_balance_minor INTEGER NOT NULL DEFAULT 0,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        archived_at INTEGER,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE members (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        color_value INTEGER NOT NULL,
        sort_order INTEGER NOT NULL DEFAULT 0,
        archived_at INTEGER,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL UNIQUE,
        type TEXT NOT NULL DEFAULT 'both',
        icon TEXT NOT NULL DEFAULT 'tag',
        color_value INTEGER,
        parent_id INTEGER REFERENCES categories(id),
        sort_order INTEGER NOT NULL DEFAULT 0,
        archived_at INTEGER,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        type TEXT NOT NULL CHECK(type IN ('expense','income','transfer','adjustment')),
        amount_minor INTEGER NOT NULL CHECK(amount_minor >= 0),
        account_id INTEGER REFERENCES accounts(id),
        to_account_id INTEGER REFERENCES accounts(id),
        category_id INTEGER REFERENCES categories(id),
        occurred_at INTEGER NOT NULL,
        local_date TEXT NOT NULL,
        timezone TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        CHECK(type != 'transfer' OR (account_id IS NOT NULL AND to_account_id IS NOT NULL AND account_id != to_account_id))
      )
    ''');
    await db.execute('''
      CREATE TABLE transaction_members (
        transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
        member_id INTEGER NOT NULL REFERENCES members(id),
        share_minor INTEGER,
        share_ratio REAL,
        PRIMARY KEY(transaction_id, member_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE budgets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        period TEXT NOT NULL,
        category_id INTEGER REFERENCES categories(id),
        amount_minor INTEGER NOT NULL CHECK(amount_minor >= 0),
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        UNIQUE(period, category_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _migrate1To2(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE recurring_rules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        type TEXT NOT NULL CHECK(type IN ('expense','income')),
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        account_id INTEGER REFERENCES accounts(id),
        category_id INTEGER REFERENCES categories(id),
        frequency TEXT NOT NULL CHECK(frequency IN ('day','week','month','year')),
        anchor_date TEXT NOT NULL,
        reminder_hour INTEGER NOT NULL DEFAULT 9,
        reminder_minute INTEGER NOT NULL DEFAULT 0,
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE import_jobs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        source_app TEXT NOT NULL,
        file_name TEXT NOT NULL,
        file_hash TEXT NOT NULL,
        status TEXT NOT NULL,
        summary_json TEXT NOT NULL DEFAULT '{}',
        created_at INTEGER NOT NULL,
        UNIQUE(source_app, file_hash)
      )
    ''');
    await db.execute(
      'ALTER TABLE transactions ADD COLUMN recurring_rule_id INTEGER',
    );
    await db.execute('ALTER TABLE transactions ADD COLUMN source_app TEXT');
    await db.execute('ALTER TABLE transactions ADD COLUMN source_row_key TEXT');
    await db.execute(
      'CREATE INDEX idx_transactions_occurred_at ON transactions(occurred_at DESC)',
    );
    await db.execute(
      'CREATE INDEX idx_transactions_account ON transactions(account_id, occurred_at DESC)',
    );
    await db.execute(
      'CREATE INDEX idx_transactions_category ON transactions(category_id, occurred_at DESC)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX idx_transactions_source ON transactions(source_app, source_row_key) WHERE source_app IS NOT NULL AND source_row_key IS NOT NULL',
    );
    await db.execute(
      'CREATE INDEX idx_transaction_members_member ON transaction_members(member_id, transaction_id)',
    );
    await db.execute('CREATE INDEX idx_budgets_period ON budgets(period)');
  }

  Future<void> _migrate2To3(DatabaseExecutor db) async {
    await db.execute(
      'ALTER TABLE transactions ADD COLUMN adjustment_delta_minor INTEGER NOT NULL DEFAULT 0',
    );
    const Map<String, String> expenseIcons = <String, String>{
      '餐饮': 'restaurant',
      '交通': 'car',
      '购物': 'shopping',
      '住房': 'home',
      '娱乐': 'game',
      '医疗': 'medical',
      '学习': 'book',
      '旅行': 'flight',
      '其他': 'tag',
    };
    const Map<String, String> incomeIcons = <String, String>{
      '红包': 'gift',
      '工资': 'salary',
      '理财': 'chart',
    };
    for (final MapEntry<String, String> item in expenseIcons.entries) {
      await db.update(
        'categories',
        <String, Object?>{'type': 'expense', 'icon': item.value},
        where: 'name = ?',
        whereArgs: <Object?>[item.key],
      );
    }
    for (final MapEntry<String, String> item in incomeIcons.entries) {
      await db.update(
        'categories',
        <String, Object?>{'type': 'income', 'icon': item.value},
        where: 'name = ?',
        whereArgs: <Object?>[item.key],
      );
    }
    await db.update(
      'categories',
      <String, Object?>{'type': 'transfer', 'icon': 'transfer'},
      where: 'name = ?',
      whereArgs: <Object?>['转账'],
    );
  }

  Future<void> _migrate3To4(DatabaseExecutor db) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final List<Map<String, Object?>> learningRows = await db.query(
      'categories',
      columns: <String>['id'],
      where: 'name = ?',
      whereArgs: <Object?>['学习'],
      limit: 1,
    );
    final List<Map<String, Object?>> educationRows = await db.query(
      'categories',
      columns: <String>['id'],
      where: 'name = ?',
      whereArgs: <Object?>['教育'],
      limit: 1,
    );
    if (educationRows.isNotEmpty && learningRows.isEmpty) {
      await db.update(
        'categories',
        <String, Object?>{
          'name': '学习',
          'type': 'expense',
          'icon': 'book',
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: <Object?>[educationRows.first['id']],
      );
    } else if (educationRows.isNotEmpty && learningRows.isNotEmpty) {
      final int educationId = educationRows.first['id'] as int;
      final int learningId = learningRows.first['id'] as int;
      await db.update(
        'transactions',
        <String, Object?>{'category_id': learningId},
        where: 'category_id = ?',
        whereArgs: <Object?>[educationId],
      );
      await db.update(
        'recurring_rules',
        <String, Object?>{'category_id': learningId},
        where: 'category_id = ?',
        whereArgs: <Object?>[educationId],
      );
      final List<Map<String, Object?>> educationBudgets = await db.query(
        'budgets',
        where: 'category_id = ?',
        whereArgs: <Object?>[educationId],
      );
      for (final Map<String, Object?> budget in educationBudgets) {
        final String period = budget['period'] as String;
        final List<Map<String, Object?>> existing = await db.query(
          'budgets',
          columns: <String>['id', 'amount_minor'],
          where: 'period = ? AND category_id = ?',
          whereArgs: <Object?>[period, learningId],
          limit: 1,
        );
        if (existing.isEmpty) {
          await db.update(
            'budgets',
            <String, Object?>{'category_id': learningId, 'updated_at': now},
            where: 'id = ?',
            whereArgs: <Object?>[budget['id']],
          );
        } else {
          await db.update(
            'budgets',
            <String, Object?>{
              'amount_minor':
                  (existing.first['amount_minor'] as int) +
                  (budget['amount_minor'] as int),
              'updated_at': now,
            },
            where: 'id = ?',
            whereArgs: <Object?>[existing.first['id']],
          );
          await db.delete(
            'budgets',
            where: 'id = ?',
            whereArgs: <Object?>[budget['id']],
          );
        }
      }
      await db.delete(
        'categories',
        where: 'id = ?',
        whereArgs: <Object?>[educationId],
      );
    }

    const List<(String, String, String)> defaults = <(String, String, String)>[
      ('餐饮', 'expense', 'restaurant'),
      ('交通', 'expense', 'car'),
      ('购物', 'expense', 'shopping'),
      ('住房', 'expense', 'home'),
      ('娱乐', 'expense', 'game'),
      ('医疗', 'expense', 'medical'),
      ('学习', 'expense', 'book'),
      ('旅行', 'expense', 'flight'),
      ('通讯', 'expense', 'phone'),
      ('健身', 'expense', 'fitness'),
      ('美妆', 'expense', 'beauty'),
      ('服饰', 'expense', 'clothes'),
      ('红包', 'income', 'red_packet'),
      ('工资', 'income', 'salary'),
      ('理财', 'income', 'chart'),
      ('打赏', 'income', 'tip'),
      ('报销', 'income', 'reimbursement'),
      ('礼物', 'income', 'gift'),
      ('兼职', 'income', 'part_time'),
      ('其他', 'both', 'more'),
    ];
    for (int index = 0; index < defaults.length; index++) {
      final item = defaults[index];
      final List<Map<String, Object?>> rows = await db.query(
        'categories',
        columns: <String>['id'],
        where: 'name = ?',
        whereArgs: <Object?>[item.$1],
        limit: 1,
      );
      if (rows.isEmpty) {
        await db.insert('categories', <String, Object?>{
          'uuid': 'default-v4-category-${index + 1}-$now',
          'name': item.$1,
          'type': item.$2,
          'icon': item.$3,
          'sort_order': index,
          'created_at': now,
          'updated_at': now,
        });
      } else {
        await db.update(
          'categories',
          <String, Object?>{
            'type': item.$2,
            'icon': item.$3,
            'sort_order': index,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: <Object?>[rows.first['id']],
        );
      }
    }
  }

  Future<void> _migrate4To5(DatabaseExecutor db) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    await _mergeCategory(
      db,
      from: '居住',
      to: '住房',
      type: 'expense',
      icon: 'home',
      now: now,
    );
  }

  Future<void> _migrate5To6(DatabaseExecutor db) async {
    await db.execute(
      "ALTER TABLE accounts ADD COLUMN kind TEXT NOT NULL DEFAULT 'asset'",
    );
    await db.execute(
      'ALTER TABLE accounts ADD COLUMN credit_limit_minor INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute(
      'ALTER TABLE transactions ADD COLUMN outside_budget INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute('''
      CREATE TABLE account_funds (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        member_id INTEGER REFERENCES members(id) ON DELETE CASCADE,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX idx_account_funds_shared
      ON account_funds(account_id)
      WHERE member_id IS NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX idx_account_funds_member
      ON account_funds(account_id, member_id)
      WHERE member_id IS NOT NULL
    ''');
    await db.execute('''
      CREATE TABLE transaction_fundings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
        account_id INTEGER NOT NULL REFERENCES accounts(id),
        member_id INTEGER REFERENCES members(id),
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        sort_order INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE member_debts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
        creditor_member_id INTEGER NOT NULL REFERENCES members(id),
        debtor_member_id INTEGER NOT NULL REFERENCES members(id),
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        CHECK(creditor_member_id != debtor_member_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_transaction_fundings_transaction ON transaction_fundings(transaction_id, sort_order)',
    );
    await db.execute(
      'CREATE INDEX idx_member_debts_members ON member_debts(creditor_member_id, debtor_member_id)',
    );

    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.execute(
      '''
      INSERT INTO account_funds (
        account_id, member_id, balance_minor, created_at, updated_at
      )
      SELECT id, NULL, balance_minor, ?, ? FROM accounts
    ''',
      <Object?>[now, now],
    );
    await db.execute('''
      INSERT INTO transaction_fundings (
        transaction_id, account_id, member_id, amount_minor, sort_order
      )
      SELECT id, account_id, NULL, amount_minor, 0
      FROM transactions
      WHERE type IN ('expense', 'income', 'transfer') AND account_id IS NOT NULL
    ''');
  }

  Future<void> _migrate6To7(DatabaseExecutor db) async {
    await db.execute(
      'ALTER TABLE transactions ADD COLUMN recorded_by_member_id INTEGER REFERENCES members(id)',
    );
    await db.execute(
      "ALTER TABLE transactions ADD COLUMN visibility TEXT NOT NULL DEFAULT 'all'",
    );
    await db.execute(
      'ALTER TABLE categories ADD COLUMN member_id INTEGER REFERENCES members(id)',
    );
    await db.execute('''
      CREATE TABLE transaction_visible_members (
        transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
        member_id INTEGER NOT NULL REFERENCES members(id) ON DELETE CASCADE,
        PRIMARY KEY(transaction_id, member_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE member_budgets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        period TEXT NOT NULL,
        member_id INTEGER NOT NULL REFERENCES members(id) ON DELETE CASCADE,
        amount_minor INTEGER NOT NULL CHECK(amount_minor >= 0),
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        UNIQUE(period, member_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE member_debt_settlements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        creditor_member_id INTEGER NOT NULL REFERENCES members(id),
        debtor_member_id INTEGER NOT NULL REFERENCES members(id),
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        occurred_at INTEGER NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        CHECK(creditor_member_id != debtor_member_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE entry_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transaction_id INTEGER REFERENCES transactions(id) ON DELETE SET NULL,
        transaction_uuid TEXT NOT NULL,
        action TEXT NOT NULL,
        actor_member_id INTEGER REFERENCES members(id) ON DELETE SET NULL,
        summary TEXT NOT NULL DEFAULT '',
        occurred_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_member_budgets_period ON member_budgets(period, member_id)',
    );
    await db.execute(
      'CREATE INDEX idx_entry_history_transaction ON entry_history(transaction_uuid, occurred_at DESC)',
    );

    final int now = DateTime.now().millisecondsSinceEpoch;
    final int memberCount =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM members'),
        ) ??
        0;
    if (memberCount > 0) {
      final List<Map<String, Object?>> members = await db.query(
        'members',
        columns: <String>['id'],
        where: 'archived_at IS NULL',
        orderBy: 'sort_order, id',
        limit: 1,
      );
      if (members.isNotEmpty) {
        await db.insert('settings', <String, Object?>{
          'key': 'current_member_id',
          'value': '${members.first['id']}',
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }

  Future<void> _migrate7To8(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE member_wallets (
        member_id INTEGER PRIMARY KEY REFERENCES members(id) ON DELETE CASCADE,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        allocation_ratio REAL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE wallet_state (
        id INTEGER PRIMARY KEY CHECK(id = 1),
        common_balance_minor INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE transaction_wallet_sources (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
        source_member_id INTEGER REFERENCES members(id),
        payer_member_id INTEGER REFERENCES members(id),
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        sort_order INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE transaction_recorders (
        transaction_id INTEGER NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
        member_id INTEGER NOT NULL REFERENCES members(id) ON DELETE CASCADE,
        PRIMARY KEY(transaction_id, member_id)
      )
    ''');
    final int now = DateTime.now().millisecondsSinceEpoch;
    await db.execute(
      '''
      INSERT INTO member_wallets(member_id, balance_minor, updated_at)
      SELECT m.id, COALESCE(SUM(f.balance_minor), 0), ?
      FROM members m
      LEFT JOIN account_funds f ON f.member_id = m.id
      GROUP BY m.id
    ''',
      <Object?>[now],
    );
    final int commonBalance =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(SUM(balance_minor), 0) FROM account_funds WHERE member_id IS NULL',
          ),
        ) ??
        0;
    await db.insert('wallet_state', <String, Object?>{
      'id': 1,
      'common_balance_minor': commonBalance,
      'updated_at': now,
    });
    await db.execute('''
      INSERT INTO transaction_wallet_sources(
        transaction_id, source_member_id, payer_member_id, amount_minor, sort_order
      )
      SELECT transaction_id, member_id, member_id, SUM(amount_minor), MIN(sort_order)
      FROM transaction_fundings
      GROUP BY transaction_id, member_id
    ''');
    await db.execute('''
      INSERT INTO transaction_recorders(transaction_id, member_id)
      SELECT id, recorded_by_member_id
      FROM transactions
      WHERE recorded_by_member_id IS NOT NULL
    ''');
  }

  Future<void> _migrate9To10(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE budget_total_rules (
        start_period TEXT PRIMARY KEY,
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      DELETE FROM budgets
      WHERE category_id IS NULL
        AND id NOT IN (
          SELECT MAX(id) FROM budgets
          WHERE category_id IS NULL
          GROUP BY period
        )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX idx_budgets_total_period
      ON budgets(period)
      WHERE category_id IS NULL
    ''');
  }

  Future<void> _migrate10To11(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE data_repair_runs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        started_at INTEGER NOT NULL,
        completed_at INTEGER,
        status TEXT NOT NULL,
        automatic INTEGER NOT NULL DEFAULT 0,
        summary TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE data_repair_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        run_id INTEGER NOT NULL REFERENCES data_repair_runs(id) ON DELETE CASCADE,
        fingerprint TEXT NOT NULL UNIQUE,
        severity TEXT NOT NULL,
        issue_code TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT,
        action TEXT NOT NULL,
        reason TEXT NOT NULL,
        before_json TEXT,
        after_json TEXT,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_data_repair_records_run ON data_repair_records(run_id, id)',
    );
  }

  Future<void> _migrate8To9(DatabaseExecutor db) async {
    await db.execute('''
      ALTER TABLE transactions
      ADD COLUMN initiated_by_member_id INTEGER
      REFERENCES members(id) ON DELETE SET NULL
    ''');
    await db.delete('settings', where: "key LIKE 'wallet_rule_%'");
  }

  Future<void> _mergeCategory(
    DatabaseExecutor db, {
    required String from,
    required String to,
    required String type,
    required String icon,
    required int now,
  }) async {
    final List<Map<String, Object?>> fromRows = await db.query(
      'categories',
      columns: <String>['id'],
      where: 'name = ?',
      whereArgs: <Object?>[from],
      limit: 1,
    );
    final List<Map<String, Object?>> toRows = await db.query(
      'categories',
      columns: <String>['id'],
      where: 'name = ?',
      whereArgs: <Object?>[to],
      limit: 1,
    );
    if (fromRows.isEmpty) {
      if (toRows.isNotEmpty) {
        await db.update(
          'categories',
          <String, Object?>{'type': type, 'icon': icon, 'updated_at': now},
          where: 'id = ?',
          whereArgs: <Object?>[toRows.first['id']],
        );
      }
      return;
    }
    if (toRows.isEmpty) {
      await db.update(
        'categories',
        <String, Object?>{
          'name': to,
          'type': type,
          'icon': icon,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: <Object?>[fromRows.first['id']],
      );
      return;
    }
    final int fromId = fromRows.first['id'] as int;
    final int toId = toRows.first['id'] as int;
    await db.update(
      'transactions',
      <String, Object?>{'category_id': toId},
      where: 'category_id = ?',
      whereArgs: <Object?>[fromId],
    );
    await db.update(
      'recurring_rules',
      <String, Object?>{'category_id': toId},
      where: 'category_id = ?',
      whereArgs: <Object?>[fromId],
    );
    final List<Map<String, Object?>> fromBudgets = await db.query(
      'budgets',
      where: 'category_id = ?',
      whereArgs: <Object?>[fromId],
    );
    for (final Map<String, Object?> budget in fromBudgets) {
      final List<Map<String, Object?>> existing = await db.query(
        'budgets',
        columns: <String>['id', 'amount_minor'],
        where: 'period = ? AND category_id = ?',
        whereArgs: <Object?>[budget['period'], toId],
        limit: 1,
      );
      if (existing.isEmpty) {
        await db.update(
          'budgets',
          <String, Object?>{'category_id': toId, 'updated_at': now},
          where: 'id = ?',
          whereArgs: <Object?>[budget['id']],
        );
      } else {
        await db.update(
          'budgets',
          <String, Object?>{
            'amount_minor':
                (existing.first['amount_minor'] as int) +
                (budget['amount_minor'] as int),
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: <Object?>[existing.first['id']],
        );
        await db.delete(
          'budgets',
          where: 'id = ?',
          whereArgs: <Object?>[budget['id']],
        );
      }
    }
    await db.delete(
      'categories',
      where: 'id = ?',
      whereArgs: <Object?>[fromId],
    );
  }

  static Future<void> markLegacyWalletEntries(DatabaseExecutor db) async {
    await db.rawInsert(
      '''
      INSERT OR REPLACE INTO settings(key, value, updated_at)
      SELECT 'legacy_wallet_through', CAST(id AS TEXT), ?
      FROM transactions ORDER BY id DESC LIMIT 1
    ''',
      [DateTime.now().millisecondsSinceEpoch],
    );
  }

  Future<void> _migrate11To12(DatabaseExecutor db) async {
    await markLegacyWalletEntries(db);
    await db.execute('''
      CREATE TABLE wallet_allowances (
        uuid TEXT PRIMARY KEY NOT NULL,
        member_id INTEGER NOT NULL REFERENCES members(id) ON DELETE CASCADE,
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        frequency TEXT NOT NULL CHECK(frequency IN ('day','week','month','year')),
        anchor_date TEXT NOT NULL,
        next_due TEXT NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1 CHECK(enabled IN (0,1)),
        revision INTEGER NOT NULL DEFAULT 0,
        last_confirmed TEXT
      )
    ''');
  }

  Future<void> _migrate12To13(DatabaseExecutor db) async {
    await db.execute(
      'ALTER TABLE transactions ADD COLUMN custom_split INTEGER '
      'CHECK(custom_split IN (0, 1))',
    );
  }

  Future<void> _seed(Database db) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final DateTime current = DateTime.now();
    final String period =
        '${current.year}-${current.month.toString().padLeft(2, '0')}';
    final Batch batch = db.batch();
    final List<(String, String, int)> accountSeeds = <(String, String, int)>[
      ('现金', 'cash', 328050),
      ('支付宝', 'wallet', 1256020),
      ('微信', 'chat', 89000),
      ('招商银行', 'bank', 4523000),
      ('信用卡', 'card', -218060),
    ];
    for (int index = 0; index < accountSeeds.length; index++) {
      final seed = accountSeeds[index];
      batch.insert('accounts', <String, Object?>{
        'uuid': 'seed-account-${index + 1}',
        'name': seed.$1,
        'icon': seed.$2,
        'opening_balance_minor': seed.$3,
        'balance_minor': seed.$3,
        'kind': seed.$2 == 'card' ? 'credit' : 'asset',
        'credit_limit_minor': seed.$2 == 'card' ? 2000000 : 0,
        'sort_order': index,
        'created_at': now,
        'updated_at': now,
      });
    }
    final List<(String, int)> memberSeeds = <(String, int)>[
      ('我', 0xFF2E7CF6),
      ('小明', 0xFFF5A623),
      ('小红', 0xFFEB4E6B),
      ('爸妈', 0xFF18B681),
      ('室友', 0xFF8E6BE0),
    ];
    for (int index = 0; index < memberSeeds.length; index++) {
      batch.insert('members', <String, Object?>{
        'uuid': 'seed-member-${index + 1}',
        'name': memberSeeds[index].$1,
        'color_value': memberSeeds[index].$2,
        'sort_order': index,
        'created_at': now,
        'updated_at': now,
      });
    }
    const List<(String, String, String)> categories =
        <(String, String, String)>[
          ('餐饮', 'expense', 'restaurant'),
          ('交通', 'expense', 'car'),
          ('购物', 'expense', 'shopping'),
          ('住房', 'expense', 'home'),
          ('娱乐', 'expense', 'game'),
          ('医疗', 'expense', 'medical'),
          ('学习', 'expense', 'book'),
          ('旅行', 'expense', 'flight'),
          ('通讯', 'expense', 'phone'),
          ('健身', 'expense', 'fitness'),
          ('美妆', 'expense', 'beauty'),
          ('服饰', 'expense', 'clothes'),
          ('红包', 'income', 'red_packet'),
          ('转账', 'transfer', 'transfer'),
          ('工资', 'income', 'salary'),
          ('理财', 'income', 'chart'),
          ('打赏', 'income', 'tip'),
          ('报销', 'income', 'reimbursement'),
          ('礼物', 'income', 'gift'),
          ('兼职', 'income', 'part_time'),
          ('其他', 'both', 'more'),
        ];
    for (int index = 0; index < categories.length; index++) {
      batch.insert('categories', <String, Object?>{
        'uuid': 'seed-category-${index + 1}',
        'name': categories[index].$1,
        'type': categories[index].$2,
        'icon': categories[index].$3,
        'sort_order': index,
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    batch.insert('budgets', <String, Object?>{
      'period': period,
      'category_id': null,
      'amount_minor': 500000,
      'created_at': now,
      'updated_at': now,
    });
    await batch.commit(noResult: true);
    final List<Map<String, Object?>> seededMembers = await db.query(
      'members',
      columns: <String>['id'],
      orderBy: 'sort_order, id',
      limit: 1,
    );
    if (seededMembers.isNotEmpty) {
      await db.insert('settings', <String, Object?>{
        'key': 'current_member_id',
        'value': '${seededMembers.first['id']}',
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final Map<String, Object?> member in await db.query(
      'members',
      columns: <String>['id'],
    )) {
      await db.insert('member_wallets', <String, Object?>{
        'member_id': member['id'],
        'balance_minor': 0,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    final int seededAccountTotal =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(SUM(balance_minor), 0) FROM accounts',
          ),
        ) ??
        0;
    await db.update('wallet_state', <String, Object?>{
      'common_balance_minor': seededAccountTotal,
      'updated_at': now,
    }, where: 'id = 1');
    for (final Map<String, Object?> account in await db.query(
      'accounts',
      columns: <String>['id', 'balance_minor'],
    )) {
      await db.insert('account_funds', <String, Object?>{
        'account_id': account['id'],
        'member_id': null,
        'balance_minor': account['balance_minor'],
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await _seedPreviewEntries(db, current, now);
  }

  Future<void> _seedPreviewEntries(
    Database db,
    DateTime current,
    int now,
  ) async {
    final List<(String, int, String, int, String, List<int>)> seeds =
        <(String, int, String, int, String, List<int>)>[
          ('expense', 26800, '餐饮', 2, '和朋友吃饭', <int>[1, 2]),
          ('expense', 5650, '交通', 3, '打车', <int>[1]),
          ('income', 1280000, '工资', 2, '本月工资', <int>[1]),
        ];
    for (int index = 0; index < seeds.length; index++) {
      final seed = seeds[index];
      final List<Map<String, Object?>> categoryRows = await db.query(
        'categories',
        columns: <String>['id'],
        where: 'name = ?',
        whereArgs: <Object?>[seed.$3],
        limit: 1,
      );
      final DateTime occurred = index == 0
          ? DateTime(current.year, current.month, current.day, 19, 30)
          : index == 1
          ? DateTime(
              current.year,
              current.month,
              current.day > 1 ? current.day - 1 : 1,
              9,
              15,
            )
          : DateTime(current.year, current.month, 8, 8);
      final int
      transactionId = await db.insert('transactions', <String, Object?>{
        'uuid': 'seed-transaction-${index + 1}-$now',
        'type': seed.$1,
        'amount_minor': seed.$2,
        'account_id': seed.$4,
        'category_id': categoryRows.first['id'],
        'occurred_at': occurred.millisecondsSinceEpoch,
        'local_date':
            '${occurred.year}-${occurred.month.toString().padLeft(2, '0')}-${occurred.day.toString().padLeft(2, '0')}',
        'timezone': occurred.timeZoneName,
        'note': seed.$5,
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('transaction_fundings', <String, Object?>{
        'transaction_id': transactionId,
        'account_id': seed.$4,
        'member_id': null,
        'amount_minor': seed.$2,
        'sort_order': 0,
      });
      await db.insert('transaction_wallet_sources', <String, Object?>{
        'transaction_id': transactionId,
        'source_member_id': null,
        'payer_member_id': null,
        'amount_minor': seed.$2,
        'sort_order': 0,
      });
      for (final int memberId in seed.$6) {
        await db.insert('transaction_members', <String, Object?>{
          'transaction_id': transactionId,
          'member_id': memberId,
        });
      }
    }
  }
}
