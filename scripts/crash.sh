#!/usr/bin/env bash
# Выжимка последнего крэша VoicePill: причина + до 15 фреймов упавшего потока.
d=~/Library/Logs/DiagnosticReports
f=$(ls -t $d/VoicePill*.ips 2>/dev/null | head -n ${1:-1} | tail -n 1)
[ -z "$f" ] && { echo "крэшей VoicePill нет"; exit 0; }
echo "$f"
python3 - "$f" <<'PY'
import json,sys
t=open(sys.argv[1]).read().split('\n',1); h=json.loads(t[0]); b=json.loads(t[1])
print(h.get('timestamp'),h.get('os_version'),h.get('app_version'))
e=b.get('exception',{}); print('exception:',e.get('type'),e.get('signal'),b.get('termination',{}).get('indicator'))
imgs=b.get('usedImages',[]); th=b.get('threads',[])
ft=next((x for x in th if x.get('triggered')),th[0] if th else {})
print('thread:',ft.get('name') or ft.get('queue',''))
for fr in ft.get('frames',[])[:15]:
    im=imgs[fr['imageIndex']].get('name','?') if fr.get('imageIndex') is not None and fr['imageIndex']<len(imgs) else '?'
    print(f"  {im}  {fr.get('symbol','?')}")
PY
