-- No site data reaches this public repository.
--
-- The units' addresses, their names and their input labels are site data. The
-- real terms are the denylist in the gitignored local/site-terms.txt, one term
-- per line, `#` for comments. That file never enters the repo, since the terms
-- are the secret. Every file git tracks, or is about to (untracked and not
-- ignored), is searched for every term, case-insensitively, images included.
--
-- local/ is gitignored, so a worktree has none of its own: the denylist is
-- looked for in this checkout, then in the main checkout, the parent of
-- `git rev-parse --git-common-dir`. With no denylist, as in CI or a fresh clone,
-- the check is reported as SKIP and says it is off. It never passes silently.
--
-- A finding names the file and nothing else: a failure message is output too,
-- and quoting the line would print the very thing being kept out.
--
-- Critical-lane, and run in a process of its own by CI's gate and by
-- .githooks/pre-push, so no other suite can change what it sees.

local H = require("tests.harness")

local ROOT = "."
local DENYLIST = "local/site-terms.txt"

local function git(args)
    local handle = io.popen("git " .. args)
    if not handle then return {} end
    local lines = {}
    for line in handle:lines() do
        line = line:gsub("\r$", "")
        if line ~= "" then table.insert(lines, line) end
    end
    handle:close()
    return lines
end

-- Everything committed or about to be: a guard that saw only commits would speak
-- one commit too late.
local function trackedFiles()
    local files, seen = {}, {}
    for _, args in ipairs({ "ls-files", "ls-files --others --exclude-standard" }) do
        for _, path in ipairs(git("-c core.quotepath=off " .. args)) do
            if not seen[path] then
                seen[path] = true
                table.insert(files, path)
            end
        end
    end
    return files
end

local function isFile(path)
    local handle = io.open(path, "rb")
    if not handle then return false end
    handle:close()
    return true
end

local function readFile(path)
    local handle = io.open(path, "rb")
    if not handle then return nil end
    local data = handle:read("*a")
    handle:close()
    return data
end

local function isAbsolute(path)
    return path:match("^[/\\]") ~= nil or path:match("^%a:[/\\]") ~= nil
end

-- What `git rev-parse --git-common-dir` prints here, or nil if git can't say.
local function gitCommonDir()
    return git("rev-parse --git-common-dir")[1]
end

-- This checkout's local/site-terms.txt, else the main checkout's, else nil. Git
-- prints the common dir relative to the root in the main checkout and absolute
-- in a worktree; both are handled.
local function findDenylist(root, commonDir, exists)
    local own = root .. "/" .. DENYLIST
    if exists(own) then return own end
    if not commonDir then return nil end
    local dir = isAbsolute(commonDir) and commonDir or (root .. "/" .. commonDir)
    dir = dir:gsub("[/\\]+$", "")
    local main = dir:match("^(.*)[/\\][^/\\]+$")
    if not main then return nil end
    local candidate = main .. "/" .. DENYLIST
    return exists(candidate) and candidate or nil
end

-- The denylist's terms, lower-cased: one per line, with blank lines, `#`
-- comments, CRLF endings and a leading byte-order mark skipped.
local function parseTerms(text)
    local terms = {}
    text = text:gsub("^\239\187\191", "")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        line = line:match("^%s*(.-)%s*$")
        if line ~= "" and line:sub(1, 1) ~= "#" then
            table.insert(terms, line:lower())
        end
    end
    return terms
end

-- The paths whose contents hold any of the terms, sorted. Never the term or the
-- line. Every file is read as bytes, not skipped when it isn't text: a term can
-- end up in an image's metadata as easily as in a comment.
local function filesContaining(paths, terms, read)
    local found = {}
    for _, path in ipairs(paths) do
        local data = read(path)
        if data then
            data = data:lower()
            for _, term in ipairs(terms) do
                if data:find(term, 1, true) then
                    table.insert(found, path)
                    break
                end
            end
        end
    end
    table.sort(found)
    return found
end

local function setOf(list)
    local set = {}
    for _, item in ipairs(list) do set[item] = true end
    return function(path) return set[path] == true end
end

