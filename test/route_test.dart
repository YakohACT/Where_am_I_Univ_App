// 全フロアをまたぐ経路探索（findRoute）と、階ごとの表示の切り出しのテスト。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:astar_pathfinder/data/campus_map.dart';
import 'package:astar_pathfinder/pathfinding/astar.dart';

List<String> keys(String a, String b) => [
  for (final r in findRoute(a, b)) r.key,
];

void main() {
  group('findRoute（同じ階）', () {
    test('1階: 入口から大講義まで経路が見つかる', () {
      final path = keys('1:entrance', '1:big');
      expect(path.first, '1:entrance');
      expect(path.last, '1:big');
      expect(
        path.every((k) => k.startsWith('1:')),
        isTrue,
        reason: '同じ階の移動で別の階を経由しない',
      );
    });

    test('始点=終点なら1ノードの経路', () {
      expect(keys('1:wc', '1:wc'), ['1:wc']);
    });

    test('参照図の縦横の縮尺を揃えて最短経路を選ぶ', () {
      // 正規化座標のまま測ると sc>cross>stair1 だが、縮尺を揃えると下の方が短い
      expect(keys('1:sc', '1:stair1'), ['1:sc', '1:ic', '1:ev1', '1:stair1']);
    });

    test('存在しないノードなら空', () {
      expect(findRoute('1:none', '1:wc'), isEmpty);
    });
  });

  group('findRoute（階をまたぐ）', () {
    test('1階入口 → 4階小講義: EVで上がる', () {
      expect(keys('1:entrance', '4:shokogi'), [
        '1:entrance',
        '1:lobby2',
        '1:ev1',
        '2:ev2',
        '3:ev3',
        '4:ev4',
        '4:hall7',
        '4:shokogi',
      ]);
    });

    test('上り・下りで同じ経路を逆にたどる', () {
      expect(
        keys('4:shokogi', '1:entrance'),
        keys('1:entrance', '4:shokogi').reversed.toList(),
      );
    });

    test('全ノードの組で経路が見つかる（全階がつながっている）', () {
      final all = [for (final r in CampusMap.allNodes) r.key];
      for (final a in all) {
        for (final b in all) {
          expect(findRoute(a, b), isNotEmpty, reason: '$a → $b');
        }
      }
    });

    test('1階分の移動コストは各参照図の対角線の半分より大きい（許容的ヒューリスティックの前提）', () {
      for (final g in CampusMap.floors) {
        final d = g.diagram;
        final halfDiagonal =
            0.5 * sqrt(d.width * d.width + d.height * d.height);
        expect(
          CampusMap.floorChangeCost,
          greaterThan(halfDiagonal),
          reason: '${g.floor}階',
        );
      }
    });
  });

  group('階ごとの表示', () {
    final route = findRoute('1:entrance', '4:shokogi');

    test('通る階の順番', () {
      expect(routeFloors(route), [1, 2, 3, 4]);
    });

    test('1階: 入口→ロビー2→EV1 のノードとエッジ', () {
      final v = FloorRouteView.of(route, 1);
      expect(v.nodeIds, {'entrance', 'lobby2', 'ev1'});
      expect(v.edgeKeys, containsAll(['entrance-lobby2', 'lobby2-ev1']));
    });

    test('2階・3階: EV だけが光り、エッジは無い', () {
      expect(FloorRouteView.of(route, 2).nodeIds, {'ev2'});
      expect(FloorRouteView.of(route, 2).edgeKeys, isEmpty);
      expect(FloorRouteView.of(route, 3).nodeIds, {'ev3'});
      expect(FloorRouteView.of(route, 3).edgeKeys, isEmpty);
    });

    test('4階: EV4→廊下7→小講義', () {
      final v = FloorRouteView.of(route, 4);
      expect(v.nodeIds, {'ev4', 'hall7', 'shokogi'});
      expect(v.edgeKeys, containsAll(['ev4-hall7', 'hall7-shokogi']));
    });
  });
}
