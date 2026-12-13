# Releases: Control4-Monolith-HTP1

How this project reaches its users (agentic SDLC v3.0, guide §7). Written at adoption; Alvaro decides changes.

- **Environments:** one, Alvaro's Control4 controller, which runs the driver as `Monolith.HTP1.c4z`, one instance per HTP-1. Anyone else installs it from the GitHub release.
- **Method:** a GitHub release on `ajguerre1/Control4-Monolith-HTP1` carrying the `.c4z`, which Alvaro builds on Windows and installs through Composer Pro.
- **Change window:** none.
- **Release gate:** none.
- **Tags:** `vYYYY.MM.N`, the Nth release of that month, from the next release. `driver.xml`'s integer `<version>` stays the build number (112 today). The earlier tags, `v1.0.0` to `v1.0.12` (build 100 + N), stay.
- **Monitoring:** none outside Control4. The driver's own signals are its Connection Status property, the `CONNECTED` variable and the Connected and Disconnected events; `docs/monitoring/2026-08-04-feature-control4-htp1-driver.md` says how to read them.

## Release

1. The agent writes the release notes from the PRs merged since the last tag (`gh pr list -R ajguerre1/Control4-Monolith-HTP1 --state merged --base main`).
2. The agent opens a release PR. It bumps `driver.xml`'s `<version>` to the next build number, the documentation page's "Driver N" to match, and adds that build's changelog entry, headed with the tag without its `v` and then the build number, as in `2027.01.1 (driver 113)` (guide §7); `tests/test_manifest.lua` fails without all three. Composer uses `<version>` to decide whether an installed driver is stale, so an unbumped build installs and changes nothing. The PR is critical-lane, so it merges once Alvaro approves.
3. Alvaro, on Windows, checks out the merged commit with a clean tree, so the asset and the tag agree, and runs `powershell -File tools/build-c4z.ps1`. It writes `build/Monolith.HTP1.c4z` and prints the version, `auto_update` (false) and the archive layout. It never installs.
4. Alvaro tags that commit `vYYYY.MM.N`, pushes the tag, and creates the release with the notes and the archive (`gh release create vYYYY.MM.N -R ajguerre1/Control4-Monolith-HTP1 --notes-file <notes> build/Monolith.HTP1.c4z`).
5. Alvaro installs it through Composer Pro: the `.c4z` into `Documents\Control4\Drivers\`, then **Driver → Add or Update Driver** and a refresh of the driver list. The file name stays `Monolith.HTP1.c4z`, so it updates the installed driver instead of adding a second one. On a first install he also adds the driver to the room, sets the unit's IP on the network connection (6001), binds the sources, display and amplifiers, and binds the room to the type-7 end-point (7000); the driver claims no room end-points itself.
6. **Checks after install:** Connection Status reads connected and Firmware Version is filled in, which together prove the websocket opened and `getmso` was parsed; with Debug Mode off, the Director log stays quiet.

Agents never tag, create a release, or install a build.

## Roll back

A rollback rolls forward. Composer compares `<version>` to decide whether a build is newer, so it is likely to refuse the previous release's `.c4z`, whose build number is lower. Alvaro, on Windows:

1. Checks out the last good tag on a branch of its own (`git switch -c rollback/<tag> <tag>`).
2. Sets `driver.xml`'s `<version>` to the next build number, above the bad release's, with the documentation page's "Driver N" and a changelog entry to match (`tests/test_manifest.lua` checks all three), and commits them, so the tree is clean.
3. Builds from that clean checkout (`powershell -File tools/build-c4z.ps1`) and installs the build through Composer Pro, as in step 5 of the release.

The next release from `main` takes a higher build number still, and its changelog keeps the rollback build's entry. Removing the driver and adding it again is the last resort: it loses the driver's bindings and the programming that uses it, which then have to be redone by hand. The driver keeps no state that outlives its removal and writes to the unit only when commanded, so removing it leaves the HTP-1 as it was. A bad release is followed by a fix and a new release; tags are never deleted. `<auto_update>false</auto_update>` and no update URL mean Composer's **Update Connected Drivers** can't replace this build with someone else's; keep it that way.
