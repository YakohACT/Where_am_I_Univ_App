import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 画像記述子の抽出（プラットフォーム非依存の純Dart）。
///
/// カラーヒストグラム(18) + ブロック平均RGB(48) + ブロック輝度標準偏差(16)
class ImageDescriptor {
  ImageDescriptor._();

  static const int imgSize = 48; // リサイズ後の一辺
  static const int histBins = 6; // チャンネルごとのヒストグラムbin数
  static const int blocks = 4; // 一辺のブロック分割数（4x4）

  static const int dim = histBins * 3 + blocks * blocks * 3 + blocks * blocks;

  /// 画像バイト列から記述子を抽出。デコードできなければ null。
  static List<double>? extract(Uint8List bytes) {
    img.Image? decoded;
    try {
      // 壊れた/未対応のデータでは null ではなく例外になる形式があるため吸収する
      decoded = img.decodeImage(bytes);
    } catch (_) {
      return null;
    }
    if (decoded == null) return null;
    final im = img.copyResize(decoded, width: imgSize, height: imgSize);

    final hist = List<double>.filled(histBins * 3, 0);
    final blockSum = List<double>.filled(blocks * blocks * 3, 0);
    final blockGray =
        List<List<double>>.generate(blocks * blocks, (_) => <double>[]);

    const blockPx = imgSize ~/ blocks;
    const binW = 256 / histBins;

    for (int y = 0; y < imgSize; y++) {
      for (int x = 0; x < imgSize; x++) {
        final px = im.getPixel(x, y);
        final r = px.r.toDouble();
        final g = px.g.toDouble();
        final b = px.b.toDouble();

        // ヒストグラム
        hist[(r ~/ binW).clamp(0, histBins - 1)] += 1;
        hist[histBins + (g ~/ binW).clamp(0, histBins - 1)] += 1;
        hist[histBins * 2 + (b ~/ binW).clamp(0, histBins - 1)] += 1;

        // ブロック
        final bx = (x ~/ blockPx).clamp(0, blocks - 1);
        final by = (y ~/ blockPx).clamp(0, blocks - 1);
        final bi = by * blocks + bx;
        blockSum[bi * 3] += r;
        blockSum[bi * 3 + 1] += g;
        blockSum[bi * 3 + 2] += b;
        blockGray[bi].add(0.299 * r + 0.587 * g + 0.114 * b);
      }
    }

    final feat = <double>[];

    // ヒストグラム（総画素数で正規化）
    const total = imgSize * imgSize;
    for (final h in hist) {
      feat.add(h / total);
    }

    // ブロック平均RGB
    const perBlock = blockPx * blockPx;
    for (int i = 0; i < blocks * blocks; i++) {
      feat.add(blockSum[i * 3] / perBlock);
      feat.add(blockSum[i * 3 + 1] / perBlock);
      feat.add(blockSum[i * 3 + 2] / perBlock);
    }

    // ブロック輝度の標準偏差（テクスチャ）
    for (int i = 0; i < blocks * blocks; i++) {
      final vals = blockGray[i];
      final m = vals.reduce((a, b) => a + b) / vals.length;
      double s = 0;
      for (final v in vals) {
        s += (v - m) * (v - m);
      }
      feat.add(math.sqrt(s / vals.length));
    }

    return feat;
  }
}

/// 標準化 + 上位2主成分のPCAモデル（べき乗法）。
class PcaModel {
  final List<double> mean; // 各次元の平均
  final List<double> std; // 各次元の標準偏差
  final List<double> pc1; // 第1主成分
  final List<double> pc2; // 第2主成分

  const PcaModel._(this.mean, this.std, this.pc1, this.pc2);

