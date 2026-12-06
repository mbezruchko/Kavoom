#!/bin/zsh
# run.sh <name> "<js expression>": reloads the bench tab of the bench copy, runs the expression there (it may return a
# promise), polls for the answer and prints it. Needs: the bench copy running (launch.sh) with
# http://127.0.0.1:8765/harness.html selected, server.py 8765, and ./post built (swiftc -O post.swift -o post).
# Run outside the sandbox: distributed notifications are dropped inside it.
B=${0:A:h}
P="$B/post app.mn.debug.bench"
OUT=$B/work/$1.json
mkdir -p $B/work; rm -f $OUT
${=P} framejs $OUT.reload "setTimeout(() => location.reload(), 10); return 1"
sleep 2.5
${=P} framejs $OUT.start "window.__job = null; window.__jobErr = null; Promise.resolve().then(() => $2).then((r) => { window.__job = JSON.stringify(r); }, (e) => { window.__jobErr = String(e) + ' ' + (e && e.stack); }); return 'started'"
sleep 1
for i in {1..400}; do
  rm -f $OUT
  ${=P} framejs $OUT "return window.__job ?? (window.__jobErr ? 'ERR ' + window.__jobErr : null)"
  for j in {1..10}; do [ -s $OUT ] && break; sleep 0.3; done
  if python3 -I -c "import json,sys;d=json.load(open('$OUT'));m=[x for x in d if x.get('frame')=='main'];sys.exit(0 if m and 'result' in m[0] and m[0]['result']!='<null>' else 1)" 2>/dev/null; then break; fi
  sleep 2
done
python3 -I -c "
import json,sys;d=json.load(open('$OUT'));x=([x for x in d if x.get('frame')=='main']+[x for x in d if 'result' in x or 'error' in x])[0]
if 'error' in x: print(x['error']); sys.exit()
print(x['result'])"
