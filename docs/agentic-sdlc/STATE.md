# Control4-Monolith-HTP1: agentic SDLC state

On v3.0 through PR #1, opened 2026-12-12. The weekly maintenance task reads the friction log (guide §12).

## Friction log

One row each time the standard or `AGENTS.md` got in the way.

| Date | What happened | What would fix it |
|---|---|---|

## Open

What adoption left open, each with its issue.

- [#2](https://github.com/ajguerre1/Control4-Monolith-HTP1/issues/2): the site-term check is off until Alvaro writes `local/site-terms.txt` in the main checkout: the units' addresses and names, their input labels, anything else from the site. Until then the suite reports it as SKIP and the pre-push hook says it's off. The address and MAC check needs no list and runs already.
- [#3](https://github.com/ajguerre1/Control4-Monolith-HTP1/issues/3): after the merge, `git config core.hooksPath .githooks` (guide §10), so `pre-commit` and `pre-push` run in every worktree.
- [#4](https://github.com/ajguerre1/Control4-Monolith-HTP1/issues/4): `.claude/settings.json` denies reading `./local/**`, which is the session's own checkout. A session in a worktree isn't stopped from reading the main checkout's list by that rule.
- [#5](https://github.com/ajguerre1/Control4-Monolith-HTP1/issues/5): what a read of the units can disturb is unknown beyond three concurrent connections (`AGENTS.md`, Live systems).
