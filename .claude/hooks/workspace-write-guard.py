#!/usr/bin/env python3
"""PreToolUse hook (Write|Edit|NotebookEdit): keep file writes inside the managed roots.

Allowed: ~/project/**, claude-work/**, ~/docs/**, ~/.claude/**, ~/.config/**, /tmp/claude-*/**, plus any
extra roots listed one per line in ~/.claude/workspace-allow.txt (the user edits that file, not Claude).
Outside them: "ask" in normal modes; in bypassPermissions (where "ask" may not prompt) "deny" with a reason so
Claude moves the file to $CLAUDE_SCRATCH or asks the user. Bash-created files are not covered.
"""
import json
import os
import sys

HOME = os.path.expanduser('~')
ROOTS = [
    '/mnt/raid0/users/thohuang/project/',
    '/mnt/raid0/users/thohuang/claude-work/',
    HOME + '/project/',
    HOME + '/docs/',
    HOME + '/.claude/',
    HOME + '/.config/',
    '/tmp/claude-',
]
ALLOW_FILE = HOME + '/.claude/workspace-allow.txt'


def allowed(path):
    roots = list(ROOTS)
    try:
        roots += [l.strip().rstrip('/') + '/' for l in open(ALLOW_FILE) if l.strip() and not l.startswith('#')]
    except OSError:
        pass
    real = os.path.realpath(path)
    return any(p.startswith(r) for p in (path, real) for r in roots)


def main():
    data = json.load(sys.stdin)
    ti = data.get('tool_input') or {}
    path = ti.get('file_path') or ti.get('notebook_path') or ''
    if not path or allowed(os.path.abspath(path)):
        return
    scratch = os.environ.get('CLAUDE_SCRATCH', '/mnt/raid0/users/thohuang/claude-work/sessions/<this session>')
    reason = (f'{path} is outside the managed workspace roots. Write scratch files under {scratch} instead. '
              f'If the user explicitly asked for this location, tell them; they can allow it by adding the '
              f'directory to {ALLOW_FILE}.')
    decision = 'deny' if data.get('permission_mode') == 'bypassPermissions' else 'ask'
    print(json.dumps({'hookSpecificOutput': {'hookEventName': 'PreToolUse', 'permissionDecision': decision,
                                             'permissionDecisionReason': reason}}))


if __name__ == '__main__':
    try:
        main()
    except Exception:
        pass  # never break tool calls on a guard bug
