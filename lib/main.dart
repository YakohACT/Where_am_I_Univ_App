import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'pages/graph_page.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Network Detail View',
      debugShowCheckedModeBanner: false,
      // 日本語ロケールを宣言する。これが無いと既定の en_US 解決になり、
      // 漢字が簡体字(Noto Sans CJK SC)の字形にフォールバックして不自然になる。
      locale: const Locale('ja', 'JP'),
      supportedLocales: const [
        Locale('ja', 'JP'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: Colors.white,
        // 同梱の日本語フォント。端末のフォント事情に依存せず自然な字形にする。
        fontFamily: 'NotoSansJP',
      ),
      home: const GraphPage(),
    );
  }
}
