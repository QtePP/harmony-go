#!/usr/bin/env bash
# 复跑用：把本目录依赖的设备侧文件重新拉一遍（只读 hdc；设备在线即可）
cd "$(dirname "$0")"
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
F=/data/app/el2/100/base/com.qtepp.harmonygo/haps/entry/files
D=$F/dsh-home/profiles/ohos/node_modules/@ohos/dsh-ontology
mkdir -p deployed
for f in lib/observe.js lib/sampler.js lib/scene-observe.js; do "$HDC" file recv "$D/$f" "deployed/$(basename "$f")"; done
"$HDC" file recv "$D/index.js" deployed/index.js
"$HDC" file recv "$F/dsh-home/behavior/events.jsonl" scene-raw.jsonl
"$HDC" file recv "$F/dsh-home/context-ledger.jsonl" context-ledger-full.jsonl
echo "再把本目录 page-watch-run.log / SHA256.txt 的采样时刻换成现在，然后 node sim.mjs"
