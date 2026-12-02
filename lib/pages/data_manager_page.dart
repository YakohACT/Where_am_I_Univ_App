import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../data/campus_map.dart';
import '../models/floor_graph.dart';
import '../services/location_service.dart';
import '../theme/app_colors.dart';

/// データ管理画面。
/// - スマホの画像ファイル（ギャラリー）からDBへアップロード
/// - 収集データの削除（既存ノードは保護）
class DataManagerPage extends StatefulWidget {
  const DataManagerPage({super.key});

  @override
  State<DataManagerPage> createState() => _DataManagerPageState();
}

class _DataManagerPageState extends State<DataManagerPage> {
  final ImagePicker _picker = ImagePicker();
  List<DbEntry> _entries = [];
  bool _loading = true;
  bool _busy = false;
  String _progress = '';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    List<DbEntry> list = const [];
    try {
      list = await LocationService.instance.listEntries();
    } catch (e) {
      debugPrint('listEntries failed: $e');
      if (mounted) _showSnack('データの読み込みに失敗しました');
    }
    if (!mounted) return;
    setState(() {
      _entries = list;
      _loading = false;
    });
  }

  void _showSnack(String message, {Duration? duration}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      duration: duration ?? const Duration(milliseconds: 4000),
    ));
  }

  // ─── 画像ファイルからアップロード ───────────────────────
  Future<void> _uploadFromFiles() async {
    // 記述子は 48×48 に縮小して使うので、端末側で縮小してから受け取る
    final List<XFile> files =
        await _picker.pickMultiImage(maxWidth: kAnalysisImageMaxWidth);
    if (files.isEmpty) return;
    if (!mounted) return;

    // 登録先ノードと階層を選択（グラフ上のノードから選ぶ or 自由入力）
    final choice = await _askTarget();
    if (choice == null || choice.name.isEmpty) return;
    final name = choice.name;
    final floor = choice.floor;

    setState(() {
      _busy = true;
      _progress = '0 / ${files.length}';
    });

    int ok = 0, fail = 0;
    for (int i = 0; i < files.length; i++) {
      try {
        final bytes = await File(files[i].path).readAsBytes();
        final res = await LocationService.instance.addFromImage(
            name: name, nodeKey: choice.nodeKey, bytes: bytes, z: floor);
        if (res != null) {
          ok++;
        } else {
          fail++;
        }
      } catch (_) {
        fail++;
      }
      if (!mounted) return;
      setState(() => _progress = '${i + 1} / ${files.length}');
    }

    if (!mounted) return;
    setState(() => _busy = false);
    await _reload();
    if (!mounted) return;
    _showSnack(
      'アップロード完了: 成功 $ok 件 / 失敗 $fail 件（名前: $name / ${CampusMap.floorLabel(floor)}）',
      duration: const Duration(seconds: 3),
    );
  }

  // 登録先を選ぶダイアログ（全フロアのノードのドロップダウン＋自由入力＋階層）。
  // ノードを選んだ場合は nodeKey も返し、推定時にグラフ上のノードへ対応付けられる。
  Future<({String name, String? nodeKey, double floor})?> _askTarget() async {
    final nodes = CampusMap.allNodes.toList();
    NodeRef selected = nodes.first;
    double floor = selected.floor.toDouble();
    final custom = TextEditingController();

    final result =
        await showDialog<({String name, String? nodeKey, double floor})>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return AlertDialog(
              title: const Text('登録する場所の名前と階層'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('ノードから選択:'),
                  DropdownButton<String>(
                    isExpanded: true,
                    value: selected.key,
                    items: [
                      for (final r in nodes)
                        DropdownMenuItem(
                          value: r.key,
                          child: Text('${r.floor}階 ｜ ${r.node.label}'),
                        ),
                    ],
                    onChanged: (key) => setLocal(() {
                      final r = CampusMap.byKey(key);
                      if (r == null) return;
                      selected = r;
                      floor = r.floor.toDouble();
                    }),
                  ),
                  const SizedBox(height: 12),
                  const Text('または自由入力（入力時はこちらを優先）:'),
                  TextField(
                    controller: custom,
                    decoration: const InputDecoration(
                      hintText: '例: 3階廊下',
                      isDense: true,
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Icon(Icons.layers_outlined,
                          size: 18, color: AppColors.primary),
                      const SizedBox(width: 6),
                      const Text('階層: '),
                      DropdownButton<double>(
                        value: floor,
                        items: CampusMap.floorOptions
                            .map((z) => DropdownMenuItem(
                                  value: z,
                                  child: Text(CampusMap.floorLabel(z)),
                                ))
                            .toList(),
                        onChanged: (v) =>
                            setLocal(() => floor = v ?? 1.0),
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('キャンセル'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final typed = custom.text.trim();
                    Navigator.pop(
                      ctx,
                      typed.isNotEmpty
                          ? (name: typed, nodeKey: null, floor: floor)
                          : (
                              name: selected.node.label,
                              nodeKey: selected.key,
                              floor: floor,
                            ),
                    );
                  },
                  child: const Text('決定'),
                ),
              ],
            );
          },
        );
      },
    );
    // 閉じるアニメーション中もTextFieldが参照するため、controller はここで dispose しない
    return result;
  }

  // ─── 削除 ──────────────────────────────────────────────
  Future<void> _deleteOne(DbEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('削除の確認'),
        content: Text('「${e.name}」(ID: ${e.id}) を削除しますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('キャンセル'),
          ),
          ElevatedButton(
            style:
                ElevatedButton.styleFrom(backgroundColor: AppColors.goal),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('削除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await LocationService.instance.deleteEntry(e.id);
    } catch (err) {
      debugPrint('deleteEntry failed: $err');
      if (mounted) _showSnack('削除に失敗しました');
    }
    await _reload();
  }

  Future<void> _deleteAllCollected() async {
    final collected = _entries.where((e) => !e.isBase).length;
    if (collected == 0) {
      _showSnack('削除できる収集データがありません');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('一括削除の確認'),
        content: Text('収集データ $collected 件をすべて削除しますか？\n（既存ノードは残ります）'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('キャンセル'),
          ),
          ElevatedButton(
            style:
                ElevatedButton.styleFrom(backgroundColor: AppColors.goal),
            onPressed: () => Navigator.pop(ctx, true),
            child:
                const Text('全削除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final int n;
    try {
      n = await LocationService.instance.deleteAllCollected();
    } catch (err) {
      debugPrint('deleteAllCollected failed: $err');
      if (mounted) _showSnack('削除に失敗しました');
      return;
    }
    await _reload();
    if (!mounted) return;
    _showSnack('収集データ $n 件を削除しました');
  }

  @override
  Widget build(BuildContext context) {
    final baseCount = _entries.where((e) => e.isBase).length;
    final collectedCount = _entries.where((e) => !e.isBase).length;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0,
        title: const Text('データ管理',
            style: TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            tooltip: '収集データを全削除',
            onPressed: _busy ? null : _deleteAllCollected,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          // アップロードボタン
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _busy ? null : _uploadFromFiles,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                ),
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.upload_file),
                label: Text(_busy
                    ? 'アップロード中 $_progress'
                    : '画像ファイルからアップロード'),
              ),
            ),
          ),
          // 件数サマリ
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                _chip('既存ノード $baseCount', AppColors.primary),
                const SizedBox(width: 8),
                _chip('収集データ $collectedCount', AppColors.start),
              ],
            ),
          ),
          const Divider(height: 1),
          // 一覧
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _reload,
                    child: ListView.separated(
                      itemCount: _entries.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1),
                      itemBuilder: (_, i) => _tile(_entries[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(text,
          style: TextStyle(color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _tile(DbEntry e) {
    // 照合に使える手がかり（旧形式で画像特徴が無い行は WiFi のみで照合される）
    final cues = [
      if (e.hasImageFeature) '画像' else '画像なし(旧形式)',
      if (e.wifiCount > 0) 'WiFi ${e.wifiCount}件',
    ].join('+');
    final node = CampusMap.byKey(e.nodeKey);
    final nodeText = node == null ? 'ノード未対応' : '${node.floor}階 ${node.node.id}';
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: e.isBase ? AppColors.primary : AppColors.start,
        child: Icon(
          e.isBase ? Icons.place : Icons.photo_camera_back,
          color: Colors.white,
          size: 20,
        ),
      ),
      title: Text(e.name,
          style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        'ID: ${e.id} ｜ ${CampusMap.floorLabel(e.z)} ｜ $nodeText ｜ '
        'pca(${e.pcaX.toStringAsFixed(1)}, ${e.pcaY.toStringAsFixed(1)}) ｜ $cues'
        '${e.isBase ? ' ｜ 既存' : ''}',
        style: const TextStyle(fontSize: 12),
      ),
      trailing: e.isBase
          ? const Tooltip(
              message: '既存ノードは削除できません',
              child: Icon(Icons.lock_outline, color: Colors.black26),
            )
          : IconButton(
              icon: const Icon(Icons.delete_outline, color: AppColors.goal),
              onPressed: () => _deleteOne(e),
            ),
    );
  }
}
