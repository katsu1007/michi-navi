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
# Intel の Mac は遅いので、待つ時間を倍にする
[ "$(uname -m)" = x86_64 ] && F=2 || F=1
sleep() { command sleep $(($1 * F)); }
# 関数の前に付けた値は sh だと後まで残るので、毎回消す
run() { xcrun simctl launch --terminate-running-process $ID $B -AppleLanguages "(ja)" -AppleLocale ja_JP $X; unset SIMCTL_CHILD_DEMO_SEARCH SIMCTL_CHILD_DEMO_AT SIMCTL_CHILD_DEMO_SET SIMCTL_CHILD_DEMO_TO SIMCTL_CHILD_DEMO_GO SIMCTL_CHILD_DEMO_HIST SIMCTL_CHILD_DEMO_METER SIMCTL_CHILD_DEMO_SAVED SIMCTL_CHILD_DEMO_OWN SIMCTL_CHILD_DEMO_TILE SIMCTL_CHILD_DEMO_WEAK SIMCTL_CHILD_DEMO_TUNNEL; }
shot() { xcrun simctl io $ID screenshot shots/$1.png; }
# 引数に place と付けると、保存した場所と、行き先を確かめる画面だけ撮る
if [ "$1" = place ]; then
  export SIMCTL_CHILD_DEMO_SAVED=1; run
  sleep 8; shot 1-home; sleep 4; shot 2-saved; sleep 9; shot 3-place
  exit 0
fi
# 電波が無い時（自前の地図・検索・道案内）。引数 own はここだけ撮る
own() {
  export SIMCTL_CHILD_DEMO_OWN=1; run; sleep 20; shot o1-home
  export SIMCTL_CHILD_DEMO_OWN=1 SIMCTL_CHILD_DEMO_AT=35.1712,136.8830,1500; run; sleep 11; shot o2-nagoya
  export SIMCTL_CHILD_DEMO_OWN=1 SIMCTL_CHILD_DEMO_AT=35.12,136.92,60000; run; sleep 11; shot o3-far
  export SIMCTL_CHILD_DEMO_OWN=1 SIMCTL_CHILD_DEMO_SEARCH=名古屋城; run; sleep 9; shot o4-search
  export SIMCTL_CHILD_DEMO_OWN=1 SIMCTL_CHILD_DEMO_TO=35.1709,136.8815 SIMCTL_CHILD_DEMO_GO=1; run; sleep 17; shot o5-choose
  sleep 6; drive; sleep 14; shot o6-guide; sleep 22; shot o7-guide
  xcrun simctl ui $ID appearance dark; sleep 4; shot o8-dark; xcrun simctl ui $ID appearance light
  xcrun simctl location $ID set 35.2510,136.8130
  ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "落ちた記録なし"
}
SP=14
drive() { xcrun simctl location $ID start --speed=$SP --interval=1 35.25088,136.81300 35.25090,136.81343 35.24964,136.81338 35.24970,136.82158 35.25117,136.82627 35.24869,136.82762; }
if [ "$1" = tile ]; then
  for v in i a c ac rc; do
    export SIMCTL_CHILD_DEMO_OWN=1 SIMCTL_CHILD_DEMO_TILE=$v SIMCTL_CHILD_DEMO_AT=35.1712,136.8830,1500; run; sleep 12; shot t-$v
    D=$(xcrun simctl get_app_container $ID $B data)/Documents; echo "記録 $v"; sed 's/^/記録 /' $D/tiles.txt | head -12 || true; cp $D/tile.png shots/z-$v.png || true; rm -f $D/tiles.txt $D/tile.png
  done
  xcrun simctl list runtimes | sed 's/^/記録 /'; exit 0
fi
# 保存した場所の名前を、本当に押して変える
taps() {
  session=$(mktemp -d)
  result="$session/r.xcresult"
  attachments="$session/att"
  xcodebuild test -project MichiNavi.xcodeproj -scheme Taps -parallel-testing-enabled NO ${1:+-only-testing:Taps/Taps/$1} -destination "id=$ID" -resultBundlePath "$result" -quiet || BAD=1
  xcrun xcresulttool export attachments --path "$result" --output-path "$attachments" || true
  ATT="$attachments" python3 -c "import json,shutil,os
base=os.environ['ATT']+'/'
for t in json.load(open(base+'manifest.json')):
  for a in t['attachments']:
    n=a['suggestedHumanReadableName']; print('記録 絵',n); n[:2] in('j1','j2','j3','j4','s1','s2','s3','s4','s5','s6','s7','n1','n2','n3','n4','x-','a1','a2','a3','a4','a5','a6','a7','a8','c1','c2','c3','c4') and shutil.copy(base+a['exportedFileName'],'shots/'+n.split('_')[0].split('.')[0]+'.png')" || true
  xcrun xcresulttool get test-results summary --path "$result" | sed 's/^/記録 /' | grep -E "failureText|result|passedTests"
  [ -z "$BAD" ] && echo "記録 押す試験は合格" || echo "記録 押す試験は不合格"
}
if [ "$1" = junction ]; then
  trap 'xcrun simctl ui "$ID" appearance light' EXIT
  xcrun simctl ui "$ID" appearance light
  taps testJunctionLight
  xcrun simctl ui "$ID" appearance dark
  taps testJunctionDark
  for name in j1 j2 j3 j4; do test -s "shots/$name.png"; done
  test -z "$BAD"
  exit 0
