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

> 成熟的官方播放器和第三方播放器是怎麼做的首頁，我可能會想要像他們那樣，而不是像不成熟的半成品

（2026-12-30。第二版樣稿改成照成熟播放器的結構重做，見 Notes〈成熟的首頁〉。範圍會變大，看過樣稿、定了再重寫 `## Done when` 與拆票。）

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

### 成熟的首頁（2026-12-30 看過 SPlayer、YesPlayMusic、NeriPlayer 桌面版、AlgerMusicPlayer、Spotube 的截圖，與 Spotify、Apple Music、網易雲改版的文章）

- 共同的樣子：第一排一到兩張大卡，按一下就一直播（每日推薦、私人漫遊）；第二排是歌單的大封面；歌曲清單再往下；榜不在第一屏，或只是一張卡。
- FMP 缺的不是排版，是內容：沒有一鍵就播的東西，也沒有歌單可以逛。
- 不登入拿得到的（2026-12-30 各匿名問一次）：網易雲 `POST /api/personalized/playlist` 回 12 張推薦歌單（有封面、播放數、幾首），`/api/toplist` 有 66 張榜；YouTube Music `FEmusic_home` 有一排 6 張歌單、一排 20 首歌。B 站沒有問，當天在限流。
- 要多做的：插件多一個「推薦歌單」與「讀公開歌單」的能力、公開歌單的頁面（和票 064 的歌單頁共用）、從播放紀錄湊「隨心聽」。

## Evidence
