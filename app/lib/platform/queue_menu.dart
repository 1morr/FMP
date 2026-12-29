import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 選單列「佇列」裡的一項；`key` 是 AppKit 的按鍵字元，`option` 是加 ⌥。
typedef QueueMenuItem = ({
  String id,
  String title,
  String key,
  bool option,
  bool enabled,
});

/// macOS 選單列的「佇列」（`macos/Runner/AppDelegate.swift` 的 `QueueMenu`）。它只
/// 列出按鍵，按下去仍由 Flutter 處理；用滑鼠點了一項才經 [listen] 回來。其他平台
/// 沒有選單列，什麼都不做。
abstract final class QueueMenu {
  static const _channel = MethodChannel('fmp/queue_menu');

  static const enter = '\r';
  static const delete = '\b';
  static const up = '\uF700';
  static const down = '\uF701';

  static bool get available => defaultTargetPlatform == TargetPlatform.macOS;

  static void listen(void Function(String id) onPick) {
    if (!available) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pick') onPick(call.arguments as String);
    });
  }

  static Future<void> set(String title, List<QueueMenuItem> items) async {
    if (!available) return;
    try {
      await _channel.invokeMethod<void>('set', {
        'title': title,
        'items': [
          for (final item in items)
            {
              'id': item.id,
              'title': item.title,
              'key': item.key,
              'option': item.option,
              'enabled': item.enabled,
            },
        ],
      });
    } on MissingPluginException {
      // 單元測試裡沒有原生端。
    }
  }
}
