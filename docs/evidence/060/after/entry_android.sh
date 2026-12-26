#!/bin/bash
# 用法：entry_android.sh <flutter test 的輸出檔>；看到 KEY <鍵> 就送那個媒體鍵。
for key in pause play next previous; do
  for i in $(seq 400); do grep -q "KEY $key" "$1" 2>/dev/null && break; sleep 0.5; done
  sleep 1; adb shell cmd media_session dispatch "$key"
  [ "$key" = play ] && adb shell dumpsys media_session | grep -E "package=com.personal|state=PlaybackState|description=" | head -4
done
