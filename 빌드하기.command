#!/bin/zsh
# 더블클릭하면 테스트와 빌드를 실행하고 결과를 build.log에 남깁니다.
cd "$(dirname "$0")"
(
set -e
echo "START $(date)"
xcrun swiftc --version
W=.build; mkdir -p $W
echo "== TEST"
xcrun swiftc -swift-version 5 Sources/WindowsPointer.swift Sources/Geometry.swift Sources/GameCursorArea.swift Sources/SessionAvailability.swift Sources/Shortcut.swift Tests/Reference.swift Tests/main.swift -framework AppKit -framework Carbon -module-cache-path $W/cache -o $W/tests
$W/tests
echo "== BUILD"
APP=MouseWinCurve.app
mkdir -p $W/$APP/Contents/MacOS $W/$APP/Contents/Resources
xcrun swiftc -swift-version 5 -O -target arm64-apple-macosx13.0 -import-objc-header Sources/Bridge.h Sources/*.swift -framework AppKit -framework SwiftUI -framework IOKit -framework ApplicationServices -framework ServiceManagement -framework Carbon -module-cache-path $W/cache -o $W/$APP/Contents/MacOS/MouseWinCurve
cp Info.plist $W/$APP/Contents/
cp Assets/AppIcon.icns Assets/MenuIcon.png $W/$APP/Contents/Resources/
codesign --force --sign - $W/$APP
codesign --verify --strict $W/$APP
ditto $W/$APP $APP
touch $APP
echo "BUILD OK"
) > build.log 2>&1
R=$?
cat build.log
[ $R -eq 0 ] && grep -q "BUILD OK" build.log && echo "\n완료: 이 폴더의 MouseWinCurve.app을 실행하세요." || echo "\n빌드 실패: build.log를 확인하세요."
