import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../models/floor_graph.dart';
import '../pathfinding/astar.dart';
import '../theme/app_colors.dart';

/// フロアのグラフ（エッジ・ノード・ラベル・経路）を描画する。
class GraphPainter extends CustomPainter {
  final FloorGraph graph;
  final String? selectedNodeId;
  final String? startNodeId;
  final String? goalNodeId;

  /// この階に表示する経路（階をまたぐ経路のうち、この階の部分）
  final FloorRouteView route;

  const GraphPainter({
    required this.graph,
    this.selectedNodeId,
    this.startNodeId,
    this.goalNodeId,
    this.route = FloorRouteView.empty,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pos = {
      for (final n in graph.nodes)
        n.id: mapNodeToScreen(n.position, size, graph.diagram),
    };

    // 経路エッジ集合
    final pathEdgeSet = route.edgeKeys;

    // ── エッジ描画 ──
    final normalEdge = Paint()
      ..color = Colors.grey.shade400
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final pathEdge = Paint()
      ..color = AppColors.path
      ..strokeWidth = 3.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (final e in graph.edges) {
      final isPath = pathEdgeSet.contains('${e.from}-${e.to}');
      canvas.drawLine(pos[e.from]!, pos[e.to]!, isPath ? pathEdge : normalEdge);
    }

    // ── ノード & ラベル描画 ──
    final pathSet = route.nodeIds;

    for (final n in graph.nodes) {
      final p = pos[n.id]!;
      final isSelected = n.id == selectedNodeId;
      final isStart = n.id == startNodeId;
      final isGoal = n.id == goalNodeId;
      final isOnPath = pathSet.contains(n.id);

      // ノード色
      Color nodeColor = AppColors.primary;
      if (isStart) {
        nodeColor = AppColors.start;
      } else if (isGoal) {
        nodeColor = AppColors.goal;
      } else if (isOnPath) {
        nodeColor = AppColors.path;
      } else if (isSelected) {
        nodeColor = AppColors.primaryDark;
      }

      double radius = 9;
      if (isStart || isGoal) radius = 11;

      // 選択中のリング
      if (isSelected && !isStart && !isGoal) {
        canvas.drawCircle(p, radius + 4, Paint()..color = Colors.black26);
        canvas.drawCircle(
          p,
          radius + 3,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }

      canvas.drawCircle(p, radius, Paint()..color = nodeColor);

      // 始点・目的地に白縁
      if (isStart || isGoal) {
        canvas.drawCircle(
          p,
          radius,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }

      // ラベル
      final tp = TextPainter(
        text: TextSpan(
          text: n.label,
          style: TextStyle(
            color: isOnPath ? AppColors.path : Colors.black87,
            fontSize: 13,
            fontWeight: (isStart || isGoal || isOnPath)
                ? FontWeight.bold
                : FontWeight.normal,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      tp.paint(canvas, _labelOffset(n.labelAnchor, p, tp.size));
    }
  }

  Offset _labelOffset(LabelAnchor anchor, Offset p, Size s) {
    switch (anchor) {
      case LabelAnchor.left:
        return Offset(p.dx - s.width - 12, p.dy - s.height / 2);
      case LabelAnchor.aboveRight:
        return Offset(p.dx + 10, p.dy - s.height - 4);
      case LabelAnchor.right:
        return Offset(p.dx + 12, p.dy - s.height / 2);
    }
  }

  @override
  bool shouldRepaint(covariant GraphPainter old) =>
      old.graph != graph ||
      old.selectedNodeId != selectedNodeId ||
      old.startNodeId != startNodeId ||
      old.goalNodeId != goalNodeId ||
      !setEquals(old.route.nodeIds, route.nodeIds) ||
      !setEquals(old.route.edgeKeys, route.edgeKeys);
}
