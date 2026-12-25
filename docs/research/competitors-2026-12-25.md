# 同類播放器盤點（2026-12-25，寫完凍結）

目的：決定 FMP 要不要繼續、定位放哪裡。功能取自各項目 2026-12-25 的 README，沒有安裝試用；星數是同一天 GitHub 的數字。

| 產品 | 星數 | 授權 | 平台 | 主要功能 |
| --- | --- | --- | --- | --- |
| [NeriPlayer](https://github.com/cwuom/NeriPlayer)、[Desktop](https://github.com/cwuom/NeriPlayer-Desktop) | 5198、326 | GPL-3.0 | Android、桌面三平台、iOS 預覽 | 網易雲、B 站、YouTube Music、本地、Navidrome 同一個佇列；逐字歌詞、卡拉 OK、一起聽、GitHub／WebDAV 同步、模組 |
| [BiliMusic](https://github.com/licpp/BiliMusic-Desktop) | 379 | MIT | 桌面、手機、鴻蒙、車機與 TV | B 站；歌單匯入匹配、原生章節與留言時間點匯入章節、逐字歌詞、WebDAV、插件市場 |
| [BBPlayer](https://github.com/bbplayer-app/BBPlayer) | 1553 | MIT | Android | B 站；逐字歌詞、播客續播、共享歌單、下載、聽歌熱力圖 |
| [biu](https://github.com/wood3n/biu) | 2870 | PolyForm NC | 桌面 | B 站；收藏夾、Hi-Res、下載、迷你播放器 |
| [bilimusic](https://github.com/NaivG/bilimusic) | 340 | AGPL-3.0 | Windows、Linux、Android、鴻蒙；Apple 實驗性 | Flutter；B 站；漫遊、區網同步、手錶端 |
| [Bili Music](https://github.com/Jmiao11/bili-music) | 272 | MIT | 桌面 | B 站；遊客取流、AI 推薦、評論、自動歌詞 |
| [TwilightEcho](https://github.com/Px-asen/Twilight_Echo) | 581 | Apache-2.0 | 新版只有 Windows x64 | 本地 HiFi、網易雲；DSD、參量 EQ、AutoMix、電台播客、插件與主題 |
| [GroovyBox](https://github.com/Solsynth/GroovyBox) | 6 | GPL-3.0 | 幾乎全平台 | Flutter；OpenSubsonic、Jellyfin、Apple Music、網易雲；跨來源同一首合併、智慧隨機 |
| [MyGo Music](https://github.com/egoist/mygo-music) | 1793 | AGPL-3.0 | 桌面 | 本地加插件；MCP 讓 coding agent 點歌 |
| [MixMusic](https://github.com/fzn0x/mixmusic) | 542 | GPL-3.0 | 桌面三平台、Android、iOS | YouTube Music 加 Spotify；投放、一起聽、主題、插件 |
| [Folia](https://github.com/chthollyphile/folia-major) | 14933 | AGPL-3.0 | 桌面、Web | 全螢幕歌詞動畫、AI 配色、模組 |
| [Metrolist](https://github.com/MetrolistGroup/Metrolist) | 16649 | GPL-3.0 | Android、iOS、桌面 | YouTube Music；一起聽、投放、聽歌識曲 |
| [MusicFree](https://github.com/maotoumao/MusicFree) | 30425 | AGPL-3.0 | Android、鴻蒙 | 音源全靠插件、失敗自動換源 |

FMP 是 MIT：GPL、AGPL、PolyForm 的項目只能參考做法，不能抄程式碼。

## 沒人做、或沒找到的

用關鍵字搜 NeriPlayer（Android 與 Desktop）、BiliMusic、BBPlayer、bilimusic、Bili Music 六個 repo 的原始碼（淺層 clone，2026-12-25）；沒命中不等於一定沒有。

- B 站直播間：`live.bilibili.com`、`getRoomPlayInfo`、`room_init` 六個都沒命中。FMP 舊版有。
- 臨時播放（佇列之外試聽一首，聽完回原位）：沒找到同樣的。FMP 新舊版都有。
- 長影片拆成一首首歌：BiliMusic 有章節（原生與留言時間點），未確認章節能不能單獨進歌單。
- 同一首歌收著原版、現場、翻唱並切換：GroovyBox 只把不同來源的同一首合併。

## 值得學的

- 先做：逐字歌詞、播不了自動換來源、匯入別家歌單、WebDAV 同步。
- 之後：睡眠定時、響度均衡、聽歌統計、桌面歌詞、MCP 點歌。
- 不做：DSD／HiFi、卡拉 OK、一起聽、插件市場。
