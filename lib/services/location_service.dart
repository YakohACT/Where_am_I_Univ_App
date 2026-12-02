import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import '../data/campus_map.dart';
import 'embedding_repository.dart';
import 'image_features.dart';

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
/// 既存ノードと撮影追加ノードを同一の記述子で埋め込み、同じPCA基底へ射影することで
/// 特徴空間の整合性を保証する。記述子/PCAは [ImageDescriptor]/[PcaModel]、
/// 永続化は [EmbeddingRepository] が担当する。Python(view_db.py)はDB閲覧専用。
class LocationService {
  LocationService._();
  static final LocationService instance = LocationService._();

  Future<void>? _initFuture;
  late PcaModel _pca;
  late EmbeddingRepository _repo;

  // 既存ノードの散布図座標（メモリ保持）
  List<NodePoint> _basePoints = const [];

  // 照合用キャッシュ（DB全行＋標準化済みベクトル）。DB更新時に破棄する。
  List<_Candidate>? _candidates;
  int _candidatesGeneration = 0;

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

    // 1) 既存ノードの記述子: DBに揃っていれば再利用し、無ければ画像から抽出する。
    //    （毎起動で18枚の画像をデコードしないため）
    final stored = await repo.baseVectors();
    final cached = [
      for (final ref in bases) stored[ref.node.baseId!],
    ];
    final reuse =
        cached.every((v) => v != null && v.length == ImageDescriptor.dim);

    final List<List<double>> vectors;
    final PcaModel pca;
    if (reuse) {
      vectors = [for (final v in cached) v!];
      pca = await _fitInIsolate(vectors);
    } else {
      final images = <Uint8List>[];
      for (final ref in bases) {
        final data = await rootBundle.load('assets/images/${ref.node.image}');
        images.add(data.buffer.asUint8List());
      }
      // デコード・記述子抽出・PCA構築はUIスレッドを止めないよう別Isolateで行う
      final fitted = await _extractAndFitInIsolate(images);
      vectors = fitted.vectors;
      pca = fitted.pca;
    }

    // 2) 既存ノードの散布図座標を計算
    final rows = <EmbeddingRow>[];
    for (int i = 0; i < bases.length; i++) {
      final proj = pca.project(vectors[i]);
      rows.add(EmbeddingRow(
        id: bases[i].node.baseId!,
        name: bases[i].node.label,
        nodeKey: bases[i].key,
        vector: vectors[i],
        pcaX: proj.x,
        pcaY: proj.y,
        wifi: const {},
        z: bases[i].floor.toDouble(),
      ));
    }

    // 3) 画像から計算し直した場合は既存ノードをDBへ保存
    if (!reuse) await repo.upsertBaseRows(rows);

