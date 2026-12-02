import 'package:flutter/material.dart';

/// アプリ全体で使う色。画面ごとに同じ色を直書きしないためにここへ集約する。
class AppColors {
  AppColors._();

  static const Color primary = Color(0xFF4A90E2); // 基本の青（ノード・主ボタン）
  static const Color primaryDark = Color(0xFF1A6CC8); // 選択中ノード
  static const Color start = Color(0xFF4CAF50); // 始点・収集データ
  static const Color goal = Color(0xFFE53935); // 目的地・削除・推定点
  static const Color path = Color(0xFFFF9500); // 経路
  static const Color vertical = Color(0xFF7E57C2); // 階段・EVの上下移動
  static const Color graphBackground = Color(0xFFEEEFF5);
}
