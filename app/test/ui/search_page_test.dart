import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/web_links.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/search/parts.dart';
import 'package:fmp/search/search_history.dart';
import 'package:fmp/ui/common/format.dart';
import 'package:fmp/ui/search/search_field.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/search/search_page.dart';
import 'package:fmp/ui/search/search_rows.dart';
import 'package:fmp/ui/common/empty_state.dart';
import 'package:fmp/ui/search/search_parts.dart';
import 'package:fmp/ui/shell/phone_dock.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

import '../support/a11y.dart';
import '../support/focus.dart';
import '../support/motion.dart';

import '../support/shell.dart';
import '../support/reselect.dart';

import 'package:fmp/app/theme/theme.dart';

/// 照稿的搜尋頁（`docs/design/search.html`）：搜尋紀錄、結果、單一音源出錯、
/// 找不到、排序、⋮ 選單、多選與桌面表格。搜尋的狀態與佇列換成假的，畫面
/// 只看它們；跨插件搜尋本身在 `test/search/search_test.dart`。
void main() {
  const phone = Size(390, 844);
  const tablet = Size(820, 1180);
  const desktop = Size(1280, 800);

  late Directory logDir;
  late Log log;
  late PluginHost host;
  late _FakeQueue queue;
  late _FakeSearch search;
  late _FakeLinks links;

  /// 列分 P（插件能力 `listParts`）的結果；預設是 [_parts]。
  late Future<List<Track>> Function(Track) listParts;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    logDir = Directory.systemTemp.createTempSync('fmp_search_page_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    host = PluginHost(
      bundles: [
        PluginBundle(manifest: _songs.source, code: ''),
        PluginBundle(manifest: _busy.source, code: ''),
      ],
      log: log,
    );
  });
  tearDown(() async {
    LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale);
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  /// 開 App、進搜尋頁；[state] 不是 null 時欄位填好它的查詢（像剛搜過）。
  Future<void> start(
    WidgetTester tester,
    Size size, {
    SearchState? state,
    bool mouse = false,
  }) async {
    if (mouse) {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    }
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    queue = _FakeQueue();
    search = _FakeSearch(state);
    links = _FakeLinks();
    listParts = (_) async => _parts;
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          queueProvider.overrideWith(() => queue),
          playbackProvider.overrideWith(_FakePlayback.new),
          searchProvider.overrideWith(() => search),
          webLinksProvider.overrideWithValue(links),
          partsProvider.overrideWith((ref, track) => listParts(track)),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await openSearch(tester);
    if (state != null) {
      await tester.enterText(find.byType(TextField), state.query);
    }
    await tester.pumpAndSettle();
  }

  /// 測試結束前還原平台（框架在 tearDown 之前檢查）。
  void done() => debugDefaultTargetPlatformOverride = null;

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(SearchPage)));

  /// 按 Tab 直到表格有鍵盤焦點。
  Future<void> tabIntoTable(WidgetTester tester) async {
    for (var i = 0; i < 120; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      if (FocusManager.instance.primaryFocus?.debugLabel == 'search results') {
        return;
      }
    }
    fail('Tab never reached the results table');
  }

  /// 無障礙（`docs/design/DESIGN.md`〈無障礙〉）：結果（含展開的分 P）與
  /// 搜尋紀錄，各種寬度。
  group('accessibility', () {
    Future<void> withHistory(WidgetTester tester) async {
      final history = container(tester).read(searchHistoryProvider.notifier);
      await history.record('鹿野青');
      await history.record('夜行列車');
      await tester.pumpAndSettle();
    }

    for (final (name, size, mouse) in [
      ('phone', phone, false),
      ('tablet', tablet, false),
      ('13-inch iPad', const Size(1376, 1032), false),
      ('desktop', desktop, true),
    ]) {
      testWidgets('$name: every control has a name, takes keyboard focus, '
          'and is at least 44 on touch or 28 with a mouse', (tester) async {
        final semantics = tester.ensureSemantics();
        await start(tester, size, state: _partsResults(), mouse: mouse);
        await tester.tap(find.byTooltip('展開分 P'));
        await tester.pumpAndSettle();
        await expectAccessible(tester, touch: !mouse);

        await tester.enterText(find.byType(TextField), '');
        await withHistory(tester);
        expect(find.text('搜尋紀錄'), findsOneWidget);
        await expectAccessible(tester, touch: !mouse);
        semantics.dispose();
        done();
      });
    }

    testWidgets('phone: Tab walks the chips, the sort, the rows with their '
        'parts and more buttons, one focus ring at a time', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(tester, phone, state: _partsResults());
      await tester.tap(find.byTooltip('展開分 P'));
      await tester.pumpAndSettle();

      final visited = await tabThrough(tester, 12);
      expect(
        visited,
        containsAllInOrder(<Matcher>[
          startsWith('全部'),
          startsWith('SONGS'),
          startsWith('排序'),
          startsWith('夜行列車'),
          equals('更多'),
          startsWith('深夜電台合集'),
          equals('收起分 P'),
          equals('更多'),
          startsWith('P1'),
        ]),
      );
      semantics.dispose();
    });

    testWidgets('desktop: with only history on the page, Tab never stops on '
        'the empty results table', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(tester, desktop, mouse: true);
      await withHistory(tester);

      // 每一站都要有外框（輸入框除外）；停在空的表格上會是 0 個。
      final visited = await tabThrough(tester, 12);
      expect(visited, contains(startsWith('夜行列車')));
      semantics.dispose();
      done();
    });

    testWidgets('phone: the chip row is 44 tall while the chips look 32', (
      tester,
    ) async {
      await start(tester, phone, state: _results());

      final chip = find.ancestor(
        of: find.text('全部'),
        matching: find.byType(ShellButton),
      );
      expect(tester.getSize(chip).height, 44);
      expect(
        tester
            .getSize(
              find.descendant(of: chip, matching: find.byType(Container)).first,
            )
            .height,
        32,
      );
    });

    bool ringed(WidgetTester tester, int index) => tester
        .widget<FocusRing>(
          find.descendant(
            of: searchResultAt(index),
            matching: find.byWidgetPredicate(
              (w) => w is FocusRing && w.radius == 8,
            ),
          ),
        )
        .visible;

    testWidgets('desktop: Tab into the table selects the first row and rings '
        'it; Down moves on and Enter plays', (tester) async {
      await start(tester, desktop, state: _results(), mouse: true);

      await tabIntoTable(tester);
      expect(ringed(tester, 0), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(ringed(tester, 1), isTrue);
      expect(ringed(tester, 0), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(queue.calls, ['playTemporarily 2']);
      done();
    });

    /// [count] 首結果；第 1 首與最後一首有分 P。
    SearchState manyResults(int count) => SearchState(
      query: '夜',
      sources: [
        SourceResults(
          manifest: _songsManifest,
          isEnd: true,
          pages: [
            [
              for (var i = 1; i <= count; i++)
                _track(
                  '$i',
                  title: '歌 $i',
                  partCount: i == 1 || i == count ? 40 : null,
                ),
            ],
          ],
        ),
      ],
    );

    for (final (size, count, expanded) in [
      (desktop, 35, false),
      (desktop, 500, false),
      (const Size(800, 600), 35, true),
      (const Size(800, 600), 500, true),
    ]) {
      final name =
          '${size.width.toInt()} wide, $count results'
          '${expanded ? ' with parts open' : ''}';
      testWidgets('$name: the keyboard brings back a selected row that is '
          'scrolled far away', (tester) async {
        await start(tester, size, mouse: true, state: manyResults(count));
        listParts = (_) async => [
          for (var i = 1; i <= 40; i++) _track('p$i', title: '分 P $i'),
        ];
        if (expanded) {
          await tester.tap(find.byTooltip('展開分 P').first);
          await tester.pumpAndSettle();
          expect(find.text('分 P 1'), findsOneWidget);
        }
        await tabIntoTable(tester);
        await expectFarRowsComeBack(
          tester,
          table: 'search results',
          row: (number) => find.byKey(
            ValueKey(TrackRef(pluginId: 'songs', trackId: '$number')),
          ),
          isRow: (widget) => widget is SearchTableRow,
          menuItem: '加入佇列',
        );
        done();
      });
    }

    for (final MapEntry(key: name, value: body) in menuKeyCases.entries) {
      testWidgets('desktop: row keys: $name', (tester) async {
        await start(
          tester,
          const Size(800, 600),
          mouse: true,
          state: manyResults(35),
        );
        await tabIntoTable(tester);
        await body(
          tester,
          TablePage(
            row: (number) => find.byKey(
              ValueKey(TrackRef(pluginId: 'songs', trackId: '$number')),
            ),
            // 多選的動作列上也有「加入佇列」。
            menuItem: '播放',
            lastRow: 34,
            shrink: () => search.show(manyResults(2)),
          ),
        );
        done();
      });
    }

    testWidgets('desktop: switching apps leaves the results where the mouse '
        'scrolled them', (tester) async {
      await start(
        tester,
        desktop,
        mouse: true,
        state: SearchState(
          query: '夜',
          sources: [
            SourceResults(
              manifest: _songsManifest,
              isEnd: true,
              pages: [
                [for (var i = 1; i <= 40; i++) _track('$i', title: '歌 $i')],
              ],
            ),
          ],
        ),
      );
      await tabIntoTable(tester);
      expect(ringed(tester, 0), isTrue);
      await expectTableStaysWhenFocusReturns(
        tester,
        row: find.text('歌 1'),
        next: find.text('歌 2'),
        under: false,
      );
      done();
    });

    testWidgets("desktop: Tab reaches the selected row's more button and "
        'Enter opens the menu; Shift+F10 opens it too', (tester) async {
      await start(tester, desktop, state: _results(), mouse: true);
      await tabIntoTable(tester);

      // 其餘可聚焦的東西之後，Tab 走到選取那列的 ⋮（只有它的 ⋮ 可聚焦）。
      bool onMore() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<PlainIconButton>()
              ?.tooltip ==
          '更多';
      for (var i = 0; i < 10 && !onMore(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(onMore(), isTrue);
      expect(
        find.descendant(
          of: searchResultAt(0),
          matching: find.byWidgetPredicate((w) => w is FocusRing && w.visible),
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('加入佇列'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('加入佇列'), findsNothing);

      await tabIntoTable(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入佇列'));
      await tester.pumpAndSettle();
      expect(queue.calls, ['add 1']);
      done();
    });
  });

  /// 欄位的點擊區比字高：提示字與輸入的字要和放大鏡同一條中線，不貼著上緣。
  group('the search field text lines up with its icon', () {
    for (final (name, size, mouse) in [
      ('phone', phone, false),
      ('tablet', tablet, false),
      ('desktop', desktop, true),
      ('desktop shrunk to a phone', const Size(412, 892), true),
    ]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('$name at text scale $scale', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await start(tester, size, mouse: mouse);
          final field = find.byType(SearchField);
          double middle(Type type) => tester
              .getRect(
                find.descendant(of: field, matching: find.byType(type)).first,
              )
              .center
              .dy;
          expect(middle(Text), moreOrLessEquals(middle(FmpIcon), epsilon: 1));
          await tester.enterText(
            find.descendant(of: field, matching: find.byType(TextField)),
            '晴天',
          );
          await tester.pumpAndSettle();
          expect(
            middle(EditableText),
            moreOrLessEquals(middle(FmpIcon), epsilon: 1),
          );
          debugDefaultTargetPlatformOverride = null;
        });
      }
    }
  });

  group('search history', () {
    testWidgets('lists past searches; a tap searches again, × removes one, '
        'and Clear removes all', (tester) async {
      await start(tester, phone);
      final history = container(tester).read(searchHistoryProvider.notifier);
      await history.record('鹿野青');
      await history.record('夜行列車');
      await tester.pumpAndSettle();

      expect(find.text('搜尋紀錄'), findsOneWidget);
      expect(find.text('夜行列車'), findsOneWidget);

      await tester.tap(find.text('鹿野青'));
      await tester.pumpAndSettle();
      expect(search.calls, ['search 鹿野青']);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '鹿野青',
      );

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('刪除這筆紀錄').first);
      await tester.pumpAndSettle();
      expect(find.text('夜行列車'), findsNothing);
      expect(find.text('鹿野青'), findsOneWidget);

      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(find.text('搜尋紀錄'), findsNothing);
      expect(await container(tester).read(searchHistoryProvider.future), []);
    });

    testWidgets('while typing, only matching searches stay', (tester) async {
      await start(tester, phone);
      final history = container(tester).read(searchHistoryProvider.notifier);
      await history.record('lofi study');
      await history.record('夏夜漫遊 live');
      await history.record('夜行列車');

      await tester.enterText(find.byType(TextField), '夜');
      await tester.pumpAndSettle();

      expect(find.textContaining('行列車'), findsOneWidget);
      expect(find.textContaining('漫遊'), findsOneWidget);
      expect(find.text('lofi study'), findsNothing);
    });
  });

  group('results', () {
    testWidgets('a row shows the source, author, play count and length, and '
        'a tap plays it temporarily', (tester) async {
      await start(tester, phone, state: _results());

      expect(find.text('線上結果'), findsOneWidget);
      expect(find.text('夜行列車'), findsOneWidget);
      expect(find.text('SG · 鹿野青 · 8.4萬次播放'), findsOneWidget);
      expect(find.text('4:05'), findsOneWidget);
      expect(find.text('已載入全部'), findsOneWidget);

      await tester.tap(find.text('夜行列車'));
      expect(queue.calls, ['playTemporarily 1']);
    });

    testWidgets('the sort button lists only what the plugins declare, and '
        'choosing one searches again', (tester) async {
      await start(tester, phone, state: _results());

      await tester.tap(find.text('綜合排序'));
      await tester.pumpAndSettle();
      expect(find.text('最多播放'), findsOneWidget);
      expect(find.text('最新發布'), findsNothing);

      await tester.tap(find.text('最多播放'));
      await tester.pumpAndSettle();
      expect(search.calls, ['sort viewCount']);
      expect(find.text('最多播放'), findsOneWidget);
    });

    testWidgets('a source that failed says why and retries only itself; the '
        'filter shows one source', (tester) async {
      await start(
        tester,
        phone,
        state: _results(
          busy: SourceResults(
            manifest: _busyManifest,
            error: const RateLimited(),
          ),
        ),
      );

      expect(find.text('BUSY 暫時無法搜尋'), findsOneWidget);
      expect(find.text('請求太頻繁，被 BUSY 限流。其他音源照常顯示。'), findsOneWidget);
      expect(find.text('夜行列車'), findsOneWidget);

      await tester.tap(find.text('重試'));
      expect(search.calls, ['retry busy']);

      // chip 太多時往左捲（照稿），先把它捲進來。
      await tester.ensureVisible(find.text('BUSY'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('BUSY'));
      await tester.pumpAndSettle();
      expect(find.text('夜行列車'), findsNothing);
      expect(find.text('BUSY 暫時無法搜尋'), findsOneWidget);
    });

    testWidgets('without a network the source says so', (tester) async {
      await start(
        tester,
        phone,
        state: SearchState(
          query: '夜',
          sources: [
            SourceResults(
              manifest: _songsManifest,
              error: const NetworkError(),
            ),
          ],
        ),
      );
      expect(find.text('連不上網路。'), findsOneWidget);
    });

    SearchState nothing(String query) => SearchState(
      query: query,
      sources: [
        SourceResults(manifest: _songsManifest, pages: const [[]], isEnd: true),
      ],
    );
    final searchAgain = find.widgetWithText(FmpButton, '清除，重新搜尋');

    // 找不到（根目錄 `DESIGN.md` 第 12 節）：一句話和一顆按鈕，沒有圖示與說明。
    for (final (name, size, mouse, titleSize) in [
      ('phone', phone, false, 20.0),
      ('tablet', tablet, false, 20.0),
      ('medium window', const Size(960, 720), true, 17.0),
      ('desktop', desktop, true, 17.0),
    ]) {
      testWidgets('$name: nothing found shows one line and a way to start '
          'over', (tester) async {
        await start(tester, size, mouse: mouse, state: nothing('夜'));
        final title = find.text('找不到「夜」');
        expect(tester.widget<Text>(title).style!.fontSize, titleSize);
        expect(find.text('線上結果'), findsNothing);
        expect(
          tester.getRect(title).top -
              tester.getRect(find.byType(SearchFilterBar)).bottom,
          128,
        );
        expect(
          tester.getRect(searchAgain).top - tester.getRect(title).bottom,
          16,
        );
        expect(
          tester.getCenter(searchAgain).dx,
          moreOrLessEquals(tester.getCenter(title).dx, epsilon: .5),
        );
        expect(find.byType(EmptyState), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(EmptyState),
            matching: find.byType(FmpIcon),
          ),
          findsNothing,
        );

        await tester.tap(searchAgain);
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.controller!.text, isEmpty);
        expect(field.focusNode!.hasFocus, isTrue);
        expect(title, findsNothing);
        done();
      });
    }

    testWidgets('desktop: Tab reaches the button that starts over and Enter '
        'presses it', (tester) async {
      await start(tester, desktop, mouse: true, state: nothing('夜'));
      bool focused() => tester
          .widgetList<FocusRing>(
            find.descendant(of: searchAgain, matching: find.byType(FocusRing)),
          )
          .single
          .visible;
      for (var i = 0; i < 20 && !focused(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(focused(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, isEmpty);
      expect(field.focusNode!.hasFocus, isTrue);
      done();
    });

    testWidgets('phone: a very long query takes two lines at most', (
      tester,
    ) async {
      final query = '夜行列車' * 20;
      await start(tester, phone, state: nothing(query));
      final title = tester.getRect(find.text('找不到「$query」'));
      expect(title.height, 50);
      expect(title.left, greaterThanOrEqualTo(20));
      expect(title.right, lessThanOrEqualTo(370));
    });

    testWidgets('skeleton rows hold the place while sources are loading', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        state: SearchState(
          query: '夜',
          sources: [SourceResults(manifest: _songsManifest, loading: true)],
        ),
      );
      expect(find.byType(SearchSkeletonRow), findsNWidgets(5));
    });

    for (final reduced in [false, true]) {
      testWidgets('the skeleton cross-fades into the results when they '
          'arrive${reduced ? ', also with reduced motion' : ''}', (
        tester,
      ) async {
        if (reduced) reduceMotion(tester);
        await start(
          tester,
          phone,
          state: SearchState(
            query: '夜',
            sources: [SourceResults(manifest: _songsManifest, loading: true)],
          ),
        );
        search.set(_results());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        double opacityOf(Finder finder) => tester
            .widgetList<FadeTransition>(
              find.ancestor(of: finder, matching: find.byType(FadeTransition)),
            )
            .fold(1.0, (v, f) => v * f.opacity.value);
        expect(opacityOf(find.text('夜行列車')), inExclusiveRange(0, 1));
        expect(
          opacityOf(find.byType(SearchSkeletonRow).first),
          inExclusiveRange(0, 1),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SearchSkeletonRow), findsNothing);
        expect(opacityOf(find.text('夜行列車')), 1);
      });
    }

    testWidgets('scrolling to the end loads the next page', (tester) async {
      await start(
        tester,
        phone,
        state: SearchState(
          query: '夜',
          sources: [
            SourceResults(
              manifest: _songsManifest,
              pages: [
                [for (var i = 0; i < 30; i++) _track('$i')],
              ],
            ),
          ],
        ),
      );
      expect(search.loadMoreCalls, 0);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(search.loadMoreCalls, greaterThan(0));
    });
  });

  testWidgets('a first page too short to scroll still loads the next one', (
    tester,
  ) async {
    await start(
      tester,
      desktop,
      mouse: true,
      state: SearchState(
        query: '夜',
        sources: [
          SourceResults(
            manifest: _songsManifest,
            pages: [
              [_track('1')],
            ],
          ),
        ],
      ),
    );
    expect(search.loadMoreCalls, greaterThan(0));
    done();
  });

  testWidgets('when the next page fails the list does not claim it is all', (
    tester,
  ) async {
    await start(
      tester,
      phone,
      state: SearchState(
        query: '夜',
        sources: [
          SourceResults(
            manifest: _songsManifest,
            pages: [
              [_track('1')],
            ],
            error: const NetworkError(),
          ),
        ],
      ),
    );
    expect(find.text('T1'), findsOneWidget);
    expect(find.text('連不上網路。'), findsOneWidget);
    expect(find.text('已載入全部'), findsNothing);
  });

  testWidgets('choosing the sort that is already checked does not search '
      'again', (tester) async {
    await start(tester, phone, state: _results());

    await tester.tap(find.text('綜合排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('綜合排序').last);
    await tester.pumpAndSettle();
    expect(search.calls, isEmpty);
  });

  group('more menu', () {
    testWidgets('on a phone the more button opens the track sheet; a link '
        'can be copied or opened in the browser', (tester) async {
      await start(tester, phone, state: _results());
      final copied = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') copied.add(call.arguments);
          return null;
        },
      );

      await tester.tap(find.byTooltip('更多').first);
      await tester.pumpAndSettle();
      for (final label in ['播放', '下一首播放', '加入佇列', '複製連結', '在瀏覽器開啟']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('臨時播放，不動佇列'), findsOneWidget);

      await tester.tap(find.text('複製連結'));
      await tester.pumpAndSettle();
      expect(copied, [
        {'text': 'https://example.com/1'},
      ]);
      expect(find.text('已複製連結'), findsOneWidget);

      await tester.tap(find.byTooltip('更多').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('在瀏覽器開啟'));
      await tester.pumpAndSettle();
      expect(links.opened, [Uri.parse('https://example.com/1')]);
    });

    testWidgets('the track sheet rises on the morph curve over 520ms; with '
        'reduced motion it only fades, over its full duration', (tester) async {
      await start(tester, phone, state: _results());
      await tester.tap(find.byTooltip('更多').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      final slide = tester
          .widget<SlideTransition>(find.byKey(const Key('sheet-slide')))
          .position
          .value;
      expect(
        slide.dy,
        moreOrLessEquals(1 - FmpMotion.morphCurve.transform(.5)),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(195, 100));
      await tester.pumpAndSettle();

      reduceMotion(tester);
      await tester.pump();
      await tester.tap(find.byTooltip('更多').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('sheet-slide')), findsNothing);
      final fade = tester.widget<GlassFade>(
        find.byKey(const Key('sheet-fade')),
      );
      expect(fade.opacity.value, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
    });

    testWidgets('a track without a link, like one restored from the saved '
        'queue, has no copy link or open in browser', (tester) async {
      await start(tester, phone, state: _results());

      await tester.tap(find.byTooltip('更多').last);
      await tester.pumpAndSettle();

      expect(find.text('加入佇列'), findsOneWidget);
      expect(find.text('複製連結'), findsNothing);
      expect(find.text('在瀏覽器開啟'), findsNothing);
    });

    testWidgets('the menu plays next or adds to the queue', (tester) async {
      await start(tester, phone, state: _results());

      await tester.tap(find.byTooltip('更多').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一首播放'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入佇列'));
      await tester.pumpAndSettle();

      expect(queue.calls, ['playNext 1', 'add 1']);
    });

    testWidgets('on a tablet the more button grows a menu, not a sheet', (
      tester,
    ) async {
      await start(tester, tablet, state: _results());

      await tester.tap(find.byTooltip('更多').first);
      await tester.pumpAndSettle();
      expect(find.text('加入佇列'), findsOneWidget);
      expect(find.text('臨時播放，不動佇列'), findsNothing);
    });
  });

  /// 多選的動作列從底部滑入、手機的 dock 反向往下離開（`DESIGN.md`〈狀態
  /// 變化對照〉的小元件）；減少動態效果時只淡入淡出。
  group('selection bar motion', () {
    const halfway = Duration(milliseconds: 100);

    double opacityOf(WidgetTester tester, Finder finder) => tester
        .widgetList<FadeTransition>(
          find.ancestor(of: finder, matching: find.byType(FadeTransition)),
        )
        .fold(1.0, (v, f) => v * f.opacity.value);

    for (final reduced in [false, true]) {
      final suffix = reduced ? ' (reduced motion: fades only)' : '';
      testWidgets('phone: the action bar rises in while the dock sinks away'
          '$suffix', (tester) async {
        if (reduced) reduceMotion(tester);
        await start(tester, phone, state: _results());
        final dockTop = tester.getRect(find.byType(PhoneDock)).top;
        final press = await tester.startGesture(
          tester.getCenter(find.text('晴天')),
        );
        // 長按到認得為止，之後才開始算動畫的時間。
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
        await press.up();
        await tester.pump();
        final barSettledTop = () async {
          await tester.pump(halfway);
          final bar = find.byType(PhoneSelectionBar);
          final top = tester.getRect(bar).top;
          expect(opacityOf(tester, bar), inExclusiveRange(0, 1));
          expect(
            opacityOf(tester, find.byType(PhoneDock)),
            inExclusiveRange(0, 1),
          );
          final dockDrop = tester.getRect(find.byType(PhoneDock)).top - dockTop;
          if (reduced) {
            expect(dockDrop, 0);
          } else {
            expect(dockDrop, inExclusiveRange(0, 20));
          }
          return top;
        }();
        final midTop = await barSettledTop;
        await tester.pumpAndSettle();
        expect(find.byType(PhoneDock), findsNothing);
        final rise =
            midTop - tester.getRect(find.byType(PhoneSelectionBar)).top;
        expect(rise, reduced ? 0 : inExclusiveRange(0, 20));
      });

      testWidgets('desktop: the action bar rises in when a second track is '
          'picked$suffix', (tester) async {
        if (reduced) reduceMotion(tester);
        await start(tester, desktop, state: _results(), mouse: true);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(find.text('夜行列車'), kind: PointerDeviceKind.mouse);
        await tester.tap(find.text('晴天'), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        await tester.pump(halfway);
        final bar = find.byType(SelectionActionBar);
        expect(opacityOf(tester, bar), inExclusiveRange(0, 1));
        final midTop = tester.getRect(bar).top;
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        final rise = midTop - tester.getRect(bar).top;
        expect(rise, reduced ? 0 : inExclusiveRange(0, 20));
        done();
      });
    }
  });

  for (final range in [false, true]) {
    testWidgets('however the focus comes back to the results, '
        '${range ? '⇧' : '⌘'} picks only what is clicked', (tester) async {
      final tracks = [
        for (var i = 1; i <= 7; i++) _track('$i', title: 'Song $i'),
      ];
      Finder row(String title) =>
          searchResultAt(tracks.indexWhere((track) => track.title == title));
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      Future<void> pick(List<String> titles) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        for (final title in titles) {
          await tester.tap(row(title), kind: PointerDeviceKind.mouse);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
      }

      Finder inBar(Finder what) =>
          find.descendant(of: find.byType(SelectionActionBar), matching: what);
      final ways = <WayBack>[
        (
          name: 'the × of the action bar',
          go: () async {
            await pick(['Song 3', 'Song 4']);
            await tester.tap(inBar(find.byTooltip('取消選取（Esc）')));
          },
          left: {},
          from: null,
        ),
        (
          name: 'an action of the bar',
          go: () async {
            await pick(['Song 3', 'Song 4']);
            await tester.tap(inBar(find.text('加入佇列')));
          },
          left: {},
          from: null,
        ),
        for (final away in [false, true])
          (
            name: 'Esc${away ? ', another app and back' : ''}',
            go: () async {
              await pick(['Song 3']);
              await press(LogicalKeyboardKey.escape);
              if (away) await switchApps(tester);
            },
            left: {},
            from: null,
          ),
        (
          name: 'a menu closed with Esc',
          go: () async {
            await tester.tap(
              row('Song 3'),
              buttons: kSecondaryButton,
              kind: PointerDeviceKind.mouse,
            );
            await tester.pumpAndSettle();
            await press(LogicalKeyboardKey.escape);
          },
          left: {'Song 3'},
          from: 'Song 3',
        ),
      ];
      for (final way in ways) {
        await start(
          tester,
          desktop,
          mouse: true,
          state: SearchState(
            query: '夜',
            sources: [
              SourceResults(
                manifest: _songsManifest,
                isEnd: true,
                pages: [tracks],
              ),
            ],
          ),
        );
        await expectOnlyPicked(
          tester,
          way,
          selected: () => {
            for (final row in tester.widgetList<SearchTableRow>(
              find.byType(SearchTableRow),
            ))
              if (row.selected) row.track.title,
          },
          row: row,
          pick: ('Song 6', 'Song 7'),
          range: range,
          order: [for (final track in tracks) track.title],
        );
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpWidget(const SizedBox());
      }
      done();
    });
  }

  testWidgets('the action bar stays clear of the volume slider in every '
      'language', (tester) async {
    for (final locale in AppLocale.values) {
      for (final width in [640.0, 720.0, 1280.0]) {
        LocaleSettings.setLocaleSync(locale);
        await start(tester, Size(width, 560), state: _results(), mouse: true);
        (container(tester).read(playbackProvider.notifier) as _FakePlayback)
            .show(
              PlaybackState(
                track: _results().tracks.first,
                status: PlaybackStatus.paused,
                duration: const Duration(minutes: 3),
              ),
            );
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        for (final row in [0, 1]) {
          await tester.tap(searchResultAt(row));
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        final before = tester.getRect(find.byType(SelectionActionBar));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(
          location: tester.getCenter(find.byKey(const Key('volume-button'))),
        );
        await tester.pumpAndSettle();
        final panel = tester.getRect(
          find
              .ancestor(
                of: find.byKey(const Key('volume-slider')),
                matching: find.byType(Glass),
              )
              .first,
        );
        final bar = tester.getRect(find.byType(SelectionActionBar));
        expect(bar, before);
        expect(
          bar.overlaps(panel),
          isFalse,
          reason: '${locale.languageTag} $width: $bar $panel',
        );
        await mouse.removePointer();
        await tester.pumpWidget(const SizedBox());
      }
    }
    done();
  });

  testWidgets('on a phone a long press starts picking several tracks, which '
      'the action bar adds to the queue in order', (tester) async {
    await start(tester, phone, state: _results());
    expect(find.byType(PhoneDock), findsOneWidget);

    await tester.longPress(find.text('晴天'));
    await tester.pumpAndSettle();
    expect(find.text('已選擇 1 首'), findsOneWidget);
    expect(find.byType(PhoneDock), findsNothing);

    await tester.tap(find.text('夜行列車'));
    await tester.pumpAndSettle();
    expect(find.text('已選擇 2 首'), findsOneWidget);
    expect(queue.calls, isEmpty);

    await tester.tap(find.text('加入佇列'));
    await tester.pumpAndSettle();
    expect(queue.calls, ['add 1,2']);
    expect(find.byType(PhoneDock), findsOneWidget);
  });

  group('B 站多 P（分 P）', () {
    testWidgets('a video with parts shows how many; the arrow lists the parts '
        'and hides them again', (tester) async {
      await start(tester, phone, state: _partsResults());

      expect(find.text('3P'), findsOneWidget);
      expect(find.byTooltip('展開分 P'), findsOneWidget);
      expect(find.text('深夜電台 Vol.2'), findsNothing);

      await tester.tap(find.byTooltip('展開分 P'));
      await tester.pumpAndSettle();
      expect(find.text('P1'), findsOneWidget);
      expect(find.text('深夜電台 Vol.2'), findsOneWidget);
      expect(find.text('24:38'), findsOneWidget);

      await tester.tap(find.byTooltip('收起分 P'));
      await tester.pumpAndSettle();
      expect(find.text('深夜電台 Vol.2'), findsNothing);
    });

    for (final reduced in [false, true]) {
      testWidgets(
        reduced
            ? 'with reduced motion the parts only fade in, over the full 280ms'
            : 'the parts grow open on the morph curve, like the home charts',
        (tester) async {
          if (reduced) reduceMotion(tester);
          await start(tester, phone, state: _partsResults());
          await tester.tap(find.byTooltip('展開分 P'));
          // 列分 P 的 future 完成，再到展開的一半。
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 120));
          // 首頁也有展開的列，只看搜尋頁的。
          final rows = find.descendant(
            of: find.byType(SearchPage),
            matching: find.byKey(
              const Key('expanding-rows-size'),
              skipOffstage: false,
            ),
            skipOffstage: false,
          );
          final part = find.text('深夜電台 Vol.2');
          if (reduced) {
            expect(rows, findsNothing);
            final opacity = tester
                .widgetList<FadeTransition>(
                  find.ancestor(
                    of: part,
                    matching: find.byType(FadeTransition),
                  ),
                )
                .fold(1.0, (v, f) => v * f.opacity.value);
            expect(opacity, inExclusiveRange(0, 1));
          } else {
            final height = tester.getSize(rows.first).height;
            await tester.pumpAndSettle();
            expect(
              height,
              inExclusiveRange(0, tester.getSize(rows.first).height),
            );
          }
          await tester.pumpAndSettle();
          expect(part, findsOneWidget);
        },
      );
    }

    testWidgets('tapping the video plays the whole group; tapping a part '
        'plays only that part', (tester) async {
      await start(tester, phone, state: _partsResults());

      await tester.tap(find.text('深夜電台合集'));
      await tester.pumpAndSettle();
      expect(queue.calls, ['playGroup v,v?p=2,v?p=3']);

      await tester.tap(find.byTooltip('展開分 P'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('深夜電台 Vol.2'));
      await tester.pumpAndSettle();
      expect(queue.calls.last, 'playTemporarily v?p=2');
    });

    testWidgets("the video's menu says it applies to every part and queues "
        "each part; a part's own menu queues only it", (tester) async {
      await start(tester, phone, state: _partsResults());

      await tester.tap(find.byTooltip('更多').last);
      await tester.pumpAndSettle();
      expect(find.text('SG · 鹿野青 · 3 個分 P 全部套用'), findsOneWidget);
      await tester.tap(find.text('加入佇列'));
      await tester.pumpAndSettle();
      expect(queue.calls, ['add v,v?p=2,v?p=3']);

      await tester.tap(find.byTooltip('展開分 P'));
      await tester.pumpAndSettle();
      // ⋮ 依序是夜行列車、影片、P1、P2。
      await tester.tap(find.byTooltip('更多').at(3));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一首播放'));
      await tester.pumpAndSettle();
      expect(queue.calls.last, 'playNext v?p=2');
    });

    testWidgets('picking several counts a video as one and queues all its '
        'parts', (tester) async {
      await start(tester, phone, state: _partsResults());

      await tester.longPress(find.text('夜行列車'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('深夜電台合集'));
      await tester.pumpAndSettle();
      expect(find.text('已選擇 2 首'), findsOneWidget);

      await tester.tap(find.text('加入佇列'));
      await tester.pumpAndSettle();
      expect(queue.calls, ['add 1,v,v?p=2,v?p=3']);
    });

    testWidgets('when the parts cannot be listed a toast says why: tapping '
        'the video plays its first part only, queueing does nothing', (
      tester,
    ) async {
      await start(tester, phone, state: _partsResults());
      listParts = (_) async => throw const NetworkError();

      await tester.tap(find.text('深夜電台合集'));
      await tester.pumpAndSettle();
      expect(queue.calls, ['playTemporarily v']);
      expect(find.text('列不出「深夜電台合集」的分 P。連不上網路。'), findsOneWidget);

      await tester.tap(find.byTooltip('更多').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入佇列'));
      await tester.pumpAndSettle();
      expect(queue.calls, ['playTemporarily v']);

      listParts = (_) async => _parts;
      await tester.tap(find.byTooltip('展開分 P'));
      await tester.pumpAndSettle();
      expect(find.text('深夜電台 Vol.2'), findsOneWidget);
    });

    testWidgets('on the desktop the arrow sits before the title; a click '
        'plays the group or one part', (tester) async {
      await start(tester, desktop, state: _partsResults(), mouse: true);

      expect(find.text('3P'), findsOneWidget);
      // 桌面選單的摘要放不下作者與補充，照稿只寫音源與補充。
      await tester.tap(
        find.text('深夜電台合集'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('SG · 3 個分 P 全部套用'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('展開分 P'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('P3'), findsOneWidget);

      await tester.tap(find.text('深夜電台 Vol.3'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(queue.calls, ['playTemporarily v?p=3']);

      await tester.tap(find.text('深夜電台合集'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(queue.calls.last, 'playGroup v,v?p=2,v?p=3');
      done();
    });
  });

  group('desktop table', () {
    testWidgets('a click or ↩ plays, and a missing '
        'play count shows a dash', (tester) async {
      await start(tester, desktop, state: _results(), mouse: true);

      expect(find.text('8.4萬'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('「夜」'), findsNothing); // 標題是一整段 rich text
      expect(find.textContaining('的搜尋結果'), findsOneWidget);

      await tester.tap(find.text('晴天'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(queue.calls, ['playTemporarily 2']);

      await tabIntoTable(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(queue.calls, ['playTemporarily 2', 'playTemporarily 1']);
      done();
    });

    testWidgets('hovering the row that is playing names its button 暫停; the '
        'others say 播放', (tester) async {
      await start(tester, desktop, state: _results(), mouse: true);
      final semantics = tester.ensureSemantics();
      (container(tester).read(playbackProvider.notifier) as _FakePlayback).show(
        PlaybackState(
          track: _results().tracks.first,
          status: PlaybackStatus.playing,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final results = find.byType(SearchTableRow);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(results.first));
      await tester.pump(const Duration(milliseconds: 300));
      Finder inRow(Finder row, String name) =>
          find.descendant(of: row, matching: find.byTooltip(name));
      expect(inRow(results.first, '暫停'), findsOneWidget);
      expect(inRow(results.first, '播放'), findsNothing);
      expect(find.bySemanticsLabel('暫停'), findsWidgets);

      await mouse.moveTo(tester.getCenter(results.at(1)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(inRow(results.at(1), '播放'), findsOneWidget);
      semantics.dispose();
      done();
    });

    testWidgets('⌘ click picks several and the action bar acts on them; Esc '
        'clears the selection', (tester) async {
      await start(tester, desktop, state: _results(), mouse: true);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(find.text('夜行列車'), kind: PointerDeviceKind.mouse);
      await tester.tap(find.text('晴天'), kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.text('已選擇 2 首'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('已選擇 2 首'), findsNothing);

      expect(queue.calls, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('夜行列車'), kind: PointerDeviceKind.mouse);
      await tester.tap(find.text('晴天'), kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一首播放'));
      await tester.pumpAndSettle();
      expect(queue.calls, ['playNext 1,2']);
      done();
    });

    testWidgets('a right click opens the menu with the track on top', (
      tester,
    ) async {
      await start(tester, desktop, state: _results(), mouse: true);

      await tester.tap(
        find.text('夜行列車'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('夜行列車'), findsNWidgets(2));
      await tester.tap(find.text('加入佇列'));
      await tester.pumpAndSettle();

      expect(queue.calls, ['add 1']);
      done();
    });
  });

  test('formatDuration', () {
    expect(formatDuration(const Duration(seconds: 5)), '0:05');
    expect(formatDuration(const Duration(minutes: 12, seconds: 3)), '12:03');
    expect(formatDuration(const Duration(hours: 2, seconds: 9)), '2:00:09');
  });

  test('formatCount', () {
    const zh = ('萬', '億');
    expect(formatCount(9999, chineseUnits: zh), '9999');
    expect(formatCount(84321, chineseUnits: zh), '8.4萬');
    expect(formatCount(210000, chineseUnits: zh), '21萬');
    expect(formatCount(123456789, chineseUnits: zh), '1.2億');
    expect(formatCount(999, chineseUnits: null), '999');
    expect(formatCount(84321, chineseUnits: null), '84.3K');
    expect(formatCount(4700000, chineseUnits: null), '4.7M');
  });
}

String _manifest(
  String id,
  String short, {
  List<String>? sorts,
  bool parts = false,
}) => jsonEncode({
  'id': id,
  'name': id.toUpperCase(),
  'version': '1.0.0',
  'capabilities': ['search', if (parts) 'listParts'],
  'domains': ['api.example.com'],
  'searchSorts': ?sorts,
  'mark': {
    'short': short,
    'color': '#FB7299',
    'paths': [
      {'pathData': 'M1 1h14v14H1z', 'fillColor': '#FB7299'},
    ],
  },
});

final _songs = (
  source: _manifest(
    'songs',
    'SG',
    sorts: ['relevance', 'viewCount'],
    parts: true,
  ),
);
final _busy = (source: _manifest('busy', 'BS'));
final _songsManifest = PluginManifest.parse(_songs.source);
final _busyManifest = PluginManifest.parse(_busy.source);

Track _track(
  String id, {
  String title = 'T',
  int? playCount,
  String? url,
  Duration? duration,
  int? partCount,
}) => Track(
  ref: TrackRef(pluginId: 'songs', trackId: id),
  title: title == 'T' ? 'T$id' : title,
  author: '鹿野青',
  playCount: playCount,
  url: url,
  duration: duration,
  partCount: partCount,
);

/// 一支三個分 P 的影片：搜尋結果是它（曲目 id 是第一個分 P 的），
/// [_parts] 是列出來的分 P。
final _video = _track(
  'v',
  title: '深夜電台合集',
  partCount: 3,
  duration: const Duration(hours: 1, minutes: 12, seconds: 40),
);
final _parts = [
  _track(
    'v',
    title: '深夜電台 Vol.1',
    duration: const Duration(minutes: 24, seconds: 10),
  ),
  _track(
    'v?p=2',
    title: '深夜電台 Vol.2',
    duration: const Duration(minutes: 23, seconds: 52),
  ),
  _track(
    'v?p=3',
    title: '深夜電台 Vol.3',
    duration: const Duration(minutes: 24, seconds: 38),
  ),
];

/// 搜「夜」的結果：一首普通的、一支多 P 影片。
SearchState _partsResults() => SearchState(
  query: '夜',
  sources: [
    SourceResults(
      manifest: _songsManifest,
      isEnd: true,
      pages: [
        [_track('1', title: '夜行列車'), _video],
      ],
    ),
  ],
);

/// 搜「夜」的結果：第一首有播放數與網址，第二首都沒有。
SearchState _results({SourceResults? busy}) => SearchState(
  query: '夜',
  sources: [
    SourceResults(
      manifest: _songsManifest,
      isEnd: true,
      pages: [
        [
          _track(
            '1',
            title: '夜行列車',
            playCount: 84321,
            url: 'https://example.com/1',
            duration: const Duration(minutes: 4, seconds: 5),
          ),
          _track('2', title: '晴天'),
        ],
      ],
    ),
    ?busy,
  ],
);

/// 固定的搜尋狀態，記下畫面叫了什麼。
class _FakeSearch extends Search {
  _FakeSearch(this._initial);

  final SearchState? _initial;
  final calls = <String>[];

  /// 載入下一頁另外記：畫面填不滿時會自己叫。
  int loadMoreCalls = 0;

  void show(SearchState value) => state = value;

  @override
  SearchState? build() => _initial;

  @override
  Future<void> search(String query) async {
    calls.add('search $query');
    state = SearchState(query: query, sources: _initial?.sources ?? const []);
  }

  @override
  Future<void> sortBy(SearchSort sort) async {
    calls.add('sort ${sort.name}');
    state = SearchState(
      query: state!.query,
      sort: sort,
      sources: state!.sources,
    );
  }

  @override
  void loadMore({String? only}) => loadMoreCalls++;

  @override
  void retry(String pluginId) => calls.add('retry $pluginId');

  void set(SearchState next) => state = next;
}

class _FakePlayback extends Playback {
  @override
  PlaybackState? build() => null;

  void show(PlaybackState value) => state = value;

  @override
  void preloadNext(Track? track) {}
}

class _FakeQueue extends QueueController {
  final calls = <String>[];

  @override
  Queue build() => Queue.empty;

  String _ids(List<Track> tracks) => tracks.map((t) => t.ref.trackId).join(',');

  @override
  Future<void> playTemporarily(Track track) async =>
      calls.add('playTemporarily ${track.ref.trackId}');

  @override
  Future<void> playGroupTemporarily(List<Track> group, {int start = 0}) async =>
      calls.add('playGroup ${_ids(group)}');

  @override
  Future<void> playNext(List<Track> tracks) async =>
      calls.add('playNext ${_ids(tracks)}');

  @override
  Future<void> add(List<Track> tracks) async =>
      calls.add('add ${_ids(tracks)}');
}

class _FakeLinks extends WebLinks {
  final opened = <Uri>[];

  @override
  Future<bool> open(Uri url) async {
    opened.add(url);
    return true;
  }
}
