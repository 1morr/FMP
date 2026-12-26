# 046 密鑰掃描：證據

除「登入憑證」一節外驗在 `7a579588`（2026-12-26），macOS，gitleaks 8.30.1。假 token 只放在 `<暫存目錄>` 的 clone，沒進這條分支的歷史。
下面的 token 是執行時接出來的假值 `ghp_***`，輸出裡的值由 `--redact` 遮掉（終端色碼已去掉）。

## pre-commit（真的 `git commit`）

```text
### staged fake token in lib/main.dart
Finding:     const t = 'REDACTED';
Secret:      REDACTED
RuleID:      github-pat
Entropy:     5.221928
File:        lib/main.dart
Line:        394
Fingerprint: lib/main.dart:github-pat:394

10:53PM WRN leaks found: 1
pre-commit: gitleaks 沒過（上面列了檔案、行號、規則）。真的密鑰：拿掉它；誤報：在 .gitleaks.toml 加一條最小的排除
commit exit=1
HEAD=7a579588
### token removed
commit exit=0
HEAD=chore: harmless
### gitleaks not on PATH
pre-commit: 找不到 gitleaks。安裝：brew install gitleaks（其他平台：https://github.com/gitleaks/gitleaks/releases）
commit exit=1
```

第一筆 `HEAD=7a579588` 表示 commit 沒有產生。

「只改舊版的 commit 也掃」就是上面這幾筆（改的是 `lib/main.dart`）。`git commit <路徑>`、`-a` 與公開的
`w_rid`、`***` 不被擋，在 `app/test/tool/pre_commit_hook_test.dart`。

### 多花的時間

staged 約 10 KB 時，`gitleaks git --pre-commit --staged …` 跑 5 次：24、26、23、24、24 ms。

## 完整閘門的 `secret scan (gitleaks)`

`dart run tool/check.dart --skip-windows`，quick 之後的第一步；看到 `==> build macos` 就停掉整個行程群組。

### 紅：工作樹多一個未追蹤的 `lib/zz_fake.dart`（假 token）

```text
==> secret scan (gitleaks)
Finding:     const t = 'REDACTED';
Secret:      REDACTED
RuleID:      github-pat
Entropy:     5.221928
File:        lib/zz_fake.dart
Line:        1
Fingerprint: lib/zz_fake.dart:github-pat:1

10:54PM INF scanned ~15273788 bytes (15.27 MB) in 1.81s
10:54PM WRN leaks found: 1

==> build macos
```

### 綠：拿掉它

```text
==> secret scan (gitleaks)
10:56PM INF scanned ~15273734 bytes (15.27 MB) in 1.73s
10:56PM INF no leaks found

==> build macos
```

### PATH 拿掉 `/opt/homebrew/*`（找不到 gitleaks）

```text
==> secret scan (gitleaks)
gitleaks not found. Install it with `brew install gitleaks` (other platforms: https://github.com/gitleaks/gitleaks/releases).

==> build macos
```

## 還沒 push 的提交

`origin/main`（`9d959f47`）之後到 `7a579588` 共 91 個提交（含 10 個合併）。**沒有任何命中。**

逐個掃：`gitleaks git --redact --no-banner --log-opts="--no-walk --diff-merges=separate <commit>" .`。
`--diff-merges=separate` 讓合併 commit 的差異也掃到（`git log -p` 預設不列）。一次掃整段得到同樣結果：

```text
10:57PM INF 91 commits scanned.
10:57PM INF scanned ~2358375 bytes (2.36 MB) in 166ms
10:57PM INF no leaks found
```

commit 訊息另外掃（`git log --format=%B origin/main..main | gitleaks stdin --redact`）：no leaks found。

下面是逐個的結果；前 89 個是開工時的 `origin/main..main`，用預設規則掃（當時還沒有 `.gitleaks.toml`，所以排除沒有參與）。

