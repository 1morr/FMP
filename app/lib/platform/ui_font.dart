import 'package:flutter/foundation.dart';

/// 介面指定的字型；[family] 是 null 時用系統字型，由系統自己挑缺的字。
@immutable
class UiFont {
  const UiFont({this.family, this.fallback});

  final String? family;

  /// [family] 沒有的字依序找這幾個；都沒有才由系統挑。
  final List<String>? fallback;

  static UiFont of(TargetPlatform platform) =>
      platform == TargetPlatform.windows ? _windows : const UiFont();

  /// 這個 App 跑在的平台的字型。
  static UiFont get current => of(defaultTargetPlatform);

  /// Windows 不指定時（ISSUES 83），英文用 Segoe UI，漢字照介面語言由系統挑：
  /// 繁體挑到正黑體，它的粗體在小字時把橫畫多的字壓成一樣細（「重」細「試」
  /// 粗）；英文介面挑到日文字型，缺的簡體字再換一個。w500 的英文還會變半粗，
  /// 中文卻是常規。
  ///
  /// - Segoe UI Variable（Windows 11）的字重連續，w500 就是 500；Windows 10
  ///   沒有它，退回 Segoe UI。
  /// - 雅黑有繁簡中文、日文漢字與假名的所有常用字，一首歌名不會用到兩個字型；
  ///   常規與粗體的筆畫和 Segoe 差不多粗。
  /// - 韓文只有 Malgun Gothic 有。
  static const _windows = UiFont(
    family: 'Segoe UI Variable Text',
    fallback: ['Segoe UI', 'Microsoft YaHei UI', 'Malgun Gothic'],
  );
}
