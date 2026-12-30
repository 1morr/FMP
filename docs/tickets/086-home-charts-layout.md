---
status: todo
phase: 5
feature: 首頁
needs: 063
---
# 首頁不再把每個音源的排行榜疊成一長串

現在：每個音源一張榜，一路往下疊；YouTube 加進來後更長。
做完：首頁先看到自己聽過的，排行榜只佔一塊，音源再多也不變長；網路恢復後榜會自己更新。

## Request
> 當前這個排行榜仍然顯示沒有網絡，是3小時前的，可以怎樣刷新之類的嗎。另外這個首頁要不要重新設計一下，當前這樣這些音源的排行榜都直接放上來真的好看嗎，別的類似的播放器都是怎麼做的？

> Neriplayer是怎麼做的

> 好，照建議，先做樣稿

（2026-12-30。樣稿比兩種：A 是一塊榜加音源切換，B 是一排榜單卡片、點進去看整張。看過再定，定了補 `## Done when`。）

> 這個首頁的話最近播放感覺沒有必要放到最上面？然後一塊榜的話是否能夠像卡片一樣，點擊進去看所有，看所有時能夠看到多少，而且感覺像歌單那樣一行只有一個歌吧，不用並排

（2026-12-30，看過樣稿後。選一塊榜，加上點進去的整張榜；再改一次樣稿給他看。）

## Done when
- 網路恢復，或從別的 App 切回來：舊的榜自己重抓，「沒有網路」那一行消失；那一行旁邊有「重試」。
- 首頁最上面是排行榜一塊，標題旁切換 B 站、YouTube、網易雲，記住上次選的；可以整張播放。「最近播放」在它下面。
- 點「排行榜」標題進到整張榜，一行一首、像歌單那樣往下捲，看得到 100 首；那一頁可以切換音源、整張播放、重新整理。返回後首頁停在原來的位置。
- 樣子以擁有者看過的第二版樣稿為準。

## Approach
1. 先做兩種可以打開的樣稿給擁有者選。
2. 選定的樣子寫進 `DESIGN.md` 第 11 節再實作。

## References
- [Apple Music](https://support.apple.com/guide/tv/find-music-to-listen-to-or-watch-atvb2840efb2/tvos)：Home 放推薦與最近播放，榜在 New。
- [YouTube Music](https://blog.youtube/news-and-events/introducing-global-charts-youtube-music/)：榜在 Explore。
- [LX Music](https://opendeep.wiki/lyswhut/lx-music-desktop/renderer-app.leaderboard-songlist)：排行榜自成一頁，先選音源。
- [NeriPlayer 的首頁栏目](https://github.com/cwuom/NeriPlayer/pull/689)：一張榜一張卡、點標題看整張、可排序與隱藏。

## Notes
- 現在每張榜只抓 20 首；三個音源一次請求都給得到 100 首（事實 F28、F33、F39），不用多連線。快取跟著存 100 首，首頁只畫前面幾首。
- 一起修 `docs/ISSUES.md` 第 54 條。票 081 的「首頁有三個榜」照這張的樣子做。

## Evidence
