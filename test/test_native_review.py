"""Exercise the native MCP through pipes. External writes always go to a fixture."""
import base64
import hashlib
import json
import os
from pathlib import Path
import socketserver
import subprocess as sp
import tempfile
import threading
import unittest

HERE = Path(__file__).resolve().parent
SRC = HERE.parent / 'src/ecvm_workspace'
HEAD, BASE, FIX = (c * 40 for c in 'abc')
TARGET = dict(repo='o/r', number='7', head_sha=HEAD, base_sha=BASE,
              head_ref='topic/x', head_repo='o/r', base='main')


class Review(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.d = Path(self.temp.name)
        self.requests, self.denied = [], set()

        class Authority(socketserver.StreamRequestHandler):
            def handle(handler):
                q = json.loads(handler.rfile.readline())
                self.requests.append(q)
                ok = q['action'] not in self.denied
                handler.wfile.write(json.dumps(dict(ok=ok, error='revoked')).encode()+b'\n')

        self.sock = str(self.d/'sock')
        server = socketserver.UnixStreamServer(self.sock, Authority)
        threading.Thread(target=server.serve_forever, args=(.02,), daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        gh = self.d/'gh'
        gh.write_text("""#!/bin/sh
set -eu
[ "$1 $2 $3" = 'api --hostname github.com' ]
case "$4" in
repos/o/r/pulls/7) cat pr ;;
repos/o/r/branches/topic%2Fx) cat branch ;;
graphql|repos/o/r/pulls/7/reviews)
    for arg do last=$arg; done
    cp "$last" sent
    cat receipt ;;
*) exit 1 ;;
esac
""")
        gh.chmod(0o700)
        self.write('run.json', dict(source='github-prs', vars=TARGET))
        repo = dict(full_name='o/r', default_branch='main')
        self.pr = dict(state='open', draft=False, auto_merge=None,
                       head=dict(repo=repo, ref='topic/x', sha=HEAD),
                       base=dict(repo=repo, ref='main', sha=BASE))
        self.write('pr', self.pr)
        self.write('branch', dict(name='topic/x', protected=False, commit=dict(sha=HEAD)))
        self.write('receipt', dict(html_url='fixture', data=dict(createCommitOnBranch=dict(commit=dict(oid=FIX)))))
        self.staged()

    def staged(self, path='a.txt', mode='100644', blob=b'B'):
        oid = hashlib.sha1(b'blob 1\0B').hexdigest()
        raw = f':100644 {mode} {BASE} {oid} M\0{path}\0'.encode()
        def result(data):
            return dict(exit=0, output=base64.b64encode(data).decode())
        cwd = 'cd /work/review || exit 1\n'
        setup = cwd + 'set -eo pipefail\n'
        self.write('guest.json', {cwd+'true': result(b''),
            setup+f'git diff --cached --raw -z --no-renames --no-abbrev {HEAD} -- | base64': result(raw),
            setup+f'git cat-file blob {oid} | base64': result(blob)})

    def write(self, name, obj):
        (self.d/name).write_text(json.dumps(obj))

    def start(self, allow='', command=None, packages=''):
        cmd = command or [os.environ.get('EC', 'enchant-native'), '--cold',
            '-p', HERE/'fixture', '-p', SRC, 'run', SRC/'review-main.ec', '--']
        env = dict(os.environ, PATH=str(self.d)+':'+os.environ['PATH'], STELLAR_REVIEW_SRC=str(SRC))
        self.proc = sp.Popen([*cmd,'o/r',self.d/'mirror',packages,allow,self.sock,'run','attempt'],
                             stdin=sp.PIPE, stdout=sp.PIPE, text=True, env=env, cwd=self.d)
        self.addCleanup(self.proc.communicate, timeout=60)

    def call(self, name='finish', error=False, **args):
        if name == 'finish':
            args.update(report='Org', comment='ok')
        q = dict(id=1, method='tools/call', params=dict(name=name, arguments=args))
        self.proc.stdin.write(json.dumps(q)+'\n')
        self.proc.stdin.flush()
        r = json.loads(self.proc.stdout.readline())['result']
        self.assertEqual(r['isError'], error, r)
        return r['content'][0]['text']

    @unittest.skipUnless(os.getenv('TEST_ECVM') == '1', 'requires isolated Build staging')
    def test_guest(self):
        mirror = self.d/'mirror'
        def git(*args):
            return sp.check_output(['git', '-C', mirror, *args], text=True).strip()
        mirror.mkdir()
        git('init', '-q')
        commits = []
        for contents in ['one', 'two']:
            (mirror/'example').write_text(contents)
            git('add', 'example')
            git('-c', 'user.name=Test', '-c', 'user.email=t@localhost', 'commit', '-qm', contents)
            commits.append(git('rev-parse', 'HEAD'))
        base, head = commits
        self.write('run.json', dict(source='github-prs', vars=dict(TARGET, head_sha=head, base_sha=base)))
        self.pr['head']['sha'], self.pr['base']['sha'] = head, base
        self.write('pr', self.pr)
        self.write('branch', dict(name='topic/x', protected=False, commit=dict(sha=head)))
        self.start('pr.push', ['bash', SRC/'review-run'], 'nodejs chromium python3 dejavu_fonts')
        result = json.loads(self.call('shell', command='git diff --name-only review-base...HEAD && cat example'))
        self.assertEqual(result['output'], 'example\ntwo')
        for cmd, expected in [
            ('test -z "$(git remote)$GH_TOKEN$GITHUB_TOKEN" && echo clean', 'clean'),
            ("""echo '(println "edited")' >/tmp/sample.ec && ec run /tmp/sample.ec""", 'edited'),
            ('timeout -k 2 20 chromium --headless --no-sandbox --disable-gpu '
             '--dump-dom "data:text/html,<b>review</b>" 2>/tmp/chrome.log', '<b>review</b>')]:
            res = json.loads(self.call('shell', command=cmd))
            self.assertEqual(res['exit'], 0, res)
            self.assertIn(expected, res['output'])
        result = json.loads(self.call('shell', command='echo fixed >example && git add example && grep -qx fixed example'))
        self.assertEqual(result['exit'], 0)
        self.call(push=True)
        changes = json.loads((self.d/'sent').read_text())['variables']['input']['fileChanges']
        self.assertEqual(changes, dict(additions=[dict(path='example', contents='Zml4ZWQK')]))
        self.assertEqual((mirror/'example').read_text(), 'two')

    def test_push(self):
        self.start('pr.push')
        self.call('shell', command='true')
        self.call(push=True)
        data = (self.d/'sent').read_bytes()
        req = json.loads(data)['variables']['input']
        self.assertEqual(req['expectedHeadOid'], HEAD)
        self.assertEqual(req['fileChanges'], dict(additions=[dict(path='a.txt', contents='Qg==')]))
        self.assertEqual((self.d/'push.sha').read_text(), FIX)
        self.assertEqual(self.requests[-1], dict(TARGET, action='pr.push', run='run', attempt='attempt',
            op='authorize-review', digest=hashlib.sha256(data).hexdigest()))
        self.call(push=True, error=True)

    def test_invalid(self):
        self.start('pr.push pr.comment')
        self.call('shell', command='true')
        self.call(push=True, publish=True, error=True)
        for bad in [dict(mode='120000'), dict(blob=b'X'), dict(path='.GitHub/actions'), dict(path='../p')]:
            self.staged(**bad)
            self.call(push=True, publish=False, error=True)
        self.staged()
        for changes in [dict(draft=True), dict(auto_merge={}), dict(state='closed'),
                        dict(head=dict(self.pr['head'], sha=BASE)), dict(base=dict(self.pr['base'], sha=HEAD)),
                        dict(head=dict(self.pr['head'], repo=dict(full_name='f/r', default_branch='main')))]:
            self.write('pr', dict(self.pr, **changes))
            self.call(push=True, publish=False, error=True)
        self.write('pr', self.pr)
        self.denied.add('pr.push')
        self.assertIn('revoked', self.call(push=True, publish=False, error=True))
        self.denied.clear()
        self.write('branch', dict(name='topic/x', protected=True, commit=dict(sha=HEAD)))
        self.call(push=True, publish=False, error=True)
        self.assertFalse((self.d/'review.attempt').exists())

    def test_comment(self):
        self.start('pr.comment pr.suggest')
        args = dict(publish=True, suggestions=[dict(path='a', line=2, replacement='ok')])
        self.denied.add('pr.suggest')
        self.call(**args, error=True)
        self.denied.clear()
        self.call(**args)
        self.assertEqual(json.loads((self.d/'sent').read_text())['comments'][0]['side'], 'RIGHT')
        self.assertEqual((self.d/'review.sent').read_text(), 'fixture')

    def test_draft(self):
        self.start()
        self.call(push=True, error=True)
        self.call('shell', command='x'*2401, error=True)
        self.call()
        self.assertEqual([r['action'] for r in self.requests], ['draft'])

    def test_no_authority(self):
        self.sock += '.missing'
        self.start()
        self.call(error=True)
        self.assertFalse((self.d/'comment.md').exists())


if __name__ == '__main__':
    unittest.main()
