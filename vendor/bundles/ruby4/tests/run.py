#!/usr/bin/python3 -I
# Runs the commands of the Git bundle with different versions of it and of Ruby, and compares what they do.
#
#   run.py DIR LABEL=old|new=RUBY[=VARIABLE:VALUE] ... [-k PATTERN] [-v]
#
# DIR is from setup.sh. All are compared to the first. Git runs for real, in a copy of the repository from
# fixture.sh. TextMate's dialogs, mate and FileMerge are replaced by fakes/dialog.py.
import sys, os, json, plistlib, socket, threading, time, subprocess, shutil, re, glob, difflib, concurrent.futures as cf
W = os.path.abspath(sys.argv[1]); H = os.path.dirname(os.path.abspath(__file__)); args = sys.argv[2:]
verbose = '-v' in args; args = [a for a in args if a != '-v']
pat = ''
if '-k' in args: i = args.index('-k'); pat = args[i+1]; del args[i:i+2]
sides = [a.split('=')[:3] for a in args]; XENV = {a.split('=')[0]: dict(x.split(':', 1) for x in a.split('=')[3:]) for a in args}
arg = lambda *a: {'eventInfo': {'returnArgument': list(a)}}
s = lambda v: {'eventInfo': {'returnArgument': v}}
btn = lambda n: {'buttonClicked': n}
dirty = r'''printf 'one\nTWO  \nthree ändrad\nfour\t \nfive\nsix\n' > a.txt; printf 'caf\351 changed\nna\357ve\n' > latin1.txt; echo ny > "ny fil é.txt"; rm "dir é/naïve file.txt"; echo sub2 >> mod/sub.txt'''
merge = 'git merge conflict >/dev/null 2>&1; true'
upd = 'git submodule deinit -f mod >/dev/null 2>&1; true'
C = {}
def case(name, cmd, replies=(), setup='true', file='a.txt', args=None, **env): C[name] = (cmd, list(replies), setup, file, args, env)
case('status', 'Status', setup=dirty)
case('status clean', 'Status')
case('status conflict', 'Status', setup=merge)
case('status selected', 'Status', setup=dirty, TM_SELECTED_FILES="'%P/a.txt' '%P/dir é'")
case('log', 'Log'); case('log dir', 'Log', TM_SELECTED_FILES="'%P/dir é'")
case('log unicode file', 'Log', file='dir é/naïve file.txt')
case('blame', 'Browse Annotated File (Blame)', setup=dirty); case('blame range', 'Browse Annotated File (Blame)', TM_SELECTION='2-4')
case('blame unicode', 'Browse Annotated File (Blame)', file='dir é/naïve file.txt'); case('blame latin1', 'Browse Annotated File (Blame)', file='latin1.txt')
case('blame untracked', 'Browse Annotated File (Blame)', setup=dirty, file='ny fil é.txt')
case('uncommitted', 'Show Uncommitted Changes', setup=dirty); case('uncommitted clean', 'Show Uncommitted Changes')
case('uncommitted check', 'Show Uncommitted Changes', setup=dirty + '; git config git-tmbundle.show-diff-check yes; git config git-tmbundle.log.context-lines 1')
case('compare branches', 'Compare Branches…', [{'returnArgument': [{'name': 'master'}], 'currentBranch': [{'name': 'feature/ünicode'}]}])
case('compare branches cancel', 'Compare Branches…', [{}])
case('compare revisions', 'Compare Revisions…', [{'returnArgument': ['%R1', '%R2'], 'returnButton': 'OK'}])
case('compare revisions cancel', 'Compare Revisions…', [{'returnButton': 'Cancel'}])
case('config', 'Config…'); case('add', 'Add to Index', setup=dirty); case('add unicode', 'Add to Index', setup=dirty, TM_SELECTED_FILES="'%P/ny fil é.txt' '%P/a.txt'")
commit = "'commitwindow' '-m' 'Ändra “allt”\n\n$body `x`' 'a.txt' 'ny fil é.txt' 'dir é/naïve file.txt'"
commit = "'-m' 'Ändra “allt”\n\n$body `x`' 'a.txt' 'ny fil é.txt' 'dir é/naïve file.txt'"
case('commit', 'Commit…', [commit], dirty); case('commit cancel', 'Commit…', [], dirty); case('commit clean', 'Commit…')
case('commit latin1', 'Commit…', ["'-m' 'Latin' 'latin1.txt'"], dirty); case('commit merge', 'Commit…', setup=merge); case('commit merge resolved', 'Commit…', setup=merge + '; echo ok > a.txt; git add a.txt')
case('commit detached', 'Commit…', setup=dirty + '; git checkout -q --detach')
case('amend', 'Amend Last Commit…', [commit], dirty)
case('fixup', 'Fixup!')
case('create branch', 'Create Branch…', [s('ny-gren-é')]); case('create branch cancel', 'Create Branch…', [{'eventInfo': {}}])
case('create tag', 'Create Tag…', [s('v2-é'), btn(1)]); case('create tag push', 'Create Tag…', [s('v2-é'), btn(0)])
case('delete branch', 'Delete Branch...', [arg('conflict'), btn(0), btn(0)]); case('delete branch no', 'Delete Branch...', [arg('conflict'), btn(1)])
case('delete remote branch', 'Delete Branch...', [arg('origin/feature/ünicode'), btn(0)]); case('delete current', 'Delete Branch...', [arg('master'), btn(0)])
case('edit conflicted', 'Edit Conflicted File…', [{'title': 'a.txt', '_index': 0}], merge); case('edit conflicted none', 'Edit Conflicted File…')
case('fetch', 'Fetch'); case('pull', 'Pull'); case('push rejected', 'Push Current Branch')
case('push', 'Push Current Branch', setup='git pull -q --no-rebase --no-edit 2>/dev/null'); case('push none', 'Push Current Branch', setup='git reset -q --hard origin/master')
case('pull detached', 'Pull', setup='git checkout -q --detach')
case('pull no upstream', 'Pull', [arg('origin/master'), btn(0)], 'git branch --unset-upstream')
case('init', 'Initialize Repository', setup='rm -rf .git')
case('merge', 'Merge…', [arg('feature/ünicode')]); case('merge conflict', 'Merge…', [arg('conflict')]); case('merge cancel', 'Merge…', [{'eventInfo': {}}])
case('outgoing', 'Outgoing')
stash = dirty + '; git stash save -q "Stäsh <1>"; true'
case('stash', 'Stash', [btn(0), s('WIP: é')], dirty); case('stash no untracked', 'Stash', [btn(1), s('')], dirty); case('stash cancel', 'Stash', [btn(2)], dirty)
case('stash show', 'Show Stash', setup=stash); case('stash show empty', 'Show Stash'); case('stash pop', 'Pop Stash (Apply then drop)', setup=stash)
case('stash pop two', 'Pop Stash (Apply then drop)', [arg('1 - x')], stash + '; echo z >> a.txt; git stash -q'); case('stash clear', 'Clear Stash…', [btn(0)], stash); case('stash clear none', 'Clear Stash…')
case('revert', 'Revert…', [btn(0)], dirty); case('revert many', 'Revert…', [btn(0)], dirty, TM_SELECTED_FILES="'%P/dir é/naïve file.txt' '%P/a.txt'"); case('revert cancel', 'Revert…', [btn(1)], dirty)
case('submodules', 'Submodules…'); case('switch', 'Branches (Show/Switch)…', [arg('feature/ünicode')]); case('switch remote', 'Branches (Show/Switch)…', [arg('origin/feature/ünicode'), s('lokal')])
case('switch remote taken', 'Branches (Show/Switch)…', [arg('origin/feature/ünicode'), s('conflict'), btn(1)])
case('switch cancel', 'Branches (Show/Switch)…', [{'eventInfo': {}}]); case('switch dirty', 'Branches (Show/Switch)…', [arg('conflict'), btn(1)], dirty)
for x in ('SVN Dcommit', 'SVN Fetch', 'SVN Rebase'): case(x, x)
case('resolve conflicts', 'Edit Conflicts With FileMerge…', setup=merge)
case('resolve conflicts input', 'Edit Conflicts With FileMerge…', setup=merge, STDIN='a.txt'); case('resolve latin1', 'Edit Conflicts With FileMerge…', setup=r"printf '<<<<<<< a\ncaf\351\n=======\nna\357ve é\n>>>>>>> b\n' > latin1.txt", file='latin1.txt', STDIN='latin1.txt')
case('gitx found', 'Visualize History with GitX', setup=f'git config git-tmbundle.gitx-path {H}/fakes/gitx')
case('gitx', 'Visualize History with GitX'); case('gitnub', 'Visualize History with Gitnub')
g = lambda name, *a, **k: case('js ' + name, None, k.pop('replies', ()), k.pop('setup', 'true'), k.pop('file', 'a.txt'), ['dispatch.rb', *a], **k)
g('annotate', 'controller=annotate', 'action=update', 'revision=%R2', 'filepath=%P/a.txt'); g('diff', 'controller=diff', 'action=diff', 'revision=%R1', 'path=.', 'layout=false')
g('diff latin1', 'controller=diff', 'action=diff', 'revision=%R2', 'path=latin1.txt'); g('config set', 'controller=config', 'action=set', 'scope=local', 'key=git-tmbundle.log.limit', 'value=2é')
g('merge commit', 'controller=commit', 'action=merge_commit', 'message=Löst\n\nbody', setup=merge + '; echo ok > a.txt'); g('open revision', 'controller=log', 'action=open_revision', 'file_path=dir é/naïve file.txt', 'revision=%R1', 'line=1')
g('open revision latin1', 'controller=log', 'action=open_revision', 'file_path=latin1.txt', 'revision=%R1', 'line=1')
g('open current', 'controller=log', 'action=open_revision', 'file_path=a.txt', 'line=2'); g('branch from revision', 'controller=log', 'action=create_branch_from_revision', 'revision=%R1', replies=[s('från'), btn(0)])
g('tag from revision', 'controller=log', 'action=create_tag_from_revision', 'revision=%R1', replies=[s('tägg'), btn(0)]); g('submodule list', 'controller=submodule', 'action=list')
g('submodule update', 'controller=submodule', 'action=update', setup=upd); g('submodule add', 'controller=submodule', 'action=add', replies=[s('../sub.git'), '%P/dir é\n', s('mod2')])
g('submodule list streaming', 'streaming=true', 'controller=submodule', 'action=list')
case('gw revert', None, setup=dirty, args=['gateway/commit_dialog_helper.rb', 'revert', 'latin1.txt']); case('gw delete', None, setup=dirty, args=['gateway/commit_dialog_helper.rb', 'delete', 'ny fil é.txt'])

