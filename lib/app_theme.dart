import 'package:flutter/material.dart';

/// アプリのテーマカラー（#87CEEB）
const Color kSkyBlue = Color(0xFF87CEEB);

ThemeData buildAppTheme() {
  // 土台はスカイブルーから作り、青の主役となる色は #87CEEB にそのまま固定する
  final scheme = ColorScheme.fromSeed(seedColor: kSkyBlue).copyWith(
    primary: kSkyBlue,
    onPrimary: Colors.black87, // 明るい水色の上でも読めるように濃い色にする
    primaryContainer: Color.alphaBlend(
      kSkyBlue.withValues(alpha: 0.35),
      Colors.white,
    ),
    onPrimaryContainer: Colors.black87,
    surfaceTint: kSkyBlue,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    // 選択中の曲の文字は、水色ではなく読みやすい通常色のままにする
    listTileTheme: ListTileThemeData(selectedColor: scheme.onSurface),
  );
}
