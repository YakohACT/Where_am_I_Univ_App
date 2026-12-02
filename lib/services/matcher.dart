import 'dart:math' as math;

import 'image_features.dart' show cosineSimilarity;

// 現在地推定の照合ロジック（純Dart。Flutter・DBに依存しない）。
//
// アプリ本体（LocationService）と評価ツール（tool/evaluate.dart）が同じ実装を使う。
//
// 手順:
//   1. 行ごとに画像類似度・WiFi類似度を出す
//   2. 同じ場所（ノード）の行をまとめ、上位k件（既定1件）の平均をその場所の点数にする
//   3. 画像・WiFiの点数を、候補の場所全体の中で標準化（z値）して尺度を揃える
//   4. WiFiから「どの階らしいか」を出し、WiFiデータの無い場所にも階の手がかりを渡す
//   5. 重み付き和で最終スコアを出し、softmax で確信度にする

/// WiFi指紋の比べ方
enum WifiMetric {
  /// RSSIを線形に [0,1] へ変換し、BSSID和集合上でコサイン類似度（従来方式）
  cosineLinear,

  /// RSSIを指数表現に変換し、ユークリッド距離 d から類似度 exp(-d/0.1) を出す。
  /// （Torres-Sospedra ら 2015 の exponential representation。表現の値は最大でも
  /// 約0.29なので、尺度 0.1 で「同じ指紋=1、各AP±5dBの揺れ≈0.7、共通APなし≈0.15」）
  euclideanExponential,
}

/// 照合のパラメータ
class MatchConfig {
  /// 場所ごとの点数に使う上位件数（その平均を場所の点数にする）。
  ///
  /// 既定は 1（場所内で最も似た1件）。k>1 の平均は、行が1件しかない場所
  /// （既存ノードなど）より行の多い場所の点数を下げてしまう偏りがあるため、
  /// 場所ごとのデータ件数が揃ってから tool/evaluate.dart で確かめて変えること。
  final int topK;
  final double imageWeight;
  final double wifiWeight;

  /// WiFiから推定した「階らしさ」の重み
  final double floorWeight;
  final WifiMetric wifiMetric;

  /// 標準化の平均・標準偏差を全行（既存＋収集）から求めるか。
  /// false なら既存ノードの行だけから求める（従来方式）。
  final bool standardizeOnAll;

  const MatchConfig({
    this.topK = 1,
    this.imageWeight = 1.0,
    this.wifiWeight = 1.0,
    this.floorWeight = 0.5,
    this.wifiMetric = WifiMetric.cosineLinear,
    this.standardizeOnAll = true,
  });

  MatchConfig copyWith({
    int? topK,
    double? imageWeight,
    double? wifiWeight,
    double? floorWeight,
    WifiMetric? wifiMetric,
    bool? standardizeOnAll,
  }) => MatchConfig(
    topK: topK ?? this.topK,
    imageWeight: imageWeight ?? this.imageWeight,
    wifiWeight: wifiWeight ?? this.wifiWeight,
    floorWeight: floorWeight ?? this.floorWeight,
    wifiMetric: wifiMetric ?? this.wifiMetric,
    standardizeOnAll: standardizeOnAll ?? this.standardizeOnAll,
  );

  @override
  String toString() =>
      'topK=$topK img=$imageWeight wifi=$wifiWeight floor=$floorWeight '
      '${wifiMetric.name} stdAll=$standardizeOnAll';
}

/// 照合対象の1行
class MatchCandidate {
  final int id;

  /// 場所名（表示用）
  final String name;

  /// 同じ場所としてまとめるキー（ノードキー `floor:id`、無ければ `name:<場所名>`）
  final String group;

  /// 画像記述子（現行バージョンの記述子が無い行は null → WiFiのみで使う）
  final List<double>? vector;
  final Map<String, int> wifi;

  /// 階層（1=1階, 1.5=1↔2階の階段, ...）
  final double z;
  final bool isBase;

