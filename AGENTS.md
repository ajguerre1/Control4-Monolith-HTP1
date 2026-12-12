# AGENTS.md: Control4-Monolith-HTP1

This project follows agentic SDLC v3.0 (`ajguerre1/agentic-sdlc`, `AGENTIC_SDLC.md`). That guide decides anything this file doesn't cover. Where this file is more specific, this file wins.

## Project

- **What it is:** a Control4 DriverWorks driver that exposes the Monoprice Monolith HTP-1 AV processor to Control4 as a `receiver`-class device over IP. What users see is in `README.md` and in Composer's Documentation tab (`www/documentation/index.html`); the record of the work, requirements to monitoring, is `docs/<phase>/`.
- **Stack:** Lua 5.1, which DriverWorks runs, developed and tested under LuaJIT 2.1, the same dialect (`unpack` exists, `table.unpack` doesn't). `luajit` is on PATH. No submodules: this driver shares no code with the Control4-HA drivers. Packaging is `tools/build-c4z.ps1` (Windows PowerShell 5.1). The Python tools in `tools/` are for development only. No linter for now.
- **Modules:** E (releases, `docs/agentic-sdlc/RELEASES.md`) and P (public repo).
- **Live systems:**
  - **The HTP-1 units.** Two, on Alvaro's LAN and in daily use, reached at `ws://<host>/ws/controller` (port 80, no authentication). Their addresses are site data: Alvaro gives one in the session, and it goes nowhere in the repo.
  - **Reads.** Agents may open the websocket, send `getmso`, watch `msoupdate` and answer pings. Never poll: no loops, and no repeated or scheduled reads.
  - **Writes.** A `changemso`, which is also how a stored macro runs, only after Alvaro says yes to that write in the session; read first, and afterwards put back what you found. Never write `/powerAction` `"off"`: it shuts the unit down and its network with it, so nothing over IP can put it back.
  - **What a read can disturb.** On firmware 1.13.3 and 2.1.1 (2026-08-04), three concurrent controller connections were each served independently, and a clean close reconnected without issue (`docs/design/2026-08-04-feature-control4-htp1-driver.md`, lines 70-72). So a read beside any two of the driver, the web UI and the phone app doesn't disturb them. Four at once (the driver, the web UI, the app and an agent's read) is untested, and so is what happens at a unit's connection limit (#5). The repo records nothing else a read affects.
  - **Control4.** The controller, where Alvaro installs the `.c4z` through Composer Pro. Agents never touch the controller or Composer.
  - **Tests** use the mocked C4 environment (`tests/mock_c4.lua`, `tests/harness.lua`), invented fixtures (`tests/fixtures.lua`), and `tools/fake-htp1.py`, which binds 127.0.0.1 by default (`--host` overrides it); keep it there.

## Checks (run before every PR; CI's `gate` runs the same)

```text
NO_COLOR=1 luajit tests/run.lua tests.test_no_site_addresses
luajit tests/site_data.lua messages origin/main..HEAD
NO_COLOR=1 luajit tests/run.lua tests.test_no_site_data
NO_COLOR=1 luajit tests/run.lua tests.test_manifest
NO_COLOR=1 luajit tests/run.lua
```

The guards come first, each in a process of its own, before any routine suite has run; the last line runs every suite. Every test passes, with the site-term check reported as SKIP while it's off, or the runner exits non-zero. It also fails when a suite won't load, or when a suite has no test that passed or failed, so a suite whose only result is SKIP can't make `gate` green. `gate` runs the same, in this order, on Ubuntu with apt's `luajit`. The release build, `powershell -File tools/build-c4z.ps1`, isn't in `gate`: Alvaro runs it on Windows at release time. It only writes `build/Monolith.HTP1.c4z` and stops, so run it too when a PR changes `driver.xml`, a packaged file or the script.

## Lanes

- **Critical** paths are the ones in `.github/CODEOWNERS`: GitHub waits for Alvaro's approval before merging.
- **Routine** is everything else: it merges when CI passes.
- **The agent rule.** Code that acts on a live system, moves money, handles credentials, deletes data or deploys goes under a critical path. Otherwise, add its path to CODEOWNERS in the same PR.

