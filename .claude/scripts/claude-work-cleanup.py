#!/usr/bin/env python3
"""Manual cleanup for /mnt/raid0/users/thohuang/claude-work (dry run unless --apply; not scheduled).

1. sessions/*: delete dirs whose newest file is older than --days (default 14), unless they contain KEEP.
   harness/ and builds/ are never touched.
2. Docker: remove *stopped* containers labelled owner=claude that exited more than --days ago.
3. Git: `git worktree prune` in every repo directly under ~/project (drops metadata for deleted worktrees only).
Writes a summary to claude-work/cleanup.log when --apply is given.
"""
import argparse
import datetime
import os
import shutil
import subprocess
import time

ROOT = '/mnt/raid0/users/thohuang/claude-work'
PROJECT = '/mnt/raid0/users/thohuang/project'


def newest_mtime(path):
    newest = os.path.getmtime(path)
    for d, _, files in os.walk(path):
        for f in files:
            try:
                newest = max(newest, os.lstat(os.path.join(d, f)).st_mtime)
            except OSError:
                pass
    return newest


def du(path):
    return sum(os.lstat(os.path.join(d, f)).st_size for d, _, fs in os.walk(path) for f in fs)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--apply', action='store_true')
    ap.add_argument('--days', type=int, default=14)
    a = ap.parse_args()
    cutoff = time.time() - a.days * 86400
    log = []

    sessions = os.path.join(ROOT, 'sessions')
    for n in sorted(os.listdir(sessions)) if os.path.isdir(sessions) else []:
        p = os.path.join(sessions, n)
        if not os.path.isdir(p) or os.path.exists(os.path.join(p, 'KEEP')):
            continue
        age = newest_mtime(p)
        if age < cutoff:
            log.append(f'session  {n}  idle since {datetime.date.fromtimestamp(age)}  {du(p) / 1e9:.2f} GB')
            if a.apply:
                shutil.rmtree(p, ignore_errors=True)

    r = subprocess.run(['docker', 'ps', '-a', '--filter', 'label=owner=claude', '--filter', 'status=exited',
                        '--format', '{{.ID}} {{.Names}}'], capture_output=True, text=True)
    for line in r.stdout.splitlines():
        cid, name = line.split(maxsplit=1)
        fin = subprocess.run(['docker', 'inspect', '-f', '{{.State.FinishedAt}}', cid],
                             capture_output=True, text=True).stdout.strip()[:19]
        try:
            ended = datetime.datetime.strptime(fin, '%Y-%m-%dT%H:%M:%S').replace(
                tzinfo=datetime.timezone.utc).timestamp()
        except ValueError:
            continue
        if ended < cutoff:
            log.append(f'container {name}  exited {fin}')
            if a.apply:
                subprocess.run(['docker', 'rm', cid], capture_output=True)

    for n in sorted(os.listdir(PROJECT)):
        repo = os.path.join(PROJECT, n)
        if os.path.isdir(os.path.join(repo, '.git')):
            args = ['git', '-C', repo, 'worktree', 'prune', '-v'] + ([] if a.apply else ['-n'])
            out = subprocess.run(args, capture_output=True, text=True)
            for l in (out.stdout + out.stderr).splitlines():
                if l.startswith('Removing'):
                    log.append(f'worktree {n}: {l}')

    head = f'{datetime.datetime.now():%Y-%m-%d %H:%M} {"APPLY" if a.apply else "DRY-RUN"} days={a.days}: {len(log)} items'
    print(head)
    print('\n'.join(log) or '(nothing to clean)')
    if a.apply:
        with open(os.path.join(ROOT, 'cleanup.log'), 'a') as f:
            f.write(head + '\n' + ''.join(f'  {l}\n' for l in log))


if __name__ == '__main__':
    main()
