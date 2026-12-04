import 'dart:ui' show Offset, Size;

import '../models/floor_graph.dart';

/// E館（KDIX）のフロアごとのグラフ定義。
///
/// ノード・エッジ・既存ノード（DB id 0〜17）の対応はすべてここが唯一の定義元。
class CampusMap {
  CampusMap._();

  // 各階の参照図の縦横（この比率でノードを配置）。
  // 1階は最初に提示された画像(758×496)。
  // 2〜4階はPDFのノード外接矩形(447.1×337.8)を基準に、画面いっぱいへ広げて配置。
  static const Size floor1Diagram = Size(758.0, 496.0);
  static const Size pdfDiagram = Size(447.1, 337.8);

  // ── 1階（参照画像 758×496 のピクセル位置を正規化）──
  static const FloorGraph floor1 = FloorGraph(
    floor: 1,
    diagram: floor1Diagram,
    nodes: [
      FloorNode('exit', '出口', Offset(0.362, 0.151),
          image: 'exit.png', baseId: 5),
      FloorNode('cross', '交差点', Offset(0.362, 0.444),
          image: 'cr.png', baseId: 2, labelAnchor: LabelAnchor.aboveRight),
      FloorNode('sc', 'sc', Offset(0.095, 0.448),
          image: 'sc.png', baseId: 15, labelAnchor: LabelAnchor.left),
      FloorNode('stair1', '階段1', Offset(0.300, 0.548),
          image: 'stair.png', baseId: 3),
      FloorNode('ev1', 'EV1', Offset(0.237, 0.649),
          image: 'ev.png', baseId: 1),
      FloorNode('lobby2', 'ロビー2', Offset(0.362, 0.649),
          image: 'lobby2.png', baseId: 8),
      FloorNode('wc', 'WC', Offset(0.499, 0.651),
          image: 'wc.png', baseId: 17),
      FloorNode('hall1', '廊下1', Offset(0.507, 0.446),
          image: 'corridor1.png', baseId: 9, labelAnchor: LabelAnchor.aboveRight),
      FloorNode('hall2', '廊下2', Offset(0.631, 0.446),
          image: 'corridor2.png', baseId: 10, labelAnchor: LabelAnchor.aboveRight),
      FloorNode('hall3', '廊下3', Offset(0.763, 0.446),
          image: 'corridor3.png', baseId: 11, labelAnchor: LabelAnchor.aboveRight),
      FloorNode('hall4', '廊下4', Offset(0.897, 0.446),
          image: 'corridor4.png', baseId: 12, labelAnchor: LabelAnchor.aboveRight),
      FloorNode('os', 'os', Offset(0.631, 0.238),
          image: 'os.png', baseId: 16),
      FloorNode('big', '大講義', Offset(0.897, 0.238),
          image: 'lc.png', baseId: 13),
      FloorNode('mid', '中講義', Offset(0.897, 0.649),
          image: 'mc.png', baseId: 14),
      FloorNode('ic', 'ic', Offset(0.161, 0.651),
          image: 'ic.png', baseId: 4, labelAnchor: LabelAnchor.left),
      FloorNode('ea', 'ea', Offset(0.095, 0.849),
          image: 'ea.png', baseId: 6, labelAnchor: LabelAnchor.left),
      FloorNode('lobby1', 'ロビー1', Offset(0.237, 0.849),
          image: 'lobby1.png', baseId: 7),
      FloorNode('entrance', '入口', Offset(0.362, 0.948),
          image: 'entrance.png', baseId: 0),
    ],
    edges: [
      GraphEdge('exit', 'cross'),
      GraphEdge('sc', 'cross'),
      GraphEdge('sc', 'ic'),
      GraphEdge('cross', 'hall1'),
      GraphEdge('cross', 'stair1'),
      GraphEdge('cross', 'lobby2'),
      GraphEdge('stair1', 'ev1'),
      GraphEdge('ev1', 'lobby2'),
      GraphEdge('lobby2', 'wc'),
      GraphEdge('lobby2', 'lobby1'),
      GraphEdge('hall1', 'hall2'),
      GraphEdge('hall2', 'hall3'),
      GraphEdge('hall3', 'hall4'),
      GraphEdge('hall2', 'os'),
      GraphEdge('hall4', 'big'),
      GraphEdge('hall4', 'mid'),
      GraphEdge('ic', 'ea'),
      GraphEdge('ic', 'lobby1'),
      GraphEdge('ic', 'ev1'),
      GraphEdge('ea', 'lobby1'),
      GraphEdge('lobby1', 'entrance'),
      GraphEdge('entrance', 'lobby2'),
    ],
  );

