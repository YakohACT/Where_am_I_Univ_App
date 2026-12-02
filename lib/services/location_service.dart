import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import '../data/campus_map.dart';
import 'embedding_repository.dart';
import 'image_features.dart';
import 'matcher.dart';
import 'wifi_service.dart';

/// 解析に使う写真の最大幅(px)。記述子は 48×48 に縮小して使うので、これ以上大きい
/// 画像は読み込み・デコード時間が増えるだけ。カメラ/ギャラリーから取る際に指定する。
const double kAnalysisImageMaxWidth = 640;

/// 散布図表示用のノード1件
class NodePoint {
  final int id;
  final String name;
  final double pcaX;
  final double pcaY;
  final bool isBase; // 既存ノードか（true）/ 撮影追加分か（false）
  const NodePoint({
    required this.id,
    required this.name,
    required this.pcaX,
    required this.pcaY,
    required this.isBase,
  });
}

/// 現在地推定・データ登録の窓口（UIから使う唯一のサービス）。
///
/// - 記述子/PCA: [ImageDescriptor]/[PcaModel]
/// - 照合: [LocationMatcher]（評価ツール tool/evaluate.dart と同じ実装）
/// - 永続化: [EmbeddingRepository]
class LocationService {
  LocationService._();
  static final LocationService instance = LocationService._();

  /// 照合パラメータ。tool/evaluate.dart の結果を見て調整する。
  static const MatchConfig matchConfig = MatchConfig();

  Future<void>? _initFuture;
  late PcaModel _pca;
  late EmbeddingRepository _repo;

  // 既存ノードの散布図座標（メモリ保持）
  List<NodePoint> _basePoints = const [];

  // 照合器のキャッシュ（DB全行を前処理済み）。DB更新時に破棄する。
  LocationMatcher? _matcher;
  int _matcherGeneration = 0;

  // ─── 初期化（埋め込み計算・PCA構築・DB準備）──────────────
  /// 多重呼び出しに安全（同じFutureを返す）。失敗時は次回呼び出しで再試行する。
  Future<void> init() =>
      _initFuture ??= _doInit().catchError((Object e, StackTrace st) {
        _initFuture = null;
        Error.throwWithStackTrace(e, st);
      });

  Future<void> _doInit() async {
    final bases = CampusMap.baseNodes;
    final repo = await EmbeddingRepository.open();

    // 1) 既存ノードの記述子: 現行バージョンでDBに揃っていれば再利用し、
    //    無ければ画像から抽出する（毎起動で18枚をデコードしないため）
    final stored = await repo.baseVectors(ImageDescriptor.version);
    final cached = [for (final ref in bases) stored[ref.node.baseId!]];
    final reuse = cached.every(
      (v) => v != null && v.length == ImageDescriptor.dim,
    );

    final List<List<double>> vectors;
    final PcaModel pca;
    List<Uint8List>? images;
    if (reuse) {
      vectors = [for (final v in cached) v!];
      pca = await _fitInIsolate(vectors);
    } else {
      images = [
        for (final ref in bases)
          (await rootBundle.load(
            'assets/images/${ref.node.image}',
          )).buffer.asUint8List(),
      ];
      // デコード・記述子抽出・PCA構築はUIスレッドを止めないよう別Isolateで行う
      final fitted = await _extractAndFitInIsolate(images);
      vectors = fitted.vectors;
      pca = fitted.pca;
    }

    // 2) 既存ノードの散布図座標を計算
    final rows = <EmbeddingRow>[];
    for (int i = 0; i < bases.length; i++) {
      final proj = pca.project(vectors[i]);
      rows.add(
        EmbeddingRow(
          id: bases[i].node.baseId!,
          name: bases[i].node.label,
          nodeKey: bases[i].key,
          vector: vectors[i],
          pcaX: proj.x,
          pcaY: proj.y,
          wifi: const {},
          z: bases[i].floor.toDouble(),
          descVersion: ImageDescriptor.version,
          photo: images?[i], // 評価ツールで再計算できるよう写真も保存
        ),
      );
    }

    // 3) 画像から計算し直した場合は既存ノードをDBへ保存
    if (!reuse) await repo.upsertBaseRows(rows);

    // 4) 写真が残っていて記述子が古い収集データを、現行の記述子で計算し直す
    final stale = await repo.rowsToRedescribe(ImageDescriptor.version);
    if (stale.isNotEmpty) {
      final vecs = await _describeAllInIsolate([
        for (final r in stale) r.photo,
      ]);
      final updates =
          <({int id, List<double> vector, double pcaX, double pcaY})>[];
      for (int i = 0; i < stale.length; i++) {
        final v = vecs[i];
        if (v == null) continue;
        final proj = pca.project(v);
        updates.add((id: stale[i].id, vector: v, pcaX: proj.x, pcaY: proj.y));
      }
      await repo.updateVectors(updates, ImageDescriptor.version);
    }

    _pca = pca;
    _repo = repo;
    _basePoints = List.unmodifiable(
      rows.map(
        (r) => NodePoint(
          id: r.id,
          name: r.name,
          pcaX: r.pcaX,
          pcaY: r.pcaY,
          isBase: true,
        ),
      ),
    );
  }

