#!/bin/bash
# 正式的一整套：all_rounds.sh <從第幾輪> <幾輪> <秒數上限> <輸出檔>
here=$(cd "$(dirname "$0")" && pwd)
exec python3 -I "$here/run.py" "$3" --first "$1" --rounds "$2" --out "$4" \
  main=base pre076=base pre061=base \
  'lab#A=base,bar=lite,bar=off,bar=none,side=1,side=1+bar=off,charts=4,charts=1,moving=0,pause,panel=0' \
  'lab#B=base,art=1,art=1+bar=off,wide=0,wide=0+bar=off,drive=160,drive=160+bar=off,drive=80,drive=60,drive=60+bar=off,drive=none'
