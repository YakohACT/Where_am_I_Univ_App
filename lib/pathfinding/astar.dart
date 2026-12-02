import 'dart:collection';

import 'dart:ui' show Offset;

import '../models/floor_graph.dart';

/// フロア内の A* 経路探索。見つからなければ空リストを返す。
///
/// 距離・ヒューリスティックはいずれも参照図上のユークリッド距離。正規化座標(0〜1)は
/// 縦横で縮尺が違うため、参照図の幅・高さを掛けて縦横の縮尺を揃えてから測る。
/// ヒューリスティック（直線距離）は辺の長さ以下なので許容的で、最短経路が保証される。
List<String> findPathAStar(FloorGraph graph, String start, String goal) {
  final nodes = graph.nodes;
  final w = graph.diagram.width;
  final h = graph.diagram.height;
  final posMap = {
    for (final n in nodes)
      n.id: Offset(n.position.dx * w, n.position.dy * h),
  };
  final adj = <String, List<String>>{for (final n in nodes) n.id: []};
  for (final e in graph.edges) {
    adj[e.from]!.add(e.to);
    adj[e.to]!.add(e.from);
  }

  double heuristic(String a, String b) => (posMap[a]! - posMap[b]!).distance;

  final gScore = <String, double>{for (final n in nodes) n.id: double.infinity};
  final fScore = <String, double>{for (final n in nodes) n.id: double.infinity};
  final cameFrom = <String, String>{};

  gScore[start] = 0;
  fScore[start] = heuristic(start, goal);

  final open = SplayTreeSet<String>(
    (a, b) {
      final d = fScore[a]!.compareTo(fScore[b]!);
      return d != 0 ? d : a.compareTo(b);
    },
  )..add(start);

  while (open.isNotEmpty) {
    final current = open.first;
    if (current == goal) {
      final path = <String>[];
      String? node = goal;
      while (node != null) {
        path.insert(0, node);
        node = cameFrom[node];
      }
      return path;
    }
    open.remove(current);
    for (final nb in adj[current]!) {
      final tg = gScore[current]! + (posMap[current]! - posMap[nb]!).distance;
      if (tg < gScore[nb]!) {
        open.remove(nb);
        cameFrom[nb] = current;
        gScore[nb] = tg;
        fScore[nb] = tg + heuristic(nb, goal);
        open.add(nb);
      }
    }
  }
  return [];
}