  // ── 2階（PDFのノード外接矩形基準・画面いっぱいに配置）──
  static const FloorGraph floor2 = FloorGraph(
    floor: 2,
    diagram: pdfDiagram,
    nodes: [
      FloorNode('enshu', '演習室', Offset(0.648, 0.080)),
      FloorNode('hall5', '廊下5', Offset(0.080, 0.224)),
      FloorNode('hall6', '廊下6', Offset(0.750, 0.224)),
      FloorNode('shokogi', '小講義', Offset(0.081, 0.413)),
      FloorNode('wc', 'WC2', Offset(0.750, 0.431), image: 'wc.png'),
      FloorNode('ev2', 'EV2', Offset(0.278, 0.541), image: 'ev.png'),
      FloorNode('lab2', '研究室2', Offset(0.860, 0.567)),
      FloorNode('hall4', '廊下4', Offset(0.083, 0.695),
          labelAnchor: LabelAnchor.aboveRight),
      FloorNode('stair2', '階段2', Offset(0.750, 0.706), image: 'stair.png'),
      FloorNode('lab1', '研究室1', Offset(0.586, 0.860)),
    ],
    edges: [
      GraphEdge('hall4', 'stair2'),
      GraphEdge('ev2', 'hall4'),
      GraphEdge('shokogi', 'hall4'),
      GraphEdge('hall5', 'shokogi'),
      GraphEdge('hall6', 'wc'),
      GraphEdge('wc', 'stair2'),
      GraphEdge('hall5', 'hall6'),
      GraphEdge('hall4', 'lab1'),
      GraphEdge('stair2', 'lab1'),
      GraphEdge('lab2', 'stair2'),
      GraphEdge('enshu', 'hall6'),
    ],
  );

  // ── 3階 ──
  static const FloorGraph floor3 = FloorGraph(
    floor: 3,
    diagram: pdfDiagram,
    nodes: [
      FloorNode('hall8', '廊下8', Offset(0.080, 0.224)),
      FloorNode('hall9', '廊下9', Offset(0.750, 0.224)),
      FloorNode('shokogi', '小講義', Offset(0.081, 0.413)),
      FloorNode('wc', 'WC3', Offset(0.750, 0.431), image: 'wc.png'),
      FloorNode('ev3', 'EV3', Offset(0.278, 0.541), image: 'ev.png'),
      FloorNode('lab2', '研究室2', Offset(0.860, 0.567)),
      FloorNode('hall7', '廊下7', Offset(0.083, 0.695)),
      FloorNode('stair3', '階段3', Offset(0.750, 0.706), image: 'stair.png'),
      FloorNode('lab1', '研究室1', Offset(0.586, 0.860)),
    ],
    edges: [
      GraphEdge('hall7', 'stair3'),
      GraphEdge('ev3', 'hall7'),
      GraphEdge('shokogi', 'hall7'),
      GraphEdge('hall8', 'shokogi'),
      GraphEdge('hall9', 'wc'),
      GraphEdge('wc', 'stair3'),
      GraphEdge('hall8', 'hall9'),
      GraphEdge('hall7', 'lab1'),
      GraphEdge('stair3', 'lab1'),
      GraphEdge('lab2', 'stair3'),
    ],
  );

