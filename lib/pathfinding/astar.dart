import 'dart:collection';
import 'dart:ui' show Offset;

import '../data/campus_map.dart';
import '../models/floor_graph.dart';

/// 全フロアをまたぐ A* 経路探索。始点・目的地はノードキー（`floor:id`）。
/// 見つからなければ空リストを返す。
///
/// - 同じ階の移動: 参照図上のユークリッド距離。正規化座標(0〜1)は縦横で縮尺が
///   違うため、参照図の幅・高さを掛けて縦横の縮尺を揃えてから測る。
/// - 階をまたぐ移動: [CampusMap.verticalShafts] の隣り合う階どうしを
///   [CampusMap.floorChangeCost] でつなぐ（EV・階段）。
/// - ヒューリスティック: 目的地と同じ階なら直線距離、違う階なら
///   「階の差 × 1階分のコスト」。どちらも実際の残りコスト以下なので許容的で、
///   最短経路が保証される（[CampusMap.floorChangeCost] の説明も参照）。
List<NodeRef> findRoute(String startKey, String goalKey) {
  final refs = {for (final r in CampusMap.allNodes) r.key: r};
  final start = refs[startKey];
  final goal = refs[goalKey];
  if (start == null || goal == null) return const [];

  // 参照図の縮尺に揃えた座標
  final pos = <String, Offset>{};
  for (final g in CampusMap.floors) {
    for (final n in g.nodes) {
      pos[NodeRef.nodeKey(g.floor, n.id)] = Offset(
        n.position.dx * g.diagram.width,
        n.position.dy * g.diagram.height,
      );
    }
  }

  // 隣接リスト（キー → [(隣のキー, コスト)]）
  final adj = <String, List<(String, double)>>{
    for (final k in refs.keys) k: [],
  };
  void link(String a, String b, double cost) {
    adj[a]!.add((b, cost));
    adj[b]!.add((a, cost));
  }

  for (final g in CampusMap.floors) {
    for (final e in g.edges) {
      final a = NodeRef.nodeKey(g.floor, e.from);
      final b = NodeRef.nodeKey(g.floor, e.to);
      link(a, b, (pos[a]! - pos[b]!).distance);
    }
  }
  for (final shaft in CampusMap.verticalShafts) {
    for (int i = 0; i + 1 < shaft.length; i++) {
      if (refs.containsKey(shaft[i]) && refs.containsKey(shaft[i + 1])) {
        link(shaft[i], shaft[i + 1], CampusMap.floorChangeCost);
      }
    }
  }

  double heuristic(String k) {
    final r = refs[k]!;
    if (r.floor == goal.floor) return (pos[k]! - pos[goalKey]!).distance;
    return (r.floor - goal.floor).abs() * CampusMap.floorChangeCost;
  }

  final gScore = <String, double>{startKey: 0};
  final fScore = <String, double>{startKey: heuristic(startKey)};
  final cameFrom = <String, String>{};
  final open = SplayTreeSet<String>((a, b) {
    final d = fScore[a]!.compareTo(fScore[b]!);
    return d != 0 ? d : a.compareTo(b);
  })..add(startKey);

  while (open.isNotEmpty) {
    final current = open.first;
    if (current == goalKey) {
      final path = <NodeRef>[];
      String? k = goalKey;
      while (k != null) {
        path.insert(0, refs[k]!);
        k = cameFrom[k];
      }
      return path;
    }
    open.remove(current);
    for (final (nb, cost) in adj[current]!) {
      final tg = gScore[current]! + cost;
      if (tg < (gScore[nb] ?? double.infinity)) {
        // fScore を変える前に外す（順序付き集合のため）。未訪問なら集合に無い
        if (fScore.containsKey(nb)) open.remove(nb);
        cameFrom[nb] = current;
        gScore[nb] = tg;
        fScore[nb] = tg + heuristic(nb);
        open.add(nb);
      }
    }
  }
  return const [];
}

/// 経路のうち、ある階に表示する部分
class FloorRouteView {
  /// この階で経路に含まれるノードID
  final Set<String> nodeIds;

  /// この階で経路が通るエッジ（`a-b` と `b-a` の両方を入れる）
  final Set<String> edgeKeys;

  const FloorRouteView(this.nodeIds, this.edgeKeys);

  static const empty = FloorRouteView({}, {});

  /// 経路 [route] のうち [floor] 階の部分を取り出す
  factory FloorRouteView.of(List<NodeRef> route, int floor) {
    final nodes = <String>{
      for (final r in route)
        if (r.floor == floor) r.node.id,
    };
    final edges = <String>{};
    for (int i = 0; i + 1 < route.length; i++) {
      final a = route[i], b = route[i + 1];
      if (a.floor == floor && b.floor == floor) {
        edges
          ..add('${a.node.id}-${b.node.id}')
          ..add('${b.node.id}-${a.node.id}');
      }
    }
    return FloorRouteView(nodes, edges);
  }
}

/// 経路が通る階を、通る順に（連続する同じ階はまとめて）返す
List<int> routeFloors(List<NodeRef> route) {
  final floors = <int>[];
  for (final r in route) {
    if (floors.isEmpty || floors.last != r.floor) floors.add(r.floor);
  }
  return floors;
}
