#!/usr/bin/python3 -I
# Stands in for $DIALOG, mate, osascript, CocoaDialog and the commit window: logs its call, and answers from a queue.
import sys, os, json, plistlib, fcntl
name = os.path.basename(sys.argv[0]); args = sys.argv[1:]
def canon(s):
	if '<?xml' in s:
		try: return plistlib.loads(s.encode())
		except Exception as e: return 'BAD PLIST %s: %s' % (e, s)
	return s
fd = sys.stdin
data = '' if name in ('mate','osascript','gitx','FileMerge') or sys.stdin.isatty() else (sys.stdin.buffer.read().decode('utf8','replace') if name == 'dialog' and ('-a' in args or any(a.startswith('-t') for a in args)) else '')
D = os.environ['FAKE_DIR']
with open(D + '/lock', 'w') as l:
	fcntl.flock(l, fcntl.LOCK_EX)
	with open(D + '/calls', 'a') as f: f.write(json.dumps([name, [canon(a) for a in args], canon(data)], sort_keys=True, default=str, ensure_ascii=False) + '\n')
	if name == 'dialog':
		if args[:1] == ['nib'] and '--load' in args: sys.stdout.write('7'); sys.exit()
		if '-a' in args: print('7'); sys.exit()
		if args[:1] in (['tooltip'], ['x-insert']) or any(a.startswith(('-t','-x')) for a in args): sys.exit()
	elif name in ('mate','osascript','gitx','FileMerge'): sys.exit()
	q = json.load(open(D + '/replies')); 
	r = q.pop(0) if q else None
	json.dump(q, open(D + '/replies', 'w'))
if name == 'dialog': sys.stdout.buffer.write(plistlib.dumps(r if r is not None else {}))
elif r is None: sys.exit(1)
else: sys.stdout.write(r)