```text
a95cf619 exit=0 no leaks found
0ef4dd77 exit=0 no leaks found
4d1a96cf exit=0 no leaks found
923aa3c7 exit=0 no leaks found
f7592eb6 exit=0 no leaks found
e10868f5 exit=0 no leaks found
212a75cd exit=0 no leaks found
4a5071aa exit=0 no leaks found
6652e73d exit=0 no leaks found
9fa3facd exit=0 no leaks found
06829b9e exit=0 no leaks found
12b93a2b exit=0 no leaks found
cbccc3c0 exit=0 no leaks found
aa58a669 exit=0 no leaks found
5530a794 exit=0 no leaks found
e05aaf90 exit=0 no leaks found
b2943c71 exit=0 no leaks found
6d8b534a exit=0 no leaks found
cef6731d exit=0 no leaks found
8102074b exit=0 no leaks found
c0a85af7 exit=0 no leaks found
83cfdd69 exit=0 no leaks found
6756aa32 exit=0 no leaks found
ef260495 exit=0 no leaks found
c0d11f41 exit=0 no leaks found
735b1f3c exit=0 no leaks found
d2da937d exit=0 no leaks found
66a13a60 exit=0 no leaks found
7688c992 exit=0 no leaks found
704271d3 exit=0 no leaks found
9f1a6e79 exit=0 no leaks found
4e448d3e exit=0 no leaks found
cd4704c3 exit=0 no leaks found
74e72fe3 exit=0 no leaks found
cb69876f exit=0 no leaks found
6d90a488 exit=0 no leaks found
41c78476 exit=0 no leaks found
4005c7cc exit=0 no leaks found
e6d0eff3 exit=0 no leaks found
2d1bad0e exit=0 no leaks found
90d1ea0d exit=0 no leaks found
93aff067 exit=0 no leaks found
85ed8111 exit=0 no leaks found
c0b3fd21 exit=0 no leaks found
8c4c83f9 exit=0 no leaks found
3afc415c exit=0 no leaks found
06076596 exit=0 no leaks found
9954ae8d exit=0 no leaks found
85bcb743 exit=0 no leaks found
7359f755 exit=0 no leaks found
748baf68 exit=0 no leaks found
51da9bcf exit=0 no leaks found
2a7a0ce9 exit=0 no leaks found
b9d85d06 exit=0 no leaks found
70b3a7aa exit=0 no leaks found
e07f4ab4 exit=0 no leaks found
8c8b637c exit=0 no leaks found
d624a651 exit=0 no leaks found
0c880e43 exit=0 no leaks found
b8aed0c9 exit=0 no leaks found
0eb6e399 exit=0 no leaks found
0774ceee exit=0 no leaks found
c2ccb63b exit=0 no leaks found
eaf19dfe exit=0 no leaks found
b019c53d exit=0 no leaks found
aba29b64 exit=0 no leaks found
e0da39dd exit=0 no leaks found
e5987b26 exit=0 no leaks found
9c8d748f exit=0 no leaks found
14a7acca exit=0 no leaks found
14cc9e1b exit=0 no leaks found
0efbab4e exit=0 no leaks found
57fa6e12 exit=0 no leaks found
9d024777 exit=0 no leaks found
3b02e2f4 exit=0 no leaks found
b387f92f exit=0 no leaks found
720f1d66 exit=0 no leaks found
ae5617f4 exit=0 no leaks found
daf32124 exit=0 no leaks found
eb62a313 exit=0 no leaks found
7ebf8e1a exit=0 no leaks found
bd35942b exit=0 no leaks found
c65cc4b9 exit=0 no leaks found
6d1ba6f9 exit=0 no leaks found
2c031dc0 exit=0 no leaks found
8781fed1 exit=0 no leaks found
431af361 exit=0 no leaks found
c37a632f exit=0 no leaks found
9808309e exit=0 no leaks found
e6da725d exit=0 
7a579588 exit=0 
```

## 排除掉的命中

預設規則掃工作樹時的命中全在凍結的舊版，都不是擁有者的密鑰；`.gitleaks.toml` 逐條以「規則＋路徑＋值的樣式」排除。

| 檔案:行 | 規則 | 是什麼 |
| --- | --- | --- |
| `lib/core/utils/innertube_utils.dart:14` | `gcp-api-key`、`generic-api-key` | YouTube 網頁端公開的 InnerTube key（原始碼註解） |
| `lib/core/utils/netease_crypto.dart:23` | `generic-api-key` | 網易 weapi 協定的固定 AES 預設密鑰 |
| `test/core/logger/redaction_test.dart:18,19` | `generic-api-key` | log 遮蔽測試的假值 |

`docs/`、插件 fixture 的影片 id、`w_rid`、`***` 在預設規則下沒有命中，沒有為它們加排除。

## 三個音源的登入憑證（審查後補的驗收項）

驗在 `f63d339f`。

**更正**：上一版（`e8355088`）寫「同一行多個憑證時輸出不帶出任何值」是錯的。`--verbose` 的 `Finding:` 行只遮當筆命中的值，
前後文裡的其他憑證會露出片段；當時的測試只比整串完整值，所以沒抓到。另外多段的 `ya29.` 與未編碼的 `SESSDATA` 只吃到前半段。
現在 hook 與閘門都不用 `--verbose`，輸出格式是 `.gitleaks-report.tmpl`，只有規則、檔案、行號；
測試改成斷言輸出不含任何憑證的連續 6 字元片段。本檔上面幾節的輸出是舊格式（`7a579588`），裡面只有一筆命中、值已遮掉。

改完前新測試是紅的；改完 `secret_scan_gate_test.dart` 與 `pre_commit_hook_test.dart` 共 121 個全過。

暫存 clone 裡把假值寫進 `lib/`，真的 `git commit`（值在執行時接出來）。同一個值會出現兩行，是 gitleaks 另外把 `%2C` 解碼後又命中一次：