    _pca = pca;
    _repo = repo;
    _basePoints = List.unmodifiable(rows.map((r) => NodePoint(
          id: r.id,
          name: r.name,
          pcaX: r.pcaX,
          pcaY: r.pcaY,
          isBase: true,
        )));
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
    return EstimationResult(vector: feat, pcaX: proj.x, pcaY: proj.y);
  }

  /// 推定結果をDBへ登録（IDを採番）。登録した NodePoint を返す。
  ///
  /// [nodeKey] はグラフ上の対応ノード（`floor:id`）。自由入力の場所なら null。
  /// [wifi] にその場所のWiFi指紋(bssid→rssi)を渡すと画像と一緒に保存され、
  /// 識別時に画像＋WiFiの併用（option B）で使われる。空/未指定なら画像のみ。
  Future<NodePoint> register({
    required String name,
    required String? nodeKey,
    required EstimationResult est,
    Map<String, int>? wifi,
    double z = 1.0, // 階層（1=1階, 1.5=1↔2階の階段, 2=2階, ...）
  }) async {
    await init();
    final id = await _repo.insertCollected(
      name: name,
      nodeKey: nodeKey,
      vector: est.vector,
      pcaX: est.pcaX,
      pcaY: est.pcaY,
      wifi: wifi ?? const {},
      z: z,
    );
    _invalidateCandidates();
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
    Map<String, int>? wifi,
    double z = 1.0,
  }) async {
    final est = await estimate(bytes);
    if (est == null) return null;
    return register(
        name: name, nodeKey: nodeKey, est: est, wifi: wifi, z: z);
  }

  /// DBの全エントリを一覧（データ管理画面用）。
  Future<List<DbEntry>> listEntries() async {
    await init();
    final rows = await _repo.all(withVector: false);
    return rows
        .map((r) => DbEntry(
              id: r.id,
              name: r.name,
              nodeKey: r.nodeKey,
              pcaX: r.pcaX,
              pcaY: r.pcaY,
              z: r.z,
              isBase: r.isBase,
              wifiCount: r.wifi.length,
            ))
        .toList();
  }

  /// 指定IDのエントリを削除。
  Future<void> deleteEntry(int id) async {
    await init();
    await _repo.delete(id);
    _invalidateCandidates();
  }

  /// 収集データを一括削除。削除件数を返す（既存ノードは残す）。
  Future<int> deleteAllCollected() async {
    await init();
    final n = await _repo.deleteAllCollected();
    _invalidateCandidates();
    return n;
  }

  void _invalidateCandidates() {
    _candidates = null;
    _candidatesGeneration++;
  }

  /// 照合対象（DB全行＋標準化済みベクトル）。初回のみDBから読み込んでキャッシュする。
  Future<List<_Candidate>> _loadCandidates() async {
    final cached = _candidates;
    if (cached != null) return cached;
    final generation = _candidatesGeneration;
    final rows = await _repo.all();
    final list = [
      for (final r in rows)
        if (r.vector != null && r.vector!.length == ImageDescriptor.dim)
          _Candidate(r, _pca.standardize(r.vector!)),
    ];
    // 読み込み中にDBが更新されていたら、古い結果はキャッシュしない
    if (generation == _candidatesGeneration) _candidates = list;
    return list;
  }

  /// 画像バイト列から記述子を抽出してDB全件と照合する（[identify] の簡易版）。
  Future<IdentifyResult?> identifyFromDb(
    Uint8List photoBytes, {
    Map<String, int>? wifi,
  }) async {
    final feat = await describe(photoBytes);
    if (feat == null) return null;
    return identify(feat, wifi: wifi);
  }

  /// 画像記述子 ＋ WiFi指紋 を併用してDB全件と照合し、最類似1件を返す（option B）。
  ///
  /// - 画像: z-score標準化後のコサイン類似度 → [0,1] に変換
  /// - WiFi: [wifi]（現在のスキャン結果 bssid→rssi）と各行の保存指紋を
  ///   コサイン類似度で比較 → [0,1]
  /// - 統合スコア: 両方ある行は加重平均(既定 0.5/0.5)、WiFiが無い行は画像のみ。
  ///
  /// 既存ノードも撮影追加分も対象。WiFiが空（iOS/権限拒否等）なら自動的に
  /// 画像のみの推定に縮退する。
  Future<IdentifyResult?> identify(
    List<double> feat, {
    Map<String, int>? wifi,
    double imageWeight = 0.5,
    double wifiWeight = 0.5,
  }) async {
    await init();
    final q = _pca.standardize(feat);
    final hasQueryWifi = wifi != null && wifi.isNotEmpty;

    final candidates = await _loadCandidates();
    IdentifyResult? best;
    double bestScore = -2.0;
    for (final c in candidates) {
      final r = c.row;

      // 画像類似度 [0,1]
      final imgCos = cosineSimilarity(q, c.standardized);
      final imgSim = (imgCos.clamp(-1.0, 1.0) + 1) / 2;

      // WiFi類似度 [0,1]（双方に指紋がある場合のみ）
      final bool usedWifi = hasQueryWifi && r.wifi.isNotEmpty;
      final double wifiSim = usedWifi ? _wifiSimilarity(wifi, r.wifi) : 0.0;

      // 統合スコア
      final double score = usedWifi
          ? (imageWeight * imgSim + wifiWeight * wifiSim) /
              (imageWeight + wifiWeight)
          : imgSim;

      if (score > bestScore) {
        bestScore = score;
        best = IdentifyResult(
          id: r.id,
          name: r.name,
          nodeKey: r.nodeKey,
          similarity: score,
          imageSim: imgSim,
          wifiSim: usedWifi ? wifiSim : null,
          usedWifi: usedWifi,
          z: r.z,
          isBase: r.isBase,
        );
      }
    }
    return best;
  }

  /// 2つのWiFi指紋のコサイン類似度 [0,1]。
  /// RSSI(dBm)を [0,1] の信号強度に変換（-100dBm→0, -30dBm→1）し、
  /// 両指紋のBSSID和集合上でコサインを取る（共通の強いAPほど高評価）。
  double _wifiSimilarity(Map<String, int> a, Map<String, int> b) {
    final keys = <String>{...a.keys, ...b.keys};
    double dot = 0, na = 0, nb = 0;
    for (final k in keys) {
      final sa = _rssiToSignal(a[k]);
      final sb = _rssiToSignal(b[k]);
      dot += sa * sb;
      na += sa * sa;
      nb += sb * sb;
    }
    if (na == 0 || nb == 0) return 0;
    return dot / (math.sqrt(na) * math.sqrt(nb));
  }

  double _rssiToSignal(int? rssi) {
    if (rssi == null) return 0.0; // そのAPは観測されていない
    const floor = -100.0, ceil = -30.0;
    return ((rssi - floor) / (ceil - floor)).clamp(0.0, 1.0);
  }
}

/// 照合対象1件（DB行と、PCA基底で標準化済みのベクトル）
class _Candidate {
  final EmbeddingRow row;
  final List<double> standardized;
  const _Candidate(this.row, this.standardized);
}

class EstimationResult {
  final List<double> vector;
  final double pcaX;
  final double pcaY;
  const EstimationResult({
    required this.vector,
    required this.pcaX,
    required this.pcaY,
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
  const DbEntry({
    required this.id,
    required this.name,
    required this.nodeKey,
    required this.pcaX,
    required this.pcaY,
    required this.z,
    required this.isBase,
    required this.wifiCount,
  });
}

/// DB照合による現在地推定の結果1件
class IdentifyResult {
  final int id; // DBのID（既存 0〜17 / 撮影追加分 ≧100）
  final String name; // ノード名
  final String? nodeKey; // 対応するグラフ上のノード（不明なら null）
  final double similarity; // 統合スコア [0,1]
  final double imageSim; // 画像のみの類似度 [0,1]
  final double? wifiSim; // WiFiのみの類似度 [0,1]（未使用なら null）
  final bool usedWifi; // この結果でWiFiを併用したか
  final double z; // 階層（1=1階, 1.5=階段, 2=2階, ...）
  final bool isBase; // 既存ノードか（true）/ 撮影追加分か（false）
  const IdentifyResult({
    required this.id,
    required this.name,
    required this.nodeKey,
    required this.similarity,
    required this.imageSim,
    required this.wifiSim,
    required this.usedWifi,
    required this.z,
    required this.isBase,
  });
}
