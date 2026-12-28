#!/bin/bash
# Runs a local stand-in for YouTube (stub.py) and drives the app against it in the simulator.
set -eo pipefail
python3 -B ios/UITests/stub.py --port 8799 > "$PWD/stub.log" 2>&1 & S=$!
L="$PWD/stub.log"
# Keeps busy for ten seconds in a row: write down what it is doing.
( set +e +o pipefail; N=0; while sleep 2; do P=$(pgrep -f 'Keeps.app/Keeps$' | head -1); C=$(ps -o %cpu= -p "${P:-0}" 2>/dev/null | cut -d. -f1 | tr -d ' ')
  if [ "${C:-0}" -gt 85 ]; then N=$((N+1)); else N=0; fi
  if [ $N = 5 ]; then echo "BUSY $(date +%T)" >> busy.log; sample "$P" 2 -mayDie 2>/dev/null | sed -n '/Call graph/,/Total number/p' | cut -c1-170 | head -90 >> busy.log; fi; done ) & W=$!
trap 'kill $S $W || true; sed "s/^/ERROR-BUSY /" busy.log 2>/dev/null | head -200 || true; tail -30 "$L" || true' EXIT
for i in $(seq 60); do curl -sf http://127.0.0.1:8799/log >/dev/null && break; sleep 1; done
curl -sf http://localhost:8799/log >/dev/null
python3 -B ios/UITests/test_stub.py
ID=$(xcrun simctl list devices available -j | python3 -c "
import json,re,sys
d=json.load(sys.stdin)['devices']
best=max((k for k in d if re.search(r'iOS-[\d-]+\$',k) and any('iPhone' in x['name'] for x in d[k])),key=lambda k:[int(n) for n in k.split('iOS-')[1].split('-')])
p=[x for x in d[best] if 'iPhone' in x['name']]
print(next((x for x in p if x['name'].endswith('Pro')),p[0])['udid'])")
xcrun simctl boot "$ID" || true
xcrun simctl bootstatus "$ID" -b >/dev/null
X="-project ios/Keeps.xcodeproj -scheme Keeps -destination id=$ID -derivedDataPath dd"
xcodebuild build-for-testing $X 2>&1 | grep -E "error:|TEST BUILD"
# Each test gets the app newly installed, so none depends on what another one left behind.
BAD=
for T in ${ONLY:-$(grep -o 'func test[A-Za-z]*' ios/UITests/KeepsTests.swift | sed 's|func |-only-testing:UITests/KeepsTests/|')}; do
  N=${T##*/}
  xcrun simctl uninstall "$ID" app.keeps.personal || true
  xcodebuild test-without-building $X -resultBundlePath "$N.xcresult" "$T" > test.log 2>&1 || BAD="$BAD $N"
  grep -E "error:|Test Case|TEST|SCROLL" test.log || true
  cat "$(xcrun simctl get_app_container "$ID" app.keeps.personal data)/Library/Application Support/Keeps/gesture.log" | sed "s/^/GESTURE /" | tail -30 || true
  xcrun xcresulttool export attachments --path "$N.xcresult" --output-path "raw/$N" || true
  python3 - "raw/$N" <<'P' || true
import json,os,shutil,sys
r=sys.argv[1]; os.makedirs('shots',exist_ok=True)
for t in json.load(open(r+'/manifest.json')):
    for a in t['attachments']:
        n=a['suggestedHumanReadableName']
        if n.endswith('.png'): shutil.copy(r+'/'+a['exportedFileName'],'shots/'+n.split('_')[0]+'.png')
for f in [f for f in os.listdir(r) if f.endswith('.ips')][:2]:
    c=json.loads(open(r+'/'+f).read().split('\n',1)[1]); t=c['threads'][c.get('faultingThread',0)]['frames']
    print('CRASH error:',c.get('exception',{}).get('type'),c.get('asi'),[x.get('symbol','?')[:90] for x in t[:12]])
P
  cp "$L" shots/stub.log || true
done
[ -z "$BAD" ] || { echo "error: failed:$BAD"; exit 1; }