  // Isolate.run に渡すクロージャが余計な（送信できない）値を捕捉しないよう、
  // 別Isolateで動かす処理は static 関数に閉じ込める。
  static Future<PcaModel> _fitInIsolate(List<List<double>> vectors) =>
      Isolate.run(() => PcaModel.fit(vectors));

  static Future<({List<List<double>> vectors, PcaModel pca})>
  _extractAndFitInIsolate(List<Uint8List> images) => Isolate.run(() {
    final vectors = [
      for (final bytes in images)
        ImageDescriptor.extract(bytes) ??
            List<double>.filled(ImageDescriptor.dim, 0),
    ];
    return (vectors: vectors, pca: PcaModel.fit(vectors));
  });

  static Future<List<List<double>?>> _describeAllInIsolate(
    List<Uint8List> images,
  ) => Isolate.run(() => [for (final b in images) ImageDescriptor.extract(b)]);

  static Future<List<double>?> _describeInIsolate(Uint8List bytes) =>
      Isolate.run(() => ImageDescriptor.extract(bytes));

  // ─── 公開API ───────────────────────────────────────────

  /// 既存ノードの散布図座標（メモリキャッシュ）
  List<NodePoint> get basePoints => _basePoints;

  /// 画像バイト列から記述子を抽出する（別Isolateで実行）。解析できなければ null。
  Future<List<double>?> describe(Uint8List bytes) => _describeInIsolate(bytes);

  /// 撮影画像から埋め込みを抽出し、推定座標を返す（DB保存はしない）。
  Future<EstimationResult?> estimate(Uint8List photoBytes) async {
    final results = await (init(), describe(photoBytes)).wait;
    final feat = results.$2;
    if (feat == null) return null;
    final proj = _pca.project(feat);
    return EstimationResult(
      vector: feat,
      pcaX: proj.x,
      pcaY: proj.y,
      photo: photoBytes,
    );
  }

  /// 推定結果をDBへ登録（IDを採番）。登録した NodePoint を返す。
  ///
  /// [nodeKey] はグラフ上の対応ノード（`floor:id`）。自由入力の場所なら null。
  /// [wifi] にその場所のWiFi指紋を渡すと画像と一緒に保存され、照合に使われる。
  /// 新しいスキャン結果でなければ（[WifiScanResult.fresh] が false）保存しない。
  Future<NodePoint> register({
    required String name,
    required String? nodeKey,
    required EstimationResult est,
    WifiScanResult? wifi,
    double z = 1.0, // 階層（1=1階, 1.5=1↔2階の階段, 2=2階, ...）
  }) async {
    await init();
    final id = await _repo.insertCollected(
      name: name,
      nodeKey: nodeKey,
      vector: est.vector,
      pcaX: est.pcaX,
      pcaY: est.pcaY,
      wifi: (wifi != null && wifi.fresh) ? wifi.aps : const {},
      z: z,
      descVersion: ImageDescriptor.version,
      photo: est.photo,
    );
    _invalidateMatcher();
    return NodePoint(
      id: id,
      name: name,
      pcaX: est.pcaX,
      pcaY: est.pcaY,
      isBase: false,
    );
  }

  /// 画像ファイル（バイト列）から埋め込みを計算してDBへ登録する。
  /// スマホのギャラリー画像のアップロードに使用。解析できなければ null を返す。
  Future<NodePoint?> addFromImage({
    required String name,
    String? nodeKey,
    required Uint8List bytes,
    WifiScanResult? wifi,
    double z = 1.0,
  }) async {
    final est = await estimate(bytes);
    if (est == null) return null;
    return register(name: name, nodeKey: nodeKey, est: est, wifi: wifi, z: z);
  }

  /// DBの全エントリを一覧（データ管理画面用）。
  Future<List<DbEntry>> listEntries() async {
    await init();
    final rows = await _repo.all(withVector: false);
    return rows
        .map(
          (r) => DbEntry(
            id: r.id,
            name: r.name,
            nodeKey: r.nodeKey,
            pcaX: r.pcaX,
            pcaY: r.pcaY,
            z: r.z,
            isBase: r.isBase,
            wifiCount: r.wifi.length,
            hasImageFeature: r.descVersion == ImageDescriptor.version,
          ),
        )
        .toList();
  }

