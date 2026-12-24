import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class SyncQueueItem {
  final String id;
  final String action;
  final Map<String, dynamic> payload;
  final String status;
  final String? error;
  final DateTime createdAt;

  const SyncQueueItem({
    required this.id,
    required this.action,
    required this.payload,
    required this.status,
    required this.createdAt,
    this.error,
  });

  factory SyncQueueItem.fromMap(Map<String, Object?> row) => SyncQueueItem(
        id: row['id'] as String,
        action: row['action'] as String,
        payload: Map<String, dynamic>.from(jsonDecode(row['payload'] as String)),
        status: row['status'] as String,
        error: row['error'] as String?,
        createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      );
}

/// Local durable outbox. Items are not deleted until the server confirms them.
class PosLocalStore {
  PosLocalStore._();
  static final PosLocalStore instance = PosLocalStore._();
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final root = await getDatabasesPath();
    _db = await openDatabase(
      p.join(root, 'dimsumtown_pos.db'),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE sync_outbox (
            id TEXT PRIMARY KEY,
            action TEXT NOT NULL,
            payload TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            error TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('CREATE INDEX idx_sync_outbox_status ON sync_outbox(status, created_at)');
      },
    );
    return _db!;
  }

  Future<void> enqueue({
    required String id,
    required String action,
    required Map<String, dynamic> payload,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('sync_outbox', {
      'id': id,
      'action': action,
      'payload': jsonEncode(payload),
      'status': 'pending',
      'created_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<SyncQueueItem>> list() async {
    final db = await database;
    final rows = await db.query('sync_outbox', orderBy: 'created_at DESC');
    return rows.map(SyncQueueItem.fromMap).toList();
  }

  Future<void> mark(String id, String status, {String? error}) async {
    final db = await database;
    await db.update('sync_outbox', {
      'status': status,
      'error': error,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> count(String status) async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM sync_outbox WHERE status = ?',
      [status],
    );
    return (rows.first['n'] as int?) ?? 0;
  }
}
