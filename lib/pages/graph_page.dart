import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/campus_map.dart';
import '../models/floor_graph.dart';
import '../pathfinding/astar.dart';
import '../services/location_service.dart';
import '../services/wifi_service.dart';
import '../theme/app_colors.dart';
import '../widgets/graph_page_widgets.dart';
import '../widgets/graph_painter.dart';
import 'data_manager_page.dart';
import 'photo_register_page.dart';

/// メイン画面: フロアのグラフ表示・経路探索・写真による現在地推定。
class GraphPage extends StatefulWidget {
  const GraphPage({super.key});

  @override
  State<GraphPage> createState() => _GraphPageState();
}

class _GraphPageState extends State<GraphPage> {
  int _floor = CampusMap.minFloor; // 表示中の階層
  FloorGraph get _graph => CampusMap.floorGraph(_floor) ?? CampusMap.floor1;

  FloorNode? _selectedNode;

  // 始点・目的地はノードキー（`floor:id`）で持つので、別の階どうしでもよい
  String? _startKey;
  String? _goalKey;
  List<NodeRef> _route = const []; // 全階をまたぐ経路（始点→目的地）

  final ImagePicker _picker = ImagePicker();

  // 画像識別（類似度判定）・画面遷移の準備など、待ち時間のある処理の状態
  bool _photoFlowActive = false; // 撮影〜判定の途中（二重起動防止）
  String? _busyMessage; // 非nullの間、画面全体に処理中オーバーレイを出す
  String? _matchBanner; // 判定結果バナー文言（一定時間表示）
  Timer? _bannerTimer;

  @override
  void initState() {
    super.initState();
    // 埋め込み・PCA・DBを先に準備しておく（失敗しても利用時に再試行される）
    LocationService.instance.init().catchError(
      (Object e) => debugPrint('LocationService.init failed: $e'),
    );
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    super.dispose();
  }

  void _setBusy(String? message) => setState(() => _busyMessage = message);

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // ─── カメラで撮影 → 画像＋WiFiでDB全件と照合し場所を推定（option B）──
  Future<void> _identifyByPhoto() async {
    if (_photoFlowActive) return;
    _photoFlowActive = true;
    try {
      await _runPhotoIdentification();
    } finally {
      _photoFlowActive = false;
      if (mounted && _busyMessage != null) _setBusy(null);
    }
  }

  Future<void> _runPhotoIdentification() async {
    // 現在地のWiFi指紋（Android。失敗時は空→画像のみで推定）。
    // 権限ダイアログをカメラより先に済ませ、撮影している間にスキャンを進めておく。
    await WifiService.instance.ensurePermissions();
    final wifiFuture = WifiService.instance.scan();

    final XFile? photo;
    try {
      photo = await _picker.pickImage(
        source: ImageSource.camera,
        // 記述子は 48×48 に縮小して使うため、大きな画像は読み込み時間の無駄になる
        maxWidth: kAnalysisImageMaxWidth,
        imageQuality: 85,
      );
    } catch (e) {
      debugPrint('pickImage failed: $e');
      if (mounted) _showSnack('カメラの起動に失敗しました');
      return;
    }
    if (photo == null || !mounted) return; // キャンセル

    _setBusy('画像を解析中...');
    try {
      final queryBytes = await File(photo.path).readAsBytes();
      final (feat, wifi) = await (
        LocationService.instance.describe(queryBytes),
        wifiFuture,
      ).wait;
      if (!mounted) return;
      if (feat == null) {
        _showSnack('撮影画像を解析できませんでした');
        return;
      }
      final match = await LocationService.instance.identify(feat, wifi: wifi);
      if (!mounted) return;
      if (match == null) {
        _showSnack('撮影画像を解析できませんでした');
        return;
      }
      _showMatch(match);
    } catch (e) {
      debugPrint('identifyByPhoto failed: $e');
      if (mounted) _showSnack('現在地の推定に失敗しました');
    }
  }

