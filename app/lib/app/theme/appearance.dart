import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:material_ui/material_ui.dart';

/// 設定「外觀 › 主題」：跟隨系統（預設）、淺色、深色。跟隨系統時系統切換
/// 深淺色，App 即時跟著換（`MaterialApp.themeMode`）。
final themeModeProvider = NotifierProvider<ThemeModeSetting, ThemeMode>(
  ThemeModeSetting.new,
);

class ThemeModeSetting extends EnumSetting<ThemeMode> {
  @override
  String get key => 'appearance.theme';

  @override
  ThemeMode get fallback => ThemeMode.system;

  @override
  List<ThemeMode> get values => ThemeMode.values;

  @override
  String encode(ThemeMode value) => switch (value) {
    ThemeMode.system => 'system',
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
  };
}

/// 使用者拖出來的佇列面板寬度，重開 App 還在；null 是照視窗大小的預設。
final queuePanelWidthProvider = NotifierProvider<QueuePanelWidth, double?>(
  QueuePanelWidth.new,
);

class QueuePanelWidth extends SavedSetting<double?> {
  /// 拖得到的範圍（決定 0142）。
  static const min = 280.0;
  static const max = 560.0;

  static const _default = 'default';

  @override
  String get key => 'layout.queuePanelWidth';

  @override
  double? get fallback => null;

  @override
  ({double? value})? decode(String raw) {
    if (raw == _default) return (value: null);
    final width = double.tryParse(raw);
    if (width == null || !(width >= min && width <= max)) {
      return null;
    }
    return (value: width);
  }

  @override
  String encode(double? value) => value == null ? _default : '$value';
}