fi
# 北を上にして南・東へ走る時も、車が見える所にいるか。声の音の大きさの記録も取る
north() {
  X="-northUp YES"
  export SIMCTL_CHILD_DEMO_TO=35.1709,136.8815 SIMCTL_CHILD_DEMO_GO=1; run; sleep 22
  xcrun simctl location $ID start --speed=5 --interval=1 35.2600,136.81343 35.2480,136.81343; sleep 8; shot k1-kita; sleep 6; shot k2-kita
  xcrun simctl location $ID start --speed=9 --interval=1 35.2560,136.8080 35.2560,136.8280; sleep 20; shot k3-kita   # 東へ
  X=""; cp "$(xcrun simctl get_app_container $ID $B data)/Documents/said.txt" shots/said.txt || echo "声の記録なし"
  echo "記録 言う文 $(grep -vcE '^. (音 |音にできず)' shots/said.txt) 鳴らした回数 $(grep -cE '^. (音 |音にできず)' shots/said.txt)"
  xcrun simctl location $ID set 35.2510,136.8130
  ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "落ちた記録なし"
}
# 電波はあるのに返事が無い時・トンネル・オービスを2回通る
bugs() {
  D="$(xcrun simctl get_app_container $ID $B data)/Documents"
  export SIMCTL_CHILD_DEMO_WEAK=1 SIMCTL_CHILD_DEMO_TO=35.1709,136.8815; run; sleep 8; shot b1-machi; sleep 9; shot b2-jibun
  rm -f "$D/said.txt"
  export SIMCTL_CHILD_DEMO_TUNNEL=1 SIMCTL_CHILD_DEMO_TO=35.1709,136.8815 SIMCTL_CHILD_DEMO_GO=1; run; sleep 23; drive
  sleep 12; shot b3-mae; sleep 5; shot b4-tunnel; sleep 5; shot b5-tunnel; sleep 45; shot b6-ato
  sed 's/^/記録 トンネル /' "$D/said.txt" || true; rm -f "$D/said.txt"
  xcrun simctl location $ID set 35.39568,136.99919; run; sleep 12
  cam() { xcrun simctl location $ID start --speed=12 --interval=1 35.39568,136.99919 35.39845,137.00076 35.40011,137.00160 35.40150,137.00235; }
  cam; sleep 14; shot b7-orbis; sleep 40; shot b8-ato
  xcrun simctl location $ID set 35.39568,136.99919; sleep 95; cam; sleep 20; shot b9-orbis2
  echo "記録 オービスの声（2回が正しい）$(grep オービス "$D/said.txt" | grep -vcE "^. (音 |音にできず)")"; sed 's/^/記録 オービス /' "$D/said.txt" || true
  xcrun simctl location $ID set 35.2510,136.8130
}
if [ "$1" = fix ]; then north; bugs; taps; exit 0; fi
if [ "$1" = own ]; then own; exit 0; fi
# オービスと料金所の印。高架の上と下で、知らせ方が変わるか
if [ "$1" = orbis ]; then
  D="$(xcrun simctl get_app_container $ID $B data)/Documents"
  export SIMCTL_CHILD_DEMO_AT=35.2248,136.9636,600; run; sleep 13; shot d1-orbis
  export SIMCTL_CHILD_DEMO_OWN=1 SIMCTL_CHILD_DEMO_AT=35.2248,136.9636,600; run; sleep 13; shot d2-jibun; sleep 12; shot d2-jibun2
  export SIMCTL_CHILD_DEMO_OWN=1 SIMCTL_CHILD_DEMO_AT=35.2248,136.9636,600; run; sleep 13; shot d2-jibun3
  export SIMCTL_CHILD_DEMO_AT=35.2715,136.8300,5000; run; sleep 13; shot d3-ryokin
  # 手元で足す一覧の確かめ（作り物の2か所。赤と灰色）
  A="$(xcrun simctl get_app_container $ID $B app)"; echo '[[35.2256,136.9636,180,0,60],[35.2242,136.9641,-1,0,0,1]]' > "$A/orbis.json"
  export SIMCTL_CHILD_DEMO_AT=35.2248,136.9636,900; run; sleep 13; shot d5-haiiro; rm -f "$A/orbis.json"
  hear() { echo "記録 $1 $(grep オービス "$D/said.txt" | grep -vcE "^. (音 |音にできず)")"; rm -f "$D/said.txt"; }
  xcrun simctl location $ID set 35.224688,136.95676; rm -f "$D/said.txt"; run; sleep 10
  xcrun simctl location $ID start --speed=22 --interval=1 35.224688,136.95676 35.224687,136.957879 35.224718,136.96075 35.224755,136.963333 35.22478,136.964528 35.224789,136.965716; sleep 24; shot d4-ue; sleep 16; hear "上を東へ（1が正しい）"
  xcrun simctl location $ID set 35.224837,136.966424; run; sleep 10
  xcrun simctl location $ID start --speed=15 --interval=1 35.224837,136.966424 35.224871,136.965785 35.224856,136.964686 35.22484,136.963699 35.224814,136.962142 35.224776,136.959882; sleep 44; hear "下を西へ（0が正しい）"
  xcrun simctl location $ID set 35.2510,136.8130
  taps testCamera
  ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "記録 落ちた記録なし"; exit 0
