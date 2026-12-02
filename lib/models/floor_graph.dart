import 'dart:ui' show Offset, Size;

/// ノードラベルをノード円のどちら側に描くか。
enum LabelAnchor {
  /// 右側・縦中央（既定）
  right,

  /// 左側・縦中央
  left,

  /// 右上
  aboveRight,
}

/// フロア図上のノード1件。
///
/// アプリ内のノードはこの型だけで表す（グラフ描画・経路探索・DB登録・位置推定の
/// すべてで共通）。フロアをまたいで一意に識別するときは [NodeRef.key] を使う。
class FloorNode {
  /// フロア内で一意なID（例: `ev1`, `hall4`）
  final String id;

  /// 表示名。DBに登録する場所名にもこの値を使う。
  final String label;

  /// 参照図基準の正規化座標 (0.0〜1.0)
  final Offset position;

  /// `assets/images/` 配下の代表写真。写真が無いノードは null。
  final String? image;

  /// 既存ノード（DBの id 0〜17）として埋め込み・PCA基底の構築に使う場合のDB ID。
  final int? baseId;

  /// ラベルの描画位置
  final LabelAnchor labelAnchor;

  const FloorNode(
    this.id,
    this.label,
    this.position, {
    this.image,
    this.baseId,
    this.labelAnchor = LabelAnchor.right,
  });

  /// 上下の階へ移動できる縦移動ノード（階段・EV）か
  bool get isVertical => id.startsWith('ev') || id.startsWith('stair');
}

/// 無向エッジ
class GraphEdge {
  final String from;
  final String to;
  const GraphEdge(this.from, this.to);
}

/// 1フロア分のグラフ
class FloorGraph {
  final int floor;

  /// 参照図の縦横（この比率を保ってノードを配置する）
  final Size diagram;
  final List<FloorNode> nodes;
  final List<GraphEdge> edges;

  const FloorGraph({
    required this.floor,
    required this.diagram,
    required this.nodes,
    required this.edges,
  });

  FloorNode? nodeById(String id) {
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }
}

/// フロアをまたいでノードを指す参照。
class NodeRef {
  final int floor;
  final FloorNode node;
  const NodeRef(this.floor, this.node);

  /// DBに保存する一意キー（例: `1:ev1`）
  String get key => nodeKey(floor, node.id);

  static String nodeKey(int floor, String id) => '$floor:$id';
}

/// 参照図基準の正規化座標(0〜1)を、参照図のアスペクト比を保ったまま
/// 描画領域の中央にフィットさせてスクリーン座標へ変換する。
/// （領域に合わせて座標を独立に引き伸ばさず、図どおりの「形」を維持）
Offset mapNodeToScreen(Offset norm, Size size, Size diagram) {
  final sx = size.width / diagram.width;
  final sy = size.height / diagram.height;
  final s = sx < sy ? sx : sy;
  final boxW = diagram.width * s;
  final boxH = diagram.height * s;
  final ox = (size.width - boxW) / 2;
  final oy = (size.height - boxH) / 2;
  return Offset(ox + norm.dx * boxW, oy + norm.dy * boxH);
}
