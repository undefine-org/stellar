"""Exercise the real owner socket, temporal queries and opt-in file boundary."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager


@contextmanager
def workspace(binary, home, clean=False):
    env = dict(PATH=os.environ['PATH'], HOME=str(home), XDG_RUNTIME_DIR=str(home),
               STELLAR_SOCKET=str(home/'owner.sock'), USER='fixture', SHELL='/bin/sh',
               LOOM_MUX_INBOX_MOCK='1', LOOM_MUX_WEB_PORT='0')
    args = [binary] + (['--clean'] if clean else [])

    def call(*options, ok=True):
        proc = subprocess.run([*args, *options], env=env, cwd=home, timeout=35,
                              text=True, stdout=subprocess.PIPE)
        response = json.loads(proc.stdout)
        assert response['ok'] == ok, (options, response)
        return response

    daemon = subprocess.Popen([*args,'daemon'], cwd=home, env=env)
    try:
        for _ in range(300):
            if list(home.rglob('*.sock')):
                break
            assert daemon.poll() is None
            time.sleep(.1)
        yield call, env
        call('shutdown')
        daemon.wait(timeout=15)
    finally:
        if daemon.poll() is None:
            daemon.terminate()
            daemon.wait(timeout=10)


def exercise(binary):
    with tempfile.TemporaryDirectory(prefix='prism-') as root:
        home = Path(root)
        with workspace(binary, home) as (call, _):
            def prism(*args, **kwargs):
                return call('prism', *args, **kwargs)

            base = prism('board')
            path = Path(base['path'])
            assert base['tabs'] and not path.exists()
            one = prism('ask', 'light theme and rail 31 and urgent sessions first')
            assert one['live'] == base['live'] and one['pending']['values']['rail'] == 31
            prism('set', '{"allow":["pr.push"]}', ok=False)
            prism('ask', 'rail 900', ok=False)
            prism('set', '{"theme":"light"}', base['ticket'], ok=False)
            two = prism('set', '{"rail":32,"theme":"light","sessions":"urgency"}')
            prism('apply', one['ticket'], ok=False)
            live = prism('apply', two['ticket'])
            assert live['live'] == two['pending']['values'] and not path.exists()
            time_before = str(two['pending']['at'])
            past = prism('at', str(live['tx']), time_before)['world']
            assert past['live'] == base['live'] and past['proposal'] == live['live']
            assert 'proposal' not in prism('at', str(live['tx']))['world']
            assert prism('undo', live['ticket'])['live'] == base['live']
            restored = prism('restore', str(live['tx']), prism('show')['ticket'])
            assert restored['live'] == live['live']
            saved = prism('save', restored['ticket'])
            assert saved['saved'] == live['live'] and path.exists()
            assert not (home/'.config/stellar/init.ec').exists()
            call('eval', '(stellar.core/tune! {:rail 26})')
            assert prism('show')['live']['rail'] == 26
            assert prism('doc', 'stellar.core/tune!')['doc']['exists?']
            preview = prism('ask','dark theme')
            call('theme','dark')
            prism('apply', preview['ticket'], ok=False)
            assert prism('show')['pending'] is None
        with workspace(binary, home) as (call, _):
            snapshot = call('prism','show')
            assert snapshot['live'] == saved['live'], snapshot
            path.write_text('my own edits\n')
            call('prism','save',snapshot['ticket'],ok=False)
            assert path.read_text() == 'my own edits\n'
        with workspace(binary, home) as (call, _):
            invalid = call('prism','show')
            assert invalid['warning'] and invalid['live'] == base['live']
            call('prism','save',invalid['ticket'],ok=False)
        with workspace(binary, home, clean=True) as (call, _):
            call('eval','(stellar.core/set-triage-order! {:projects (fn [xs] (count xs))})')
            custom = call('prism','ask','rail 33')
            preview = call('prism','apply',custom['ticket'])
            assert preview['live']['projects']=='custom' and preview['live']['rail']==33
            assert not preview['path'] and ':custom' not in preview['code']
            call('prism','ask','projects by name',ok=False)
            call('prism','save',preview['ticket'],ok=False)
            call('eval','(stellar.core/set-triage-order! {})')
            call('prism','save',call('prism','show')['ticket'],ok=False)
        print('PASS Prism previews, two clocks, restore, REPL, opt-in save and edit conflicts')


if __name__ == '__main__':
    exercise(Path(sys.argv[1]).resolve())
