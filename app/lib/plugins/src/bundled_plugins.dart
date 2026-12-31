import 'package:flutter/services.dart';
import 'package:fmp/plugins/src/plugin_host.dart';

/// 隨 App 打包的插件：資產裡每個 `plugins/<id>/manifest.json` 配同目錄的
/// `dist/plugin.js`（`pubspec.yaml` 的 `assets` 列出，`test/plugins/
/// plugin_assets_test.dart` 守著每個插件目錄都有列）。照 [_order] 排，全 App 的
/// 音源順序都來自這裡；沒列到的在後面，依 id。
Future<List<PluginBundle>> loadBundledPlugins(AssetBundle assets) async {
  final manifest = await AssetManifest.loadFromAssetBundle(assets);
  int placeOf(String path) {
    final at = _order.indexOf(path.split('/')[1]);
    return at < 0 ? _order.length : at;
  }

  final manifests = manifest.listAssets().where(_manifestPath.hasMatch).toList()
    ..sort((a, b) {
      final place = placeOf(a).compareTo(placeOf(b));
      return place == 0 ? a.compareTo(b) : place;
    });
  return [
    for (final path in manifests)
      PluginBundle(
        manifest: await assets.loadString(path),
        code: await assets.loadString(
          path.replaceFirst(_manifestFile, 'dist/plugin.js'),
        ),
      ),
  ];
}

/// 音源在畫面上的順序。
const _order = ['bilibili', 'youtube', 'netease'];

final _manifestPath = RegExp(r'^plugins/[a-z0-9_-]+/manifest\.json$');
final _manifestFile = RegExp(r'manifest\.json$');