def commands(b):
	r = {}
	for f in glob.glob(b + '/Git.tmbundle/Commands/*'):
		d = plistlib.load(open(f, 'rb')); r[d['name'].strip()] = d['command']
	return r
STREAMING = threading.Lock()
def stream(argv, cwd, env):
	p = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE); line = p.stdout.readline(); got = b''
	if line:
		k = socket.create_connection(('127.0.0.1', int(line.split(b',')[0])), 5); k.settimeout(15)
		while True:
			d = k.recv(65536)
			if not d: break
			got += d
	_, err = p.communicate(timeout=15)
	return b'PORT,PID\n' + got, err, p.returncode
def run(side, name):
	t = time.time(); r = run_(side, name); t = time.time() - t
	if t > 8: print(f'   slow: {side[0]} {name} {t:.0f} s')
	return r
def run_(side, name):
	label, bundles, ruby = side; cmd, replies, setup, file, cargs, env = C[name]
	R = f'{W}/work/{label}/{re.sub("[^a-z0-9]", "_", name.lower())}'; shutil.rmtree(R, ignore_errors=True); shutil.copytree(f'{W}/work/fixture', R, symlinks=True)
	P = R + '/project'; os.makedirs(R + '/fake'); os.makedirs(R + '/tmp')
	base = {'HOME': R + '/home', 'GIT_CONFIG_NOSYSTEM': '1', 'TZ': 'UTC', 'LC_CTYPE': 'en_US.UTF-8', 'PATH': f'{R}/bin:{H}/fakes:/usr/bin:/bin:/usr/sbin:/sbin', 'GIT_AUTHOR_DATE': '2020-03-01T00:00:00Z', 'GIT_COMMITTER_DATE': '2020-03-01T00:00:00Z'}
	subprocess.run(['bash', '-c', setup], cwd=P, env=base, check=True, capture_output=True)
	revs = REVS
	sub = lambda x: x.replace('%P', P).replace('%R1', revs[0]).replace('%R2', revs[1]) if isinstance(x, str) else [sub(y) for y in x] if isinstance(x, list) else {k: sub(v) for k, v in x.items()} if isinstance(x, dict) else x
	json.dump(sub(replies), open(R + '/fake/replies', 'w'))
	b = f'{W}/bundles/{bundles}'; S = b + '/Bundle Support.tmbundle/Support/shared'; G = b + '/Git.tmbundle/Support'
	os.makedirs(R + '/bin'); interp = ruby.split(' ')[0]
	# the bundles' own names for ruby, so that shebangs and "ruby18" in scripts reach the one under test
	for n in ('ruby18', 'ruby4', 'ruby'):
		open(f'{R}/bin/{n}', 'w').write(f'#!/bin/sh\nexec "{interp}" "$@"\n'); os.chmod(f'{R}/bin/{n}', 0o755)
	e = dict(base, TM_SUPPORT_PATH=S, TM_BUNDLE_SUPPORT=G, TM_PROJECT_DIRECTORY=P, TM_DIRECTORY=os.path.dirname(f'{P}/{file}'), TM_FILEPATH=f'{P}/{file}', TM_FILENAME=os.path.basename(file), TM_SELECTION='2:1', TM_GIT='/usr/bin/git', DIALOG=H + '/fakes/dialog', TM_SCM_COMMIT_WINDOW=H + '/fakes/commitwindow', TMPDIR=R + '/tmp', FAKE_DIR=R + '/fake')
	e.update({k: sub(v) for k, v in env.items()})
	e.update(XENV[label])
	if cmd: open(R + '/cmd', 'w').write(CMDS[bundles][cmd]); os.chmod(R + '/cmd', 0o755); argv = [R + '/cmd']
	else: argv = [interp, G + '/' + cargs[0], *sub(cargs[1:])]
	if 'streaming' in name:
		with STREAMING: out, err, rc = stream(argv, P, e) # one at a time, as they would find each other's server
	else:
		try: p = subprocess.run(argv, cwd=P, env=e, stdin=open(f'{P}/{env["STDIN"]}') if 'STDIN' in env else subprocess.DEVNULL, capture_output=True, timeout=60); out, err, rc = p.stdout, p.stderr, p.returncode
		except subprocess.TimeoutExpired as x: out, err, rc = x.stdout or b'', x.stderr or b'', 'TIMEOUT'
	if name.startswith('gitx'): subprocess.run(['sleep', '3'])
	if 'open revision' in name: subprocess.run(['sleep', '1'])
	state = subprocess.run(['bash', '-c', 'git status --porcelain; git log --all --format="%H %D %s"; git stash list; cat .git/config; git --git-dir=../origin.git log --all --format="%H %D"; ls -A ../tmp; cat ../tmp/output.diff ../tmp/git-conflict-resolve/* 2>/dev/null'], cwd=P, env=base, capture_output=True).stdout
	calls = open(R + '/fake/calls', 'rb').read() if os.path.exists(R + '/fake/calls') else b''
	norm = lambda x: re.sub(rb'^\d+,\d+\n', b'PORT,PID\n', x).replace(b'/tmvc/..', b'').replace(R.encode(), b'<ROOT>').replace(b.encode(), b'<BUNDLES>').replace(e_url(R).encode(), b'<ROOT>').replace(e_url(b).encode(), b'<BUNDLES>')
	view = lambda x: x.decode('utf8', 'replace').encode()
	return {'exit': str(rc).encode(), 'stdout': view(norm(out)), 'stderr': norm(err), 'calls': norm(calls), 'state': norm(state)}
