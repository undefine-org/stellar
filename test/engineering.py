"""Reproduce a Prism parser regression through a real terminal and transfer it."""
import difflib
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import time

from prism import workspace


def until(read):
    for _ in range(80):
        result = read()
        if result:
            return result
        time.sleep(.15)
    raise AssertionError(read)


def exercise(binary):
    source = (Path(__file__).resolve().parents[1]/'loom-mux/prism.ec').read_text()
    broken = ''.join(line for line in source.splitlines(True) if 'Choose one theme,' not in line)
    assert broken != source
    with tempfile.TemporaryDirectory(prefix='engineering-') as root:
        home = Path(root)
        with workspace(binary, home) as (call, env):
            def git(*args):
                subprocess.run(['git', *args], check=True, cwd=root, env=env)
            git('init','-q')
            (home/'prism.ec').write_text(broken)
            (home/'regression.ec').write_text(
                '(assert (= :refused (try (suggest "light or dark theme") (catch _ :refused))))\n')
            git('add','prism.ec','regression.ec')
            git('-c','user.name=Test','-c','user.email=test@example.org','commit','-qm','reproduce')
            (home/'fix.patch').write_text(''.join(difflib.unified_diff(
                broken.splitlines(True), source.splitlines(True),'a/prism.ec','b/prism.ec')))
            ec = shlex.quote(os.environ['EC'])
            tab = call('new-tab','--name','Regression','--cwd',root,'--','/bin/sh')['tab']['id']

            def run(cmd, label):
                call('send-keys',tab,cmd+'; echo '+label+'-$$-$?')
                marker = re.compile(label+r'-(\d+)-(\d+)')
                return until(lambda: marker.search(call('read-pane',tab)['content'])).groups()

            check = 'cat prism.ec regression.ec > check.ec && '+ec+' run check.ec'
            pid, rc = run(check,'RED')
            assert rc != '0' and 'assertion failed' in call('read-pane',tab)['content']
            assert run('git apply fix.patch && '+check,'GREEN') == (pid,'0')
            assert run("printf ';; whitespace  \\n' >> prism.ec",'MARK') == (pid,'0')
            call('prism','review','run')
            def checks():
                board = call('prism','board')
                sessions = {t['name']: t for t in board['tabs']}
                return (board, sessions) if sessions['Whitespace']['state']=='failed' else None
            board, sessions = until(checks)
            for name, evidence in [('Whitespace','trailing whitespace'),('Changes','prism.ec'),('Diff size','insertion')]:
                assert evidence in call('read-pane',sessions[name]['id'])['content']
            assert board['attention']['tab']==sessions['Whitespace']['id']
            assert run("sed -i '$d' prism.ec && git diff --check",'CLEAN')==(pid,'0')
            transfer = home/'transfer.sock'
            second = subprocess.Popen([binary,'daemon','--handoff-recv',str(transfer)],env=env,cwd=root)
            try:
                until(transfer.is_socket)
                assert call('handoff-send',str(transfer))['handed_off']==4
                until((home/'owner.sock').is_socket)
                time.sleep(.4)
                assert run(check,'AGAIN')==(pid,'0')
                assert call('prism','board')['attention']['tab']==sessions['Whitespace']['id']
                print('PASS red → green, parallel Git review, failure triage, same shell after handoff')
            except BaseException:
                second.terminate()
                raise
        second.wait(timeout=15)


if __name__ == '__main__':
    exercise(Path(sys.argv[1]).resolve())
