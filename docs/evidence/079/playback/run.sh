#!/bin/bash
# 在背景開試播 App（不搶前景）、等它結束，再用 ffmpeg 看存下的片段是不是靜音。
# 在 app/ 裡、持有裝置鎖時跑。App 自己 200 秒會結束；這裡 230 秒後強制關掉。
app="build/macos/Build/Products/Debug/FMP Dev.app"
log="$PWD/build/079-out.txt"; rm -f -- "$log"
if pgrep -x 'FMP Dev' >/dev/null; then echo 'another FMP Dev is open'; exit 2; fi
open -g -n --stdout "$log" --stderr "$log.err" "$PWD/$app" || exit 1
pid=
for i in $(seq 115); do
  sleep 2
  [ -z "$pid" ] && pid=$(sed -n 's/.*pid \([0-9]*\)$/\1/p' "$log" | head -1)
  # 系統的音訊服務替正在出聲的行程持有一個 assertion；只印行程與狀態，不印裝置。
  if [ -n "$pid" ] && [ $((i % 10)) = 5 ]; then
    pmset -g assertions | grep -A3 'coreaudiod' | grep -q "Created for PID: $pid" && s=yes || s=no
    echo "t+$((i * 2))s audio output active for this app: $s"
  fi
  grep -qE 'ALL DONE|FAILED' "$log" && break
  [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null && break
done
sleep 1
[ -n "$pid" ] && kill "$pid" 2>/dev/null
sed -E 's#/[^ ]*/(fmp-079-)#<暫存目錄>/\1#; s/pid [0-9]+/pid/' "$log"
sed -nE 's/.*SAVED (.*)/\1/p' "$log" | while read -r f; do
  ffmpeg -hide_banner -nostdin -i "$f" -af volumedetect -f null - 2>&1 |
    awk -v n="$(basename "$f")" '/Audio:/&&!a{sub(/.*Audio: /,"");a=$0} /mean_volume/{m=$5} /max_volume/{x=$5} END{print n": "a" | mean "m" dB, max "x" dB"}'
  rm -- "$f"
done
grep -q 'ALL DONE' "$log"