  // ── 4階 ──
  static const FloorGraph floor4 = FloorGraph(
    floor: 4,
    diagram: pdfDiagram,
    nodes: [
      FloorNode('hall8', '廊下8', Offset(0.080, 0.224)),
      FloorNode('hall9', '廊下9', Offset(0.750, 0.224)),
      FloorNode('shokogi', '小講義', Offset(0.081, 0.413)),
      FloorNode('wc', 'WC4', Offset(0.750, 0.431), image: 'wc.png'),
      FloorNode('ev4', 'EV4', Offset(0.278, 0.541), image: 'ev.png'),
      FloorNode('server', 'サーバールーム', Offset(0.596, 0.541)),
      FloorNode('hall7', '廊下7', Offset(0.083, 0.695)),
      FloorNode('stair4', '階段4', Offset(0.750, 0.706), image: 'stair.png'),
    ],
    edges: [
      GraphEdge('hall7', 'stair4'),
      GraphEdge('ev4', 'hall7'),
      GraphEdge('shokogi', 'hall7'),
      GraphEdge('hall8', 'shokogi'),
      GraphEdge('hall9', 'wc'),
      GraphEdge('wc', 'stair4'),
      GraphEdge('hall8', 'hall9'),
      GraphEdge('server', 'stair4'),
    ],
  );

  /// 全フロア（階数の昇順）
  static const List<FloorGraph> floors = [floor1, floor2, floor3, floor4];

  /// 階をまたいでつながる縦移動（EV・階段）。各リストは下の階から順に、
  /// 隣り合う要素どうしが1階分の移動でつながる（ノードキー `floor:id`）。
  static const List<List<String>> verticalShafts = [
    ['1:ev1', '2:ev2', '3:ev3', '4:ev4'],
    ['1:stair1', '2:stair2', '3:stair3', '4:stair4'],
  ];

  /// 1階分の縦移動のコスト（参照図のピクセル単位）。
  ///
  /// どの参照図の対角線の半分（1階の図で約453）より大きくしてある。これにより
  /// 「同じ階の中で済む経路が、別の階を経由して短くなる」ことが無くなり、
  /// 経路探索のヒューリスティック（同じ階なら直線距離）が過大評価にならない。
  static const double floorChangeCost = 500;

  static int get minFloor => floors.first.floor;
  static int get maxFloor => floors.last.floor;

  static FloorGraph? floorGraph(int floor) {
    for (final g in floors) {
      if (g.floor == floor) return g;
    }
    return null;
  }

  /// 全フロアの全ノード
  static Iterable<NodeRef> get allNodes sync* {
    for (final g in floors) {
      for (final n in g.nodes) {
        yield NodeRef(g.floor, n);
      }
    }
  }

  /// DBに保存したキー（`floor:id`）からノードを引く
  static NodeRef? byKey(String? key) {
    if (key == null) return null;
    for (final r in allNodes) {
      if (r.key == key) return r;
    }
    return null;
  }

  /// 既存ノード（PCA基底・DB id 0〜17）を baseId 昇順で返す
  static List<NodeRef> get baseNodes =>
      allNodes.where((r) => r.node.baseId != null).toList()
        ..sort((a, b) => a.node.baseId!.compareTo(b.node.baseId!));

  /// 旧バージョンで既存ノードに使っていたDB上の名前 → ノードキー。
  /// （DB移行時に、ノードキー未設定の収集データを対応付けるために使う）
  static const Map<String, String> legacyBaseNames = {
    'EV': '1:ev1',
    '階段': '1:stair1',
    '大講義室': '1:big',
    '中講義室': '1:mid',
  };

  /// 場所名と階層から、対応するノードを推定する（DB移行用）。
  /// 同じフロアの同名ノード → 旧既存ノード名 → 1階の同名ノード の順に探す。
  static NodeRef? resolveByName(String name, double z) {
    final floor = z.floor();
    for (final r in allNodes) {
      if (r.floor == floor && r.node.label == name) return r;
    }
    final legacy = byKey(legacyBaseNames[name]);
    if (legacy != null) return legacy;
    for (final r in floor1.nodes) {
      if (r.label == name) return NodeRef(1, r);
    }
    return null;
  }

  /// 登録/アップロード時に選べる階層の候補（各階＋各階の間の階段）
  static List<double> get floorOptions => [
        for (int f = minFloor; f <= maxFloor; f++) ...[
          f.toDouble(),
          if (f < maxFloor) f + 0.5,
        ],
      ];

  /// 階層Zを表示用ラベルに変換（1→「1階」, 1.5→「1↔2階(階段)」）
  static String floorLabel(double z) {
    if (z == z.roundToDouble()) return '${z.toInt()}階';
    final lower = z.floor();
    return '$lower↔${lower + 1}階(階段)';
  }
}
