import json, re, sys
site = sys.argv[1]
d = json.load(open(f'{site}/ui/states.json'))
sp = d['meta']['spaces'][0]
flags = '1' * len(sp['containers'])
sb = d['states'][f"{sp['name']}|{sp['default']}|{flags}"]['sb']
pg = d['pages'][f"{sp['name']}|{sp['default']}"]
p = f'{site}/index.html'
s = open(p).read()
s = s.replace('{{SB0}}', sb).replace('{{PG0}}', pg)
s = re.sub(r'sb/Personal-\d+', sb, s)
s = re.sub(r'pg/Personal-r\d+', pg, s)
open(p, 'w').write(s)
print(sb, pg)
