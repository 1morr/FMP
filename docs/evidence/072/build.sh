#!/bin/bash
# 取出一個版本並建 macOS profile 版，放到 <repo>/build/072/apps/<名字>.app。
#   build.sh <名字> <commit> [patch] [入口]
# 所有版本共用一個工作目錄，原生的部分只編一次；一次只能跑一個。
set -euo pipefail
name=$1 rev=$2 patch=${3:-} entry=${4:-tool/perf/lab_main.dart}
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../../.." && pwd)
work=$repo/build/072; src=$work/src; tree=$work/tree
free=$(memory_pressure -Q | grep -oE '[0-9]+%' | tr -d %)
[ "$free" -ge 25 ] || { echo "only $free% memory free, wait"; exit 3; }
mkdir -p "$tree" "$src" "$work/apps"
git -C "$repo" archive "$rev" app | tar -x -C "$tree"
rsync -a --checksum --delete --exclude /build --exclude /.dart_tool --exclude '*.g.dart' \
  --exclude /macos/Pods --exclude /macos/Flutter/ephemeral "$tree/app/" "$src/"
rm -rf "$repo/build/072/tree"
# 量測的入口一律用現在的版本：舊版本沒有。
mkdir -p "$src/tool/perf" "$src/test/support"
cp "$repo"/app/tool/perf/*.dart "$src/tool/perf/"
cp "$repo/app/test/support/scratch_data.dart" "$src/test/support/"
[ ! -f "$here/lab_main.dart" ] || cp "$here/lab_main.dart" "$src/tool/perf/lab_main.dart"
[ ! -f "$here/lab_flags.dart" ] || cp "$here/lab_flags.dart" "$src/lib/lab_flags.dart"
[ -z "$patch" ] || patch -d "$src" -p2 < "$here/$patch"
cd "$src"
flutter pub get >/dev/null
dart run build_runner build | tail -1
dart run slang | tail -1
flutter build macos --profile -t "$entry" --dart-define=FMP_SCRATCH_DATA=fmp-perf
rm -rf "$repo/build/072/apps/$name.app"
cp -cR "build/macos/Build/Products/Profile/FMP Dev.app" "$work/apps/$name.app"
echo "$name $rev ${patch:-unpatched}" >> "$work/apps/versions.txt"
du -sh "$work"