return {
    {
        name = "the audit enumerates a real set of files",
        fn = function()
            -- A guard that scans nothing passes forever.
            local files = trackedFiles()
            H.isTrue(#files > 20, "expected more than 20 files, got " .. #files)
            local names = setOf(files)
            H.isTrue(names("driver.lua"), "driver.lua should be among the files scanned")
            H.isTrue(names("tests/test_no_site_data.lua"), "this suite should be scanned too")
        end,
    },
    {
        name = "the denylist is found in this checkout or the main one",
        fn = function()
            local mainList = "/x/main/" .. DENYLIST

            -- Neither checkout has one: nothing is found, so the check is off.
            local none = setOf({})
            H.equal(findDenylist("wt", "/x/main/.git", none), nil)
            H.equal(findDenylist(".", ".git", none), nil)
            H.equal(findDenylist("wt", nil, none), nil)

            -- Only the main checkout has one: a worktree finds it, whichever
            -- way git spells the path.
            local onlyMain = setOf({ mainList, "C:/x/main/" .. DENYLIST, "wt/../main/" .. DENYLIST })
            H.equal(findDenylist("wt", "/x/main/.git", onlyMain), mainList)
            H.equal(findDenylist("wt", "/x/main/.git/", onlyMain), mainList)
            H.equal(findDenylist("wt", "C:/x/main/.git", onlyMain), "C:/x/main/" .. DENYLIST)
            H.equal(findDenylist("wt", "../main/.git", onlyMain), "wt/../main/" .. DENYLIST)

            -- The main checkout finds its own, and a checkout's own list comes first.
            H.equal(findDenylist(".", ".git", setOf({ "./" .. DENYLIST })), "./" .. DENYLIST)
            local both = setOf({ mainList, "wt/" .. DENYLIST })
            H.equal(findDenylist("wt", "/x/main/.git", both), "wt/" .. DENYLIST)
        end,
    },
    {
        name = "git reports this checkout's common dir",
        fn = function()
            -- The fallback depends on it; a git that can't say would turn the
            -- check off in every worktree.
            local common = gitCommonDir()
            H.isTrue(common ~= nil, "git rev-parse --git-common-dir printed nothing")
            local dir = isAbsolute(common) and common or (ROOT .. "/" .. common)
            H.isTrue(isFile(dir .. "/HEAD"), "the common dir should hold HEAD")
        end,
    },
    {
        name = "the term list skips blank lines and comments, and ignores case, CRLF and a BOM",
        fn = function()
            local terms = parseTerms("\239\187\191# a comment, not a term\r\n\r\n"
                .. "Not-A-Real-Term\r\n  another invented one  \n#also a comment\nlast")
            H.count(terms, 3)
            H.equal(terms[1], "not-a-real-term")
            H.equal(terms[2], "another invented one")
            H.equal(terms[3], "last")
            H.count(parseTerms("# only comments\n\n   \n"), 0)
        end,
    },
    {
        name = "the matcher finds a planted term, in text and in binary, and names only the file",
        fn = function()
            -- The disarmed control: a check passes just as happily when its
            -- matching is broken. Invented terms in memory, so it runs everywhere.
            local terms = parseTerms("not-a-real-term\nanother-invented-one\n")
            local contents = {
                ["clean.md"]        = "nothing to see here\n",
                ["docs/leaky.md"]   = "a line with NOT-A-REAL-TERM in it\n",
                ["www/image.png"]   = "\137PNG\0\255another-invented-one\0",
                ["gone.lua"]        = nil,
            }
            local found = filesContaining({ "www/image.png", "clean.md", "gone.lua", "docs/leaky.md" },
                terms, function(path) return contents[path] end)
            H.count(found, 2)
            H.equal(found[1], "docs/leaky.md")
            H.equal(found[2], "www/image.png")
            H.count(filesContaining({ "clean.md" }, terms, function(path) return contents[path] end), 0)
        end,
    },
    {
        name = "no denylisted site term is in a file git tracks",
        fn = function()
            local list = findDenylist(ROOT, gitCommonDir(), isFile)
            if not list then
                H.skip("site-data check is OFF: no " .. DENYLIST
                    .. " in this checkout or in the main checkout")
            end
            local terms = parseTerms(readFile(list) or "")
            if #terms == 0 then
                H.skip("site-data check is OFF: " .. DENYLIST .. " lists no terms")
            end
            local found = filesContaining(trackedFiles(), terms, readFile)
            if #found > 0 then
                error("site data in a public repo, in:\n          " .. table.concat(found, "\n          "), 0)
            end
        end,
    },
    {
        name = "the gitignore keeps local/ and the device captures out",
        fn = function()
            local lines = {}
            for line in ((readFile(".gitignore") or "") .. "\n"):gmatch("(.-)\r?\n") do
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
            for _, path in ipairs(trackedFiles()) do
                H.isTrue(path:sub(1, 6) ~= "local/", "a file under local/ is tracked or about to be")
            end
        end,
    },
}