This project's critical paths:
- `driver.lua`: every entry point. It turns Composer actions, properties and programming commands into writes (Dirac, night, dialog enhance, bass enhance, lip sync, macros), and sets every variable and event.
- `driver.xml`: connections 6001 (the unit), 5001 (the proxy), 7000 and the inputs; properties, commands and events; the empty `roomAutoBind`, `auto_update` and the build number in `<version>`.
- `htp1/` and `module/`, as directories, so a new shipped module is critical from its first commit: `transport.lua` (the socket, handshake, pings and reconnection), `session.lua` (when `getmso` and `changemso` go out, write coalescing, the reconcile re-read and the parse-failure cap), `protocol.lua` (encodes every verb and patch), `frame.lua` (frames and masks every byte sent) and `json.lua` (encodes every write, decodes every reply).
- In `htp1/` too: `proxy.lua` (proxy commands into writes, and every proxy notification), `mapping.lua` (connection id to input, percent to dB: which input and what volume are written), `state.lua` (what the proxy and variables report, and the macro operations the driver replays) and `log.lua` (shipped, and run inside the manifest guard's process; it decides whether a fault reaches `C4:ErrorLog`).
- `tools/build-c4z.ps1`: it decides what ships, and fails on a missing file, a `require` outside the payload, or a payload file git doesn't track.
- What `gate` runs: `tests/run.lua` (the suites, the exit code, SKIP never a pass), `tests/harness.lua` and `tests/mock_c4.lua` (the print and `ErrorLog` capture that fails a test on a swallowed fault).
- The guards: `tests/test_manifest.lua` (`driver.xml` against `mapping.lua`, auto update off, no room end-points claimed, every icon and the documentation packaged and current), `tests/test_no_site_data.lua` and `tests/test_no_site_addresses.lua`, and `tests/site_data.lua`, which they and the pre-push hook share; with `.githooks/` and `.gitignore`.

## Workflow (guide §4)

1. Use one branch and one Orca worktree per task.
2. Write the code and its tests, then run the checks above.
3. Open the PR, using Conventional Commits, with `Closes #n`, the lane and the check output.
4. Run one fix round: fix or answer every review thread, and resolve it. Anything for later becomes an issue labelled `follow-up`.
5. Run `gh pr merge --auto --squash`. If `main` moves on, run `gh pr update-branch`.
6. Clean up once the PR is merged or closed: the branch, the worktree and the scratch (guide §5).

## Never

- Merge by hand, approve a PR, or use admin bypass.
- Force-push, rewrite published history, or delete `main`, `state` or a tag.
- Create a release tag or a GitHub release, or install a build. There's no release gate: Alvaro does all three (`docs/agentic-sdlc/RELEASES.md`).
- Act on a live system (guide §7): never the controller or Composer; an HTP-1 only as Live systems allows, never polling it, and writing only after Alvaro's yes to that write.
- Read, print or commit credentials.
- Get around a refusal. Say what was refused, and ask.

## Project notes

- **Public.** Everything committed is world-readable once pushed, and history is permanent. No IP addresses (only placeholders such as `192.0.2.x`), MAC addresses, hostnames, serial numbers, unit names, room or area names or input labels in code, tests, fixtures, docs, commits, issues or PRs. Real `mso` documents carry input labels and the unit's name: `.gitignore` blocks `mso_*.json` and `*.capture.json`, and a capture becomes a fixture only scrubbed into invented values (input label `"Streamer"`, unit name `"Processor"`). Scrub Composer Pro output, Director logs and screenshots before they enter the repo.
- **The site-data check** (`tests/site_data.lua`) has two halves, and names files or commits, never what matched. Terms: `tests/test_no_site_data.lua` reads the gitignored `local/site-terms.txt` (one term per line, `#` comments, UTF-8 or UTF-16 with a BOM) from this checkout and from the main one, both, and looks for each term in every tracked file and path, as UTF-8, UTF-16LE and cp1252. Without a list it reports SKIP and says it's off; a list it can't read fails. Addresses: `tests/test_no_site_addresses.lua` needs no list, and fails on a private or link-local IPv4 address or a MAC address. `.githooks/pre-push` checks what a push sends for both (each commit's message, added lines and paths, and each pushed tip), then runs both suites. CI checks the PR's commit messages for addresses.
- **Pass the repo to every `gh` command** (`-R ajguerre1/Control4-Monolith-HTP1`): several Control4 repos share this workspace, and `gh` resolves the wrong one otherwise.
- **Lua.** Don't assume the `bit` library: LuaJIT has it, DriverWorks doesn't document it, so bit work is arithmetic. Inbound frames are unmasked and never XORed. No `\x` escapes. Handlers are wrapped, so a fault is otherwise invisible: every driver-level test ends with `H.assertNoErrorLog()`. The mock takes varargs because `C4:SendToProxy` rejects an explicit `nil` call type: omit an optional argument, never pass `nil`.
- **The device.** No REST API (`/api`, `/mso` and `/status` return 404). Text frames are `verb[ space JSON ]`: `getmso` returns `mso {…}` (about 38 KB), `changemso [ops]` applies RFC 6902 operations, and the unit pushes `msoupdate [ops]` on every change from any source. It answers pings and replies `error "bad-verb"` to junk without dropping the connection. An idle connection is silent: never add polling. Firmware 1.13.x and 2.1.x differ, so every read is absence-tolerant.
- **Packaging.** A `.c4z` is a zip with forward-slash entries: `driver.xml`, `driver.lua`, `htp1/*.lua`, `module/json.lua`, `www/documentation/index.html` and the seven icons under `www/icons/`. The script names every file it packs, so nothing else enters the archive. `<auto_update>false</auto_update>` stops the director substituting someone else's build. The name `Monolith.HTP1.c4z` is load-bearing: Composer identifies a driver by file name, so another name adds a second driver. Never copy a build into Composer's drivers folder.
- **Compatibility.** Connection ids and property names already in the field are a contract: an installed project loses its bindings if they change.
