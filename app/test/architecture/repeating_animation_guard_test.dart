import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'repeating_animation_guard.dart';

/// 畫面裡一直重複的動畫每個 vsync 都讓整個視窗重新合成（決定 0134、0144），
/// 裝飾性的一律用 `PacedClock`。這裡擋掉新加的。
///
/// 變異驗證兩個方向都要有：加回重複的動畫要紅；無關的寫法不能紅。
void main() {
  /// 只在載入那一小段時間轉的圈，載完就從畫面上拿掉。
  const loadingOnly = {
    'lib/ui/common/loading_ring.dart',
    'lib/ui/common/motion.dart',
  };

  Map<String, String> sources() => {
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File &&
          file.path.endsWith('.dart') &&
          !file.path.endsWith('.g.dart'))
        file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
  };

  test('only loading spinners repeat on every frame', () {
    final files = sources();
    expect(files, isNotEmpty);
    expect(
      repeatingAnimations({
        for (final MapEntry(:key, :value) in files.entries)
          if (!loadingOnly.contains(key)) key: value,
      }),
      isEmpty,
      reason: 'decorative animations run on a PacedClock (12 to 15 a second)',
    );
  });

  test('every exemption still repeats', () {
    final files = sources();
    for (final path in loadingOnly) {
      expect(
        repeatingAnimations({path: files[path]!}),
        isNotEmpty,
        reason: '$path no longer needs its exemption',
      );
    }
  });

  List<String> check(String body) => repeatingAnimations({
    'lib/ui/a.dart': 'void f(dynamic x, dynamic y) {\n$body\n}',
  });

  group('turns red on', () {
    for (final body in [
      'x.repeat();',
      'x..duration = y\n..repeat(reverse: true);',
      'x?.repeat();',
      'if (y) x.controller.repeat();',
      'final t = createTicker((_) {});',
      'final t = this.createTicker((_) {});',
      'final t = Ticker((_) {});',
      'final t = new Ticker((_) {});',
      'WidgetsBinding.instance.addPersistentFrameCallback((_) {});',
      'x.addStatusListener((s) { if (s == y) x.reverse(); });',
      'x..addStatusListener((s) => s.isCompleted ? x.forward(from: 0) : null);',
    ]) {
      test(body.replaceAll('\n', ' '), () => expect(check(body), hasLength(1)));
    }

    test('with the line it is on', () {
      expect(check('\nx.repeat();'), ['lib/ui/a.dart:3 repeat()']);
    });
  });

  group('stays green on', () {
    for (final body in [
      'x.forward(); x.reverse();',
      '// x.repeat();',
      "final s = 'x.repeat()';",
      'final w = const PlayModeIconButton.repeat(touch: true);',
      'final w = PlayModeIconButton.repeat(touch: true);',
      'final r = x.repeat;',
      'x.addStatusListener((s) { if (s == y) x.dispose(); });',
      'x.addPostFrameCallback((_) {});',
      'x.addListener(y); x.forward();',
    ]) {
      test(body, () => expect(check(body), isEmpty));
    }
  });
}
