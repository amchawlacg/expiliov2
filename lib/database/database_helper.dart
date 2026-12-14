import 'dart:convert';
import 'package:expilio_v2/models/group_member_model.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/transaction.dart';
import '../models/attachment.dart';
import '../models/message.dart';
import '../models/sync_queue_item.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:uuid/uuid.dart';
import '../models/contact.dart';
import '../models/group.dart';
import '../models/shared_transaction.dart';

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('expilio.db');
    return _database!;
  }

  Future<Database> _initDB(String fileName) async {
    String path;

    if (kIsWeb) {
      path = fileName;
    } else if (!kIsWeb &&
        (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      // 1. Initialize FFI loader and route databaseFactory to FFI on desktop
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;

      final dbPath = await databaseFactory.getDatabasesPath();
      path = join(dbPath, fileName);
    } else {
      // Mobile (Android / iOS)
      final dbPath = await getDatabasesPath();
      path = join(dbPath, fileName);
    }

    return await openDatabase(
      path,
      version: 1,
      onCreate: _createDB,
      onUpgrade: _onUpgradeDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    // 1. Transactions
    await db.execute('''
      CREATE TABLE transactions (
        id TEXT PRIMARY KEY,
        user_id TEXT,
        amount REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'USD',
        exchange_rate REAL NOT NULL DEFAULT 1.0,
        base_amount REAL NOT NULL,
        transaction_type TEXT NOT NULL,
        profile_type TEXT NOT NULL,
        category TEXT,
        subcategory TEXT,
        note TEXT,
        payment_method TEXT,
        payment_name TEXT,
        merchant TEXT,
        date TEXT NOT NULL,
        source TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 2. Attachments
    await db.execute('''
      CREATE TABLE attachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transaction_id TEXT,
        file_name TEXT NOT NULL,
        local_path TEXT,
        local_thumbnail_path TEXT,
        cloud_url TEXT,
        cloud_thumbnail_url TEXT,
        file_type TEXT,
        file_size INTEGER DEFAULT 0,
        is_synced INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (transaction_id) REFERENCES transactions (id) ON DELETE CASCADE
      )
    ''');

    // 3. Messages / Chat
    await db.execute('''
      CREATE TABLE messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        role TEXT NOT NULL,
        message TEXT NOT NULL,
        created_at TEXT NOT NULL,
        metadata TEXT
      )
    ''');

    // 4. Currencies
    await db.execute('''
      CREATE TABLE currencies (
        code TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        symbol TEXT NOT NULL,
        rate_to_base REAL NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 5. Categories
    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        subcategories TEXT NOT NULL,
        icon_name TEXT,
        is_custom INTEGER DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 6. Users / Offline Session
    await db.execute('''
      CREATE TABLE users (
        id TEXT PRIMARY KEY,
        email TEXT,
        display_name TEXT,
        avatar_id INTEGER,
        plan TEXT NOT NULL DEFAULT 'Free',
        is_logged_in INTEGER DEFAULT 1,
        storage_used_mb REAL DEFAULT 0.0,
        storage_limit_mb REAL DEFAULT 100.0,
        ai_credits_used INTEGER DEFAULT 0,
        ai_credits_limit INTEGER DEFAULT 200,
        updated_at TEXT NOT NULL
      )
    ''');

    // 7. Sync Queue
    await _createSyncQueueTable(db);

    // 8. Seed baseline currencies
    await _seedDefaultCurrencies(db);

    // 9. Shared Ledger Tables
    await _createLedgerTables(db);
  }

  Future<void> _createSyncQueueTable(Database db) async {
    await db.execute('''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        action TEXT NOT NULL,
        payload TEXT,
        created_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createLedgerTables(Database db) async {
    // 1. Contacts (local alias + Firebase UID mapping)
    await db.execute('''
      CREATE TABLE contacts (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        original_name TEXT NOT NULL,
        custom_nickname TEXT NOT NULL,
        avatar_id INTEGER,
        cleared_at TEXT,
        last_seen_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 2. Groups
    await db.execute('''
      CREATE TABLE groups (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        badge_emoji INTEGER DEFAULT 0,
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 3. Group Members Join Table
    await db.execute('''
      CREATE TABLE group_members (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        group_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        display_name TEXT NOT NULL,
        joined_at TEXT NOT NULL,
        cleared_at TEXT, -- 👈 ISO8601 string timestamp
        last_seen_at TEXT,
        FOREIGN KEY (group_id) REFERENCES groups (id) ON DELETE CASCADE
      )
    ''');

    // 4. Shared Ledger Transactions (Used for 1-to-1 & Group splits)
    // Inside _createLedgerTables:
    await db.execute('''
      CREATE TABLE shared_transactions (
        id TEXT PRIMARY KEY,
        group_id TEXT,
        contact_id TEXT,
        title TEXT NOT NULL,
        total_amount REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'USD',
        exchange_rate REAL NOT NULL DEFAULT 1.0,
        base_amount REAL NOT NULL DEFAULT 0.0,
        paid_by_user_id TEXT NOT NULL,
        paid_by_name TEXT NOT NULL,
        split_type TEXT NOT NULL DEFAULT 'EQUAL',
        split_details TEXT, -- 👈 ADDED: stores JSON map like {"user_id": 20.0}
        update_history TEXT, -- JSON array of creation & edit audit snapshots
        is_settlement INTEGER DEFAULT 0,
        date TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (group_id) REFERENCES groups (id) ON DELETE CASCADE,
        FOREIGN KEY (contact_id) REFERENCES contacts (id) ON DELETE CASCADE
      )
    ''');

    // 5. Ledger Messages (Strictly local per-thread conversation)
    await db.execute('''
    CREATE TABLE ledger_messages (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      context_type TEXT NOT NULL,
      context_id TEXT NOT NULL,
      role TEXT NOT NULL,
      message TEXT NOT NULL,
      metadata TEXT,
      created_at TEXT NOT NULL
    )
  ''');
  }

  Future<void> _onUpgradeDB(Database db, int oldVersion, int newVersion) async {
    // Fresh version 1 baseline: all tables and columns are created in _createDB.
  }

  Future<void> _seedDefaultCurrencies(Database db) async {
    final now = DateTime.now().toIso8601String();
    final defaultCurrencies = [
      {
        'code': 'USD',
        'name': 'US Dollar',
        'symbol': '\$',
        'rate_to_base': 1.0,
        'updated_at': now,
      },
      {
        'code': 'INR',
        'name': 'Indian Rupee',
        'symbol': '₹',
        'rate_to_base': 0.012,
        'updated_at': now,
      },
      {
        'code': 'EUR',
        'name': 'Euro',
        'symbol': '€',
        'rate_to_base': 1.08,
        'updated_at': now,
      },
      {
        'code': 'GBP',
        'name': 'British Pound',
        'symbol': '£',
        'rate_to_base': 1.27,
        'updated_at': now,
      },
      {
        'code': 'AED',
        'name': 'UAE Dirham',
        'symbol': 'د.إ',
        'rate_to_base': 0.27,
        'updated_at': now,
      },
      {
        'code': 'CAD',
        'name': 'Canadian Dollar',
        'symbol': 'C\$',
        'rate_to_base': 0.73,
        'updated_at': now,
      },
      {
        'code': 'AUD',
        'name': 'Australian Dollar',
        'symbol': 'A\$',
        'rate_to_base': 0.65,
        'updated_at': now,
      },
    ];

    final batch = db.batch();
    for (var c in defaultCurrencies) {
      batch.insert(
        'currencies',
        c,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  // --- ATOMIC MUTATIONS & SYNC QUEUE ---

  Future<String> insertTransaction(TransactionModel transaction) async {
    final db = await instance.database;
    final String id = transaction.id ?? const Uuid().v4();
    final finalTransaction = transaction.copyWith(id: id);

    print("the next expected transaction id is " + id);

    return await db.transaction((txn) async {
      await txn.insert('transactions', finalTransaction.toMap());
      await _enqueueSyncAction(
        txn,
        entityType: 'transaction',
        entityId: id,
        action: 'CREATE',
        payload: finalTransaction.toMap(),
      );
      print("the id changed to " + id);
      return id;
    });
  }

  Future<String> insertTransactionWithAttachments(
    TransactionModel transaction,
    List<AttachmentModel> attachments,
  ) async {
    final db = await instance.database;
    final String transId = transaction.id ?? const Uuid().v4();
    final savedTransaction = transaction.copyWith(id: transId);

    return await db.transaction((txn) async {
      await txn.insert('transactions', savedTransaction.toMap());
      await _enqueueSyncAction(
        txn,
        entityType: 'transaction',
        entityId: transId,
        action: 'CREATE',
        payload: savedTransaction.toMap(),
      );

      for (var attachment in attachments) {
        final updatedAttachment = attachment.copyWith(transactionId: transId);
        final attachId = await txn.insert(
          'attachments',
          updatedAttachment.toMap(),
        );
        final savedAttachment = updatedAttachment.copyWith(id: attachId);

        // Inject the parent transaction's userId into the payload map
        final Map<String, dynamic> payload = savedAttachment.toMap();
        payload['user_id'] = savedTransaction.userId; // ✅ Injected

        await _enqueueSyncAction(
          txn,
          entityType: 'attachment',
          entityId: attachId.toString(),
          action: 'CREATE',
          payload: payload,
        );
      }
      return transId;
    });
  }

  Future<int> updateTransaction(TransactionModel transaction) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.update(
        'transactions',
        transaction.toMap(),
        where: 'id = ?',
        whereArgs: [transaction.id],
      );

      if (transaction.id != null) {
        await _enqueueSyncAction(
          txn,
          entityType: 'transaction',
          entityId: transaction.id!,
          action: 'UPDATE',
          payload: transaction.toMap(),
        );
      }
      return rows;
    });
  }

  Future<int> deleteTransaction(String id) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.delete(
        'transactions',
        where: 'id = ?',
        whereArgs: [id],
      );

      await _enqueueSyncAction(
        txn,
        entityType: 'transaction',
        entityId: id,
        action: 'DELETE',
      );
      return rows;
    });
  }

  // --- READ QUERIES ---

  Future<List<TransactionModel>> getTransactions() async {
    final db = await instance.database;
    final result = await db.query('transactions', orderBy: 'date DESC');

    List<TransactionModel> transactions = [];
    for (var map in result) {
      final transId = map['id']?.toString();
      List<AttachmentModel> attachments = [];
      if (transId != null) {
        attachments = await getAttachments(transId);
      }
      transactions.add(TransactionModel.fromMap(map, attachments: attachments));
    }
    return transactions;
  }

  Future<List<TransactionModel>> getTransactionsByDate(DateTime date) async {
    final db = await instance.database;
    final startDate = DateTime(date.year, date.month, date.day);
    final endDate = startDate.add(const Duration(days: 1));

    final result = await db.query(
      'transactions',
      where: 'date >= ? AND date < ?',
      whereArgs: [startDate.toIso8601String(), endDate.toIso8601String()],
      orderBy: 'date DESC',
    );

    List<TransactionModel> transactions = [];
    for (var map in result) {
      final transId = map['id']?.toString();
      List<AttachmentModel> attachments = [];
      if (transId != null) {
        attachments = await getAttachments(transId);
      }
      transactions.add(TransactionModel.fromMap(map, attachments: attachments));
    }
    return transactions;
  }

  Future<TransactionModel?> getTransactionById(String id) async {
    final db = await instance.database;
    final result = await db.query(
      'transactions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );

    if (result.isEmpty) return null;
    final attachments = await getAttachments(id);
    return TransactionModel.fromMap(result.first, attachments: attachments);
  }

  // --- QUEUE MANAGEMENT ---

  Future<List<SyncQueueItem>> getPendingSyncItems() async {
    final db = await instance.database;
    final result = await db.query('sync_queue', orderBy: 'id ASC');
    return result.map((map) => SyncQueueItem.fromMap(map)).toList();
  }

  Future<int> deleteSyncQueueItem(int id) async {
    final db = await instance.database;
    return await db.delete('sync_queue', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> clearStuckSyncQueueItem(int entityId) async {
    final db = await instance.database;
    return await db.delete(
      'sync_queue',
      where: 'entity_id = ?',
      whereArgs: [entityId],
    );
  }

  // --- ATTACHMENTS ---

  Future<List<Map<String, dynamic>>> getInvoicesWithMetadataRaw() async {
    final db = await instance.database;
    return await db.rawQuery('''
      SELECT 
        a.id, 
        a.transaction_id,
        a.file_name,
        a.local_path, 
        a.local_thumbnail_path,
        a.cloud_url,
        a.cloud_thumbnail_url,
        a.file_type,
        a.file_size,
        a.is_synced,
        a.is_deleted,
        a.created_at, 
        a.updated_at,
        t.category, 
        t.date 
      FROM attachments a
      LEFT JOIN transactions t ON a.transaction_id = t.id
      WHERE a.is_deleted = 0
      ORDER BY COALESCE(t.date, a.created_at) DESC
    ''');
  }

  Future<int> insertAttachment(AttachmentModel attachment) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final id = await txn.insert('attachments', attachment.toMap());
      final savedAttachment = attachment.copyWith(id: id);

      if (savedAttachment.transactionId != null &&
          savedAttachment.transactionId!.isNotEmpty) {
        await _enqueueSyncAction(
          txn,
          entityType: 'attachment',
          entityId: id.toString(),
          action: 'CREATE',
          payload: savedAttachment.toMap(),
        );
      }
      return id;
    });
  }

  Future<List<AttachmentModel>> getAttachments(String transactionId) async {
    final db = await instance.database;
    final result = await db.query(
      'attachments',
      where: 'transaction_id = ? AND is_deleted = ?',
      whereArgs: [transactionId, 0],
      orderBy: 'created_at DESC',
    );
    return result.map((map) => AttachmentModel.fromMap(map)).toList();
  }

  Future<int> updateAttachmentSyncStatus({
    required int id,
    required String cloudUrl,
    String? cloudThumbnailUrl,
  }) async {
    final db = await instance.database;
    return await db.update(
      'attachments',
      {
        'cloud_url': cloudUrl,
        'cloud_thumbnail_url': cloudThumbnailUrl,
        'is_synced': 1,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> updateAttachmentLocalPath({
    required int id,
    required String localPath,
  }) async {
    final db = await instance.database;
    return await db.update(
      'attachments',
      {'local_path': localPath, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> updateAttachmentLocalThumbnailPath({
    required int id,
    required String localThumbnailPath,
  }) async {
    final db = await instance.database;
    return await db.update(
      'attachments',
      {
        'local_thumbnail_path': localThumbnailPath,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteAttachment(int id) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.update(
        'attachments',
        {
          'is_deleted': 1,
          'is_synced': 0,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );

      await _enqueueSyncAction(
        txn,
        entityType: 'attachment',
        entityId: id.toString(),
        action: 'DELETE',
      );
      return rows;
    });
  }

  // --- ANALYTICS & SUMMARIES ---

  Future<Map<DateTime, double>> getDailyTotalsForMonth(DateTime month) async {
    final db = await instance.database;
    final String monthStr =
        "${month.year}-${month.month.toString().padLeft(2, '0')}";

    final List<Map<String, dynamic>> result = await db.rawQuery(
      '''
      SELECT 
        substr(date, 1, 10) as day_string,
        SUM(CASE WHEN LOWER(transaction_type) = 'income' THEN base_amount ELSE -base_amount END) as net_balance
      FROM transactions
      WHERE date LIKE ?
      GROUP BY substr(date, 1, 10)
    ''',
      ['$monthStr%'],
    );

    final Map<DateTime, double> dailyBalances = {};
    for (var row in result) {
      final String? dayStr = row['day_string'] as String?;
      final double? balance = row['net_balance'] as double?;

      if (dayStr != null && balance != null) {
        final parsedDate = DateTime.parse(dayStr);
        final normalizedKey = DateTime(
          parsedDate.year,
          parsedDate.month,
          parsedDate.day,
        );
        dailyBalances[normalizedKey] = balance;
      }
    }
    return dailyBalances;
  }

  Future<Map<String, double>> getMonthlySummary(int month, int year) async {
    final db = await instance.database;
    final String monthStr = "$year-${month.toString().padLeft(2, '0')}";

    final List<Map<String, dynamic>> result = await db.rawQuery(
      '''
      SELECT 
        SUM(CASE WHEN LOWER(transaction_type) = 'income' THEN base_amount ELSE 0 END) as total_income,
        SUM(CASE WHEN LOWER(transaction_type) = 'expense' THEN base_amount ELSE 0 END) as total_expense
      FROM transactions
      WHERE date LIKE ?
    ''',
      ['$monthStr%'],
    );

    double income = (result.first['total_income'] as num?)?.toDouble() ?? 0.0;
    double expense = (result.first['total_expense'] as num?)?.toDouble() ?? 0.0;

    return {'income': income, 'expense': expense, 'net': income - expense};
  }

  Future<Map<String, double>> getCategorySummary(int month, int year) async {
    final db = await instance.database;
    final String monthStr = "$year-${month.toString().padLeft(2, '0')}";

    final List<Map<String, dynamic>> result = await db.rawQuery(
      '''
      SELECT category, SUM(base_amount) as total_amount
      FROM transactions
      WHERE date LIKE ? AND LOWER(transaction_type) = 'expense'
      GROUP BY category
      ORDER BY total_amount DESC
    ''',
      ['$monthStr%'],
    );

    final Map<String, double> categoryMap = {};
    for (var row in result) {
      categoryMap[row['category'] as String? ?? 'Uncategorized'] =
          (row['total_amount'] as num).toDouble();
    }
    return categoryMap;
  }

  Future<Map<String, double>> getProfileSummary(int month, int year) async {
    final db = await instance.database;
    final String monthStr = "$year-${month.toString().padLeft(2, '0')}";

    final List<Map<String, dynamic>> result = await db.rawQuery(
      '''
      SELECT profile_type, SUM(base_amount) as total_amount
      FROM transactions
      WHERE date LIKE ? AND LOWER(transaction_type) = 'expense'
      GROUP BY profile_type
    ''',
      ['$monthStr%'],
    );

    final Map<String, double> profileMap = {};
    for (var row in result) {
      profileMap[row['profile_type'] as String? ?? 'Personal'] =
          (row['total_amount'] as num).toDouble();
    }
    return profileMap;
  }

  // --- MESSAGES ---

  Future<int> insertMessage(MessageModel message) async {
    final db = await instance.database;
    return await db.insert('messages', message.toMap());
  }

  Future<List<MessageModel>> getMessages() async {
    final db = await instance.database;
    final result = await db.query('messages', orderBy: 'created_at ASC');
    return result.map((map) => MessageModel.fromMap(map)).toList();
  }

  Future<void> clearAllMessages() async {
    final db = await instance.database;
    await db.delete('messages');
  }

  // --- CATEGORIES ---

  Future<List<Map<String, dynamic>>> getCategories() async {
    final db = await instance.database;
    return await db.query('categories', orderBy: 'id ASC');
  }

  Future<int> insertCategory(Map<String, dynamic> categoryMap) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final id = await txn.insert('categories', categoryMap);
      final payload = Map<String, dynamic>.from(categoryMap)..['id'] = id;

      await _enqueueSyncAction(
        txn,
        entityType: 'category',
        entityId: id.toString(),
        action: 'CREATE',
        payload: payload,
      );
      return id;
    });
  }

  Future<int> updateCategory(int id, Map<String, dynamic> categoryMap) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.update(
        'categories',
        categoryMap,
        where: 'id = ?',
        whereArgs: [id],
      );

      await _enqueueSyncAction(
        txn,
        entityType: 'category',
        entityId: id.toString(),
        action: 'UPDATE',
        payload: categoryMap,
      );
      return rows;
    });
  }

  Future<int> deleteCategory(int id) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.delete(
        'categories',
        where: 'id = ?',
        whereArgs: [id],
      );

      await _enqueueSyncAction(
        txn,
        entityType: 'category',
        entityId: id.toString(),
        action: 'DELETE',
      );
      return rows;
    });
  }

  Future<void> seedInitialCategories(
    List<Map<String, dynamic>> defaultCategories,
  ) async {
    final db = await instance.database;
    final batch = db.batch();
    for (var category in defaultCategories) {
      batch.insert(
        'categories',
        category,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await batch.commit(noResult: true);
  }

  // --- CURRENCIES ---

  Future<List<Map<String, dynamic>>> getCurrencies() async {
    final db = await instance.database;
    return await db.query('currencies', orderBy: 'code ASC');
  }

  Future<void> updateCurrencyRate(String code, double rateToBase) async {
    final db = await instance.database;
    await db.update(
      'currencies',
      {
        'rate_to_base': rateToBase,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'code = ?',
      whereArgs: [code],
    );
  }

  // --- SYNC QUEUE HELPER ---

  Future<void> _enqueueSyncAction(
    DatabaseExecutor txn, {
    String entityType = 'transaction',
    required String entityId,
    required String action,
    Map<String, dynamic>? payload,
  }) async {
    final existingQueue = await txn.query(
      'sync_queue',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [entityType, entityId],
      orderBy: 'id ASC',
    );

    if (existingQueue.isEmpty) {
      await txn.insert('sync_queue', {
        'entity_type': entityType,
        'entity_id': entityId,
        'action': action,
        'payload': payload != null ? jsonEncode(payload) : null,
        'created_at': DateTime.now().toIso8601String(),
      });
      return;
    }

    final existingItem = existingQueue.first;
    final int existingId = existingItem['id'] as int;
    final String existingAction = existingItem['action'] as String;

    if (action == 'UPDATE') {
      if (existingAction == 'CREATE' || existingAction == 'UPDATE') {
        await txn.update(
          'sync_queue',
          {'payload': jsonEncode(payload)},
          where: 'id = ?',
          whereArgs: [existingId],
        );
      }
    } else if (action == 'DELETE') {
      if (existingAction == 'CREATE') {
        await txn.delete(
          'sync_queue',
          where: 'id = ?',
          whereArgs: [existingId],
        );
      } else if (existingAction == 'UPDATE') {
        await txn.update(
          'sync_queue',
          {
            'action': 'DELETE',
            'payload': null,
            'created_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [existingId],
        );
      }
    } else if (action == 'EXIT') {
      if (existingAction == 'CREATE') {
        await txn.delete(
          'sync_queue',
          where: 'id = ?',
          whereArgs: [existingId],
        );
      } else {
        await txn.update(
          'sync_queue',
          {
            'action': 'EXIT',
            'payload': payload != null ? jsonEncode(payload) : null,
            'created_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [existingId],
        );
      }
    }
  }

  // --- USER SESSION (OFFLINE AUTH) ---

  Future<void> saveUserSession({
    required String uid,
    String? email,
    String? displayName,
    int? avatarId,
    String? photoUrl,
    double? storageUsedMb,
    double? storageLimitMb,
    int? aiCreditsUsed,
    int? aiCreditsLimit,
  }) async {
    final db = await instance.database;
    await db.insert('users', {
      'id': uid,
      'email': email,
      'display_name': displayName,
      'avatar_id': avatarId ?? 1,
      'is_logged_in': 1,
      if (storageUsedMb != null) 'storage_used_mb': storageUsedMb,
      if (storageLimitMb != null) 'storage_limit_mb': storageLimitMb,
      if (aiCreditsUsed != null) 'ai_credits_used': aiCreditsUsed,
      if (aiCreditsLimit != null) 'ai_credits_limit': aiCreditsLimit,
      'updated_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  
  
  Future<void> updateUserAiCredits({
    required String uid,
    required int aiCreditsUsed,
    int? aiCreditsLimit,
  }) async {
    final db = await instance.database;
    final Map<String, dynamic> values = {
      'ai_credits_used': aiCreditsUsed,
      'updated_at': DateTime.now().toIso8601String(),
    };

    if (aiCreditsLimit != null) {
      values['ai_credits_limit'] = aiCreditsLimit;
    }

    await db.update('users', values, where: 'id = ?', whereArgs: [uid]);
  }

  Future<void> updateUserStorageStats({
    required String uid,
    required double storageUsedMb,
    double? storageLimitMb,
  }) async {
    final db = await instance.database;
    final Map<String, dynamic> values = {
      'storage_used_mb': storageUsedMb,
      'updated_at': DateTime.now().toIso8601String(),
    };

    if (storageLimitMb != null) {
      values['storage_limit_mb'] = storageLimitMb;
    }

    await db.update('users', values, where: 'id = ?', whereArgs: [uid]);
  }

  Future<void> updateUserSubscriptionPlan({
    required String uid,
    required String plan,
  }) async {
    final db = await instance.database;

    final ({double storageLimitMb, int aiCreditsLimit}) quotas = switch (plan) {
      'Pro' => (storageLimitMb: 204800.0, aiCreditsLimit: 50000),      // 200 GB
      'Personal' => (storageLimitMb: 51200.0, aiCreditsLimit: 10000), // 50 GB
      _ => (storageLimitMb: 100.0, aiCreditsLimit: 200),              // Free (100 MB)
    };

    await db.update(
      'users',
      {
        'plan': plan,
        'storage_limit_mb': quotas.storageLimitMb,
        'ai_credits_limit': quotas.aiCreditsLimit,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [uid],
    );
  }

  Future<Map<String, dynamic>?> getActiveUserSession() async {
    final db = await instance.database;
    final results = await db.query(
      'users',
      where: 'is_logged_in = ?',
      whereArgs: [1],
      limit: 1,
    );
    if (results.isNotEmpty) return results.first;
    return null;
  }

  Future<void> clearUserSession() async {
    final db = await instance.database;
    await db.delete('users');
  }

 Future<void> deleteEntireDatabase() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }

    const fileName = 'expilio.db';
    String path;

    if (kIsWeb) {
      path = fileName;
    } else if (!kIsWeb &&
        (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final dbPath = await databaseFactory.getDatabasesPath();
      path = join(dbPath, fileName);
    } else {
      final dbPath = await getDatabasesPath();
      path = join(dbPath, fileName);
    }

    await databaseFactory.deleteDatabase(path);
  }

  /// Bulk insert/update transactions and attachments from the cloud without triggering sync_queue entries
  Future<void> hydrateDatabaseFromRemote({
    required List<TransactionModel> transactions,
    required List<AttachmentModel> attachments,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();

      for (final tx in transactions) {
        batch.insert(
          'transactions',
          tx.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final att in attachments) {
        final m = att.toMap();
        batch.rawInsert(
          '''
          INSERT INTO attachments (
            id, transaction_id, file_name, local_path, local_thumbnail_path,
            cloud_url, cloud_thumbnail_url, file_type, file_size,
            is_synced, is_deleted, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            transaction_id = excluded.transaction_id,
            file_name = excluded.file_name,
            local_path = COALESCE(NULLIF(excluded.local_path, ''), attachments.local_path),
            local_thumbnail_path = COALESCE(NULLIF(excluded.local_thumbnail_path, ''), attachments.local_thumbnail_path),
            cloud_url = excluded.cloud_url,
            cloud_thumbnail_url = excluded.cloud_thumbnail_url,
            file_type = excluded.file_type,
            file_size = CASE WHEN excluded.file_size > 0 THEN excluded.file_size ELSE attachments.file_size END,
            is_synced = excluded.is_synced,
            is_deleted = excluded.is_deleted,
            updated_at = excluded.updated_at
          ''',
          [
            m['id'],
            m['transaction_id'],
            m['file_name'],
            m['local_path'],
            m['local_thumbnail_path'],
            m['cloud_url'],
            m['cloud_thumbnail_url'],
            m['file_type'],
            m['file_size'] ?? 0,
            m['is_synced'],
            m['is_deleted'],
            m['created_at'],
            m['updated_at'],
          ],
        );
      }

      await batch.commit(noResult: true);
    });
  }

  /// Clears user-specific tables upon logout so new sessions start clean
  Future<void> clearAllUserData() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('transactions');
      await txn.delete('attachments');
      await txn.delete('sync_queue');
      await txn.delete('messages');
      await txn.delete('users');
      // Shared ledger additions:
      await txn.delete('shared_transactions');
      await txn.delete('group_members');
      await txn.delete('groups');
      await txn.delete('contacts');
      await txn.delete(
        'ledger_messages',
      ); // 👈 Add so conversation clears cleanly on sign-out
    });
  }

  // --- CONTACTS ---

  Future<String> insertContact(ContactModel contact) async {
    final db = await instance.database;
    final String id = contact.id ?? const Uuid().v4();
    final newContact = contact.copyWith(id: id);

    return await db.transaction((txn) async {
      await txn.insert('contacts', newContact.toMap());
      await _enqueueSyncAction(
        txn,
        entityType: 'contact',
        entityId: id,
        action: 'CREATE',
        payload: newContact.toMap(),
      );
      return id;
    });
  }

  Future<List<ContactModel>> getContacts() async {
    final db = await instance.database;
    final result = await db.query(
      'contacts',
      orderBy: 'custom_nickname ASC, original_name ASC',
    );
    return result.map((map) => ContactModel.fromMap(map)).toList();
  }

  Future<ContactModel?> getContactById(String id) async {
    final db = await instance.database;
    final result = await db.query(
      'contacts',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (result.isEmpty) return null;
    return ContactModel.fromMap(result.first);
  }

  Future<int> updateContact(ContactModel contact) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.update(
        'contacts',
        contact.toMap(),
        where: 'id = ?',
        whereArgs: [contact.id],
      );

      if (contact.id != null) {
        await _enqueueSyncAction(
          txn,
          entityType: 'contact',
          entityId: contact.id!,
          action: 'UPDATE',
          payload: contact.toMap(),
        );
      }
      return rows;
    });
  }

  Future<int> deleteContact(String id) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      await txn.rawQuery('PRAGMA foreign_keys = OFF');
      final rows = await txn.delete(
        'contacts',
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.rawQuery('PRAGMA foreign_keys = ON');

      await _enqueueSyncAction(
        txn,
        entityType: 'contact',
        entityId: id,
        action: 'DELETE',
      );
      return rows;
    });
  }

  /// Removes a contact row locally from remote sync without enqueuing a new
  /// sync_queue DELETE action or cascade-deleting past shared_transactions.
  Future<int> deleteContactFromRemoteSync(String idOrUserId) async {
    final cleanId = idOrUserId.trim();
    if (cleanId.isEmpty) return 0;

    final db = await instance.database;
    return await db.transaction((txn) async {
      await txn.rawQuery('PRAGMA foreign_keys = OFF');
      final rows = await txn.delete(
        'contacts',
        where: 'id = ? OR user_id = ?',
        whereArgs: [cleanId, cleanId],
      );
      await txn.rawQuery('PRAGMA foreign_keys = ON');
      return rows;
    });
  }

  /// Sets the cleared_at cutoff timestamp for a 1-on-1 contact
  /// and enqueues an UPDATE action for cloud synchronization.
  Future<int> updateContactClearedAt({
    required String contactId,
    required DateTime clearedAt,
  }) async {
    final db = await instance.database;
    final String nowIso = DateTime.now().toIso8601String();
    final String clearedIso = clearedAt.toIso8601String();

    return await db.transaction((txn) async {
      // 1. Update local SQLite row
      final rows = await txn.update(
        'contacts',
        {'cleared_at': clearedIso, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: [contactId],
      );

      // 2. Fetch the updated row to generate the sync payload
      final updatedRows = await txn.query(
        'contacts',
        where: 'id = ?',
        whereArgs: [contactId],
        limit: 1,
      );

      if (updatedRows.isNotEmpty) {
        final contactMap = updatedRows.first;

        await _enqueueSyncAction(
          txn,
          entityType: 'contact',
          entityId: contactId,
          action: 'UPDATE',
          payload: contactMap,
        );
      }

      return rows;
    });
  }

  // --- GROUPS & GROUP MEMBERS ---

  /// Creates a group and inserts all initial members within a single atomic transaction.
  /// Also enqueues sync actions for both the group and its members.
  Future<String> insertGroup(
    GroupModel group,
    List<GroupMemberModel> members,
  ) async {
    final db = await instance.database;
    final String groupId = group.id ?? const Uuid().v4();
    final newGroup = group.copyWith(id: groupId);

    return await db.transaction((txn) async {
      // 1. Insert Group record
      await txn.insert('groups', newGroup.toMap());
      await _enqueueSyncAction(
        txn,
        entityType: 'group',
        entityId: groupId,
        action: 'CREATE',
        payload: newGroup.toMap(),
      );

      // 2. Insert initial members
      for (final member in members) {
        final memberWithGroupId = member.copyWith(groupId: groupId);
        final memberId = await txn.insert(
          'group_members',
          memberWithGroupId.toMap(),
        );

        final savedMember = memberWithGroupId.copyWith(id: memberId);
        await _enqueueSyncAction(
          txn,
          entityType: 'group_member',
          entityId: memberId.toString(),
          action: 'CREATE',
          payload: savedMember.toMap(),
        );
      }

      return groupId;
    });
  }

  /// Fetches all groups along with their attached member lists.
  Future<List<GroupModel>> getGroups() async {
    final db = await instance.database;
    final results = await db.query('groups', orderBy: 'created_at DESC');

    final List<GroupModel> groups = [];
    for (final map in results) {
      final groupId = map['id']?.toString();
      List<GroupMemberModel> members = [];
      if (groupId != null) {
        members = await getGroupMembers(groupId);
      }
      groups.add(GroupModel.fromMap(map, members: members));
    }
    return groups;
  }

  /// Fetches a single group by ID with its members.
  Future<GroupModel?> getGroupById(String id) async {
    final db = await instance.database;
    final result = await db.query(
      'groups',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );

    if (result.isEmpty) return null;
    final members = await getGroupMembers(id);
    return GroupModel.fromMap(result.first, members: members);
  }

  /// Fetches all members belonging to a specific group, resolving live contact names if available.
  Future<List<GroupMemberModel>> getGroupMembers(String groupId) async {
    final db = await instance.database;
    final result = await db.rawQuery('''
      SELECT 
        gm.id,
        gm.group_id,
        gm.user_id,
        COALESCE(
          NULLIF(TRIM(c.custom_nickname), ''),
          NULLIF(TRIM(c.original_name), ''),
          gm.display_name
        ) AS display_name,
        gm.joined_at,
        gm.cleared_at,
        gm.last_seen_at
      FROM group_members gm
      LEFT JOIN contacts c ON gm.user_id = c.user_id
      WHERE gm.group_id = ?
      ORDER BY gm.joined_at ASC
    ''', [groupId]);

    return result.map((m) => GroupMemberModel.fromMap(m)).toList();
  }
  
  /// Adds a single new member to an existing group.
  Future<int> addMemberToGroup(GroupMemberModel member) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final memberId = await txn.insert('group_members', member.toMap());
      final savedMember = member.copyWith(id: memberId);

      await _enqueueSyncAction(
        txn,
        entityType: 'group_member',
        entityId: memberId.toString(),
        action: 'CREATE',
        payload: savedMember.toMap(),
      );
      return memberId;
    });
  }

  /// Removes a single member from a group.
  Future<int> removeMemberFromGroup(int memberId) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.delete(
        'group_members',
        where: 'id = ?',
        whereArgs: [memberId],
      );

      await _enqueueSyncAction(
        txn,
        entityType: 'group_member',
        entityId: memberId.toString(),
        action: 'DELETE',
      );
      return rows;
    });
  }

  /// Updates group metadata and synchronizes member additions/removals.
  Future<int> updateGroup(
    GroupModel group,
    List<GroupMemberModel> members,
  ) async {
    final db = await instance.database;
    final String groupId = group.id!;

    return await db.transaction((txn) async {
      // 1. Update group row
      final rows = await txn.update(
        'groups',
        group.toMap(),
        where: 'id = ?',
        whereArgs: [groupId],
      );

      // Enqueue group UPDATE sync
      await _enqueueSyncAction(
        txn,
        entityType: 'group',
        entityId: groupId,
        action: 'UPDATE',
        payload: group.toMap(),
      );

      // 2. Fetch existing members currently in SQLite
      final existingRows = await txn.query(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
      final existingMembers = existingRows
          .map((m) => GroupMemberModel.fromMap(m))
          .toList();

      final newMemberUserIds = members.map((m) => m.userId).toSet();
      final existingMemberUserIds = existingMembers
          .map((m) => m.userId)
          .toSet();

      // 3. Remove members no longer in the list
      for (final existing in existingMembers) {
        if (!newMemberUserIds.contains(existing.userId)) {
          if (existing.id != null) {
            await txn.delete(
              'group_members',
              where: 'id = ?',
              whereArgs: [existing.id],
            );

            await _enqueueSyncAction(
              txn,
              entityType: 'group_member',
              entityId: existing.id.toString(),
              action: 'DELETE',
            );
          }
        }
      }

      // 4. Add newly selected members
      for (final member in members) {
        if (!existingMemberUserIds.contains(member.userId)) {
          final memberWithGroupId = member.copyWith(groupId: groupId);
          final memberId = await txn.insert(
            'group_members',
            memberWithGroupId.toMap(),
          );

          final savedMember = memberWithGroupId.copyWith(id: memberId);
          await _enqueueSyncAction(
            txn,
            entityType: 'group_member',
            entityId: memberId.toString(),
            action: 'CREATE',
            payload: savedMember.toMap(),
          );
        }
      }

      return rows;
    });
  }

  /// Deletes a group. Due to SQLite foreign key cascades,
  /// associated group_members and group transactions will be deleted automatically.
  Future<int> deleteGroup(String id) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.delete('groups', where: 'id = ?', whereArgs: [id]);

      await _enqueueSyncAction(
        txn,
        entityType: 'group',
        entityId: id,
        action: 'DELETE',
      );
      return rows;
    });
  }

  /// Removes the group locally for the exiting user and enqueues an EXIT action
  /// so the backend removes their membership (or deletes the group if last member).
  Future<int> exitGroup({
    required String groupId,
    required String userId,
  }) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.delete(
        'groups',
        where: 'id = ?',
        whereArgs: [groupId],
      );

      await _enqueueSyncAction(
        txn,
        entityType: 'group',
        entityId: groupId,
        action: 'EXIT',
        payload: {
          'group_id': groupId,
          'user_id': userId,
        },
      );
      return rows;
    });
  }

  /// Sets the cleared_at cutoff timestamp for a specific member in a group
  /// and enqueues an UPDATE action for cloud synchronization.
  Future<int> updateGroupMemberClearedAt({
    required String groupId,
    required String userId,
    required DateTime clearedAt,
  }) async {
    final db = await instance.database;
    final String isoDate = clearedAt.toIso8601String();

    return await db.transaction((txn) async {
      // 1. Update the member row in local SQLite
      final rows = await txn.update(
        'group_members',
        {'cleared_at': isoDate},
        where: 'group_id = ? AND user_id = ?',
        whereArgs: [groupId, userId],
      );

      // 2. Fetch the updated row to build the sync payload
      final updatedRows = await txn.query(
        'group_members',
        where: 'group_id = ? AND user_id = ?',
        whereArgs: [groupId, userId],
        limit: 1,
      );

      if (updatedRows.isNotEmpty) {
        final memberMap = updatedRows.first;
        final memberId = memberMap['id'].toString();

        await _enqueueSyncAction(
          txn,
          entityType: 'group_member',
          entityId: memberId,
          action: 'UPDATE',
          payload: memberMap,
        );
      }

      return rows;
    });
  }

  // --- SHARED TRANSACTIONS & SETTLEMENTS ---

  /// Inserts a shared transaction (or settlement payment), appends an initial
  /// 'created' audit entry if none is present, and records it in the sync queue.
  Future<String> insertSharedTransaction(
    SharedTransactionModel transaction, {
    String? actorId,
    String? actorName,
  }) async {
    final db = await instance.database;
    final String id = transaction.id ?? const Uuid().v4();
    final DateTime now = DateTime.now().toUtc();

    final List<SharedTransactionAuditEntry> history =
        transaction.updateHistory.isNotEmpty
        ? List<SharedTransactionAuditEntry>.from(transaction.updateHistory)
        : [
            SharedTransactionAuditEntry(
              action: 'created',
              byId: actorId ?? transaction.paidByUserId,
              byName: actorName ?? transaction.paidByName,
              at: now,
              amount: transaction.totalAmount,
              splits: transaction.splitDetails ?? const {},
            ),
          ];

    final newTransaction = transaction.copyWith(
      id: id,
      updateHistory: history,
    );

    return await db.transaction((txn) async {
      await txn.insert('shared_transactions', newTransaction.toMap());
      await _enqueueSyncAction(
        txn,
        entityType: 'shared_transaction',
        entityId: id,
        action: 'CREATE',
        payload: newTransaction.toMap(),
      );
      return id;
    });
  }

  /// Fetches all transactions belonging to a specific group (ordered newest first).
  Future<List<SharedTransactionModel>> getSharedTransactionsByGroup(
    String groupId,
  ) async {
    final db = await instance.database;
    final results = await db.query(
      'shared_transactions',
      where: 'group_id = ?',
      whereArgs: [groupId],
      orderBy: 'date DESC, created_at DESC',
    );
    return results.map((map) => SharedTransactionModel.fromMap(map)).toList();
  }

  /// Fetches shared transactions for a group created after the current user's cleared_at cutoff.
  Future<List<SharedTransactionModel>> getSharedTransactionsByGroupForUser({
    required String groupId,
    required String currentUserId,
  }) async {
    final db = await instance.database;

    // 1. Fetch current user's cleared_at timestamp in this group
    final memberRows = await db.query(
      'group_members',
      columns: ['cleared_at'],
      where: 'group_id = ? AND user_id = ?',
      whereArgs: [groupId, currentUserId],
      limit: 1,
    );

    String? cutoffStr;
    if (memberRows.isNotEmpty) {
      cutoffStr = memberRows.first['cleared_at'] as String?;
    }

    // 2. Query only transactions after the cutoff if present
    final List<Map<String, Object?>> results;
    if (cutoffStr != null && cutoffStr.isNotEmpty) {
      results = await db.query(
        'shared_transactions',
        where: 'group_id = ? AND (date > ? OR updated_at > ?)',
        whereArgs: [groupId, cutoffStr, cutoffStr],
        orderBy: 'date DESC, created_at DESC',
      );
    } else {
      results = await db.query(
        'shared_transactions',
        where: 'group_id = ?',
        whereArgs: [groupId],
        orderBy: 'date DESC, created_at DESC',
      );
    }

    return results.map((map) => SharedTransactionModel.fromMap(map)).toList();
  }

  /// Fetches all 1-to-1 shared transactions for a specific contact (ordered newest first).
  /*Future<List<SharedTransactionModel>> getSharedTransactionsByContact(
    String contactId,
  ) async {
    final db = await instance.database;
    final results = await db.query(
      'shared_transactions',
      where: 'contact_id = ?',
      whereArgs: [contactId],
      orderBy: 'date DESC, created_at DESC',
    );
    return results.map((map) => SharedTransactionModel.fromMap(map)).toList();
  }*/

  /// Fetches all 1-to-1 shared transactions for a specific contact after cleared_at cutoff.
  Future<List<SharedTransactionModel>> getSharedTransactionsByContact(
    String contactId,
  ) async {
    final db = await instance.database;

    // 1. Check if a cutoff exists for this contact
    final contactRows = await db.query(
      'contacts',
      columns: ['cleared_at'],
      where: 'id = ?',
      whereArgs: [contactId],
      limit: 1,
    );

    String? cutoffStr;
    if (contactRows.isNotEmpty) {
      cutoffStr = contactRows.first['cleared_at'] as String?;
    }

    // 2. Query only transactions after the cutoff if present
    final List<Map<String, Object?>> results;
    if (cutoffStr != null && cutoffStr.isNotEmpty) {
      results = await db.query(
        'shared_transactions',
        where: 'contact_id = ? AND (date > ? OR updated_at > ?)',
        whereArgs: [contactId, cutoffStr, cutoffStr],
        orderBy: 'date DESC, created_at DESC',
      );
    } else {
      results = await db.query(
        'shared_transactions',
        where: 'contact_id = ?',
        whereArgs: [contactId],
        orderBy: 'date DESC, created_at DESC',
      );
    }

    return results.map((map) => SharedTransactionModel.fromMap(map)).toList();
  }

  /// Fetches a single shared transaction by its ID.
  Future<SharedTransactionModel?> getSharedTransactionById(String id) async {
    final db = await instance.database;
    final results = await db.query(
      'shared_transactions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (results.isEmpty) return null;
    return SharedTransactionModel.fromMap(results.first);
  }

  /// Updates an existing shared transaction and appends an 'edited' audit entry
  /// when local edit metadata (actorId/actorName) is supplied.
  Future<int> updateSharedTransaction(
    SharedTransactionModel transaction, {
    String? actorId,
    String? actorName,
    bool appendEditHistory = true,
  }) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      SharedTransactionModel finalTx = transaction;

      if (appendEditHistory &&
          transaction.id != null &&
          actorId != null &&
          actorName != null) {
        final existingRows = await txn.query(
          'shared_transactions',
          columns: ['update_history'],
          where: 'id = ?',
          whereArgs: [transaction.id],
          limit: 1,
        );

        debugPrint(
          '[AUDIT-RAW-DB] tx=${transaction.id} rows=${existingRows.length} raw=${existingRows.isNotEmpty ? existingRows.first['update_history'] : null}',
        );

        final previousHistory = existingRows.isNotEmpty
            ? SharedTransactionModel.parseHistory(
                existingRows.first['update_history'],
              )
            : <SharedTransactionAuditEntry>[];

        final prevLastEntry =
            previousHistory.isNotEmpty ? previousHistory.last : null;

        final List<SharedTransactionAuditEntry> history = [
          ...previousHistory,
          SharedTransactionAuditEntry(
            action: 'edited',
            byId: actorId,
            byName: actorName,
            at: DateTime.now().toUtc(),
            amount: transaction.totalAmount,
            splits: transaction.splitDetails ?? const {},
          ),
        ];

        debugPrint(
          '[AUDIT] tx=${transaction.id} '
          'prevLastBy=${prevLastEntry?.byName ?? "none"} '
          'newLastBy=$actorName '
          'prevAmount=${prevLastEntry?.amount} '
          'newAmount=${transaction.totalAmount} '
          'prevCount=${previousHistory.length} '
          'prev=${previousHistory.map((e) => '${e.action}:${e.byName}:${e.amount}').toList()} '
          'newCount=${history.length} '
          'new=${history.map((e) => '${e.action}:${e.byName}:${e.amount}').toList()}',
        );

        finalTx = transaction.copyWith(updateHistory: history);
      }

      final Map<String, dynamic> txMap = finalTx.toMap();
      final rows = await txn.update(
        'shared_transactions',
        txMap,
        where: 'id = ?',
        whereArgs: [finalTx.id],
      );

      if (finalTx.id != null) {
        await _enqueueSyncAction(
          txn,
          entityType: 'shared_transaction',
          entityId: finalTx.id!,
          action: 'UPDATE',
          payload: txMap,
        );
      }
      return rows;
    });
  }
  
  
  /// Deletes a shared transaction and enqueues the sync action.
  Future<int> deleteSharedTransaction(String id) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      final rows = await txn.delete(
        'shared_transactions',
        where: 'id = ?',
        whereArgs: [id],
      );

      if (rows > 0) {
        await _enqueueSyncAction(
          txn,
          entityType: 'shared_transaction',
          entityId: id,
          action: 'DELETE',
        );
      }
      return rows;
    });
  }

  // Inside DatabaseHelper:
  Future<void> hydrateContactsFromRemote(
    List<Map<String, dynamic>> remoteContacts,
  ) async {
    final db = await database;
    final Set<String> activeRemoteKeys = <String>{};

    await db.transaction((txn) async {
      await txn.rawQuery('PRAGMA foreign_keys = OFF');

      final batch = txn.batch();
      for (final contact in remoteContacts) {
        final String idVal = (contact['id'] ?? '').toString().trim();
        final String uidVal = (contact['user_id'] ?? '').toString().trim();
        if (idVal.isNotEmpty) activeRemoteKeys.add(idVal);
        if (uidVal.isNotEmpty) activeRemoteKeys.add(uidVal);

        final int? avatarId = contact['avatar_id'] is int
            ? contact['avatar_id'] as int
            : int.tryParse(contact['avatar_id']?.toString() ?? '');

        batch.rawInsert(
          '''
      INSERT INTO contacts (id, user_id, original_name, custom_nickname, avatar_id, cleared_at, last_seen_at, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        original_name = excluded.original_name,
        custom_nickname = excluded.custom_nickname,
        avatar_id = excluded.avatar_id,
        cleared_at = COALESCE(excluded.cleared_at, contacts.cleared_at),
        last_seen_at = COALESCE(excluded.last_seen_at, contacts.last_seen_at),
        updated_at = excluded.updated_at
    ''',
          [
            contact['id'],
            contact['user_id'],
            contact['original_name'],
            contact['custom_nickname'],
            avatarId,
            contact['cleared_at'],
            contact['last_seen_at'],
            contact['created_at'],
            contact['updated_at'],
          ],
        );
      }

      await batch.commit(noResult: true);

      // Remove local contacts absent from the active server list (including when empty)
      final localRows = await txn.query('contacts', columns: ['id', 'user_id']);
      for (final row in localRows) {
        final String localId = (row['id'] ?? '').toString().trim();
        final String localUid = (row['user_id'] ?? '').toString().trim();
        final bool stillActive =
            (localId.isNotEmpty && activeRemoteKeys.contains(localId)) ||
            (localUid.isNotEmpty && activeRemoteKeys.contains(localUid));

        if (!stillActive && localId.isNotEmpty) {
          await txn.delete(
            'contacts',
            where: 'id = ?',
            whereArgs: [localId],
          );
        }
      }

      await txn.rawQuery('PRAGMA foreign_keys = ON');
    });
  }

  /// Bulk insert/update shared transactions from the cloud without triggering sync_queue,
  /// merging and preserving any local audit history entries.
  Future<void> hydrateSharedTransactionsFromRemote(
    List<SharedTransactionModel> transactions,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final tx in transactions) {
        SharedTransactionModel mergedTx = tx;

        if (tx.id != null && tx.id!.isNotEmpty) {
          final existingRows = await txn.query(
            'shared_transactions',
            columns: ['update_history'],
            where: 'id = ?',
            whereArgs: [tx.id],
            limit: 1,
          );

          if (existingRows.isNotEmpty) {
            final localHistory = SharedTransactionModel.parseHistory(
              existingRows.first['update_history'],
            );
            final remoteHistory = tx.updateHistory;

            final Map<String, SharedTransactionAuditEntry> mergedByKey = {};
            for (final entry in [...localHistory, ...remoteHistory]) {
              final key =
                  '${entry.action}|${entry.byId}|${entry.at.toUtc().toIso8601String()}|${entry.amount}';
              mergedByKey[key] = entry;
            }

            final mergedHistory = mergedByKey.values.toList()
              ..sort((a, b) => a.at.compareTo(b.at));

            mergedTx = tx.copyWith(updateHistory: mergedHistory);
          }
        }

        await txn.insert(
          'shared_transactions',
          mergedTx.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
  
  /// Bulk insert/update groups and their members from the cloud without triggering sync_queue
  Future<void> hydrateGroupsFromRemote(List<GroupModel> groups) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final group in groups) {
        final groupId = group.id;
        if (groupId == null || groupId.isEmpty) continue;

        final groupRow = Map<String, dynamic>.from(group.toMap())
          ..['id'] = groupId;

        await txn.insert(
          'groups',
          groupRow,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        final remoteUserIds = <String>{};

        for (final member in group.members) {
          final userId = member.userId.trim();
          if (userId.isEmpty) continue;
          remoteUserIds.add(userId);

          final existing = await txn.query(
            'group_members',
            columns: ['id', 'cleared_at', 'last_seen_at'],
            where: 'group_id = ? AND user_id = ?',
            whereArgs: [groupId, userId],
            limit: 1,
          );

          final joinedAtIso = member.joinedAt.toIso8601String();
          final clearedAtIso =
              member.clearedAt?.toIso8601String() ??
              (existing.isNotEmpty
                  ? existing.first['cleared_at'] as String?
                  : null);
          final lastSeenAtIso =
              member.lastSeenAt?.toIso8601String() ??
              (existing.isNotEmpty
                  ? existing.first['last_seen_at'] as String?
                  : null);

          if (existing.isNotEmpty) {
            await txn.update(
              'group_members',
              {
                'display_name': member.displayName,
                'joined_at': joinedAtIso,
                'cleared_at': clearedAtIso,
                'last_seen_at': lastSeenAtIso,
              },
              where: 'id = ?',
              whereArgs: [existing.first['id']],
            );
          } else {
            await txn.insert('group_members', {
              'group_id': groupId,
              'user_id': userId,
              'display_name': member.displayName,
              'joined_at': joinedAtIso,
              'cleared_at': clearedAtIso,
              'last_seen_at': lastSeenAtIso,
            });
          }
        }

        // Clean up stale members for this group that are no longer on the server
        final currentMembers = await txn.query(
          'group_members',
          columns: ['id', 'user_id'],
          where: 'group_id = ?',
          whereArgs: [groupId],
        );

        for (final row in currentMembers) {
          final uid = (row['user_id'] as String?) ?? '';
          if (uid.isNotEmpty && !remoteUserIds.contains(uid)) {
            await txn.delete(
              'group_members',
              where: 'id = ?',
              whereArgs: [row['id']],
            );
          }
        }
      }
    });
  }

  // --- LEDGER MESSAGES ---

  Future<int> insertLedgerMessage({
    required String contextType,
    required String contextId,
    required String role,
    required String message,
    Map<String, dynamic>? metadata,
  }) async {
    final db = await instance.database;
    return await db.insert('ledger_messages', {
      'context_type': contextType,
      'context_id': contextId,
      'role': role,
      'message': message,
      'metadata': metadata != null ? jsonEncode(metadata) : null,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getLedgerMessages({
    required String contextType,
    required String contextId,
  }) async {
    final db = await instance.database;
    return await db.query(
      'ledger_messages',
      where: 'context_type = ? AND context_id = ?',
      whereArgs: [contextType, contextId],
      orderBy: 'created_at ASC',
    );
  }

  Future<void> clearLedgerMessages({
    required String contextType,
    required String contextId,
  }) async {
    final db = await instance.database;
    await db.delete(
      'ledger_messages',
      where: 'context_type = ? AND context_id = ?',
      whereArgs: [contextType, contextId],
    );
  }

  Future<void> clearSyncQueue() async {
    final db = await database;
    await db.delete('sync_queue');
    debugPrint('🧹 [SYNC] sync_queue wiped clean.');
  }

  Future<int> updateActiveUserProfile({
    required String displayName,
    int? avatarId,
    String? userId,
  }) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();

    final values = <String, dynamic>{
      'display_name': displayName,
      'updated_at': now,
    };
    if (avatarId != null) {
      values['avatar_id'] = avatarId;
    }

    // 1. Try updating by specific userId if provided
    if (userId != null && userId.isNotEmpty) {
      final rows = await db.update(
        'users',
        values,
        where: 'id = ?',
        whereArgs: [userId],
      );
      if (rows > 0) return rows;
    }

    // 2. Try updating active logged-in row
    int rows = await db.update(
      'users',
      values,
      where: 'is_logged_in = ?',
      whereArgs: [1],
    );
    if (rows > 0) return rows;

    // 3. Try updating any existing user row
    rows = await db.update('users', values);
    if (rows > 0) return rows;

    // 4. Fallback insert if table has 0 rows (uses provided userId or fallback ID)
    final targetId = (userId != null && userId.isNotEmpty)
        ? userId
        : 'local_user';
    await db.insert('users', {
      'id': targetId,
      'email': '',
      'display_name': displayName,
      'avatar_id': avatarId ?? 1,
      'is_logged_in': 1,
      'storage_used_mb': 0.0,
      'storage_limit_mb': 500.0,
      'updated_at': now,
    });

    debugPrint(
      "💾 [DB] Successfully inserted initial user session (avatar_id: $avatarId)",
    );
    return 1;
  }

  /// Updates last_seen_at for a contact and enqueues an UPDATE for cross-device sync.
  Future<int> updateContactLastSeenAt({
    required String contactId,
    required DateTime lastSeenAt,
  }) async {
    final db = await instance.database;
    final String nowIso = DateTime.now().toIso8601String();
    final String seenIso = lastSeenAt.toIso8601String();

    return await db.transaction((txn) async {
      final rows = await txn.update(
        'contacts',
        {'last_seen_at': seenIso, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: [contactId],
      );

      final updatedRows = await txn.query(
        'contacts',
        where: 'id = ?',
        whereArgs: [contactId],
        limit: 1,
      );

      if (updatedRows.isNotEmpty) {
        await _enqueueSyncAction(
          txn,
          entityType: 'contact',
          entityId: contactId,
          action: 'UPDATE',
          payload: updatedRows.first,
        );
      }

      return rows;
    });
  }

  /// Updates last_seen_at for a group member and enqueues an UPDATE for cross-device sync.
  Future<int> updateGroupMemberLastSeenAt({
    required String groupId,
    required String userId,
    required DateTime lastSeenAt,
  }) async {
    final db = await instance.database;
    final String seenIso = lastSeenAt.toIso8601String();

    return await db.transaction((txn) async {
      final rows = await txn.update(
        'group_members',
        {'last_seen_at': seenIso},
        where: 'group_id = ? AND user_id = ?',
        whereArgs: [groupId, userId],
      );

      final updatedRows = await txn.query(
        'group_members',
        where: 'group_id = ? AND user_id = ?',
        whereArgs: [groupId, userId],
        limit: 1,
      );

      if (updatedRows.isNotEmpty) {
        final memberMap = updatedRows.first;
        await _enqueueSyncAction(
          txn,
          entityType: 'group_member',
          entityId: memberMap['id'].toString(),
          action: 'UPDATE',
          payload: memberMap,
        );
      }

      return rows;
    });
  }

  /// Counts shared_transactions created or edited after last_seen_at (and after cleared_at if set) for a contact.
  Future<int> getUnseenSharedTxCountForContact({
    required String contactId,
    String? currentUserId,
  }) async {
    final db = await instance.database;
    final rows = await db.query(
      'contacts',
      columns: ['cleared_at', 'last_seen_at'],
      where: 'id = ?',
      whereArgs: [contactId],
      limit: 1,
    );
    if (rows.isEmpty) return 0;

    final String? clearedAt = rows.first['cleared_at'] as String?;
    final String? lastSeenAt = rows.first['last_seen_at'] as String?;

    final whereParts = <String>['contact_id = ?'];
    final args = <Object?>[contactId];

    if (currentUserId != null && currentUserId.isNotEmpty) {
      whereParts.add('paid_by_user_id != ?');
      args.add(currentUserId);
    }

    if (clearedAt != null && clearedAt.isNotEmpty) {
      whereParts.add('(date > ? OR updated_at > ?)');
      args.addAll([clearedAt, clearedAt]);
    }

    if (lastSeenAt != null && lastSeenAt.isNotEmpty) {
      whereParts.add('(created_at > ? OR updated_at > ?)');
      args.addAll([lastSeenAt, lastSeenAt]);
    }

    final result = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM shared_transactions WHERE ${whereParts.join(' AND ')}',
      args,
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Counts shared_transactions created or edited after the user's last_seen_at (and after cleared_at if set) in a group.
  Future<int> getUnseenSharedTxCountForGroup({
    required String groupId,
    required String currentUserId,
  }) async {
    final db = await instance.database;
    final rows = await db.query(
      'group_members',
      columns: ['cleared_at', 'last_seen_at'],
      where: 'group_id = ? AND user_id = ?',
      whereArgs: [groupId, currentUserId],
      limit: 1,
    );
    if (rows.isEmpty) return 0;

    final String? clearedAt = rows.first['cleared_at'] as String?;
    final String? lastSeenAt = rows.first['last_seen_at'] as String?;

    final whereParts = <String>['group_id = ?', 'paid_by_user_id != ?'];
    final args = <Object?>[groupId, currentUserId];

    if (clearedAt != null && clearedAt.isNotEmpty) {
      whereParts.add('(date > ? OR updated_at > ?)');
      args.addAll([clearedAt, clearedAt]);
    }

    if (lastSeenAt != null && lastSeenAt.isNotEmpty) {
      whereParts.add('(created_at > ? OR updated_at > ?)');
      args.addAll([lastSeenAt, lastSeenAt]);
    }

    final result = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM shared_transactions WHERE ${whereParts.join(' AND ')}',
      args,
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Public method to enqueue sync actions from outside transactions (e.g. SyncService)
  Future<void> enqueueSyncAction({
    required String entityType,
    required String entityId,
    required String action,
    Map<String, dynamic>? payload,
  }) async {
    final db = await database;
    await _enqueueSyncAction(
      db,
      entityType: entityType,
      entityId: entityId,
      action: action,
      payload: payload,
    );
  }
}
