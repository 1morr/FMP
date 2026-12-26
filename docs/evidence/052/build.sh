#!/bin/bash
# 在 app/ 裡跑：build.sh macos | ios。用自己的名字與 bundle id 建 debug 版，建完還原設定。
set -u
M=macos/Runner/Configs/AppInfo.xcconfig
I=ios/Runner.xcodeproj/project.pbxproj
trap 'git checkout -q -- "$M" "$I"' EXIT
sed -i '' -e 's/^PRODUCT_NAME = .*/PRODUCT_NAME = FMP T052/' \
  -e 's/^PRODUCT_BUNDLE_IDENTIFIER = .*/PRODUCT_BUNDLE_IDENTIFIER = com.personal.fmp.t052/' "$M"
sed -i '' -e 's/com\.personal\.fmp\.dev/com.personal.fmp.t052/' "$I"
case "$1" in
  macos) flutter build macos --debug -t ../docs/evidence/052/lab.dart ;;
  ios) flutter build ios --simulator --debug -t ../docs/evidence/052/lab.dart ;;
esac
