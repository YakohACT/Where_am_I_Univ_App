// ignore_for_file: avoid_print
// 現在地推定の精度を、実機DBのデータで leave-one-out 評価する。
//
// 1行ずつ「問い合わせ」として取り出し、残りの行だけを候補にして照合したとき、
// 正しい場所（node_key）を当てられるかを数える。アプリと同じ LocationMatcher を使う。
//
// 使い方（データの作り方は tool/export_eval_data.py を参照）:
//   dart run tool/evaluate.dart eval_data.json            # 保存済みの記述子で評価
//   dart run tool/evaluate.dart eval_data.json --recompute  # 写真から記述子 v1/v2 を
//                                                          # 計算し直して比較
//   dart run tool/evaluate.dart eval_data.json --no-wifi    # WiFiを使わず画像だけで評価
//
// 出力:
//   - 従来方式（1件ずつの最近傍・行ごとに画像/WiFi平均）の正解率
//   - 現在の既定設定（LocationService.matchConfig と同じ）の正解率
//   - パラメータの組み合わせを総当たりした上位の設定
//
// 注意: データが少ないと上位の設定は偶然に左右される。既定値を変えるのは、
// 場所ごとに複数件・合計で数十件以上のデータが揃ってからにすること。
// また標準化の平均・標準偏差は問い合わせ行も含めて求めている（計算量を抑えるため）。
import 'dart:convert';
import 'dart:io';

import 'package:astar_pathfinder/services/image_features.dart';
import 'package:astar_pathfinder/services/matcher.dart';

class Row {
  final int id;
  final String name;
  final String? nodeKey;
  final double z;
  final List<double>? vector;
  final Map<String, int> wifi;
  final String? photo;
  final int descVersion;
  Row(
    this.id,
    this.name,
    this.nodeKey,
    this.z,
    this.vector,
    this.wifi,
    this.photo,
    this.descVersion,
  );

  String get group => MatchCandidate.groupFor(nodeKey, name);
  int get floor => floorOfGroup(group) ?? z.floor();
}

int? floorOfGroup(String group) {
  final i = group.indexOf(':');
  if (i <= 0 || group.startsWith('name:')) return null;
  return int.tryParse(group.substring(0, i));
}

class Score {
  int n = 0, top1 = 0, top3 = 0, floor = 0;
  void add(
    List<String> ranked,
    String truthGroup,
    int? predFloor,
    int truthFloor,
  ) {
    n++;
    if (ranked.isNotEmpty && ranked.first == truthGroup) top1++;
    if (ranked.take(3).contains(truthGroup)) top3++;
    if (predFloor == truthFloor) floor++;
  }

  String pct(int k) => n == 0 ? '-' : '${(100 * k / n).toStringAsFixed(1)}%';
  @override
  String toString() =>
      '1位正解 ${pct(top1)}  3位以内 ${pct(top3)}  階の正解 ${pct(floor)}  (n=$n)';
}

