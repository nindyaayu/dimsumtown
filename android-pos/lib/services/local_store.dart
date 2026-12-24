import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class SyncQueueItem {
  final String id, action, status;
  final Map<String, dynamic> payload;
  final String? error;
  final DateTime createdAt;
  const SyncQueueItem({required this.id,required this.action,required this.payload,required this.status,required this.createdAt,this.error});
  factory SyncQueueItem.fromMap(Map<String,Object?> row)=>SyncQueueItem(
    id:row['id'] as String, action:row['action'] as String,
    payload:Map<String,dynamic>.from(jsonDecode(row['payload'] as String)),
    status:row['status'] as String, error:row['error'] as String?,
    createdAt:DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int));
}

/// Local transaction ledger and durable outbox.
class PosLocalStore {
  PosLocalStore._();
  static final PosLocalStore instance=PosLocalStore._();
  Database? _db;
  Future<Database> get database async {
    if(_db!=null)return _db!;
    final root=await getDatabasesPath();
    _db=await openDatabase(p.join(root,'dimsumtown_pos.db'),version:2,
      onCreate:(db,v) async{
        await _createOutbox(db);
        await _createTransactions(db);
      },
      onUpgrade:(db,oldV,newV) async{
        if(oldV<2) await _createTransactions(db);
      });
    return _db!;
  }
  static Future<void> _createOutbox(Database db) async{
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_outbox(
      id TEXT PRIMARY KEY, action TEXT NOT NULL, payload TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending', error TEXT,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sync_outbox_status ON sync_outbox(status,created_at)');
  }
  static Future<void> _createTransactions(Database db) async{
    await db.execute('''CREATE TABLE IF NOT EXISTS local_transactions(
      id TEXT PRIMARY KEY, transaction_json TEXT NOT NULL,
      sync_status TEXT NOT NULL DEFAULT 'pending',
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_local_transactions_created ON local_transactions(created_at DESC)');
  }
  Future<void> saveSale({required String id,required Map<String,dynamic> transaction,required String action,required Map<String,dynamic> payload}) async{
    final db=await database, now=DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async{
      await txn.insert('local_transactions',{'id':id,'transaction_json':jsonEncode(transaction),'sync_status':'pending','created_at':now,'updated_at':now},conflictAlgorithm:ConflictAlgorithm.abort);
      await txn.insert('sync_outbox',{'id':id,'action':action,'payload':jsonEncode(payload),'status':'pending','created_at':now,'updated_at':now},conflictAlgorithm:ConflictAlgorithm.abort);
    });
  }
  Future<Map<String,dynamic>?> getTransaction(String id) async{
    final db=await database, rows=await db.query('local_transactions',where:'id=?',whereArgs:[id],limit:1);
    if(rows.isEmpty)return null;
    return Map<String,dynamic>.from(jsonDecode(rows.first['transaction_json'] as String));
  }
  Future<List<Map<String,dynamic>>> transactions({int limit=100}) async{
    final db=await database,rows=await db.query('local_transactions',orderBy:'created_at DESC',limit:limit);
    return rows.map((r)=>Map<String,dynamic>.from(jsonDecode(r['transaction_json'] as String))).toList();
  }
  Future<void> enqueue({required String id,required String action,required Map<String,dynamic> payload}) async{
    final db=await database,now=DateTime.now().millisecondsSinceEpoch;
    await db.insert('sync_outbox',{'id':id,'action':action,'payload':jsonEncode(payload),'status':'pending','created_at':now,'updated_at':now},conflictAlgorithm:ConflictAlgorithm.ignore);
  }
  Future<List<SyncQueueItem>> list() async{
    final db=await database,rows=await db.query('sync_outbox',orderBy:'created_at DESC');
    return rows.map(SyncQueueItem.fromMap).toList();
  }
  Future<bool> claim(String id) async {
    final db=await database, now=DateTime.now().millisecondsSinceEpoch;
    final changed=await db.update('sync_outbox',{'status':'sending','error':null,'updated_at':now},
      where:"id=? AND status IN ('pending','failed')",whereArgs:[id]);
    return changed==1;
  }
  Future<void> mark(String id,String status,{String? error}) async{
    final db=await database,now=DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn)async{
      await txn.update('sync_outbox',{'status':status,'error':error,'updated_at':now},where:'id=?',whereArgs:[id]);
      await txn.update('local_transactions',{'sync_status':status,'updated_at':now},where:'id=?',whereArgs:[id]);
    });
  }
  Future<int> count(String status) async{
    final db=await database,rows=await db.rawQuery('SELECT COUNT(*) AS n FROM sync_outbox WHERE status=?',[status]);
    return(rows.first['n'] as int?)??0;
  }
}
