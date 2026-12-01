# User-Level CLAUDE.md

## Centralized Documentation

All GPU engineering notes live in a self-hosted git repo on **`thohuang-pc`**, a Windows PC (SSH alias `thohuang-pc` → `longk@10.67.184.188`, key `~/.ssh/id_ed25519_thohuang_pc`, default shell `cmd`; use `powershell -NoProfile -Command "…"` for anything non-trivial). The site is served at **http://thohuang-pc:8000/**; the network URL is http://10.67.184.188:8000/, but the IP can change with DHCP.

- Bare repo (push target): `D:\doc_center\repository.git`. Its hooks are bash scripts run by Git for Windows.
  - The `pre-receive` hook is the **format guard**. It runs `tools/doc_guard.py` from main as it was before the push, and rejects pages that break the rules with per-rule fixes. Overrides, exemptions and passes are logged to `hosting\doc-check.log`.
  - The `post-receive` hook runs `git pull --ff-only`, then `hosting\publish-site.sh`. That script builds into `site.new` with `tools/build_site.py`, mirrors the result into `site\` only if the build succeeds, and writes `hosting\nightly-check.txt`.
  - Pre-MkDocs backups are `*.mkdocs.bak` and the tag `pre-reorg`.
- Working tree: `D:\doc_center` (`docs\`, `tools\`, `.venv\`). Build output: `D:\doc_center\site`. MkDocs is no longer used.
- The daily `sonar-monitor-daily` task writes uncommitted reports into `docs\sonar-monitor\` and runs `hosting\build.ps1`. Never commit, overwrite or clean those files.
- Web server: `D:\doc_center\hosting\serve.py` (pythonw, port 8000, serves `site\`, directory listing off). It starts when `longk` signs into Windows (Startup shortcut) and stops on sign-out. Manual start: `hosting\start.ps1`. Manual build: `hosting\build.ps1`. HTTP log: `hosting\http.log`. Setup notes: `D:\doc_center\MIGRATION-WINDOWS.txt`.
- **Git over SSH needs the `ext::` transport.** The plain `thohuang-pc:D:/…` URL fails because `cmd` keeps git's single quotes around the path. Remote URL: `ext::ssh thohuang-pc git %s D:/doc_center/repository.git`, with `git config protocol.ext.allow always` set in the clone.
- The local clone is `~/docs`. The old Linux copy (`hjbog-srdc-38:~/docs.git`, http://hjbog-srdc-38:8000/) is **legacy**: it was copied over at commit `9e8cbc1` and is now independent and stale. Don't push or link to it.

When creating new docs, add to `~/docs/docs/<topic>/` with a doc-type line, list the page in `~/docs/tools/sections.yml`, check it with `tools/doc_guard.py`, then commit + push to `origin`. Rules: `~/docs/AGENTS.md` and http://thohuang-pc:8000/about/how-to-write.html. The `gen-doc` skill encapsulates the full workflow including staged-then-ask-before-push and post-push verification.

## Workspace for experiments and scratch files

All non-repo work on this server lives under **`/mnt/raid0/users/thohuang/claude-work/`**:

| Path | What goes there |
|---|---|
| `sessions/<date>-<id8>[-title]/` | This session's scratch: repro runs, logs, probe scripts, downloads, temp files. A SessionStart hook creates it and exports it as `$CLAUDE_SCRATCH`; subagents should be given this path explicitly. |
| `harness/<name>/` | Repro rigs and tools reused across sessions (scripts + a short README). |
| `builds/<name>/` | Out-of-tree builds, overlays, extracted packages. |
| `INDEX.md` | One line per session (written by the hook); add a note when you create something worth keeping. |

- Never create new top-level dirs under `/mnt/raid0/users/thohuang`, in `~/`, or in `/tmp`. Repos under `~/project/` are edited in place only for the task at hand; don't park experiment output in them.
- Name docker containers `claude-<slug>` and start them with `--label owner=claude`, so cleanup can find them.
- The user prunes old sessions manually, using `~/.claude/scripts/claude-work-cleanup.py`, which does a dry run unless given `--apply`. Nothing runs on a schedule. A `KEEP` file in a session dir marks it as worth keeping. The script never touches `harness/` or `builds/`.
- A PreToolUse guard asks (or, in bypass mode, denies) Write/Edit outside `~/project`, `claude-work`, `~/docs`, `~/.claude`, `~/.config`. Only the user adds exceptions, in `~/.claude/workspace-allow.txt`.
