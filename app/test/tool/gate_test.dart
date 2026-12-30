import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/gate.dart';
import '../../tool/src/steps.dart';

/// `tool/check.dart` 組出的步驟（docs/development.md〈開發環境與閘門〉）。只看步驟名稱，不執行。
void main() {
  final app = Directory.current;

  List<String> names({required bool quick}) => [
    for (final step in gateSteps(
      quick: quick,
      app: app,
      shell: const ProcessShell(),
      out: StringBuffer(),
    ))
      step.name,
  ];

  const quickSteps = [
    'i18n (slang)',
    'codegen (build_runner)',
    'format',
    'analyze',
    'test',
    'schema snapshot (drift)',
    'doc gate',
    'doc gate tests',
  ];

  test('--quick runs only the quick steps', () {
    expect(names(quick: true), quickSteps);
  });

  test('the full gate runs the quick steps first, then scans for secrets and '
      'dependency vulnerabilities, builds, the macOS native tests and '
      'integration tests on all four platforms, then checks the plugin '
      'bundles', () {
    final full = names(quick: false);

    expect(full.take(quickSteps.length), quickSteps);
    expect(full.skip(quickSteps.length), [
      'secret scan (gitleaks)',
      'dependency audit (osv-scanner)',
      'build macos',
      'build macos native tests',
      'build ios',
      'build android',
      'lock shared devices',
      'build windows',
      'native tests macos',
      for (final platform in ['macos', 'ios', 'android', 'windows']) ...[
        'integration_test $platform: integration_test/after_the_end_test.dart',
        'integration_test $platform: integration_test/app_test.dart',
        'integration_test $platform: '
            'integration_test/network_loss_acceptance_test.dart',
        'integration_test $platform: integration_test/parts_test.dart',
        'integration_test $platform: '
            'integration_test/playback_acceptance_test.dart',
        'integration_test $platform: integration_test/preload_test.dart',
        'integration_test $platform: integration_test/queue_test.dart',
        'integration_test $platform: integration_test/search_and_play_test.dart',
        'integration_test $platform: integration_test/stream_duration_test.dart',
        'integration_test $platform: integration_test/stream_refresh_test.dart',
        'integration_test $platform: integration_test/youtube_stream_test.dart',
      ],
      'unlock shared devices',
      'plugin bundles (esbuild)',
    ]);
  });
}