  const MatchCandidate({
    required this.id,
    this.name = '',
    required this.group,
    required this.vector,
    required this.wifi,
    required this.z,
    required this.isBase,
  });

  /// グループキーを作る（ノードキーがあればそれ、無ければ場所名）
  static String groupFor(String? nodeKey, String name) =>
      nodeKey ?? 'name:$name';
}

/// 照合結果（場所単位）
class MatchResult {
  final String group;

  /// 場所内で最も画像が似ていた行（画像が無ければ WiFi が最も似ていた行）
  final MatchCandidate bestRow;

  /// 最終スコアの softmax 確率 [0,1]（候補の場所全体の中でどれだけ抜けているか）
  final double confidence;

  /// 場所の画像類似度（上位k平均、[0,1]）。画像で比べられなければ null
  final double? imageSim;

  /// 場所のWiFi類似度（上位k平均、[0,1]）。WiFiで比べられなければ null
  final double? wifiSim;

  /// WiFiから推定した最有力の階（WiFiが使えなければ null）
  final int? wifiFloor;

  const MatchResult({
    required this.group,
    required this.bestRow,
    required this.confidence,
    required this.imageSim,
    required this.wifiSim,
    required this.wifiFloor,
  });

  bool get usedWifi => wifiSim != null;
}

/// 次元ごとの z-score 標準化
class Standardizer {
  final List<double> mean;
  final List<double> std;
  const Standardizer(this.mean, this.std);

  factory Standardizer.fit(List<List<double>> vectors) {
    final d = vectors.first.length;
    final n = vectors.length;
    final mean = List<double>.filled(d, 0);
    final std = List<double>.filled(d, 0);
    for (final v in vectors) {
      for (int j = 0; j < d; j++) {
        mean[j] += v[j];
      }
    }
    for (int j = 0; j < d; j++) {
      mean[j] /= n;
    }
    for (final v in vectors) {
      for (int j = 0; j < d; j++) {
        final diff = v[j] - mean[j];
        std[j] += diff * diff;
      }
    }
    for (int j = 0; j < d; j++) {
      std[j] = math.sqrt(std[j] / n);
      if (std[j] < 1e-8) std[j] = 1.0; // 定数次元の保護
    }
    return Standardizer(mean, std);
  }

  List<double> apply(List<double> v) =>
      List<double>.generate(v.length, (j) => (v[j] - mean[j]) / std[j]);
}

/// 照合器。候補を前処理（標準化・WiFi表現の変換）して保持し、問い合わせに答える。
/// 構築 O(N·d)、1回の照合 O(N·(d + AP数))。
class LocationMatcher {
  final MatchConfig config;
  final List<MatchCandidate> candidates;
  final Standardizer? _standardizer;
  final List<List<double>?> _stdVectors;
  final List<Map<String, double>> _wifiReps;

  LocationMatcher._(
    this.config,
    this.candidates,
    this._standardizer,
    this._stdVectors,
    this._wifiReps,
  );

  factory LocationMatcher(
    List<MatchCandidate> candidates, {
    MatchConfig config = const MatchConfig(),
  }) {
    final withVec = candidates.where((c) => c.vector != null).toList();
    final source = config.standardizeOnAll
        ? withVec
        : withVec.where((c) => c.isBase).toList();
    final standardizer = source.length >= 2
        ? Standardizer.fit([for (final c in source) c.vector!])
        : null;
    return LocationMatcher._(
      config,
      candidates,
      standardizer,
      [
        for (final c in candidates)
          c.vector == null || standardizer == null
              ? null
              : standardizer.apply(c.vector!),
      ],
      [
        for (final c in candidates)
          wifiRepresentation(c.wifi, config.wifiMetric),
      ],
    );
  }

  /// 最有力の場所を返す。比べられる候補が無ければ null。
  /// [excludeId] の行は候補から外す（評価の leave-one-out 用）。
  MatchResult? match(
    List<double>? feature,
    Map<String, int>? wifi, {
    int? excludeId,
  }) => rank(feature, wifi, excludeId: excludeId).firstOrNull;

