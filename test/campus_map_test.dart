// フロア定義（CampusMap）・経路探索・画像記述子の純Dartテスト。
//
// 注: アプリ本体(MyApp)を pump すると LocationService.init() が
// sqflite / rootBundle などのプラットフォームプラグインを呼び、デバイスの無い
// CI(flutter test) では失敗する。そのため、ここではプラグイン不要で決定的な
// ロジックのみを検証する。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:astar_pathfinder/data/campus_map.dart';
import 'package:astar_pathfinder/pathfinding/astar.dart';
import 'package:astar_pathfinder/services/embedding_repository.dart';
import 'package:astar_pathfinder/services/image_features.dart';

void main() {
  group('CampusMap.baseNodes（既存ノード）', () {
    final bases = CampusMap.baseNodes;

    test('既存ノードは18件・すべて1階', () {
      expect(bases.length, 18);
      expect(bases.every((r) => r.floor == 1), isTrue);
    });

    test('baseId は 0〜17 の連番で、収集データIDと衝突しない', () {
      final ids = bases.map((r) => r.node.baseId!).toList();
      expect(ids, List.generate(18, (i) => i));
      expect(ids.every(isBaseId), isTrue);
    });

    test('既存ノードの画像は重複せず、アセットが存在する', () {
      final images = bases.map((r) => r.node.image!).toList();
      expect(images.toSet().length, 18, reason: '画像名が重複している');
      for (final img in images) {
        expect(File('assets/images/$img').existsSync(), isTrue,
            reason: '$img が assets/images に無い');
      }
    });
  });

  group('CampusMap（全フロア）', () {
    test('ノードキーは全フロアで一意', () {
      final keys = CampusMap.allNodes.map((r) => r.key).toList();
      expect(keys.toSet().length, keys.length);
    });

    test('エッジの両端は同じフロアに存在する', () {
      for (final g in CampusMap.floors) {
        for (final e in g.edges) {
          expect(g.nodeById(e.from), isNotNull, reason: '${g.floor}階 ${e.from}');
          expect(g.nodeById(e.to), isNotNull, reason: '${g.floor}階 ${e.to}');
        }
      }
    });

    test('指定された画像はすべてアセットに存在する', () {
      for (final r in CampusMap.allNodes) {
        final img = r.node.image;
        if (img == null) continue;
        expect(File('assets/images/$img').existsSync(), isTrue,
            reason: '${r.key} の $img が無い');
      }
    });

    test('byKey で別フロアの同じ画像のノードを区別できる', () {
      expect(CampusMap.byKey('1:ev1')!.node.label, 'EV1');
      expect(CampusMap.byKey('2:ev2')!.node.label, 'EV2');
      expect(CampusMap.byKey('2:wc')!.node.label, 'WC2');
      expect(CampusMap.byKey('9:none'), isNull);
      expect(CampusMap.byKey(null), isNull);
    });

    test('resolveByName は階層・旧名から対応ノードを引く（DB移行用）', () {
      expect(CampusMap.resolveByName('小講義', 3)!.key, '3:shokogi');
      expect(CampusMap.resolveByName('大講義室', 1)!.key, '1:big');
      expect(CampusMap.resolveByName('EV', 1)!.key, '1:ev1');
      expect(CampusMap.resolveByName('入口', 2)!.key, '1:entrance');
      expect(CampusMap.resolveByName('3階廊下', 3), isNull);
    });

    test('floorOptions と floorLabel', () {
      expect(CampusMap.floorOptions, [1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0]);
      expect(CampusMap.floorLabel(2), '2階');
      expect(CampusMap.floorLabel(1.5), '1↔2階(階段)');
    });
  });

  group('findPathAStar', () {
    test('1階: 入口から大講義まで経路が見つかる', () {
      final path = findPathAStar(CampusMap.floor1, 'entrance', 'big');
      expect(path.first, 'entrance');
      expect(path.last, 'big');
    });

    test('始点=終点なら1ノードの経路', () {
      expect(findPathAStar(CampusMap.floor1, 'wc', 'wc'), ['wc']);
    });
  });

  group('ImageDescriptor', () {
    test('アセット画像から既定次元の記述子を抽出できる', () {
      final bytes = File('assets/images/ev.png').readAsBytesSync();
      final feat = ImageDescriptor.extract(bytes);
      expect(feat, isNotNull);
      expect(feat!.length, ImageDescriptor.dim);
    });

    test('画像でないバイト列は null', () {
      expect(ImageDescriptor.extract(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });
}
