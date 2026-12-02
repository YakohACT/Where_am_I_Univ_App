import 'dart:convert';
import 'dart:typed_data';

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

  /// [vector] を計算した記述子のバージョン（旧データは 1）
  final int descVersion;

  /// 記述子の計算元の写真（JPEG/PNG）。保存時のみ使い、一覧取得では読まない。
  final Uint8List? photo;

  const EmbeddingRow({
    required this.id,
    required this.name,
    required this.nodeKey,
    required this.vector,
    required this.pcaX,
    required this.pcaY,
    required this.wifi,
    required this.z,
    required this.descVersion,
    this.photo,
  });

  bool get isBase => isBaseId(id);
}

/// 画像埋め込み・WiFi指紋を保存する SQLite のアクセスを担当する。
class EmbeddingRepository {
  static const String _table = 'embeddings';
  static const String fileName = 'node_data.db';
  static const int _schemaVersion = 5;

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
            node_key TEXT,
            desc_version INTEGER DEFAULT 1,
            photo BLOB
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
        // v4 → v5: 記述子のバージョンと計算元の写真を保存する列を追加。
        // 既存行は旧記述子(v1)。写真が無いため画像特徴は再計算できない（WiFiは使える）。
        if (oldV < 5) {
          await db.execute(
              'ALTER TABLE $_table ADD COLUMN desc_version INTEGER DEFAULT 1');
          await db.execute('ALTER TABLE $_table ADD COLUMN photo BLOB');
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

  /// 保存済みの既存ノード（id<[kCollectedIdStart]）のうち、記述子バージョンが
  /// [descVersion] のものを id → vector で返す
  Future<Map<int, List<double>>> baseVectors(int descVersion) async {
    final rows = await _db.query(
      _table,
      columns: ['id', 'vector'],
      where: 'id < ? AND desc_version = ?',
      whereArgs: [kCollectedIdStart, descVersion],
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

  /// 写真が保存されていて、記述子が [descVersion] より古い行（再計算の対象）
  Future<List<({int id, Uint8List photo})>> rowsToRedescribe(
      int descVersion) async {
    final rows = await _db.query(
      _table,
      columns: ['id', 'photo'],
      where: 'photo IS NOT NULL AND COALESCE(desc_version, 1) <> ?',
      whereArgs: [descVersion],
    );
    return [
      for (final r in rows) (id: r['id'] as int, photo: r['photo'] as Uint8List),
    ];
  }

  /// 再計算した記述子・散布図座標で行を更新する
  Future<void> updateVectors(
      List<({int id, List<double> vector, double pcaX, double pcaY})> updates,
      int descVersion) async {
    final batch = _db.batch();
    for (final u in updates) {
      batch.update(
        _table,
        {
          'vector': _encodeVector(u.vector),
          'pca_x': u.pcaX,
          'pca_y': u.pcaY,
          'desc_version': descVersion,
        },
        where: 'id = ?',
        whereArgs: [u.id],
      );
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
    required int descVersion,
    Uint8List? photo,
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
          descVersion: descVersion,
          photo: photo,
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
        'desc_version',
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
        'vector': r.vector == null ? null : _encodeVector(r.vector!),
        'pca_x': r.pcaX,
        'pca_y': r.pcaY,
        'wifi': r.wifi.isEmpty ? null : jsonEncode(r.wifi),
        'z': r.z,
        'desc_version': r.descVersion,
        'photo': r.photo,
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
      descVersion: (r['desc_version'] as int?) ?? 1,
    );
  }

  static String _encodeVector(List<double> v) =>
      v.map((e) => e.toStringAsFixed(6)).join(',');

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