  /// 場所ごとの照合結果を、最終スコアの高い順に返す。
  List<MatchResult> rank(
    List<double>? feature,
    Map<String, int>? wifi, {
    int? excludeId,
  }) {
    final q = (feature == null || _standardizer == null)
        ? null
        : _standardizer.apply(feature);
    final qWifi = (wifi == null || wifi.isEmpty)
        ? null
        : wifiRepresentation(wifi, config.wifiMetric);

    // 1) 行ごとの類似度 → 場所ごとに集める
    final groups = <String, _GroupScores>{};
    for (int i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      if (c.id == excludeId) continue;
      final g = groups.putIfAbsent(c.group, () => _GroupScores());
      g.rows.add(c);
      final v = _stdVectors[i];
      if (q != null && v != null && v.length == q.length) {
        final s = (cosineSimilarity(q, v).clamp(-1.0, 1.0) + 1) / 2;
        g.image.add(s);
        if (s > g.bestImage) {
          g.bestImage = s;
          g.bestImageRow = c;
        }
      }
      if (qWifi != null && c.wifi.isNotEmpty) {
        final s = wifiSimilarity(qWifi, _wifiReps[i], config.wifiMetric);
        g.wifi.add(s);
        if (s > g.bestWifi) {
          g.bestWifi = s;
          g.bestWifiRow = c;
        }
      }
    }
    final entries = groups.entries
        .where((e) => e.value.image.isNotEmpty || e.value.wifi.isNotEmpty)
        .toList();
    if (entries.isEmpty) return const [];

    // 2) 場所ごとの点数（上位k平均）
    final img = [
      for (final e in entries) _topKMean(e.value.image, config.topK),
    ];
    final wf = [for (final e in entries) _topKMean(e.value.wifi, config.topK)];

    // 3) 候補全体の中で標準化（無い値は中立の0）
    final zImg = _zScores(img);
    final zWifi = _zScores(wf);

    // 4) 階らしさ: 階ごとに「その階の場所のWiFi点数の最大」を出して標準化し、
    //    各場所には自分が属する階（階段なら上下両方）の高い方を与える
    final floorsOf = [
      for (final e in entries) {for (final r in e.value.rows) ..._floors(r)},
    ];
    final floorRaw = <int, double>{};
    for (int i = 0; i < entries.length; i++) {
      final w = wf[i];
      if (w == null) continue;
      for (final f in floorsOf[i]) {
        floorRaw[f] = math.max(floorRaw[f] ?? -1, w);
      }
    }
    final floorKeys = floorRaw.keys.toList();
    final floorZList = _zScores([for (final f in floorKeys) floorRaw[f]]);
    final floorZ = {
      for (int i = 0; i < floorKeys.length; i++) floorKeys[i]: floorZList[i],
    };
    int? wifiFloor;
    double bestFloor = -1;
    floorRaw.forEach((f, v) {
      if (v > bestFloor) {
        bestFloor = v;
        wifiFloor = f;
      }
    });

    // 5) 最終スコア → softmax
    final scores = <double>[];
    for (int i = 0; i < entries.length; i++) {
      double fz = 0;
      if (floorZ.isNotEmpty) {
        fz = floorsOf[i]
            .map((f) => floorZ[f] ?? 0.0)
            .fold(-double.infinity, math.max);
        if (fz.isInfinite) fz = 0;
      }
      scores.add(
        config.imageWeight * zImg[i] +
            config.wifiWeight * zWifi[i] +
            config.floorWeight * fz,
      );
    }
    final maxScore = scores.reduce(math.max);
    final exps = [for (final s in scores) math.exp(s - maxScore)];
    final sumExp = exps.reduce((a, b) => a + b);

    final results = <MatchResult>[
      for (int i = 0; i < entries.length; i++)
        MatchResult(
          group: entries[i].key,
          bestRow:
              entries[i].value.bestImageRow ??
              entries[i].value.bestWifiRow ??
              entries[i].value.rows.first,
          confidence: exps[i] / sumExp,
          imageSim: img[i],
          wifiSim: wf[i],
          wifiFloor: wifiFloor,
        ),
    ];
    final order = List<int>.generate(entries.length, (i) => i)
      ..sort((a, b) => scores[b].compareTo(scores[a]));
    return [for (final i in order) results[i]];
  }

