# Where am I Univ App
## 概要
実習授業で作成したものをさらに拡張させたものです。\
このアプリ近畿大学E館(KDIX)内において撮影画像とWifiの情報を元に推定するものとなっています。\
(どうでもよいが、E館(情報学部棟)の略称は"KDIX"で、情報学部の略称も"KDIX"らしい) 

### 使い方
Flatterを使っているので、
```
flutter run
```
を使ってエミュレーターか手元のスマホで動かせます。\
でもライセンスをつけないので、自分以外だれも使えません！！！(この項目の意味ない)

## 推定方法
推定方法は**画像**と**Wifi**の2つを併用します。

### 画像について
事前に撮影したものをSQLに保管しており、迷った場所で撮影した画像とSQLの写真をコサイン類似度を用いて、ここだと考えられるところを推定します。\
しかし、KDIXは似たような見た目の場所が多く、教室の判別や階層の判別ができない！そのため後述のWifiを利用します。

### Wifiについて
Wifiフィンガープリントを利用します。事前にWifiの識別子や電波強度をSQLに保存しており、迷った場所のWifiを参照し、SQLに登録されているものに近い場所を特定します。

## 最後に
ビーコンを使った場所推定したかったため、教授にビーコンないか聞いてみた。広島のキャンパスにはあるらしい...

## 使用言語,ツール
- Dart アプリの制御とUI
- Python DB閲覧と編集、機械学習
  - sqlite3
  - pandas
  - numpy
  - PIL
- Kotlin Androidホスト
- Swift iOSホスト
- Java プラグインの登録
- SQLite DB
- Flutter
- Git,GitHub,GitHub Actions

## ライセンス
言語、ランタイム、ビルド、CLI、開発ツール
|名称|ライセンス|
|---|---|
|Dart SDK,Flutter SDK|BSD-3-Clause|
|Kotlin, Swift|Apache-2.0|
|Java Open SDK|GPL-2.0 WITH Classpath-exception|
|Python|PSF License|
|SQLite|public Domain|
|Gradle, Android Gradle Plugin|Apache-2.0|
|Android SDK, adb|Apache2.0, Android SDK License|
|Xcode, Apple SDK|プロプライエタリ|
|Git|GPL-2.0|
|flutter-actions|MIT License|

Dart,Flutter依存パッケージ
|名称|バージョン|ライセンス|
|---|---|---|
|camera|0.12.0+1|BSD-3-Clause|
|image_picker|1.2.2|BSD-3-Clause, Apache-2.0|
|image|4.9.1|MIT License|
|sqflite|2.4.3|BSD-2-Clause|
|path|1.9.1|BSD-3-Clause|
|path_proider|2.1.5|BSD-3-Clause|
|wifi_scan|0.4.1+2|MIT License|
|permission_handler|11.4.0|MIT License|
|cupertino_icons|1.0.9|MIT License|
|flutter_lints|6.0.0|BSD-3-Clause|

Pythonライブラリ
|名称|ライセンス|
|---|---|
|sqlite3|PSF License|
|pandas, Numpy|BSD-3-Clause|
|Pillow(PIL)|MIT-CMU|
