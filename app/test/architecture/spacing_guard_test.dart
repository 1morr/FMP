import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'spacing_guard.dart';

/// 畫面裡的間距只用 `FmpSpace`（決定 0140）。[_notYet] 是還沒換的舊頁：換掉一頁就
/// 刪掉那一行，不加新的。
void main() {
  Map<String, String> sources() => {
    for (final file in Directory('lib/ui').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart'))
        file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
  };

  test('pages take their spacing from FmpSpace', () {
    final files = sources();
    expect(files, isNotEmpty);
    expect(
      literalSpacing({
        for (final MapEntry(:key, :value) in files.entries)
          if (!_notYet.contains(key)) key: value,
      }),
      isEmpty,
      reason: 'use FmpSpace (DESIGN.md section 4)',
    );
  });

  test('every page on the list still needs to be there', () {
    final files = sources();
    for (final path in _notYet) {
      expect(
        literalSpacing({path: files[path] ?? ''}),
        isNotEmpty,
        reason: '$path is clean or gone, delete its line',
      );
    }
  });

  List<String> check(String body) =>
      literalSpacing({'a.dart': 'Widget f(bool touch, double x) => $body;'});

  test('numbers written as spacing are caught', () {
    for (final body in [
      'const SizedBox(width: 2)',
      'SizedBox(height: touch ? 12 : FmpSpace.s2)',
      'Padding(padding: const EdgeInsets.all(2), child: x)',
      'Padding(padding: EdgeInsets.only(left: x + 3), child: x)',
      'Row(spacing: 6, children: [])',
      'const EdgeInsets.fromLTRB(0, 7.5, 0, 0)',
    ]) {
      expect(check(body), isNotEmpty, reason: body);
    }
  });

  test('sizes, zero and factors are fine', () {
    for (final body in [
      'const SizedBox(width: FmpSpace.half)',
      'const SizedBox(width: 40, height: 40, child: x)',
      'const SizedBox.square(dimension: 18)',
      'EdgeInsets.symmetric(vertical: (x - y) / 2)',
      'const EdgeInsets.only(left: 0, top: FmpSpace.s4)',
      'Container(width: 32, height: 32)',
    ]) {
      expect(check(body), isEmpty, reason: body);
    }
  });
}

const _notYet = {
  'lib/ui/common/confirm_dialog.dart',
  'lib/ui/common/filter_chip_button.dart',
  'lib/ui/common/fmp_button.dart',
  'lib/ui/common/glass_menu.dart',
  'lib/ui/common/part_badge.dart',
  'lib/ui/common/selection_action_bar.dart',
  'lib/ui/common/source_error_card.dart',
  'lib/ui/common/source_mark.dart',
  'lib/ui/common/track_actions.dart',
  'lib/ui/now_playing/mini_player.dart',
  'lib/ui/now_playing/transport_bar.dart',
  'lib/ui/player/player_controls.dart',
  'lib/ui/player/player_page.dart',
  'lib/ui/player/player_swipe.dart',
  'lib/ui/search/search_field.dart',
  'lib/ui/search/search_page.dart',
  'lib/ui/search/search_parts.dart',
  'lib/ui/search/search_rows.dart',
  'lib/ui/settings/settings_controls.dart',
  'lib/ui/settings/settings_page.dart',
  'lib/ui/shell/app_shell.dart',
  'lib/ui/shell/nav_rail.dart',
  'lib/ui/shell/phone_tab_bar.dart',
  'lib/ui/shell/side_bar.dart',
  'lib/ui/toast/toast_layer.dart',
  'lib/ui/track_info/track_info.dart',
};