fi
# 走っている間に、指で地図を動かす
if [ "$1" = touch ]; then
  SP=4; (while :; do drive; command sleep 450; done) & L=$!
  taps testTouch; kill $L; grep "指の動き" "$(xcrun simctl get_app_container $ID $B data)/Documents/said.txt" | sed 's/^/記録 /' || echo "記録 指の記録なし"
  ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "落ちた記録なし"; exit 0
fi
# 地域のダウンロードと、岐阜の番地
if [ "$1" = area ]; then
  export SIMCTL_CHILD_DEMO_AT=35.298866,137.168668,280; run; sleep 13; shot g1-kasahara
  export SIMCTL_CHILD_DEMO_AT=34.956984,136.590680,280; run; sleep 13; shot g2-yokkaichi
 own; bugs; taps; grep ルートの枠 "$(xcrun simctl get_app_container $ID $B data)/Documents/said.txt" | sed 's/^/記録 /' || true; sed 's/^/記録 絵の時間 /' "$(xcrun simctl get_app_container $ID $B data)/Documents/tiles.txt" | tail -60 || true; ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "落ちた記録なし"; exit 0
fi
if [ "$1" = koe ]; then
  # 録音の声（試しの音）で案内し、合間のひとりごとも言うか
  D="$(xcrun simctl get_app_container $ID $B data)/Documents"
  xcrun simctl spawn $ID defaults write $B chatEvery -float 12; export SIMCTL_CHILD_DEMO_PACK=1 SIMCTL_CHILD_DEMO_TO=35.1709,136.8815 SIMCTL_CHILD_DEMO_GO=1; run; unset SIMCTL_CHILD_DEMO_PACK; sleep 23; drive; sleep 90; shot v2-annai
  sed 's/^/記録 録音 /' "$D/said.txt" | grep -v "録音 . 声 " || true; rm -f "$D/said.txt"
  # 声を最初から入れた形（IPA に手で足した時）でも使えるか
  cp "$D/../tmp/demo.wav" "$(xcrun simctl get_app_container $ID $B app)/koe.wav"; rm -f "$D/../Library/Application Support/koe.wav"; xcrun simctl spawn $ID defaults delete $B || true
  export SIMCTL_CHILD_DEMO_SET=1; run; sleep 8; grep 使える録音 "$D/said.txt" | sed 's/^/記録 入れた形 /'; shot v3-ireta; rm -f "$D/said.txt"
  xcrun simctl location $ID set 35.2510,136.8130
  export SIMCTL_CHILD_DEMO_SET=1; run; sleep 12; shot v1-settei
  ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "記録 落ちた記録なし"
  grep "声 " "$(xcrun simctl get_app_container $ID $B data)/Documents/said.txt" | sed 's/^/記録 /'
  say -v "?" | grep ja_JP | sed 's/^/記録 Mac /'; exit 0
fi
if [ "$1" = all ]; then own; fi
run; sleep 14; shot 1-home
export SIMCTL_CHILD_DEMO_AT=34.9835,137.1695,280 ; run; sleep 13; shot 2-chiban
export SIMCTL_CHILD_DEMO_SET=1 ; run; sleep 5; shot 3-settings
export SIMCTL_CHILD_DEMO_TO=35.1709,136.8815 SIMCTL_CHILD_DEMO_GO=1 ; run; sleep 6; shot 4-place; sleep 11; shot 5-choose
sleep 6
xcrun simctl location $ID start --speed=14 --interval=1 35.25088,136.81300 35.25090,136.81343 35.24964,136.81338 35.24970,136.82158 35.25117,136.82627 35.24869,136.82762
sleep 14; shot 6-guide
# 別のアプリに切り替えて、裏でも案内が続くか
xcrun simctl launch $ID com.apple.Preferences; sleep 35
cp "$(xcrun simctl get_app_container $ID $B data)/Documents/said.txt" shots/said.txt || echo "声の記録なし"
xcrun simctl launch $ID $B; sleep 4; shot 9-back
export SIMCTL_CHILD_DEMO_HIST=1 ; run; sleep 9; shot 10-history
export SIMCTL_CHILD_DEMO_METER=1 ; run; sleep 6; shot 11-meter
ls ~/Library/Logs/DiagnosticReports/ | grep -i michi || echo "落ちた記録なし"