```text
1 同一行多個（JSON）: exit=1 片段外洩=無 | netease-csrf lib/zz_t.txt:1; bilibili-bili-jct lib/zz_t.txt:1; bilibili-upsig lib/zz_t.txt:1
1 同一行多個（Cookie 標頭）: exit=1 片段外洩=無 | bilibili-sessdata lib/zz_t.txt:1; bilibili-bili-jct lib/zz_t.txt:1; netease-csrf lib/zz_t.txt:1; bilibili-sessdata lib/zz_t.txt:1
2 多段 ya29.: exit=1 片段外洩=無 | google-access-token lib/zz_t.txt:1
2 ya29.c.: exit=1 片段外洩=無 | google-access-token lib/zz_t.txt:1
2 未編碼 SESSDATA: exit=1 片段外洩=無 | bilibili-sessdata lib/zz_t.txt:1
3 TypeScript 型別: exit=1 片段外洩=無 | bilibili-bili-jct lib/zz_t.txt:1
3 後綴名稱: exit=1 片段外洩=無 | netease-music-u lib/zz_t.txt:1
3 csrf_token: exit=1 片段外洩=無 | netease-csrf lib/zz_t.txt:1
3 __csrf_token: exit=1 片段外洩=無 | netease-csrf lib/zz_t.txt:1
3 Dart 三引號: exit=1 片段外洩=無 | bilibili-sessdata lib/zz_t.txt:1; bilibili-sessdata lib/zz_t.txt:1
3 Dart 多行: exit=1 片段外洩=無 | netease-music-u lib/zz_t.txt:1
3 cookies.txt（Tab）: exit=1 片段外洩=無 | bilibili-sessdata lib/zz_t.txt:1; bilibili-sessdata lib/zz_t.txt:1
放行：短假值、***、w_rid: exit=0 片段外洩=無
--- 一次完整輸出（git commit 的 stdout 加 stderr，終端色碼去掉）
11:28PM WRN leaks found: 3

bilibili-bili-jct lib/zz_t.txt:1
bilibili-sessdata lib/zz_t.txt:1
bilibili-sessdata lib/zz_t.txt:1
pre-commit: gitleaks 沒過（上面列了檔案、行號、規則）。真的密鑰：拿掉它；誤報：在 .gitleaks.toml 加一條最小的排除

--- linked worktree，從子目錄 git commit -a: exit=1
11:28PM WRN leaks found: 1

bilibili-bili-jct lib/main.dart:394
pre-commit: gitleaks 沒過（上面列了檔案、行號、規則）。真的密鑰：拿掉它；誤報：在 .gitleaks.toml 加一條最小的排除
```

樣板檔不見時 commit 也被擋（gitleaks 回 `Invalid report template`，不會放行）。staged 改動的掃描 5 次：29、29、28、26、28 ms。

已知抓不到（票的範圍外）：`name` 與 `value` 不相鄰或順序顛倒的 cookie 匯出、位置參數建構子、把值拆成兩段的字串。

門檻依據的真值格式（2026-12-26 網路查證，沒有拿真帳號的值比對）：

- `SESSDATA` 是「8 位 hex、10 位過期時間戳、token」以 `%2C` 或逗號相接：<https://chengjilai.github.io/posts/2026-05-10-self-dating-tokens.html>。
- `MUSIC_U`、`__csrf` 是長串 hex：<https://github.com/exqlnet/ncm-cloud-copy>（範例是截斷的）。
- `bili_jct`、`__csrf`、`upsig` 32 位、`MUSIC_U` 至少 64 字元是照經驗值定的，上面兩個來源沒有寫長度。

repo 裡現有的假值最長 16 字元（`existing-music-u`、`bilibili-session`），`upsig` 的最長 10 字元。

`f63d339f` 上用新規則重掃工作樹、`origin/main..HEAD` 與 commit 訊息：

```text
# 工作樹
11:28PM INF scanned ~15294472 bytes (15.29 MB) in 1.43s
11:28PM INF no leaks found

# origin/main..f63d339f
11:28PM INF 99 commits scanned.
11:28PM INF scanned ~2386047 bytes (2.39 MB) in 226ms
11:28PM INF no leaks found

# commit 訊息
11:28PM INF scanned ~10722 bytes (10.72 KB) in 14.4ms
11:28PM INF no leaks found
```

二進位檔：git 判定為二進位的檔（內容含 NUL），`gitleaks git --pre-commit --staged` 回 no leaks found；
`gitleaks dir` 掃得到認不出類型的（`.dat`、沒有副檔名），跳過 `.png`、`.bin`（預設的路徑排除）與 SQLite（`-l debug` 看得到 `skipping binary file`），zip 也沒掃到。

## 快速閘門與沒跑的部分

`7a579588` 與它前一個 commit、以及 `e8355088`、`f63d339f` 都經 pre-commit 跑完快速閘門，全部 `ok`。完整閘門只在 `7a579588` 跑到密鑰掃描；
四平台的建置、原生測試、integration_test、插件打包檢查沒跑（這張票不改 App 的程式）。
