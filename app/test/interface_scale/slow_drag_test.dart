import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/shell/queue_panel.dart';
import 'package:material_ui/material_ui.dart';

/// 慢慢把視窗拉大：介面分級放大，升一級時版面的寬度會少幾點。版面的分界（面板多寬、
/// 榜排幾欄）不能因為這樣換過去又換回來。
void main() {
  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'demo', trackId: id),
    title: id,
    author: 'A',
    duration: const Duration(minutes: 3),
  );

  // 面板寬 348 時，欄數的分界剛好在升一級時會來回的地方。
  for (final (panel, from, to) in [
    ('default', 1440, 2560),
    ('348', 1600, 1720),
  ]) {
    testWidgets('dragging the window slowly never changes the layout back, '
        'queue panel $panel', (tester) async {
      LocaleSettings.setLocaleSync(AppLocale.zhTw);
      addTearDown(tester.view.reset);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = Size(from.toDouble(), 1300);
      final manifest = PluginManifest.parse(
        jsonEncode(const {
          'id': 'demo',
          'name': 'Demo Source',
          'version': '1.0.0',
          'apiVersion': 1,
          'capabilities': ['charts'],
          'domains': ['example.com'],
          'chartTitle': {'zh-TW': '榜', 'zh-CN': '榜', 'en': 'Chart'},
        }),
      );
      await tester.pumpWidget(
        buildRoot(
          overrides: [
            savedSettingsProvider.overrideWithValue({
              'layout.queuePanelWidth': panel,
            }),
            chartsProvider.overrideWith(
              () => _FixedCharts(
                ChartsState(
                  sources: [
                    SourceChart(
                      manifest: manifest,
                      chart: Chart(
                        tracks: [for (var i = 0; i < 20; i++) track('c$i')],
                        fetchedAt: DateTime.now(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            savedPlayHistoryProvider.overrideWithValue([
              for (var i = 0; i < 20; i++) track('r$i'),
            ]),
            savedQueueProvider.overrideWithValue(
              SavedQueue(
                Queue.empty.add([for (var i = 0; i < 2; i++) track('q$i')]),
                Duration.zero,
              ),
            ),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      final seen = <String, List<String>>{
        'panel': [],
        'chart': [],
        'recent': [],
      };
      void note(String what, Object value, double width) {
        final list = seen[what]!;
        if (list.isEmpty || list.last.split('@').first != '$value') {
          list.add('$value@${width.round()}');
        }
      }

      for (var width = from.toDouble(); width <= to; width += 1) {
        tester.view.physicalSize = Size(width, 1300);
        await tester.pump();
        note(
          'panel',
          tester.getSize(find.byType(QueuePanel)).width.round(),
          width,
        );
        for (final (name, id) in [('chart', 'c'), ('recent', 'r')]) {
          final lefts = {
            for (final row in find.byType(TrackRow).evaluate())
              if ((row.widget as TrackRow).track.ref.trackId.startsWith(id))
                (row.renderObject! as RenderBox)
                    .localToGlobal(Offset.zero)
                    .dx
                    .round(),
          };
          note(name, lefts.length, width);
        }
      }
      for (final MapEntry(key: what, value: changes) in seen.entries) {
        if (what != 'panel' || panel == 'default') {
          expect(changes.length, greaterThan(1), reason: '$what never changed');
        }
        final values = [for (final c in changes) c.split('@').first];
        expect(values.toSet().length, values.length, reason: '$what: $changes');
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}

class _FixedCharts extends Charts {
  _FixedCharts(this._state);

  final ChartsState _state;

  @override
  ChartsState build() => _state;

  @override
  Future<void> refreshStale() async {}
}
