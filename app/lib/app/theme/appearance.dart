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

/// 設定「外觀 › 介面大小」，只有電腦有：自動（預設）跟著視窗放大，其他是固定的大小
/// （決定 0153）。
enum InterfaceSize {
  auto(null),
  percent100(1),
  percent110(1.1),
  percent120(1.2),
  percent130(1.3),
  percent140(1.4);

  const InterfaceSize(this.fixed);

  /// 固定放大幾倍；自動是 null。
  final double? fixed;
}

final interfaceSizeProvider =
    NotifierProvider<InterfaceSizeSetting, InterfaceSize>(
      InterfaceSizeSetting.new,
    );

class InterfaceSizeSetting extends EnumSetting<InterfaceSize> {
  @override
  String get key => 'appearance.interfaceSize';

  @override
  InterfaceSize get fallback => InterfaceSize.auto;

  @override
  List<InterfaceSize> get values => InterfaceSize.values;

  @override
  String encode(InterfaceSize value) => switch (value) {
    InterfaceSize.auto => 'auto',
    InterfaceSize.percent100 => '100',
    InterfaceSize.percent110 => '110',
    InterfaceSize.percent120 => '120',
    InterfaceSize.percent130 => '130',
    InterfaceSize.percent140 => '140',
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