  /// 指定IDのエントリを削除。
  Future<void> deleteEntry(int id) async {
    await init();
    await _repo.delete(id);
    _invalidateMatcher();
  }

  /// 収集データを一括削除。削除件数を返す（既存ノードは残す）。
  Future<int> deleteAllCollected() async {
    await init();
    final n = await _repo.deleteAllCollected();
    _invalidateMatcher();
    return n;
  }

  void _invalidateMatcher() {
    _matcher = null;
    _matcherGeneration++;
  }

  /// 照合器（DB全行を前処理済み）。初回のみDBから読み込んでキャッシュする。
  Future<LocationMatcher> _loadMatcher() async {
    final cached = _matcher;
    if (cached != null) return cached;
    final generation = _matcherGeneration;
    final rows = await _repo.all();
    final matcher = LocationMatcher([
      for (final r in rows)
        MatchCandidate(
          id: r.id,
          name: r.name,
          group: MatchCandidate.groupFor(r.nodeKey, r.name),
          // 旧バージョンの記述子は比べられないので画像なし（WiFiのみ）として扱う
          vector:
              r.descVersion == ImageDescriptor.version &&
                  r.vector?.length == ImageDescriptor.dim
              ? r.vector
              : null,
          wifi: r.wifi,
          z: r.z,
          isBase: r.isBase,
        ),
    ], config: matchConfig);
    // 読み込み中にDBが更新されていたら、古い結果はキャッシュしない
    if (generation == _matcherGeneration) _matcher = matcher;
    return matcher;
  }

  /// 画像記述子 ＋ WiFi指紋 でDB全件と照合し、最も可能性の高い場所を返す。
  ///
  /// 照合の中身は [LocationMatcher] を参照。WiFiが空・古い（iOS/権限拒否/スキャン制限）
  /// なら画像のみで推定する。比べられる候補が無ければ null。
  Future<IdentifyResult?> identify(
    List<double> feat, {
    WifiScanResult? wifi,
  }) async {
    await init();
    final matcher = await _loadMatcher();
    final useWifi = wifi != null && wifi.fresh && !wifi.isEmpty;
    final m = matcher.match(feat, useWifi ? wifi.aps : null);
    if (m == null) return null;
    final row = m.bestRow;
    return IdentifyResult(
      id: row.id,
      name: row.name,
      nodeKey: m.group.startsWith('name:') ? null : m.group,
      confidence: m.confidence,
      imageSim: m.imageSim,
      wifiSim: m.wifiSim,
      wifiFloor: m.wifiFloor,
      z: row.z,
      isBase: row.isBase,
    );
  }
}

class EstimationResult {
  final List<double> vector;
  final double pcaX;
  final double pcaY;

  /// 記述子の計算元の写真（DBに保存し、記述子を変えたときに再計算できるようにする）
  final Uint8List? photo;
  const EstimationResult({
    required this.vector,
    required this.pcaX,
    required this.pcaY,
    this.photo,
  });
}

/// データ管理画面に表示するDBエントリ1件
class DbEntry {
  final int id;
  final String name;
  final String? nodeKey; // 対応するグラフ上のノード（不明なら null）
  final double pcaX;
  final double pcaY;
  final double z; // 階層（1=1階, 1.5=1↔2階の階段, 2=2階, ...）
  final bool isBase; // 既存ノード(true) / 収集データ(false)
  final int wifiCount; // 保存されたWiFi指紋のAP数（0なら画像のみ）

  /// 現行の記述子があるか（false なら旧形式で写真も無く、WiFiのみで照合される）
  final bool hasImageFeature;
  const DbEntry({
    required this.id,
    required this.name,
    required this.nodeKey,
    required this.pcaX,
    required this.pcaY,
    required this.z,
    required this.isBase,
    required this.wifiCount,
    required this.hasImageFeature,
  });
}

/// DB照合による現在地推定の結果（場所単位）
class IdentifyResult {
  final int id; // 場所内で最も似ていたDB行のID
  final String name; // その行の場所名
  final String? nodeKey; // 対応するグラフ上のノード（不明なら null）

  /// 確信度 [0,1]。候補の場所全体の中で、この場所がどれだけ抜けているか。
  final double confidence;
  final double? imageSim; // 画像類似度（上位k平均）[0,1]。比べられなければ null
  final double? wifiSim; // WiFi類似度（上位k平均）[0,1]。使っていなければ null
  final int? wifiFloor; // WiFiから推定した階（使っていなければ null）
  final double z; // 一致した行の階層
  final bool isBase; // 一致した行が既存ノードか
  const IdentifyResult({
    required this.id,
    required this.name,
    required this.nodeKey,
    required this.confidence,
    required this.imageSim,
    required this.wifiSim,
    required this.wifiFloor,
    required this.z,
    required this.isBase,
  });

  bool get usedWifi => wifiSim != null;
}