void main(List<String> args) {
  final files = args.where((a) => !a.startsWith('--')).toList();
  if (files.length != 1) {
    stderr.writeln(
      '使い方: dart run tool/evaluate.dart <eval_data.json> [--recompute] [--no-wifi]',
    );
    exit(1);
  }
  final recompute = args.contains('--recompute');
  final noWifi = args.contains('--no-wifi');
  final raw = jsonDecode(File(files.first).readAsStringSync()) as List;
  final rows = [
    for (final r in raw.cast<Map<String, dynamic>>())
      Row(
        r['id'] as int,
        r['name'] as String? ?? '',
        r['node_key'] as String?,
        (r['z'] as num?)?.toDouble() ?? 1.0,
        (r['vector'] as List?)?.map((e) => (e as num).toDouble()).toList(),
        noWifi
            ? const <String, int>{}
            : (r['wifi'] as Map? ?? {}).map(
                (k, v) => MapEntry(k as String, (v as num).toInt()),
              ),
        r['photo'] as String?,
        r['desc_version'] as int? ?? 1,
      ),
  ];

  // 問い合わせにする行: 正解（node_key）があり、同じ場所の行が他にもあるもの
  final groupCount = <String, int>{};
  for (final r in rows) {
    groupCount[r.group] = (groupCount[r.group] ?? 0) + 1;
  }
  final queries = rows
      .where((r) => r.nodeKey != null && groupCount[r.group]! >= 2)
      .toList();
  print(
    'データ: ${rows.length} 行 / 場所 ${groupCount.length} か所 / '
    '問い合わせに使える行 ${queries.length} / WiFiあり ${rows.where((r) => r.wifi.isNotEmpty).length}',
  );
  if (queries.isEmpty) {
    print('同じ場所に2件以上の登録が無いため評価できません。');
    return;
  }

  // 記述子: 保存済み（現行バージョンのみ）か、写真から計算し直したもの
  final descriptorSets = <String, Map<int, List<double>?>>{};
  if (recompute) {
    for (final v in [1, 2]) {
      descriptorSets['記述子v$v'] = {
        for (final r in rows)
          r.id: r.photo == null
              ? null
              : ImageDescriptor.extract(base64Decode(r.photo!), version: v),
      };
    }
  } else {
    descriptorSets['保存済み記述子'] = {
      for (final r in rows)
        r.id: r.descVersion == ImageDescriptor.version ? r.vector : null,
    };
  }

  for (final entry in descriptorSets.entries) {
    final vectors = entry.value;
    final withVec = vectors.values.whereType<List<double>>().length;
    print('\n=== ${entry.key}（画像特徴のある行 $withVec / ${rows.length}） ===');

    final candidates = [
      for (final r in rows)
        MatchCandidate(
          id: r.id,
          name: r.name,
          group: r.group,
          vector: vectors[r.id],
          wifi: r.wifi,
          z: r.z,
          isBase: r.id < 100,
        ),
    ];

    print('従来方式            : ${_evaluateLegacy(rows, candidates, queries)}');
    print(
      '現在の既定設定      : ${_evaluate(candidates, queries, const MatchConfig())}',
    );

    // パラメータ総当たり
    final results = <(MatchConfig, Score)>[];
    for (final topK in [1, 3, 5]) {
      for (final wifiW in [0.0, 0.5, 1.0, 2.0]) {
        for (final floorW in [0.0, 0.5, 1.0]) {
          for (final metric in WifiMetric.values) {
            for (final stdAll in [true, false]) {
              final config = MatchConfig(
                topK: topK,
                wifiWeight: wifiW,
                floorWeight: floorW,
                wifiMetric: metric,
                standardizeOnAll: stdAll,
              );
              results.add((config, _evaluate(candidates, queries, config)));
            }
          }
        }
      }
    }
    results.sort((a, b) {
      final c = b.$2.top1.compareTo(a.$2.top1);
      return c != 0 ? c : b.$2.floor.compareTo(a.$2.floor);
    });
    print('上位の設定:');
    for (final (config, score) in results.take(5)) {
      print('  $score  ← $config');
    }
  }
}

Score _evaluate(
  List<MatchCandidate> candidates,
  List<Row> queries,
  MatchConfig config,
) {
  final matcher = LocationMatcher(candidates, config: config);
  final byId = {for (final c in candidates) c.id: c};
  final score = Score();
  for (final q in queries) {
    final ranked = matcher.rank(byId[q.id]!.vector, q.wifi, excludeId: q.id);
    final best = ranked.firstOrNull;
    final predFloor = best == null
        ? null
        : floorOfGroup(best.group) ?? best.bestRow.z.floor();
    score.add([for (final r in ranked) r.group], q.group, predFloor, q.floor);
  }
  return score;
}

/// 従来方式: 既存ノードだけで標準化し、行ごとに「画像類似度（WiFiが双方にあれば
/// 画像とWiFiの平均）」を出して、最も高い1行の場所を答える。
Score _evaluateLegacy(
  List<Row> rows,
  List<MatchCandidate> candidates,
  List<Row> queries,
) {
  final baseVecs = [
    for (final c in candidates)
      if (c.isBase && c.vector != null) c.vector!,
  ];
  final standardizer = baseVecs.length >= 2 ? Standardizer.fit(baseVecs) : null;
  const metric = WifiMetric.cosineLinear;
  final std = {
    for (final c in candidates)
      c.id: c.vector == null || standardizer == null
          ? null
          : standardizer.apply(c.vector!),
  };
  final reps = {
    for (final c in candidates)
      c.id: LocationMatcher.wifiRepresentation(c.wifi, metric),
  };
  final score = Score();
  for (final q in queries) {
    final qv = std[q.id];
    final qw = reps[q.id]!;
    final perGroup = <String, double>{};
    final floorOf = <String, int>{};
    for (final c in candidates) {
      if (c.id == q.id) continue;
      final v = std[c.id];
      if (qv == null || v == null) continue; // 従来方式は画像が必須
      final img = (cosineSimilarity(qv, v).clamp(-1.0, 1.0) + 1) / 2;
      final useWifi = q.wifi.isNotEmpty && c.wifi.isNotEmpty;
      final s = useWifi
          ? (img + LocationMatcher.wifiSimilarity(qw, reps[c.id]!, metric)) / 2
          : img;
      if (s > (perGroup[c.group] ?? -1)) {
        perGroup[c.group] = s;
        floorOf[c.group] = floorOfGroup(c.group) ?? c.z.floor();
      }
    }
    final ranked = perGroup.keys.toList()
      ..sort((a, b) => perGroup[b]!.compareTo(perGroup[a]!));
    score.add(
      ranked,
      q.group,
      ranked.isEmpty ? null : floorOf[ranked.first],
      q.floor,
    );
  }
  return score;
}
