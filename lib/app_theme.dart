import 'package:flutter/material.dart';

/// テーマカラー
const Color kBaseColor = Color(0xFFCFC7C3); // ベースカラー：画面の背景
const Color kSubColor = Color(0xFF008291); // サブカラー：上部のバー、選択中の項目など
const Color kAccentColor = Color(0xFFEFA72B); // アクセントカラー：再生ボタン・スライダーなど

Color _over(Color top, double alpha, Color bottom) =>
    Color.alphaBlend(top.withValues(alpha: alpha), bottom);

ThemeData buildAppTheme() {
  const ink = Color(0xFF1F1B1A); // 文字の色
  final scheme = ColorScheme.fromSeed(seedColor: kSubColor).copyWith(
    // サブカラー
    primary: kSubColor,
    onPrimary: Colors.white,
    primaryContainer: _over(kSubColor, 0.22, kBaseColor), // 選択中の項目の背景
    onPrimaryContainer: ink,
    // アクセントカラー（明るい色なので、上の文字は濃い色にする）
    secondary: kAccentColor,
    onSecondary: ink,
    secondaryContainer: _over(kAccentColor, 0.5, kBaseColor),
    onSecondaryContainer: ink,
    // ベースカラー：背景と、そこから少し明るく／暗くした面の色
    surface: kBaseColor,
    onSurface: ink,
    onSurfaceVariant: const Color(0xFF4D4541),
    surfaceContainerLowest: _over(Colors.white, 0.45, kBaseColor),
    surfaceContainerLow: _over(Colors.white, 0.30, kBaseColor),
    surfaceContainer: _over(Colors.white, 0.20, kBaseColor),
    surfaceContainerHigh: _over(Colors.white, 0.12, kBaseColor),
    surfaceContainerHighest: _over(Colors.black, 0.08, kBaseColor),
    outline: const Color(0xFF7D7571),
    outlineVariant: const Color(0xFFB0A8A4),
    surfaceTint: Colors.transparent,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    // 上部のバーはサブカラー
    appBarTheme: const AppBarTheme(
      backgroundColor: kSubColor,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    // 選択中の曲の文字は、読みやすい通常色のままにする
    listTileTheme: ListTileThemeData(selectedColor: scheme.onSurface),
    // 上部のバーの上に置く切り替えボタン（曲／プレイリスト）：選ばれているほうをアクセントカラーにする
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? ink : Colors.white,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? kAccentColor : Colors.transparent,
        ),
        side: const WidgetStatePropertyAll(BorderSide(color: Colors.white54)),
      ),
    ),
  );
}
