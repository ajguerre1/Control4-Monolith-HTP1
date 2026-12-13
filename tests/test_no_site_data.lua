-- No denylisted site term reaches this public repository.
--
-- The units' addresses, their names and their input labels are site data. The real terms are
-- the denylist in the gitignored local/site-terms.txt (tests/site_data.lua says how it is read).
-- That file never enters the repo, since the terms are the secret. Every file git tracks, or is
-- about to (untracked and not ignored), is searched for every term, and so is its path, images
-- included.
--
-- local/ is gitignored, so a worktree has none of its own: this checkout's list and the main
-- checkout's, the parent of `git rev-parse --git-common-dir`, are both read. With no list, as in
-- CI or a fresh clone, the check is reported as SKIP and says it is off. It never passes silently.
-- A list that can't be read fails.
--
-- A finding names the file and nothing else: a failure message is output too, and quoting the
-- line would print the very thing being kept out. A path that holds a term is named only by its
-- position. Every term used below is made up.
--
-- The rest of the suite tests what .githooks/pre-push runs on the commits a push sends.
--
-- Critical-lane, and run in a process of its own by CI's gate and by .githooks/pre-push, so no
-- other suite can change what it sees.

local H = require("tests.harness")
local S = require("tests.site_data")

local ROOT = "."
local DENYLIST = S.DENYLIST

local function setOf(list)
    local set = {}
    for _, item in ipairs(list) do set[item] = true end
    return function(path) return set[path] == true end
end

