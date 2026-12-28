#!/bin/sh
# GitHub の Mac で、アプリを組み立てて画面を撮る
set -e
xcodebuild -project MichiNavi.xcodeproj -target MichiNavi -configuration Debug -sdk iphonesimulator ONLY_ACTIVE_ARCH=YES build -quiet
ID=$(xcrun simctl list devices available | grep -E "iPhone 1[67] Pro \(" | tail -1 | grep -oE "[0-9A-F-]{36}")
xcrun simctl boot $ID; xcrun simctl bootstatus $ID >/dev/null
xcrun simctl install $ID build/Debug-iphonesimulator/MichiNavi.app
B=com.katsu.michinavi
xcrun simctl privacy $ID grant location $B
xcrun simctl location $ID set 35.2510,136.8130
mkdir -p shots
run() { xcrun simctl launch --terminate-running-process $ID $B -AppleLanguages "(ja)" -AppleLocale ja_JP; }
shot() { xcrun simctl io $ID screenshot shots/$1.png; }
run; sleep 14; shot 1-home
SIMCTL_CHILD_DEMO_AT=34.9835,137.1695,280 run; sleep 13; shot 2-chiban
SIMCTL_CHILD_DEMO_SET=1 run; sleep 5; shot 3-settings
SIMCTL_CHILD_DEMO_TO=35.1709,136.8815 SIMCTL_CHILD_DEMO_GO=1 run; sleep 10; shot 4-place; sleep 7; shot 5-choose
sleep 6
xcrun simctl location $ID start --speed=14 --interval=1 35.25088,136.81300 35.25090,136.81343 35.24964,136.81338 35.24970,136.82158 35.25117,136.82627 35.24869,136.82762
sleep 14; shot 6-guide
# 別のアプリに切り替えて、裏でも案内が続くか
xcrun simctl launch $ID com.apple.Preferences; sleep 55; shot 7-other-app
cp "$(xcrun simctl get_app_container $ID $B data)/Documents/said.txt" shots/said.txt || echo "声の記録なし"
xcrun simctl openurl $ID "https://map.yahoo.co.jp/place?lat=34.983500&lon=137.169500&zoom=19"; sleep 15; shot 8-yahoo
sleep 1; xcrun simctl launch $ID $B; sleep 4; shot 9-back
SIMCTL_CHILD_DEMO_HIST=1 run; sleep 9; shot 10-history
SIMCTL_CHILD_DEMO_METER=1 run; sleep 6; shot 11-meter
ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "落ちた記録なし"