  void _showMatch(IdentifyResult match) {
    // 一致したDB行をグラフ上のノードへ対応付け（ノードキーで一意に解決）
    final ref = CampusMap.byKey(match.nodeKey);

    final label = ref?.node.label ?? match.name;
    final floor = ref != null
        ? CampusMap.floorLabel(ref.floor.toDouble())
        : CampusMap.floorLabel(match.z);
    final confidence = (match.confidence * 100).toStringAsFixed(0);
    String pct(double? v) => '${((v ?? 0) * 100).toStringAsFixed(0)}%';
    // 画像/WiFiの内訳（使った方だけ）
    final method = [
      if (match.imageSim != null) '画像${pct(match.imageSim)}',
      if (match.usedWifi) 'WiFi${pct(match.wifiSim)}',
    ].join(' + ');
    final source = match.isBase ? '既存' : '蓄積';

    setState(() {
      if (ref != null) {
        _floor = ref.floor; // 該当フロアへ切替（経路は保持）
        _selectedNode = ref.node; // 最類似ノードを選択状態に
      }
      _matchBanner =
          '推定地点: $label ($floor)  (確信度 $confidence% / $method / $source)';
    });

    // 一定時間後にバナーを消す
    _bannerTimer?.cancel();
    _bannerTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _matchBanner = null);
    });
  }

  // ─── 「新しい写真の位置登録」画面へ遷移 ──────────────────
  Future<void> _openPhotoRegister(FloorNode node) async {
    if (_busyMessage != null) return;
    _setBusy('準備中...');
    try {
      // 散布図に必要な埋め込み・PCAの準備が終わるまで待機
      await LocationService.instance.init();
    } catch (e) {
      debugPrint('LocationService.init failed: $e');
      if (mounted) _showSnack('データの準備に失敗しました');
      return;
    } finally {
      if (mounted) _setBusy(null);
    }
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PhotoRegisterPage(target: NodeRef(_floor, node)),
      ),
    );
  }

  // ─── タップ検出 ──────────────────────────────────────
  FloorNode? _findTappedNode(Offset tap, Size size) {
    const hitR = 24.0;
    FloorNode? found;
    double minDist = double.infinity;
    for (final n in _graph.nodes) {
      final p = mapNodeToScreen(n.position, size, _graph.diagram);
      final d = (tap - p).distance;
      if (d < hitR && d < minDist) {
        minDist = d;
        found = n;
      }
    }
    return found;
  }

  void _onTap(TapUpDetails d, Size size) {
    final node = _findTappedNode(d.localPosition, size);
    setState(() => _selectedNode = node); // null なら選択解除
  }

  // 始点・目的地セット後に自動で経路探索（階をまたいでもよい）
  void _setStart(FloorNode node) {
    final key = NodeRef(_floor, node).key;
    setState(() {
      if (_startKey == key) {
        _startKey = null;
      } else {
        if (_goalKey == key) _goalKey = null;
        _startKey = key;
      }
      _updateRoute();
    });
  }

  void _setGoal(FloorNode node) {
    final key = NodeRef(_floor, node).key;
    setState(() {
      if (_goalKey == key) {
        _goalKey = null;
      } else {
        if (_startKey == key) _startKey = null;
        _goalKey = key;
      }
      _updateRoute();
    });
  }

  void _updateRoute() {
    final start = _startKey, goal = _goalKey;
    _route = (start != null && goal != null)
        ? findRoute(start, goal)
        : const [];
    if (start != null && goal != null && _route.isEmpty) {
      _showSnack('経路が見つかりませんでした');
    }
  }

  /// 始点・目的地のうち、表示中の階にあるもののノードID
  String? _idOnThisFloor(String? key) {
    final ref = CampusMap.byKey(key);
    return (ref != null && ref.floor == _floor) ? ref.node.id : null;
  }

  // 階層を切り替える（選択は解除。始点・目的地・経路は保持し、階ごとに表示する）
  void _changeFloor(int floor) {
    if (floor == _floor || CampusMap.floorGraph(floor) == null) return;
    setState(() {
      _floor = floor;
      _selectedNode = null;
    });
  }

  // ─── ビルド ──────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final selected = _selectedNode;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 16,
        title: const Text(
          'Network Detail View',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: Colors.black,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'データ管理',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DataManagerPage()),
              );
            },
            icon: const Icon(Icons.storage_outlined, color: Colors.black87),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: GestureDetector(
              onTap: _busyMessage != null ? null : _identifyByPhoto,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black87, width: 2),
                ),
                child: const Icon(
                  Icons.camera_alt_outlined,
                  color: Colors.black87,
                  size: 22,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // ── グラフエリア ──
              Expanded(
                child: Container(
                  color: AppColors.graphBackground,
                  child: Stack(
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final size = Size(
                            constraints.maxWidth,
                            constraints.maxHeight,
                          );
                          return GestureDetector(
                            onTapUp: (d) => _onTap(d, size),
                            // バナー・オーバーレイの表示切替でグラフを描き直さない
                            child: RepaintBoundary(
                              child: CustomPaint(
                                size: size,
                                painter: GraphPainter(
                                  graph: _graph,
                                  selectedNodeId: selected?.id,
                                  startNodeId: _idOnThisFloor(_startKey),
                                  goalNodeId: _idOnThisFloor(_goalKey),
                                  route: FloorRouteView.of(_route, _floor),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      // 空フロアのプレースホルダ
                      if (_graph.nodes.isEmpty)
                        Center(
                          child: Text(
                            '$_floor階のデータはまだありません',
                            style: const TextStyle(
                              fontSize: 16,
                              color: Colors.black45,
                            ),
                          ),
                        ),
                      // ── 左上: 階層選択プルダウン ──
                      Positioned(
                        top: 12,
                        left: 12,
                        child: FloorSelector(
                          floor: _floor,
                          onChanged: _changeFloor,
                        ),
                      ),
                      // ── 右上: 経路が通る階（階をまたぐときのみ）──
                      if (routeFloors(_route).length > 1)
                        Positioned(
                          top: 12,
                          right: 12,
                          child: RouteFloorsBar(
                            floors: routeFloors(_route),
                            currentFloor: _floor,
                            onSelect: _changeFloor,
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // ── 詳細パネル（ノード選択時のみ表示）──
              if (selected != null) ...[
                const Divider(height: 1, thickness: 1, color: Colors.black26),
                NodeDetailPanel(
                  node: selected,
                  floor: _floor,
                  onRegisterPhoto: () => _openPhotoRegister(selected),
                  onSetStart: () => _setStart(selected),
                  onSetGoal: () => _setGoal(selected),
                  onStairUp: _floor < CampusMap.maxFloor
                      ? () => _changeFloor(_floor + 1)
                      : null,
                  onStairDown: _floor > CampusMap.minFloor
                      ? () => _changeFloor(_floor - 1)
                      : null,
                ),
              ],
            ],
          ),

          // ── 判定結果バナー（一定時間表示）──
          if (_matchBanner != null)
            Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: ResultBanner(text: _matchBanner!),
            ),

          // ── 判定処理中のオーバーレイ ──
          if (_busyMessage != null)
            Positioned.fill(
              child: Container(
                color: Colors.black38,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(color: Colors.white),
                      const SizedBox(height: 16),
                      Text(
                        _busyMessage!,
                        style: TextStyle(color: Colors.white, fontSize: 16),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
