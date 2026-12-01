#!/usr/bin/env python3
"""SessionStart hook: give every Claude session its own scratch dir under claude-work/sessions/.

- startup/clear/fork: create sessions/<YYYY-MM-DD>-<id8>[-<title-slug>]/ and add a line to INDEX.md.
- resume/compact: reuse the existing dir for this session id (create it if missing).
- Exports CLAUDE_SCRATCH / CLAUDE_WORK via $CLAUDE_ENV_FILE so later Bash calls see them.
- Prints additionalContext so the model knows where to write.
Never fails the session: any error falls back to a short notice.
"""
import datetime
import glob
import json
import os
import re
import sys

ROOT = '/mnt/raid0/users/thohuang/claude-work'


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        data = {}
    sid = (data.get('session_id') or 'nosession')[:8]
    source = data.get('source', 'startup')
    title = data.get('session_title') or ''
    slug = re.sub(r'[^a-z0-9]+', '-', title.lower()).strip('-')[:40]
    sessions = os.path.join(ROOT, 'sessions')
    existing = sorted(glob.glob(os.path.join(sessions, f'*-{sid}*')))
    if existing:
        scratch = existing[-1]
    else:
        day = datetime.date.today().isoformat()
        scratch = os.path.join(sessions, f'{day}-{sid}' + (f'-{slug}' if slug else ''))
        os.makedirs(scratch, exist_ok=True)
        with open(os.path.join(ROOT, 'INDEX.md'), 'a') as f:
            f.write(f'- {day} `{os.path.basename(scratch)}` source={source} cwd={data.get("cwd", "?")}'
                    f'{" title=" + title if title else ""}\n')
    env_file = os.environ.get('CLAUDE_ENV_FILE')
    if env_file:
        with open(env_file, 'a') as f:
            f.write(f'export CLAUDE_SCRATCH={scratch}\nexport CLAUDE_WORK={ROOT}\n')
    ctx = (
        f'Workspace: your scratch directory for this session is {scratch} (also $CLAUDE_SCRATCH). '
        f'Put experiments, repro runs, logs, probe scripts, downloads and temp files there. '
        f'Reusable harnesses go in {ROOT}/harness/<name>/, out-of-tree builds in {ROOT}/builds/<name>/. '
        f'Do not create new top-level dirs under /mnt/raid0/users/thohuang, in ~/, or in /tmp. '
        f'Repos under ~/project are edited in place only for the task at hand. '
        f'Drop an empty KEEP file in the scratch dir if its contents are worth keeping when old sessions are pruned.'
    )
    print(json.dumps({'hookSpecificOutput': {'hookEventName': 'SessionStart', 'additionalContext': ctx}}))


if __name__ == '__main__':
    try:
        main()
    except Exception as e:  # never block a session start
        print(json.dumps({'hookSpecificOutput': {'hookEventName': 'SessionStart',
                          'additionalContext': f'Workspace hook failed ({e}); use {ROOT}/sessions/ for scratch.'}}))
