import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/app/database_upkeep.dart';
import 'package:fmp/app/i18n/language.dart';
import 'package:fmp/app/i18n/plural_rules.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/platform/phone_sized_window.dart';
import 'package:fmp/platform/traffic_lights.dart';
import 'package:fmp/playback/media_controls.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/ui/now_playing/playback_shortcuts.dart';
import 'package:fmp/ui/queue/queue_menu_bar.dart';
import 'package:go_router/go_router.dart';

/// Riverpod 3 預設會自動重試失敗的 provider（10 次、約 38 秒），連
/// `UnmountedRefException` 也會重試（brief 事實 K5），所以全域關掉。
Duration? noRetry(int retryCount, Object error) => null;

/// App 的根：`main` 直接 `runApp` 它，測試也從這裡起。[overrides] 放
/// 啟動時才備好的東西，例如資料庫。
Widget buildRoot({List<Override> overrides = const []}) {
  configurePluralRules();
  return ProviderScope(
    retry: noRetry,
    overrides: overrides,
    child: ExitGuard(
      child: Consumer(
        builder: (context, ref, child) => InterfaceScale(
          fixed: ref.watch(interfaceSizeProvider).fixed,
          child: child!,
        ),
        child: TrafficLights(child: TranslationProvider(child: const FmpApp())),
      ),
    ),
  );
}

class FmpApp extends ConsumerStatefulWidget {
  const FmpApp({super.key});

  @override
  ConsumerState<FmpApp> createState() => _FmpAppState();
}

class _FmpAppState extends ConsumerState<FmpApp> with WidgetsBindingObserver {
  final GoRouter _router = buildRouter();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  /// 語言跟隨系統時，系統換語言就跟著換。
  @override
  void didChangeLocales(List<Locale>? locales) {
    if (ref.read(languageProvider) == null) applyLanguage(null);
  }

  @override
  Widget build(BuildContext context) {
    // App 開著就讓系統媒體控制接著播放（沒有媒體控制時是 null）。
    ref.watch(mediaControlsBindingProvider);
    // 不在首頁時，隨心聽也要接著補歌。
    ref.listen(mixProvider, (_, _) {});
    ref.watch(databaseUpkeepScheduleProvider);
    final density = Density.ofWindow(MediaQuery.sizeOf(context).width);
    return MaterialApp.router(
      routerConfig: _router,
      // 設定「外觀 › 主題」；換的時候顏色照明暗翻轉 out 280
      // 過去（`docs/design/DESIGN.md`〈動態〉）。
      themeMode: ref.watch(themeModeProvider),
      themeAnimationDuration: FmpMotion.mid,
      themeAnimationCurve: FmpMotion.outCurve,
      theme: buildTheme(brightness: Brightness.light, density: density),
      darkTheme: buildTheme(brightness: Brightness.dark, density: density),
      onGenerateTitle: (context) => context.t.app.name,
      locale: TranslationProvider.of(context).flutterLocale,
      supportedLocales: AppLocaleUtils.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => PlaybackShortcuts(
        navigatorKey: _router.routerDelegate.navigatorKey,
        child: QueueMenuBar(child: PhoneSizedWindow(child: child!)),
      ),
    );
  }
}