  /// 既存ノードの記述子からPCA基底を構築（標準化 → べき乗法で上位2主成分）
  factory PcaModel.fit(List<List<double>> vectors) {
    final n = vectors.length;
    final d = vectors[0].length;

    // 平均・標準偏差
    final mean = List<double>.filled(d, 0);
    final std = List<double>.filled(d, 0);
    for (final v in vectors) {
      for (int j = 0; j < d; j++) {
        mean[j] += v[j];
      }
    }
    for (int j = 0; j < d; j++) {
      mean[j] /= n;
    }
    for (final v in vectors) {
      for (int j = 0; j < d; j++) {
        final diff = v[j] - mean[j];
        std[j] += diff * diff;
      }
    }
    for (int j = 0; j < d; j++) {
      std[j] = math.sqrt(std[j] / n);
      if (std[j] < 1e-8) std[j] = 1.0; // 定数次元の保護
    }

    // 標準化
    final z = List.generate(
      n,
      (i) => List<double>.generate(d, (j) => (vectors[i][j] - mean[j]) / std[j]),
    );

    // 共分散行列 C = Z^T Z / (n-1)
    final c = List.generate(d, (_) => List<double>.filled(d, 0));
    for (int i = 0; i < n; i++) {
      for (int a = 0; a < d; a++) {
        final za = z[i][a];
        if (za == 0) continue;
        for (int b = 0; b < d; b++) {
          c[a][b] += za * z[i][b];
        }
      }
    }
    final denom = (n - 1).toDouble();
    for (int a = 0; a < d; a++) {
      for (int b = 0; b < d; b++) {
        c[a][b] /= denom;
      }
    }

    // 第1主成分（べき乗法）
    final pc1 = _powerIteration(c, d);
    // 第1主成分を除去（デフレーション）して第2主成分
    final lambda1 = _rayleigh(c, pc1);
    for (int a = 0; a < d; a++) {
      for (int b = 0; b < d; b++) {
        c[a][b] -= lambda1 * pc1[a] * pc1[b];
      }
    }
    final pc2 = _powerIteration(c, d);
    return PcaModel._(mean, std, pc1, pc2);
  }

  /// 生ベクトルを標準化してPCA基底へ射影 → (x, y)
  ({double x, double y}) project(List<double> vector) {
    final d = vector.length;
    double x = 0, y = 0;
    for (int j = 0; j < d; j++) {
      final zj = (vector[j] - mean[j]) / std[j];
      x += zj * pc1[j];
      y += zj * pc2[j];
    }
    return (x: x, y: y);
  }

  /// 記述子を z-score 標準化（次元ごとの尺度差を吸収して比較を安定化）
  List<double> standardize(List<double> v) {
    final d = v.length;
    final out = List<double>.filled(d, 0);
    for (int j = 0; j < d; j++) {
      out[j] = (v[j] - mean[j]) / std[j];
    }
    return out;
  }

  static List<double> _powerIteration(List<List<double>> c, int d) {
    final rng = math.Random(42); // 決定的
    var v = List<double>.generate(d, (_) => rng.nextDouble() - 0.5);
    _normalize(v);
    for (int iter = 0; iter < 200; iter++) {
      final nv = List<double>.filled(d, 0);
      for (int a = 0; a < d; a++) {
        double s = 0;
        final row = c[a];
        for (int b = 0; b < d; b++) {
          s += row[b] * v[b];
        }
        nv[a] = s;
      }
      _normalize(nv);
      v = nv;
    }
    return v;
  }

  static double _rayleigh(List<List<double>> c, List<double> v) {
    final d = v.length;
    double num = 0;
    for (int a = 0; a < d; a++) {
      double s = 0;
      for (int b = 0; b < d; b++) {
        s += c[a][b] * v[b];
      }
      num += v[a] * s;
    }
    return num; // v は単位ベクトルなので分母=1
  }

  static void _normalize(List<double> v) {
    double n = 0;
    for (final x in v) {
      n += x * x;
    }
    n = math.sqrt(n);
    if (n < 1e-12) return;
    for (int i = 0; i < v.length; i++) {
      v[i] /= n;
    }
  }
}

/// コサイン類似度
double cosineSimilarity(List<double> a, List<double> b) {
  double dot = 0, na = 0, nb = 0;
  for (int i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / (math.sqrt(na) * math.sqrt(nb));
}