local function paths(lists)
    local out = {}
    for _, list in ipairs(lists) do out[#out + 1] = list.path end
    return out
end

-- Text as UTF-16, with a byte-order mark: ASCII only, which is all these tests need.
local function utf16(text, bigEndian)
    local out = { bigEndian and "\254\255" or "\255\254" }
    for i = 1, #text do
        local c = text:sub(i, i)
        out[#out + 1] = bigEndian and ("\0" .. c) or (c .. "\0")
    end
    return table.concat(out)
end

local function terms(listText)
    return assert(S.parseTerms(assert(S.decodeList(listText))))
end

local function holdsInventedTerm(text)
    return text:lower():find("not-a-real-term", 1, true) ~= nil
end

return {
    {
        name = "the audit enumerates a real set of files",
        fn = function()
            -- A guard that scans nothing passes forever.
            local files = S.trackedFiles()
            H.isTrue(#files > 20, "expected more than 20 files, got " .. #files)
            local names = setOf(files)
            H.isTrue(names("driver.lua"), "driver.lua should be among the files scanned")
            H.isTrue(names("tests/test_no_site_data.lua"), "this suite should be scanned too")
        end,
    },
    {
        name = "this checkout's denylist and the main checkout's are both found",
        fn = function()
            local mainList = "/x/main/" .. DENYLIST

            -- Neither checkout has one: nothing is found, so the check is off.
            local none = setOf({})
            H.count(S.findDenylists("wt", "/x/main/.git", none), 0)
            H.count(S.findDenylists(".", ".git", none), 0)
            H.count(S.findDenylists("wt", nil, none), 0)

            -- Only the main checkout has one: a worktree finds it, whichever way git spells it.
            local onlyMain = setOf({ mainList, "C:/x/main/" .. DENYLIST, "wt/../main/" .. DENYLIST })
            H.equal(paths(S.findDenylists("wt", "/x/main/.git", onlyMain))[1], mainList)
            H.equal(paths(S.findDenylists("wt", "/x/main/.git/", onlyMain))[1], mainList)
            H.equal(paths(S.findDenylists("wt", "C:/x/main/.git", onlyMain))[1], "C:/x/main/" .. DENYLIST)
            H.equal(paths(S.findDenylists("wt", "../main/.git", onlyMain))[1], "wt/../main/" .. DENYLIST)

            -- The main checkout finds its own, once.
            local mainOnly = S.findDenylists(".", ".git", setOf({ "./" .. DENYLIST }))
            H.count(mainOnly, 1)
            H.equal(mainOnly[1].path, "./" .. DENYLIST)

            -- A worktree with a list of its own reads the main checkout's as well, its own first.
            local both = S.findDenylists("wt", "/x/main/.git", setOf({ mainList, "wt/" .. DENYLIST }))
            H.count(both, 2)
            H.equal(both[1].path, "wt/" .. DENYLIST)
            H.equal(both[2].path, mainList)
        end,
    },
    {
        name = "a worktree's own list adds to the main checkout's and never hides it",
        fn = function()
            -- Decoy lists, in memory: the review found the worktree's list used alone.
            local own, main = "wt/" .. DENYLIST, "/x/main/" .. DENYLIST
            local decoys = {
                [own]  = "decoy-only-in-the-worktree\nDecoy-In-Both\n",
                [main] = "# the main checkout's\ndecoy-only-in-main\ndecoy-in-both\n",
            }
            local lists = S.findDenylists("wt", "/x/main/.git", setOf({ own, main }))
            local found = assert(S.loadTerms(lists, function(path) return decoys[path] end))
            H.count(found, 3)
            H.equal(found[1], "decoy-only-in-the-worktree")
            H.equal(found[2], "decoy-in-both")
            H.equal(found[3], "decoy-only-in-main")
        end,
    },
    {
        name = "git reports this checkout's common dir",
        fn = function()
            -- The fallback depends on it; a git that can't say would turn the check off in
            -- every worktree.
            local common = S.gitCommonDir()
            H.isTrue(common ~= nil, "git rev-parse --git-common-dir printed nothing")
            local dir = S.isAbsolute(common) and common or (ROOT .. "/" .. common)
            H.isTrue(S.isFile(dir .. "/HEAD"), "the common dir should hold HEAD")
        end,
    },
    {
        name = "the term list skips blank lines and comments, and ignores case, CRLF, CR and a BOM",
        fn = function()
            local found = terms("\239\187\191# a comment, not a term\r\n\r\n"
                .. "Not-A-Real-Term\r\n  another invented one  \r\n#also a comment\rlast-made-up")
            H.count(found, 3)
            H.equal(found[1], "not-a-real-term")
            H.equal(found[2], "another invented one")
            H.equal(found[3], "last-made-up")
            H.count(terms("# only comments\n\n   \n"), 0)
            H.count(terms(""), 0)
        end,
    },
    {
        name = "a UTF-16 list, LE or BE, without a trailing newline, is decoded",
        fn = function()
            -- What PowerShell 5.1's `>` writes, minus the last newline.
            for _, bigEndian in ipairs({ false, true }) do
                local found = terms(utf16("# made up\r\nInvented-Term\r\nanother made-up one", bigEndian))
                H.count(found, 2)
                H.equal(found[1], "invented-term")
                H.equal(found[2], "another made-up one")
            end
            -- Past ASCII: U+00E9 and U+1F600 (a surrogate pair) come back as UTF-8.
            local found = terms("\255\254c\0a\0f\0\233\0 \0\061\216\000\222")
            H.equal(found[1], "caf\195\169 \240\159\152\128")
        end,
    },
    {
        name = "a list that is neither UTF-8 nor UTF-16 with a BOM fails loudly",
        fn = function()
            local cases = {
                { "made-up caf\233\n", "neither UTF-8" },          -- cp1252, Notepad's "ANSI"
                { "m\0a\0d\0e\0\n\0", "NUL bytes" },              -- UTF-16 without a mark
                { "\255\254m\0a\0d", "odd number" },              -- cut short
                { "\255\254\061\216a\0", "unpaired surrogate" },
            }
            for i, case in ipairs(cases) do
                local text, why = S.decodeList(case[1])
                H.equal(text, nil, "case " .. i .. " should not decode")
                H.isTrue(why and why:find(case[2], 1, true), "case " .. i .. ": " .. tostring(why))
            end
            -- loadTerms says which list, never what is in it, and stops: no terms at all.
            local lists = { { path = "x", where = "the main checkout's" } }
            local found, why = S.loadTerms(lists, function() return "made-up caf\233\n" end)
            H.equal(found, nil)
            H.isTrue(why:find("the main checkout's " .. DENYLIST, 1, true), why)
            H.isTrue(not why:find("made-up", 1, true), "the reason should not quote the list")
            local _, unreadable = S.loadTerms(lists, function() return nil end)
            H.isTrue(unreadable:find("can't be read", 1, true), unreadable)
        end,
    },
    {
        name = "a term holding a control character fails the list, naming only its line",
        fn = function()
            for i, bad in ipairs({ "made\tup", "made\0up", "made\127up", "made\194\133up",
                                   "made\239\187\191up", "\27[31mmade-up" }) do
                local found, why = S.parseTerms("# comment\nfine-made-up\n" .. bad .. "\n")
                H.equal(found, nil, "case " .. i .. " should fail the list")
                H.equal(why, "line 3 holds a control character", "case " .. i)
            end
        end,
    },
    {
        name = "each term is found in its UTF-8, UTF-16LE and cp1252 forms, ignoring ASCII case",
        fn = function()
            -- The disarmed control: a check passes just as happily when its matching is broken.
            local holds = S.termMatcher(terms("not-a-real-term\nmade-up caf\195\169\n"))
            local positive = {
                "a line with NOT-A-REAL-TERM in it\n",                   -- UTF-8, any case
                utf16("x = 'Not-A-Real-Term'\r\n"),                      -- UTF-16LE, ASCII term
                "\137PNG\0\255not-a-real-term\0",                        -- binary
                "Made-Up Caf\195\169",                                    -- UTF-8, past ASCII
                "MADE-UP CAF\233 in cp1252",                             -- cp1252
                "\255\254M\0a\0d\0e\0-\0u\0p\0 \0c\0a\0f\0\233\0",        -- UTF-16LE, past ASCII
            }
            for i, data in ipairs(positive) do
                H.isTrue(holds(data), "case " .. i .. " should be found")
            end
            local negative = {
                "nothing to see here\n",
                "not-a-real-ter m",
                "made-up caf\195\137",   -- U+00C9: only ASCII case is ignored
                "made-up cafe",
            }
            for i, data in ipairs(negative) do
                H.isFalse(holds(data), "negative case " .. i .. " should not be found")
            end
        end,
    },
    {
        name = "a term in a file or a path is found, and the path that holds one isn't printed",
        fn = function()
            local holds = S.termMatcher(terms("not-a-real-term\n"))
            local contents = {
                ["clean.md"]                 = "nothing to see here\n",
                ["docs/leaky.md"]            = "a line with NOT-A-REAL-TERM in it\n",
                ["docs/Not-A-Real-Term.md"]  = "a clean file at a leaky path\n",
            }
            local found = S.scanFiles({ "clean.md", "docs/Not-A-Real-Term.md", "gone.lua", "docs/leaky.md" },
                holds, function(path) return contents[path] end)
            H.count(found, 2)
            H.equal(found[1].index, 2)
            H.equal(found[1].path, nil)
            H.equal(found[2].path, "docs/leaky.md")
            local report = S.report(found, "the files scanned")
            H.isTrue(report:find("entry 2 of the files scanned", 1, true), report)
            H.isFalse(holdsInventedTerm(report), "the report should not print the term")
        end,
    },
    {
        name = "the push check reads the lines git hands it, and skips a delete",
        fn = function()
            local zero, a, b = string.rep("0", 40), string.rep("a", 40), string.rep("b", 40)
            local ranges = assert(S.pushRanges({
                "refs/heads/feat " .. a .. " refs/heads/feat " .. b,
                "refs/heads/new " .. a .. " refs/heads/new " .. zero,
                "(delete) " .. zero .. " refs/heads/gone " .. b,
                "",
            }))
            H.count(ranges, 2)
            H.equal(ranges[1].localSha, a)
            H.equal(ranges[1].remoteSha, b)
            H.equal(ranges[2].remoteSha, nil)
            H.equal(S.revisions(a, nil), a .. " --not --remotes")
            H.equal(S.pushRanges({ "refs/heads/x " .. a .. " refs/heads/x" }), nil)
            H.equal(S.pushRanges({ "refs/heads/x a&b refs/heads/x " .. b }), nil)
        end,
    },
    {
        name = "the push check finds a term in a message, an added line or a written path, and nowhere else",
        fn = function()
            local tree = string.rep("f", 40)
            local function commit(sha, message, ...)
                return table.concat({ "commit " .. sha, "tree " .. tree,
                    "author Someone <someone@example.invalid> 0 +0000", "", "    " .. message, "", ... }, "\n")
            end
            local A, B, C, D, E, F, G = "a1", "b2", "c3", "d4", "e5", "f6", "a7"
            local log = table.concat({
                commit(A, "docs: mention Not-A-Real-Term"),
                commit(B, "feat: add a line",
                    "diff --git a/notes.md b/notes.md", "index 1111111..2222222 100644",
                    "--- a/notes.md", "+++ b/notes.md", "@@ -1 +1,2 @@", " context",
                    "+a line with NOT-A-REAL-TERM"),
                commit(C, "fix: take it out",
                    "diff --git a/notes.md b/notes.md", "--- a/notes.md", "+++ b/notes.md",
                    "@@ -1,2 +1 @@", " context", "-a line with NOT-A-REAL-TERM", " not-a-real-term in context"),
                commit(D, "chore: an empty file",
                    "diff --git a/not-a-real-term.txt b/not-a-real-term.txt", "new file mode 100644",
                    "index 0000000..e69de29"),
                commit(E, "chore: delete one",
                    "diff --git a/old/not-a-real-term.md b/old/not-a-real-term.md", "deleted file mode 100644",
                    "--- a/old/not-a-real-term.md", "+++ /dev/null", "@@ -1 +0,0 @@", "-gone"),
                -- A merge, once per parent: the second diff carries the term.
                "commit " .. F .. " (from " .. A .. ")", "tree " .. tree, "", "    Merge", "",
                "diff --git a/x b/x", "--- a/x", "+++ b/x", "@@ -1 +1 @@", "+clean",
                "commit " .. F .. " (from " .. B .. ")", "tree " .. tree, "", "    Merge", "",
                "diff --git a/x b/x", "--- a/x", "+++ b/x", "@@ -1 +1 @@", "+not-a-real-term",
                commit(G, "    diff --git a/indented b/indented, in a message, is message text"),
            }, "\n") .. "\n"
            local commits = S.parsePatches(log)
            H.count(S.uniqueShas(commits), 7)
            local holds = S.termMatcher(terms("not-a-real-term\n"))
            local found = S.commitFindings(commits, function(data) return holds(data) and "a site term" or nil end)
            H.count(found, 4)
            H.equal(found[1].sha, A); H.equal(found[1].where, "its message")
            H.equal(found[2].sha, B); H.equal(found[2].where, "a line it adds")
            H.equal(found[3].sha, D); H.equal(found[3].where, "a path it writes")
            H.equal(found[4].sha, F); H.equal(found[4].where, "a line it adds")
            H.equal(commits[#commits].sha, G)
            H.count(commits[#commits].files, 0, "an indented line is message, not a diff")
        end,
    },
    {
        name = "the push check reads this repo's real log and tree whole",
        fn = function()
            -- A parser that drops a commit or a file is a check with a hole in it; git's own
            -- counts are what tests/site_data.lua compares against.
            local head = S.git("rev-parse HEAD"):match("^(%x+)")
            H.isTrue(head ~= nil, "git rev-parse HEAD printed no sha")
            local commits = assert(S.readCommits("-1 " .. head, true))
            H.equal(S.uniqueShas(commits)[1], head)
            local files = assert(S.readTree(head))
            H.isTrue(#files > 20, "expected more than 20 files in HEAD's tree, got " .. #files)
            local names = {}
            for _, f in ipairs(files) do names[#names + 1] = f.path end
            H.isTrue(setOf(names)("driver.lua"), "driver.lua should be in HEAD's tree")
        end,
    },
    {
        name = "no denylisted site term is in a file git tracks, or in its path",
        fn = function()
            local lists = S.findDenylists(ROOT, S.gitCommonDir(), S.isFile)
            if #lists == 0 then
                H.skip("site-data check is OFF: no " .. DENYLIST
                    .. " in this checkout or in the main checkout")
            end
            local found, why = S.loadTerms(lists, S.readFile)
            if not found then error("the site-data check can't run: " .. why, 0) end
            if #found == 0 then
                H.skip("site-data check is OFF: " .. DENYLIST .. " lists no terms")
            end
            local hits = S.scanFiles(S.trackedFiles(), S.termMatcher(found), S.readFile)
            if #hits > 0 then
                error("site data in a public repo, in:\n"
                    .. S.report(hits, "`git ls-files`, then the untracked files"), 0)
            end
        end,
    },
    {
        name = "the gitignore keeps local/ and the device captures out",
        fn = function()
            local lines = {}
            for line in ((S.readFile(".gitignore") or "") .. "\n"):gmatch("(.-)\r?\n") do
                lines[line] = true
            end
            H.isTrue(lines["/local/"] or lines["local/"], ".gitignore should ignore local/")
            H.isTrue(lines["mso_*.json"], ".gitignore should ignore mso_*.json")
            H.isTrue(lines["*.capture.json"], ".gitignore should ignore *.capture.json")
        end,
    },
    {
        name = "no tracked file lives under local/",
        fn = function()
            for _, path in ipairs(S.trackedFiles()) do
                H.isTrue(path:sub(1, 6) ~= "local/", "a file under local/ is tracked or about to be")
            end
        end,
    },
}
