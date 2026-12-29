import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/common/track_list.dart';

/// 首頁的一列。同一首歌可以同時在最近播放與榜上，所以連著哪一段一起認：
/// `chart` 是榜的音源（插件 id），最近播放是 null。
typedef HomeRow = ({String? chart, TrackRef track});

/// 整個首頁是一張清單：選取、焦點與按鍵跨段共用。
typedef HomeList = TrackListController<HomeRow>;
