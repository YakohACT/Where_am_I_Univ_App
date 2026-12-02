import 'dart:async';
import 'dart:io' show Platform;

import 'package:permission_handler/permission_handler.dart';
import 'package:wifi_scan/wifi_scan.dart';

/// WiFiスキャンの結果
class WifiScanResult {
  /// {bssid: rssi(dBm)}。取得できなければ空。
  final Map<String, int> aps;

  /// 今いる場所で取ったと言える結果か。
  /// false のときは空（端末の制限や権限で新しいスキャンができず、古い結果しか無い）。
  final bool fresh;

  const WifiScanResult(this.aps, {required this.fresh});

  static const empty = WifiScanResult({}, fresh: false);

  bool get isEmpty => aps.isEmpty;
}

/// WiFiフィンガープリント取得サービス（Android専用）。
///
/// 周辺アクセスポイントの BSSID → RSSI(dBm) を読み取り、その場所の
/// 「WiFi指紋」を返す。位置推定に画像と併用する。
///
/// Android はアプリのスキャン回数を制限している（フォアグラウンドで2分に4回）。
/// 制限中にスキャン結果を読むと、前にいた場所の古い結果が返ってくるため、
/// - スキャン完了イベントを受け取れたときだけ新しい結果として使う
/// - 受け取れなければ、直近 [_reuseWindow] 以内の新しい結果があればそれを使い、
///   無ければ空を返す（呼び出し側は画像のみの推定に縮退する）
/// - 同じ結果の中でも、最新のスキャンで見えなかったAP（古い時刻のもの）は除く
///
/// iOS や未対応端末、権限拒否時は [WifiScanResult.empty] を返す。
class WifiService {
  WifiService._();
  static final WifiService instance = WifiService._();

  /// スキャン完了イベントを待つ上限
  static const Duration _scanTimeout = Duration(seconds: 4);

  /// 新しいスキャンができないとき、直前の結果を使い回してよい時間
  static const Duration _reuseWindow = Duration(seconds: 30);

  /// 最新スキャンから何秒以上古いAPを除くか（マイクロ秒）
  static const int _staleApMicros = 10 * 1000 * 1000;

  Future<void>? _permissionFuture;
  Map<String, int>? _lastFresh;
  DateTime? _lastFreshAt;

  /// WiFiスキャンに必要な権限を要求する（アプリ起動中は初回のみ。2回目以降は即完了）。
  ///
  /// カメラ起動など別の画面を出す前に呼んでおくと、権限ダイアログと重ならない。
  Future<void> ensurePermissions() {
    if (!Platform.isAndroid) return Future.value();
    return _permissionFuture ??= [
      // 位置情報権限（WiFiスキャンに必須）と Android 13+ の近接WiFi権限
      Permission.locationWhenInUse,
      Permission.nearbyWifiDevices,
    ].request().then<void>((_) {}, onError: (Object e) {
      _permissionFuture = null; // 失敗時は次回やり直す
    });
  }

  /// 周辺APをスキャンする。失敗時は [WifiScanResult.empty]。
  Future<WifiScanResult> scan() async {
    if (!Platform.isAndroid) return WifiScanResult.empty; // iOS等はスキャン不可

    try {
      await ensurePermissions();

      final results = await _scanFresh();
      if (results != null) {
        final aps = _toFingerprint(results);
        _lastFresh = aps;
        _lastFreshAt = DateTime.now();
        return WifiScanResult(aps, fresh: true);
      }

      // 新しいスキャンができなかった: 直前の新しい結果が十分新しければ使い回す
      final last = _lastFresh;
      final at = _lastFreshAt;
      if (last != null &&
          at != null &&
          DateTime.now().difference(at) < _reuseWindow) {
        return WifiScanResult(last, fresh: true);
      }
      return WifiScanResult.empty;
    } catch (_) {
      return WifiScanResult.empty;
    }
  }

  /// スキャンを開始し、完了イベントで届いた結果を返す。新しい結果が得られなければ null。
  Future<List<WiFiAccessPoint>?> _scanFresh() async {
    final can = await WiFiScan.instance.canStartScan();
    if (can != CanStartScan.yes) return null;
    final canGet = await WiFiScan.instance.canGetScannedResults();
    if (canGet != CanGetScannedResults.yes) return null;

    // 開始前に購読しておき、完了イベントを取りこぼさない
    final completer = Completer<List<WiFiAccessPoint>?>();
    final sub = WiFiScan.instance.onScannedResultsAvailable.listen((list) {
      if (!completer.isCompleted) completer.complete(list);
    }, onError: (Object _) {
      if (!completer.isCompleted) completer.complete(null);
    });
    try {
      final started = await WiFiScan.instance.startScan();
      if (!started) return null; // 回数制限などで開始できなかった
      return await completer.future
          .timeout(_scanTimeout, onTimeout: () => null);
    } finally {
      await sub.cancel();
    }
  }

  /// BSSID → RSSI に変換。最新スキャンで見えなかった古いAPは除き、
  /// 同一BSSIDは強い方を採用する。
  static Map<String, int> _toFingerprint(List<WiFiAccessPoint> results) {
    final newest = results
        .map((ap) => ap.timestamp)
        .whereType<int>()
        .fold<int?>(null, (a, b) => a == null || b > a ? b : a);
    final map = <String, int>{};
    for (final ap in results) {
      if (ap.bssid.isEmpty) continue;
      final ts = ap.timestamp;
      if (newest != null && ts != null && newest - ts > _staleApMicros) {
        continue;
      }
      final prev = map[ap.bssid];
      if (prev == null || ap.level > prev) map[ap.bssid] = ap.level;
    }
    return map;
  }
}
