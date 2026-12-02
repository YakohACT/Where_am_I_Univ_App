// 照合ロジック（Matcher）・記述子 v2・経路探索の純Dartテスト。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:astar_pathfinder/data/campus_map.dart';
import 'package:astar_pathfinder/pathfinding/astar.dart';
import 'package:astar_pathfinder/services/image_features.dart';
import 'package:astar_pathfinder/services/matcher.dart';

MatchCandidate cand(
  int id,
  String group,
  List<double>? v, {
  Map<String, int> wifi = const {},
  double z = 1,
}) => MatchCandidate(
  id: id,
  group: group,
  vector: v,
  wifi: wifi,
  z: z,
  isBase: id < 100,
);

void main() {
  group('Matcher', () {
    test('画像だけなら最も似た場所を返す', () {
      final m = LocationMatcher([
        cand(1, '1:a', [1, 0, 0, 0]),
        cand(2, '1:b', [0, 1, 0, 0]),
        cand(3, '1:c', [0, 0, 1, 0]),
      ]);
      expect(m.match([0.9, 0.1, 0, 0], null)!.group, '1:a');
    });

    test('同じ場所の行はまとめて1つの候補になる', () {
      final m = LocationMatcher([
        cand(1, '1:a', [1, 0, 0]),
        cand(101, '1:a', [0.9, 0.1, 0]),
        cand(2, '1:b', [0, 1, 0]),
        cand(3, '1:c', [0, 0, 1]),
      ]);
      final ranked = m.rank([1, 0, 0], null);
      expect(ranked.map((r) => r.group).toList()..sort(), [
        '1:a',
        '1:b',
        '1:c',
      ]);
      expect(ranked.first.group, '1:a');
      expect(ranked.first.confidence, greaterThan(1 / 3));
    });

    test('excludeId の行は候補から外れる（leave-one-out）', () {
      final m = LocationMatcher([
        cand(1, '1:a', [1, 0, 0]),
        cand(2, '1:b', [0.8, 0.2, 0]),
        cand(3, '1:c', [0, 0, 1]),
      ]);
      expect(m.match([1, 0, 0], null, excludeId: 1)!.group, '1:b');
    });

    test('画像が同点なら WiFi が一致する場所を選ぶ', () {
      final wifiA = {'ap1': -40, 'ap2': -60};
      final wifiB = {'ap8': -40, 'ap9': -60};
      for (final metric in WifiMetric.values) {
        final m = LocationMatcher([
          cand(101, '1:a', [1, 0, 0], wifi: wifiA),
          cand(102, '2:b', [1, 0, 0], wifi: wifiB, z: 2),
          cand(103, '3:c', [0, 0, 1], z: 3),
        ], config: MatchConfig(wifiMetric: metric));
        expect(
          m.match([1, 0, 0], {'ap8': -42, 'ap9': -58})!.group,
          '2:b',
          reason: metric.name,
        );
      }
    });

    test('WiFiの無い場所にも、WiFiから推定した階の手がかりが効く', () {
      // x(1階) と y(2階) は画像が同点で、どちらも WiFi データが無い。
      // 1階の別の場所 z が問い合わせの WiFi と一致 → 1階らしい → x を選ぶ
      final m = LocationMatcher([
        cand(1, '1:x', [1, 0, 0]),
        cand(2, '2:y', [1, 0, 0], z: 2),
        cand(101, '1:z', [0, 0, 1], wifi: {'ap1': -40}),
        cand(102, '2:w', [0, 1, 0], wifi: {'ap9': -40}, z: 2),
      ]);
      final r = m.match([1, 0, 0], {'ap1': -45});
      expect(r!.group, '1:x');
      expect(r.wifiFloor, 1);
    });

    test('画像特徴の無い行（旧形式）も WiFi だけで候補になる', () {
      final m = LocationMatcher([
        cand(1, '1:a', [1, 0, 0]),
        cand(2, '1:b', [0, 1, 0]),
        cand(101, '2:old', null, wifi: {'ap5': -40}, z: 2),
      ]);
      final ranked = m.rank([0, 0, 1], {'ap5': -41});
      expect(ranked.map((r) => r.group), contains('2:old'));
      expect(ranked.firstWhere((r) => r.group == '2:old').imageSim, isNull);
    });

    test('WiFi類似度: 同じ指紋は1、共通APが無ければ低い', () {
      for (final metric in WifiMetric.values) {
        final a = LocationMatcher.wifiRepresentation({
          'x': -50,
          'y': -70,
        }, metric);
        final b = LocationMatcher.wifiRepresentation({
          'p': -50,
          'q': -70,
        }, metric);
        expect(LocationMatcher.wifiSimilarity(a, a, metric), closeTo(1, 1e-9));
        expect(LocationMatcher.wifiSimilarity(a, b, metric), lessThan(0.5));
      }
    });
  });

  group('ImageDescriptor v2', () {
    final bases = CampusMap.baseNodes;
    final srcs = [
      for (final r in bases)
        File('assets/images/${r.node.image}').readAsBytesSync(),
    ];

    test('次元数（v1=82, v2=210）', () {
      expect(ImageDescriptor.extract(srcs.first, version: 1)!.length, 82);
      expect(ImageDescriptor.extract(srcs.first)!.length, ImageDescriptor.dim);
      expect(ImageDescriptor.dim, 210);
    });

    test('暗く撮り直した写真でも元の場所に一致する（v1 より多く当たる）', () {
      int correct(int version) {
        final m = LocationMatcher([
          for (var i = 0; i < srcs.length; i++)
            cand(
              i,
              bases[i].key,
              ImageDescriptor.extract(srcs[i], version: version),
            ),
        ]);
        var ok = 0;
        for (var i = 0; i < srcs.length; i++) {
          final dark = img.adjustColor(
            img.decodeImage(srcs[i])!,
            brightness: 0.7,
          );
          final q = ImageDescriptor.extract(
            img.encodeJpg(dark),
            version: version,
          );
          if (m.match(q, null)?.group == bases[i].key) ok++;
        }
        return ok;
      }

      final v1 = correct(1), v2 = correct(2);
      expect(v2, greaterThan(v1));
      expect(v2, greaterThanOrEqualTo(16));
    });
  });

  group('findPathAStar（縦横比の補正）', () {
    test('参照図の縮尺で最短経路を選ぶ', () {
      // 正規化座標のまま測ると sc>cross>stair1 だが、縦横の縮尺を揃えると
      // sc>ic>ev1>stair1 の方が短い
      expect(findPathAStar(CampusMap.floor1, 'sc', 'stair1'), [
        'sc',
        'ic',
        'ev1',
        'stair1',
      ]);
    });
  });
}