  // ─── WiFi ────────────────────────────────────────────────

  static const double _minRssi = -100.0;
  static const double _maxRssi = -30.0;
  static const double _expMinRssi = -104.0;
  static const double _expAlpha = 24.0;
  static const double _expDistanceScale = 0.1;

  /// RSSI(dBm) を比較用の表現に変換する（観測されないAPは 0 扱い）
  static Map<String, double> wifiRepresentation(
    Map<String, int> wifi,
    WifiMetric metric,
  ) {
    switch (metric) {
      case WifiMetric.cosineLinear:
        // -100dBm→0, -30dBm→1
        return wifi.map(
          (k, v) => MapEntry(
            k,
            ((v - _minRssi) / (_maxRssi - _minRssi)).clamp(0.0, 1.0),
          ),
        );
      case WifiMetric.euclideanExponential:
        // exp(positive/α) / exp(-min/α)、positive = rssi - min
        final denom = math.exp(-_expMinRssi / _expAlpha);
        return wifi.map((k, v) {
          final pos = math.max(0.0, v - _expMinRssi);
          return MapEntry(k, math.exp(pos / _expAlpha) / denom);
        });
    }
  }

  /// 2つのWiFi表現の類似度 [0,1]
  static double wifiSimilarity(
    Map<String, double> a,
    Map<String, double> b,
    WifiMetric metric,
  ) {
    final keys = <String>{...a.keys, ...b.keys};
    switch (metric) {
      case WifiMetric.cosineLinear:
        double dot = 0, na = 0, nb = 0;
        for (final k in keys) {
          final sa = a[k] ?? 0.0;
          final sb = b[k] ?? 0.0;
          dot += sa * sb;
          na += sa * sa;
          nb += sb * sb;
        }
        if (na == 0 || nb == 0) return 0;
        return dot / (math.sqrt(na) * math.sqrt(nb));
      case WifiMetric.euclideanExponential:
        double d2 = 0;
        for (final k in keys) {
          final diff = (a[k] ?? 0.0) - (b[k] ?? 0.0);
          d2 += diff * diff;
        }
        return math.exp(-math.sqrt(d2) / _expDistanceScale);
    }
  }

  // ─── 補助 ────────────────────────────────────────────────

  /// 行が属する階（階段 z=1.5 なら 1階と2階の両方）
  static List<int> _floors(MatchCandidate c) {
    final lo = c.z.floor();
    final hi = c.z.ceil();
    return lo == hi ? [lo] : [lo, hi];
  }

  static double? _topKMean(List<double> values, int k) {
    if (values.isEmpty) return null;
    final sorted = [...values]..sort((a, b) => b.compareTo(a));
    final top = sorted.take(k);
    return top.reduce((a, b) => a + b) / top.length;
  }

  /// 値がある要素だけで平均・標準偏差を出して z 値にする（無い要素と、
  /// 散らばりが無い場合は 0）。
  static List<double> _zScores(List<double?> values) {
    final present = values.whereType<double>().toList();
    if (present.length < 2) return List<double>.filled(values.length, 0);
    final mean = present.reduce((a, b) => a + b) / present.length;
    var varSum = 0.0;
    for (final v in present) {
      varSum += (v - mean) * (v - mean);
    }
    final sd = math.sqrt(varSum / present.length);
    if (sd < 1e-9) return List<double>.filled(values.length, 0);
    return [for (final v in values) v == null ? 0.0 : (v - mean) / sd];
  }
}

class _GroupScores {
  final List<MatchCandidate> rows = [];
  final List<double> image = [];
  final List<double> wifi = [];
  double bestImage = -1;
  double bestWifi = -1;
  MatchCandidate? bestImageRow;
  MatchCandidate? bestWifiRow;
}
