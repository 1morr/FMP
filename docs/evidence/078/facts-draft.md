# 網易雲的事實草稿（票 078）

全部是 2026-12-30 匿名實測，不帶 cookie，一個網路位置，每個端點只打一兩次。編號由合併的人給。

## 改寫既有的

- **F14**：端點照舊，`POST https://interface3.music.163.com/eapi/song/enhance/player/url/v1`，`expi` 是 1200。匿名、`level=exhigh` 的免費歌（139774）給 320 kbps 的 MP3，`freeTrialInfo` 是 null。
- **F15**：會員歌看**曲目詳情或搜尋結果**的 `song.fee`，不能看串流回應：匿名時兩首會員歌（347230、2041026502）的串流回應 `fee` 都是 0，`privilege.fee` 也是 0。`fee` 的意思照公開文件：0 免費或無版權、1 會員、4 要買專輯（有會員也不行）、8 低音質免費 [1]。
- **F16**：匿名拿不到網址時，會員歌、`fee=8`、`fee=0` 的歌都是 `code=404`、`fee=0`、`url=null`；只有 `flag` 不同（4 或 256）。要分辨原因得再查一次曲目詳情。`fee=8` 也拿不到的歌，登入後能不能播這次沒驗，提示寫「要登入」是照 #87。
- **F17**：匿名查的這 5 首都沒有給試聽片段（給整首或什麼都不給），所以 `freeTrialInfo` 有值的回應還是沒看過；`{start, end}` 的形狀是外部來源 [2]。
- **F18**：回的是 `http://`，同一個網址改成 `https://` 也收：`Range: bytes=0-65535` 回 206、`audio/mpeg`，沒有轉址。

## 新的

- 播放網址的簽名在兩處：路徑（時間與雜湊）和參數 `vuutv`；另有參數 `cdntag`（base64，內容是平台與音質）。只遮路徑不夠。
- 搜尋 `POST /api/cloudsearch/pc`（`s`、`type=1`、`limit`、`offset`、`total`）照舊。每首的 `privilege` 都是同一組值（`st=-100`、`pl=0`、`fee=0`），不能拿來判斷播不播得了；`song.fee` 可以。
- 曲目詳情 `POST /api/v3/song/detail`（`c=[{"id":…}]`）照舊，有專輯名稱與 `publishTime`（毫秒；不知道時是 0）。沒有播放數、按讚數與簡介。
- `privilege.toast` 是 true 時，網站寫的是「由于版权保护，您所在的地区暂时无法使用」[1]。沒遇到實例。
- 熱歌榜 `POST /api/v6/playlist/detail`，`id=3778678`：帶 `n=10` 時 `tracks` 就有 10 首的完整資料，不用像舊版再查一次曲目詳情。
- 封面 `picUrl` 有時是 `http`，改 https 也收；`?param=160y160`、`?param=720y720` 給剛好那麼大的 JPEG（約 5 KB、43 KB）。
- `https://music.163.com/song?id=<id>` 直接開得到歌曲頁，不用網站自己的 `/#/song?id=`。

## 沒驗的

- 限流與驗證的長相：沒有遇到。插件照舊版把 460、462、429（內文是負號）當限流。
- 登入後的回應、會員的回應、`fee=4` 的歌。
- 一個網路位置：別的地區給什麼不知道。

## 來源

1. NeteaseCloudMusicApi 文件〈获取歌曲详情〉，<https://github.com/MFC-Creations/NeteaseCloudMusicApi/blob/main/public/docs/home.md>
2. <https://github.com/chaunsin/netease-cloud-music/blob/v0.5.0/api/types/songs.go>
