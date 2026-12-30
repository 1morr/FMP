---
status: todo
phase: 5
feature: 首頁
needs: 063
---
# 首頁不再把每個音源的排行榜疊成一長串

現在：每個音源一張榜，一路往下疊；YouTube 加進來後更長。
做完：打開首頁按一下就有歌聽，也有歌單可以逛；排行榜只佔一排，音源再多也不變長；網路恢復後榜會自己更新。

## Request
> 當前這個排行榜仍然顯示沒有網絡，是3小時前的，可以怎樣刷新之類的嗎。另外這個首頁要不要重新設計一下，當前這樣這些音源的排行榜都直接放上來真的好看嗎，別的類似的播放器都是怎麼做的？

> Neriplayer是怎麼做的

> 好，照建議，先做樣稿

（2026-12-30。樣稿比兩種：A 是一塊榜加音源切換，B 是一排榜單卡片、點進去看整張。看過再定，定了補 `> 好，都照建議

（2026-12-30，看過第二版樣稿後：首頁照這個方向，「隨心聽」的名字固定不變。見決定 0170。）

## Done when
（其他幾頁的樣稿看過之後拆票，那時每一條分到各自的票。）
- 首頁由上到下是「隨心聽」「今日熱門」兩張大卡、推薦歌單、排行榜、我的歌單、最近播放；沒有內容的那一段不出現。
- 按「隨心聽」或「今日熱門」，馬上開始播，播完一首接下一首。沒聽過歌時「隨心聽」也能播，名字一樣。
- 點一張推薦歌單，進到歌單頁，看得到裡面的歌，可以播放全部、隨機播放。
- 點一張榜，進到整張榜：一行一首、看得到 100 首，可以換榜、播放全部、重新整理，寫著多久前更新。返回後首頁停在原來的位置。
- 網路恢復，或從別的 App 切回來：舊的榜自己重抓，「沒有網路」那一行消失；那一行旁邊有「重試」。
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
