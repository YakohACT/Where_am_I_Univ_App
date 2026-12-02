import 'dart:collection';

import '../models/floor_graph.dart';

/// フロア内の A* 経路探索。見つからなければ空リストを返す。
/// 距離・ヒューリスティックはいずれも正規化座標上のユークリッド距離。
List<String> findPathAStar(FloorGraph graph, String start, String goal) {
  final nodes = graph.nodes;
  final posMap = {for (final n in nodes) n.id: n.position};
  final adj = <String, List<String>>{for (final n in nodes) n.id: []};
  for (final e in graph.edges) {
    adj[e.from]!.add(e.to);
    adj[e.to]!.add(e.from);
  }

  double h(String a, String b) => (posMap[a]! - posMap[b]!).distance;

  final gScore = <String, double>{for (final n in nodes) n.id: double.infinity};
  final fScore = <String, double>{for (final n in nodes) n.id: double.infinity};
  final cameFrom = <String, String>{};

  gScore[start] = 0;
  fScore[start] = h(start, goal);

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
        fScore[nb] = tg + h(nb, goal);
        open.add(nb);
      }
    }
  }
  return [];
}
