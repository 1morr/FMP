#!/bin/bash
# 用法：background.sh <flutter test 的輸出檔> <模擬器 udid> [背景幾秒]
for i in $(seq 240); do grep -q 'GO BACKGROUND' "$1" 2>/dev/null && break; sleep 0.5; done
xcrun simctl launch "$2" com.apple.Preferences; sleep "${3:-40}"
xcrun simctl launch "$2" com.personal.fmp.dev
