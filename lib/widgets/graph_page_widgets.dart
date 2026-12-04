import 'package:flutter/material.dart';

import '../data/campus_map.dart';
import '../models/floor_graph.dart';
import '../theme/app_colors.dart';

// ─── 判定結果バナー ──────────────────────────────────────────

class ResultBanner extends StatelessWidget {
  final String text;
  const ResultBanner({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF323232),
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 8,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            const Icon(Icons.place, color: Color(0xFF7BB7FF), size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── 階層選択プルダウン（左上）────────────────────────────────

class FloorSelector extends StatelessWidget {
  final int floor;
  final ValueChanged<int> onChanged;
  const FloorSelector({
    super.key,
    required this.floor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.black26),
          boxShadow: const [
            BoxShadow(
              color: Colors.black12,
              blurRadius: 4,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.layers_outlined,
              size: 18,
              color: AppColors.primary,
            ),
            const SizedBox(width: 4),
            DropdownButton<int>(
              value: floor,
              isDense: true,
              underline: const SizedBox.shrink(),
              items: [
                for (final g in CampusMap.floors)
                  DropdownMenuItem(value: g.floor, child: Text('${g.floor}階')),
              ],
              onChanged: (f) {
                if (f != null) onChanged(f);
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ─── 詳細パネル ──────────────────────────────────────────────

class NodeDetailPanel extends StatelessWidget {
  final FloorNode node;
  final int floor; // 現在の階層（z）
  final VoidCallback onRegisterPhoto;
  final VoidCallback onSetStart;
  final VoidCallback onSetGoal;
  final VoidCallback? onStairUp; // null なら上の階へは移動不可
  final VoidCallback? onStairDown; // null なら下の階へは移動不可

  const NodeDetailPanel({
    super.key,
    required this.node,
    required this.floor,
    required this.onRegisterPhoto,
    required this.onSetStart,
    required this.onSetGoal,
    required this.onStairUp,
    required this.onStairDown,
  });

  static const double _photoW = 170;
  static const double _photoH = 260;

  @override
  Widget build(BuildContext context) {
    // 表示用座標（正規化値を100倍してピクセルっぽく表示）
    final int cx = (node.position.dx * 100).round();
    final int cy = (node.position.dy * 100).round();

    const placeholder = Center(
      child: Text(
        '選択した\nノードの\n写真',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 18, color: Colors.black54),
      ),
    );
    final Widget photo = node.image == null
        ? placeholder
        : Image.asset(
            'assets/images/${node.image}',
            width: _photoW,
            height: _photoH,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          );

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // ── 写真エリア ──
          Container(
            width: _photoW,
            height: _photoH,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.black87, width: 2.5),
              borderRadius: BorderRadius.circular(28),
            ),
            clipBehavior: Clip.antiAlias,
            child: photo,
          ),

          const SizedBox(width: 20),

          // ── ノード情報 & ボタン ──
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  node.label,
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                const SizedBox(height: 4),
                // ID ｜ 階層 ｜ 座標(x,y,z)
                Text(
                  'ID:${node.id} ｜ 階層:${CampusMap.floorLabel(floor.toDouble())} ｜ 座標:($cx,$cy,$floor)',
                  style: const TextStyle(fontSize: 16, color: Colors.black54),
                ),
                const SizedBox(height: 18),

                // 縦移動ノード（階段・EV）なら上下の階への移動ボタン
                if (node.isVertical) ...[
                  Row(
                    children: [
                      Expanded(
                        child: ActionButton(
                          label: '🔼 上の階へ',
                          color: AppColors.vertical,
                          onTap: onStairUp,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: ActionButton(
                          label: '🔽 下の階へ',
                          color: AppColors.vertical,
                          onTap: onStairDown,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                ],

                ActionButton(
                  label: '新しい写真を登録する',
                  color: AppColors.primary,
                  onTap: onRegisterPhoto,
                ),
                const SizedBox(height: 11),
                ActionButton(
                  label: 'ここを始点にする',
                  color: AppColors.start,
                  onTap: onSetStart,
                ),
                const SizedBox(height: 11),
                ActionButton(
                  label: 'ここを目的地とする',
                  color: AppColors.goal,
                  onTap: onSetGoal,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── アクションボタン ─────────────────────────────────────────

class ActionButton extends StatelessWidget {
  final String label;
  final Color color;
  final VoidCallback? onTap; // null で無効化（階段の上下移動など）

  const ActionButton({
    super.key,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 58,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          disabledBackgroundColor: Colors.black12,
          elevation: 0,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w600,
            height: 1.15,
          ),
        ),
      ),
    );
  }
}

// ─── 経路が通る階（右上）────────────────────────────────────────

/// 階をまたぐ経路のとき、通る階を順に並べて表示する。タップでその階へ切り替える。
class RouteFloorsBar extends StatelessWidget {
  final List<int> floors; // 通る順（例: [1, 2, 3, 4]）
  final int currentFloor;
  final ValueChanged<int> onSelect;

  const RouteFloorsBar({
    super.key,
    required this.floors,
    required this.currentFloor,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      const Icon(Icons.route, size: 16, color: AppColors.path),
      const SizedBox(width: 4),
    ];
    for (int i = 0; i < floors.length; i++) {
      if (i > 0) {
        children.add(
          const Icon(Icons.chevron_right, size: 16, color: Colors.black38),
        );
      }
      final f = floors[i];
      final isCurrent = f == currentFloor;
      children.add(
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: isCurrent ? null : () => onSelect(f),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isCurrent ? AppColors.path : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$f階',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isCurrent ? Colors.white : Colors.black87,
              ),
            ),
          ),
        ),
      );
    }
    return Material(
      color: Colors.white,
      elevation: 2,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}
