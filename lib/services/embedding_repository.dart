import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../data/campus_map.dart';

/// 既存ノードは id 0〜17、収集データ（撮影・アップロード分）はこの値以上。
const int kCollectedIdStart = 100;

bool isBaseId(int id) => id < kCollectedIdStart;

/// embeddings テーブル1行
class EmbeddingRow {
  final int id;
  final String name;

  /// 対応するグラフ上のノード（`floor:id`）。自由入力の場所名などで不明なら null。
  final String? nodeKey;
  final List<double>? vector;
  final double pcaX;
  final double pcaY;
  final Map<String, int> wifi; // bssid → rssi(dBm)。無ければ空
  final double z; // 階層（1=1階, 1.5=1↔2階の階段, 2=2階, ...）

  const EmbeddingRow({
    required this.id,
    required this.name,
    required this.nodeKey,
    required this.vector,
    required this.pcaX,
    required this.pcaY,
    required this.wifi,
    required this.z,
  });

  bool get isBase => isBaseId(id);
}

/// 画像埋め込み・WiFi指紋を保存する SQLite のアクセスを担当する。
class EmbeddingRepository {
  static const String _table = 'embeddings';
  static const String fileName = 'node_data.db';
  static const int _schemaVersion = 4;

  final Database _db;
  EmbeddingRepository._(this._db);

  static Future<EmbeddingRepository> open() async {
    final dir = await getDatabasesPath();
    final db = await openDatabase(
      p.join(dir, fileName),
      version: _schemaVersion,
      onCreate: (db, version) async {
        // z: 階層（1=1階, 2=2階, 1.5=1↔2階の階段, ...）。既定は1階。
        await db.execute('''
          CREATE TABLE $_table(
            id INTEGER PRIMARY KEY,
            name TEXT,
            vector TEXT,
            pca_x REAL,
            pca_y REAL,
            wifi TEXT,
            z REAL DEFAULT 1,
            node_key TEXT
          )
        ''');
      },
      onUpgrade: (db, oldV, newV) async {
        // v1 → v2: WiFiフィンガープリント列を追加（既存データは保持）
        if (oldV < 2) {
          await db.execute('ALTER TABLE $_table ADD COLUMN wifi TEXT');
        }
        // v2 → v3: 階層Z軸列を追加。既存データは全て1階(z=1)とする
        if (oldV < 3) {
          await db.execute('ALTER TABLE $_table ADD COLUMN z REAL DEFAULT 1');
        }
        // v3 → v4: グラフ上のノードを一意に指す node_key 列を追加し、
        // 既存行は ID（既存ノード）や名前＋階層（収集データ）から対応付ける。
        if (oldV < 4) {
          await db.execute('ALTER TABLE $_table ADD COLUMN node_key TEXT');
          await _backfillNodeKeys(db);
        }
      },
    );
    return EmbeddingRepository._(db);
  }

  static Future<void> _backfillNodeKeys(Database db) async {
    final batch = db.batch();
    for (final ref in CampusMap.baseNodes) {
      batch.update(
        _table,
        {'node_key': ref.key, 'name': ref.node.label},
        where: 'id = ?',
        whereArgs: [ref.node.baseId],
      );
    }
    final rows = await db.query(
      _table,
      columns: ['id', 'name', 'z'],
      where: 'id >= ?',
      whereArgs: [kCollectedIdStart],
    );
    for (final r in rows) {
      final ref = CampusMap.resolveByName(
        (r['name'] as String?) ?? '',
        (r['z'] as num?)?.toDouble() ?? 1.0,
      );
      if (ref == null) continue;
      batch.update(_table, {'node_key': ref.key},
          where: 'id = ?', whereArgs: [r['id']]);
    }
    await batch.commit(noResult: true);
  }

  /// 保存済みの既存ノード（id<[kCollectedIdStart]）の記述子を id → vector で返す
  Future<Map<int, List<double>>> baseVectors() async {
    final rows = await _db.query(
      _table,
      columns: ['id', 'vector'],
      where: 'id < ?',
      whereArgs: [kCollectedIdStart],
    );
    return {
      for (final r in rows)
        if (r['vector'] != null)
          r['id'] as int: _parseVector(r['vector'] as String),
    };
  }

  /// 既存ノードをまとめて保存（同じIDの行は置き換える）
  Future<void> upsertBaseRows(List<EmbeddingRow> rows) async {
    final batch = _db.batch();
    for (final r in rows) {
      batch.insert(_table, _toMap(r),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// 収集データを1件追加し、採番したIDを返す。
  ///
  /// 既存 id<[kCollectedIdStart] と衝突しない連番を、トランザクション内で
  /// MAX(id)+1 として採番する。万一の重複時は上書きせず失敗させる。
  Future<int> insertCollected({
    required String name,
    required String? nodeKey,
    required List<double> vector,
    required double pcaX,
    required double pcaY,
    required Map<String, int> wifi,
    required double z,
  }) {
    return _db.transaction<int>((txn) async {
      final next = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COALESCE(MAX(id) + 1, ?) FROM $_table WHERE id >= ?',
            [kCollectedIdStart, kCollectedIdStart],
          )) ??
          kCollectedIdStart;
      await txn.insert(
        _table,
        _toMap(EmbeddingRow(
          id: next,
          name: name,
          nodeKey: nodeKey,
          vector: vector,
          pcaX: pcaX,
          pcaY: pcaY,
          wifi: wifi,
          z: z,
        )),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      return next;
    });
  }

  /// 全行を取得。[withVector] が false ならベクトル列は読まない（一覧表示用）。
  Future<List<EmbeddingRow>> all({bool withVector = true}) async {
    final rows = await _db.query(
      _table,
      columns: [
        'id',
        'name',
        'node_key',
        if (withVector) 'vector',
        'pca_x',
        'pca_y',
        'wifi',
        'z',
      ],
      orderBy: 'id',
    );
    return rows.map(_fromMap).toList();
  }

  Future<void> delete(int id) =>
      _db.delete(_table, where: 'id = ?', whereArgs: [id]);

  /// 収集データ（id≧[kCollectedIdStart]）を一括削除し、削除件数を返す
  Future<int> deleteAllCollected() => _db.delete(_table,
      where: 'id >= ?', whereArgs: [kCollectedIdStart]);

  // ─── 変換 ──────────────────────────────────────────────
  static Map<String, Object?> _toMap(EmbeddingRow r) => {
        'id': r.id,
        'name': r.name,
        'node_key': r.nodeKey,
        'vector': r.vector?.map((e) => e.toStringAsFixed(6)).join(','),
        'pca_x': r.pcaX,
        'pca_y': r.pcaY,
        'wifi': r.wifi.isEmpty ? null : jsonEncode(r.wifi),
        'z': r.z,
      };

  static EmbeddingRow _fromMap(Map<String, Object?> r) {
    final vstr = r['vector'] as String?;
    return EmbeddingRow(
      id: r['id'] as int,
      name: (r['name'] as String?) ?? '',
      nodeKey: r['node_key'] as String?,
      vector: vstr == null ? null : _parseVector(vstr),
      pcaX: (r['pca_x'] as num?)?.toDouble() ?? 0,
      pcaY: (r['pca_y'] as num?)?.toDouble() ?? 0,
      wifi: _decodeWifi(r['wifi'] as String?),
      z: (r['z'] as num?)?.toDouble() ?? 1.0,
    );
  }

  static List<double> _parseVector(String s) =>
      s.split(',').map((e) => double.tryParse(e) ?? 0.0).toList();

  static Map<String, int> _decodeWifi(String? json) {
    if (json == null || json.isEmpty) return {};
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      return m.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }
}