e_url = lambda x: x
CMDS = {b: commands(f'{W}/bundles/{b}') for _, b, _ in sides}
for b in ('old', 'new'):
	d = f'{W}/bundles/{b}/Bundle Support.tmbundle/Support/shared/bin'
	open(d + '/find_app', 'w').write(f'#!/bin/sh\nprintf %s {H}/fakes/FileMerge.app\n'); os.chmod(d + '/find_app', 0o755)
	for n, t in ((d + '/CocoaDialog.app/Contents/MacOS/CocoaDialog', 'CocoaDialog'), (d + '/mate', 'mate')):
		if os.path.exists(n) or os.path.islink(n): os.remove(n)
		os.symlink(f'{H}/fakes/{t}', n)
shutil.rmtree(W + '/work', ignore_errors=True); subprocess.run(['bash', H + '/fixture.sh', W + '/work/fixture'], check=True)
REVS = subprocess.run(['git', 'log', '--format=%H', '--reverse'], cwd=W + '/work/fixture/project', capture_output=True, text=True).stdout.split()
names = [n for n in C if re.search(pat, n)]
with cf.ThreadPoolExecutor(8) as x: res = {k: f.result() for k, f in {(l[0], n): x.submit(run, l, n) for n in names for l in sides}.items()}
for l in sides[1:]:
	same = 0
	for n in names:
		a, b = res[sides[0][0], n], res[l[0], n]; diff = [k for k in a if a[k] != b[k]]
		if not diff: same += 1; continue
		print(f'## {l[0]}: {n}: differs in {", ".join(diff)}')
		for k in diff:
			d = list(difflib.unified_diff(a[k].decode('utf8', 'backslashreplace').split('\n'), b[k].decode('utf8', 'backslashreplace').split('\n'), lineterm='', n=0))[2:]
			for q in d[:60 if verbose else 5]: print(f'   {k} {q[:260]}')
	print(f'== {l[0]}: {same} of {len(names)} same as {sides[0][0]}')
if verbose or len(sides) == 1:
	for n in names:
		a = res[sides[0][0], n]; print(f'{n}: exit {a["exit"].decode()}, stdout {len(a["stdout"])}, calls {a["calls"].count(b"[")}, stderr {a["stderr"].decode("utf8","replace")[:150]!r}')
