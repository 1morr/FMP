import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:material_ui/material_ui.dart';

/// 清單、側欄與選單裡一張歌單的小封面；沒有歌時是灰底的音樂庫圖示。
class SmallPlaylistCover extends StatelessWidget {
  const SmallPlaylistCover({
    super.key,
    required this.url,
    required this.size,
    this.radius,
    this.icon = FmpIcons.library,
    this.color,
    this.glyph,
  });

  final String? url;
  final double size;
  final double? radius;

  /// 沒有封面時畫什麼。
  final FmpIcons icon;
  final Color? color;

  /// 圖示多大；沒給照封面的大小。
  final double? glyph;

  @override
  Widget build(BuildContext context) {
    final radius = this.radius ?? context.fmpMetrics.radii.thumbnail;
    if (url != null) return Cover(url: url, size: size, radius: radius);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.fmpColors.fill,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: FmpIcon(
        icon,
        size: glyph ?? size * .55,
        color: color ?? context.fmpColors.label3,
      ),
    );
  }
}
