-- Site data: what this public repository must never publish, and how it is looked for.
--
-- Two kinds, and one rule for both: a finding names a commit, a file, or the position of a
-- path, never what matched. A message is output too, and quoting the match would publish the
-- very thing being kept out.
--
-- * Terms. The units' addresses, their names and their input labels are the denylist in the
--   gitignored local/site-terms.txt: one term per line, `#` for comments, in UTF-8, or in
--   UTF-16 with a byte-order mark. The terms are the secret, so the list never enters the repo.
--   local/ is gitignored, so a worktree has none of its own: this checkout's list and the main
--   checkout's (the parent of `git rev-parse --git-common-dir`) are both read, and their terms
--   joined. Each term is looked for in its UTF-8, UTF-16LE and cp1252 forms, ignoring ASCII case.
-- * Addresses. Private and link-local IPv4 addresses (10/8, 172.16/12, 192.168/16, 169.254/16)
--   and MAC addresses need no list. Loopback, multicast and the documentation range 192.0.2.x
--   are none of these, so they pass. No MAC passes.
--
-- tests/test_no_site_data.lua and tests/test_no_site_addresses.lua use this to check what is
-- checked out. Run as a script, it checks what commits carry:
--
--   luajit tests/site_data.lua pre-push < <the lines git hands the pre-push hook>
--       .githooks/pre-push. For each ref the push updates (a delete is skipped): every commit it
--       sends, remote..local or, for a new branch, local --not --remotes (its message, the lines
--       it adds and the paths it writes), and every file and path in the pushed tip. Terms and
--       addresses both. Exits 0 when clean, 1 on a finding or a failure, 3 when clean but there
--       were no terms to look for.
--   luajit tests/site_data.lua messages <revision range>
--       CI's gate, over the PR's commits. Addresses in the commit messages. Exits 0 or 1.
--
-- Critical-lane: every guard that looks for site data runs this file.

local M = {}

M.DENYLIST = "local/site-terms.txt"

local WINDOWS = package.config:sub(1, 1) == "\\"
local QUIET = WINDOWS and " 2>NUL" or " 2>/dev/null"

-- ---------------------------------------------------------------------------------------------
-- Git and files

-- A git command's standard output, as bytes. On Windows a pipe is text mode unless asked, which
-- turns CRLF into LF and ends at the first 0x1A; glibc's popen refuses "rb". Closing a pipe
-- reports no exit status under LuaJIT, so each caller checks that what came back is whole,
-- against a count git gives separately.
function M.git(args)
    local handle = io.popen("git " .. args, WINDOWS and "rb" or "r")
    if not handle then return "" end
    local data = handle:read("*a") or ""
    handle:close()
    return data
end

local function nulSeparated(data)
    local items = {}
    for item in data:gmatch("([^%z]+)%z") do items[#items + 1] = item end
    return items
end

-- Everything committed or about to be: `git ls-files`, then the untracked files that aren't
-- ignored. A guard that saw only commits would speak one commit too late.
function M.trackedFiles()
    local files, seen = {}, {}
    for _, args in ipairs({ "ls-files -z", "ls-files -z --others --exclude-standard" }) do
        for _, path in ipairs(nulSeparated(M.git(args))) do
            if not seen[path] then
                seen[path] = true
                files[#files + 1] = path
            end
        end
    end
    return files
end

function M.readFile(path)
    local handle = io.open(path, "rb")
    if not handle then return nil end
    local data = handle:read("*a")
    handle:close()
    return data
end

function M.isFile(path)
    local handle = io.open(path, "rb")
    if not handle then return false end
    handle:close()
    return true
end

function M.isAbsolute(path)
    return path:match("^[/\\]") ~= nil or path:match("^%a:[/\\]") ~= nil
end

-- What `git rev-parse --git-common-dir` prints here, or nil if git can't say.
function M.gitCommonDir()
    local dir = M.git("rev-parse --git-common-dir"):gsub("[\r\n]+$", "")
    return dir ~= "" and dir or nil
end

-- ---------------------------------------------------------------------------------------------
-- The denylist

-- The denylists to read, as { path, where }: this checkout's local/site-terms.txt and the main
-- checkout's, each that exists, this checkout's first. Both are read when both exist, so a
-- worktree's own list adds terms and never hides the main checkout's. Git prints the common dir
-- relative to the root in the main checkout and absolute in a worktree; both are handled.
function M.findDenylists(root, commonDir, exists)
    local lists = {}
    local own = root .. "/" .. M.DENYLIST
    if exists(own) then lists[#lists + 1] = { path = own, where = "this checkout's" } end
    if commonDir then
        local dir = (M.isAbsolute(commonDir) and commonDir or (root .. "/" .. commonDir))
            :gsub("[/\\]+$", "")
        local main = dir:match("^(.*)[/\\][^/\\]+$")
        local candidate = main and (main .. "/" .. M.DENYLIST)
        if candidate and candidate ~= own and exists(candidate) then
            lists[#lists + 1] = { path = candidate, where = "the main checkout's" }
        end
    end
    return lists
end

local function utf8char(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    end
    if cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40,
            0x80 + cp % 0x40)
    end
    return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
        0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

-- The code points of UTF-8 text, or nil when it isn't UTF-8.
local function codepoints(text)
    local cps, i, n = {}, 1, #text
    while i <= n do
        local c = text:byte(i)
        local cp, len
        if c < 0x80 then cp, len = c, 1
        elseif c >= 0xC2 and c <= 0xDF then cp, len = c - 0xC0, 2
        elseif c >= 0xE0 and c <= 0xEF then cp, len = c - 0xE0, 3
        elseif c >= 0xF0 and c <= 0xF4 then cp, len = c - 0xF0, 4
        else return nil end
        for k = 1, len - 1 do
            local cc = text:byte(i + k)
            if not cc or cc < 0x80 or cc > 0xBF then return nil end
            cp = cp * 0x40 + (cc - 0x80)
        end
        if (len == 3 and cp < 0x800) or (len == 4 and (cp < 0x10000 or cp > 0x10FFFF))
            or (cp >= 0xD800 and cp <= 0xDFFF) then
            return nil
        end
        cps[#cps + 1] = cp
        i = i + len
    end
    return cps
end

local function decodeUtf16(body, bigEndian)
    if #body % 2 == 1 then return nil, "its UTF-16 has an odd number of bytes" end
    local out, i = {}, 1
    local function unitAt(at)
        local a, b = body:byte(at, at + 1)
        return bigEndian and (a * 256 + b) or (b * 256 + a)
    end
    while i <= #body do
        local unit = unitAt(i)
        i = i + 2
        if unit >= 0xD800 and unit <= 0xDBFF then
            local low = i <= #body and unitAt(i) or nil
            if not low or low < 0xDC00 or low > 0xDFFF then
                return nil, "its UTF-16 has an unpaired surrogate"
            end
            unit = 0x10000 + (unit - 0xD800) * 0x400 + (low - 0xDC00)
            i = i + 2
        elseif unit >= 0xDC00 and unit <= 0xDFFF then
            return nil, "its UTF-16 has an unpaired surrogate"
        end
        out[#out + 1] = utf8char(unit)
    end
    return table.concat(out)
end

-- A list's bytes as UTF-8 text, or nil and why. A byte-order mark picks UTF-16LE, UTF-16BE or
-- UTF-8; without one the bytes must already be UTF-8, which ASCII is. Anything else fails
-- loudly rather than being guessed at: a list read wrongly is a check that never fires.
-- (PowerShell 5.1's `>` writes UTF-16LE with a mark; Notepad's "ANSI" is cp1252, which fails.)
function M.decodeList(bytes)
    local head = bytes:sub(1, 2)
    if head == "\255\254" then return decodeUtf16(bytes:sub(3), false) end
    if head == "\254\255" then return decodeUtf16(bytes:sub(3), true) end
    local text = bytes:sub(1, 3) == "\239\187\191" and bytes:sub(4) or bytes
    if text:find("%z") then
        return nil, "it holds NUL bytes, as UTF-16 without a byte-order mark does;"
            .. " save it as UTF-8, or as UTF-16 with a byte-order mark"
    end
    if not codepoints(text) then
        return nil, "it is neither UTF-8 nor UTF-16 with a byte-order mark; save it as UTF-8"
    end
    return text
end

-- A decoded list's terms, lower-cased: one per line, with CR, LF or CRLF ending a line, blank
-- lines and `#` comments skipped, and each end trimmed. A term holding a control character, or
-- a stray byte-order mark, fails the whole list, naming only its line: such a term can never
-- match, and a list that silently drops it checks less than it says.
function M.parseTerms(text)
    local terms, number = {}, 0
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        number = number + 1
        local term = line:match("^%s*(.-)%s*$")
        if term ~= "" and term:sub(1, 1) ~= "#" then
            if term:find("%c") or term:find("\194[\128-\159]") or term:find("\239\187\191", 1, true) then
                return nil, "line " .. number .. " holds a control character"
            end
            terms[#terms + 1] = term:lower()
        end
    end
    return terms
end

-- Every list's terms, joined, without repeats; or nil and why, when a list can't be read.
function M.loadTerms(lists, read)
    local terms, seen = {}, {}
    for _, list in ipairs(lists) do
        local name = list.where .. " " .. M.DENYLIST
        local bytes = read(list.path)
        if not bytes then return nil, name .. " can't be read" end
        local text, why = M.decodeList(bytes)
        if not text then return nil, name .. ": " .. why end
        local parsed, bad = M.parseTerms(text)
        if not parsed then return nil, name .. ": " .. bad end
        for _, term in ipairs(parsed) do
            if not seen[term] then
                seen[term] = true
                terms[#terms + 1] = term
            end
        end
    end
    return terms
end

-- cp1252's 0x80-0x9F, by code point. Every other byte is the code point's own: ASCII below 0x80,
-- and Latin-1 from 0xA0.
local CP1252 = {
    [0x20AC] = 0x80, [0x201A] = 0x82, [0x0192] = 0x83, [0x201E] = 0x84, [0x2026] = 0x85,
    [0x2020] = 0x86, [0x2021] = 0x87, [0x02C6] = 0x88, [0x2030] = 0x89, [0x0160] = 0x8A,
    [0x2039] = 0x8B, [0x0152] = 0x8C, [0x017D] = 0x8E, [0x2018] = 0x91, [0x2019] = 0x92,
    [0x201C] = 0x93, [0x201D] = 0x94, [0x2022] = 0x95, [0x2013] = 0x96, [0x2014] = 0x97,
    [0x02DC] = 0x98, [0x2122] = 0x99, [0x0161] = 0x9A, [0x203A] = 0x9B, [0x0153] = 0x9C,
    [0x017E] = 0x9E, [0x0178] = 0x9F,
}

local function utf16le(cps)
    local out = {}
    for _, cp in ipairs(cps) do
        if cp >= 0x10000 then
            local v = cp - 0x10000
            local hi, lo = 0xD800 + math.floor(v / 0x400), 0xDC00 + v % 0x400
            out[#out + 1] = string.char(hi % 256, math.floor(hi / 256), lo % 256, math.floor(lo / 256))
        else
            out[#out + 1] = string.char(cp % 256, math.floor(cp / 256))
        end
    end
    return table.concat(out)
end

local function cp1252(cps)
    local out = {}
    for _, cp in ipairs(cps) do
        local byte = (cp < 0x80 or (cp >= 0xA0 and cp <= 0xFF)) and cp or CP1252[cp]
        if not byte then return nil end
        out[#out + 1] = string.char(byte)
    end
    return table.concat(out)
end

-- A term's byte forms, lowered the way file contents are: UTF-8, UTF-16LE and, when every
-- character has a cp1252 byte, cp1252. An ASCII term's UTF-8 and cp1252 forms are one.
function M.forms(term)
    local cps = assert(codepoints(term), "a term is UTF-8")
    local forms, seen = {}, {}
    for _, form in ipairs({ term, utf16le(cps):lower(), cp1252(cps) or term }) do
        if not seen[form] then
            seen[form] = true
            forms[#forms + 1] = form
        end
    end
    return forms
end

-- A function that says whether bytes hold any of the terms, in any of their forms, ignoring
-- ASCII case. Lowering touches only A-Z bytes, and both sides are lowered alike.
function M.termMatcher(terms)
    local forms = {}
    for _, term in ipairs(terms) do
        for _, form in ipairs(M.forms(term)) do forms[#forms + 1] = form end
    end
    return function(data)
        local lowered = data:lower()
        for _, form in ipairs(forms) do
            if lowered:find(form, 1, true) then return true end
        end
        return false
    end
end

-- ---------------------------------------------------------------------------------------------
-- Addresses

local function isPrivate(a, b)
    return a == 10 or (a == 172 and b >= 16 and b <= 31) or (a == 192 and b == 168)
        or (a == 169 and b == 254)
end

-- Where text first holds a private or link-local IPv4 address or a MAC address, as a byte offset,
-- or nil. An address is four numbers of 1-3 digits, each up to 255, not preceded or followed by a
-- digit. A MAC is six hex pairs, split all by colons or all by hyphens, not inside a longer hex run.
local function firstAddress(text)
    local first
    local init = 1
    while true do
        local s, _, a, b, c, d = text:find(
            "%f[%d](%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)%f[^%d]", init)
        if not s then break end
        a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
        if a <= 255 and b <= 255 and c <= 255 and d <= 255 and isPrivate(a, b) then
            first = s
            break
        end
        init = s + 1
    end
    local mac = text:find("%f[%x]%x%x([:%-])%x%x%1%x%x%1%x%x%1%x%x%1%x%x%f[^%x]")
    if mac and (not first or mac < first) then first = mac end
    return first
end

-- The line where data first holds a private or link-local IPv4 address or a MAC address, or nil.
-- The data is read as it is and again with its NULs taken out, so the ASCII of a UTF-16 file
-- counts too.
function M.addressLine(data)
    local views = { data }
    if data:find("%z") then views[2] = (data:gsub("%z", "")) end
    for _, text in ipairs(views) do
        local at = firstAddress(text)
        if at then
            local _, newlines = text:sub(1, at - 1):gsub("\n", "")
            return newlines + 1
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------------------------
-- What is checked out

-- Each file whose contents hold what `holds` finds, as { path, line }, and each whose path does,
-- as { index }, since printing that path would print what it holds. `holds` returns a line
-- number, true, or nil. Every file is read as bytes and none is skipped for not being text: a
-- term can sit in an image's metadata as easily as in a comment.
function M.scanFiles(paths, holds, read)
    local found = {}
    for i, path in ipairs(paths) do
        if holds(path) then
            found[#found + 1] = { index = i }
        else
            local data = read(path)
            local hit = data and holds(data)
            if hit then
                found[#found + 1] = { path = path, line = type(hit) == "number" and hit or nil }
            end
        end
    end
    return found
end

-- What a scan found, one line each: a file, or the position of a path that can't be printed.
function M.report(found, scope)
    local lines = {}
    for _, f in ipairs(found) do
        if f.path then
            lines[#lines + 1] = "  " .. f.path .. (f.line and (", line " .. f.line) or "")
        else
            lines[#lines + 1] = "  entry " .. f.index .. " of " .. scope
                .. ", whose path holds it, so the path isn't printed"
        end
    end
    return table.concat(lines, "\n")
end

-- ---------------------------------------------------------------------------------------------
-- What commits carry

M.LOG = "-c core.quotepath=off log --pretty=raw --no-decorate --no-show-signature --no-notes"
M.DIFF = " --text --no-color --no-ext-diff --no-textconv --no-renames --src-prefix=a/ --dst-prefix=b/"

local function pathFromHeader(header)
    local len = (#header - 5) / 2
    if len >= 1 and len % 1 == 0 and header:sub(1, 2) == "a/" and header:sub(len + 3, len + 5) == " b/" then
        return header:sub(3, len + 2)
    end
    return header
end

-- Commits from `git log --pretty=raw` output, with -p or without, or, from a plain `git diff`,
-- one commit without a sha: { sha, message = { line }, files = { { path, added = { line } } } }.
-- A file's path is the one it is written to, nil for a delete. A commit publishes its message,
-- the lines it adds and the paths it writes. Removed and context lines were published by an
-- earlier commit, and reading them would refuse the very commit that takes a term out.
function M.parsePatches(output)
    local commits, commit, file, state = {}, nil, nil, "message"
    local function begin(sha)
        commit = { sha = sha, message = {}, files = {} }
        commits[#commits + 1] = commit
        file = nil
    end
    begin(nil)
    for line in (output .. "\n"):gmatch("([^\n]*)\n") do
        if line:sub(1, 7) == "commit " then
            begin(line:match("^commit (%x+)"))
            state = "header"
        elseif state == "header" then
            if line == "" then state = "message" end
        elseif line:sub(1, 11) == "diff --git " then
            file = { header = line:sub(12), added = {} }
            commit.files[#commit.files + 1] = file
            state = "file"
        elseif state == "message" then
            commit.message[#commit.message + 1] = (line:gsub("^    ", ""))
        elseif state == "file" then
            if line:sub(1, 13) == "new file mode" then
                file.new = true
            elseif line:sub(1, 6) == "+++ b/" then
                file.path = line:sub(7)
            elseif line:sub(1, 5) == "+++ \"" then
                file.path = line:sub(5)
            elseif line:sub(1, 2) == "@@" then
                state = "hunk"
            end
        elseif state == "hunk" and line:sub(1, 1) == "+" then
            file.added[#file.added + 1] = line:sub(2)
        end
    end
    local out = {}
    for _, c in ipairs(commits) do
        for _, f in ipairs(c.files) do
            if not f.path and f.new then f.path = pathFromHeader(f.header) end
        end
        if c.sha or #c.files > 0 then out[#out + 1] = c end
    end
    return out
end

local function uniqueShas(commits)
    local shas, seen = {}, {}
    for _, c in ipairs(commits) do
        if c.sha and not seen[c.sha] then
            seen[c.sha] = true
            shas[#shas + 1] = c.sha
        end
    end
    return shas
end
M.uniqueShas = uniqueShas

-- The commits that carry what `holds` finds, once each, as { sha, kind, where }. `holds` returns
-- what it found, or nil. A merge, which `git log -m` lists once per parent, counts once.
function M.commitFindings(commits, holds)
    local found, seen = {}, {}
    for _, c in ipairs(commits) do
        if c.sha and not seen[c.sha] then
            local kind, where = holds(table.concat(c.message, "\n")), "its message"
            if not kind then
                for _, f in ipairs(c.files) do
                    kind = f.path and holds(f.path)
                    if kind then where = "a path it writes"; break end
                    kind = holds(table.concat(f.added, "\n"))
                    if kind then where = "a line it adds"; break end
                end
            end
            if kind then
                seen[c.sha] = true
                found[#found + 1] = { sha = c.sha, kind = kind, where = where }
            end
        end
    end
    return found
end

-- The files of a diff that carry what `holds` finds: { path, kind } for contents, and { index,
-- kind } for a path, which isn't printed.
function M.fileFindings(files, holds)
    local found = {}
    for i, f in ipairs(files) do
        local path = f.path or f.header
        local kind = holds(path)
        if kind then
            found[#found + 1] = { index = i, kind = kind }
        else
            kind = holds(table.concat(f.added, "\n"))
            if kind then found[#found + 1] = { path = path, kind = kind } end
        end
    end
    return found
end

-- (local sha, remote sha or nil for a new branch) for each ref a push updates. Git hands the hook
-- one line per ref: `<local ref> <local sha> <remote ref> <remote sha>`. A delete (the local sha
-- all zeros) publishes nothing, so it is skipped. A sha goes into a git command, so it must be hex.
function M.pushRanges(lines)
    local ranges = {}
    for _, line in ipairs(lines) do
        local parts = {}
        for word in line:gmatch("%S+") do parts[#parts + 1] = word end
        if #parts > 0 then
            if #parts ~= 4 or not parts[2]:match("^%x+$") or not parts[4]:match("^%x+$") then
                return nil, "a pre-push line isn't '<local ref> <sha> <remote ref> <sha>'"
            end
            if not parts[2]:match("^0+$") then
                ranges[#ranges + 1] = {
                    localSha = parts[2],
                    remoteSha = not parts[4]:match("^0+$") and parts[4] or nil,
                }
            end
        end
    end
    return ranges
end

local function objectType(sha)
    return (M.git("cat-file -t " .. sha .. QUIET):match("^(%a+)"))
end

-- What `git log` should list for a pushed ref: the commits the remote lacks. For a new branch, or
-- a remote sha this clone has never fetched, that is every commit no remote-tracking branch has.
function M.revisions(localSha, remoteSha)
    if remoteSha and objectType(remoteSha) == "commit" then
        return remoteSha .. ".." .. localSha
    end
    return localSha .. " --not --remotes"
end

-- The commits in a range, parsed, or nil and why when git's answer isn't whole.
function M.readCommits(revisions, withPatches)
    local commits = M.parsePatches(M.git(M.LOG .. (withPatches and (" -m -p" .. M.DIFF) or "")
        .. " " .. revisions))
    local count = tonumber(M.git("rev-list --count " .. revisions):match("^(%d+)"))
    if not count then return nil, "git can't list the commits in " .. revisions end
    local read = #uniqueShas(commits)
    if read ~= count then
        return nil, "git log listed " .. read .. " of the " .. count .. " commit(s) in " .. revisions
    end
    return commits
end

-- Every file in a commit's tree, parsed from a diff against the empty tree, or nil and why when
-- git's answer isn't whole.
function M.readTree(sha)
    local kind = objectType(sha)
    if kind ~= "commit" and kind ~= "tag" then return nil, sha .. " isn't a commit" end
    local empty = M.git("hash-object -t tree --stdin < " .. (WINDOWS and "NUL" or "/dev/null"))
        :match("^(%x+)")
    if not empty then return nil, "git can't name the empty tree" end
    local diff = M.parsePatches(M.git("-c core.quotepath=off diff" .. M.DIFF .. " " .. empty .. " " .. sha))
    local files = diff[1] and diff[1].files or {}
    local count = #nulSeparated(M.git("ls-tree -r -z --full-tree " .. sha))
    if #files ~= count then
        return nil, "git diff listed " .. #files .. " of the " .. count .. " file(s) in " .. sha
    end
    return files
end

-- ---------------------------------------------------------------------------------------------
-- The commands

local function failed(prefix, why)
    print(prefix .. why)
    return 1
end

local function prePush(lines)
    local P = "pre-push: "
    local ranges, why = M.pushRanges(lines)
    if not ranges then return failed(P, why) end
    local terms, bad = M.loadTerms(M.findDenylists(".", M.gitCommonDir(), M.isFile), M.readFile)
    if not terms then return failed(P, "the site-term check can't run: " .. bad) end
    local matchTerm = #terms > 0 and M.termMatcher(terms) or nil
    if not matchTerm then
        print(P .. "the site-term check is OFF: no terms in a " .. M.DENYLIST
            .. " in this checkout or in the main checkout; addresses and MACs are still checked")
    end
    local function holds(data)
        if matchTerm and matchTerm(data) then return "a site term" end
        if M.addressLine(data) then return "a private address or MAC" end
        return nil
    end

    local findings, commitCount, fileCount = {}, 0, 0
    for _, range in ipairs(ranges) do
        local commits, notWhole = M.readCommits(M.revisions(range.localSha, range.remoteSha), true)
        if not commits then return failed(P, notWhole) end
        commitCount = commitCount + #uniqueShas(commits)
        for _, f in ipairs(M.commitFindings(commits, holds)) do
            findings[#findings + 1] = "  commit " .. f.sha .. ": " .. f.kind .. ", in " .. f.where
        end
        local files, partial = M.readTree(range.localSha)
        if not files then return failed(P, partial) end
        fileCount = fileCount + #files
        for _, f in ipairs(M.fileFindings(files, holds)) do
            findings[#findings + 1] = "  tip " .. range.localSha .. ": " .. (f.path
                and (f.path .. " holds " .. f.kind)
                or ("file " .. f.index .. " in its tree has a path that holds " .. f.kind
                    .. ", so the path isn't printed"))
        end
    end

    local scope = commitCount .. " commit(s), and " .. #ranges .. " tip(s) holding " .. fileCount .. " file(s)"
    if #findings > 0 then
        print(P .. "site data in what this push would publish (" .. scope .. "):\n"
            .. table.concat(findings, "\n"))
        return 1
    end
    print(P .. scope .. ": " .. (matchTerm and "no site term, private address or MAC"
        or "no private address or MAC"))
    return matchTerm and 0 or 3
end

local function messages(range)
    local P = "site-data: "
    if not range:match("^[%w%./_%-]+$") then
        return failed(P, "a revision range is letters, digits and . / _ - only")
    end
    local commits, notWhole = M.readCommits(range, false)
    if not commits then return failed(P, notWhole) end
    local found = M.commitFindings(commits, function(data)
        return M.addressLine(data) and "a private address or MAC" or nil
    end)
    if #found > 0 then
        local shas = {}
        for _, f in ipairs(found) do shas[#shas + 1] = "  " .. f.sha end
        return failed(P, "a private address or MAC in the message of:\n" .. table.concat(shas, "\n"))
    end
    print(P .. #uniqueShas(commits) .. " commit message(s) in " .. range .. ": no private address or MAC")
    return 0
end

function M.main(args)
    if args[1] == "pre-push" and #args == 1 then
        local lines = {}
        for line in io.stdin:lines() do lines[#lines + 1] = (line:gsub("\r$", "")) end
        return prePush(lines)
    elseif args[1] == "messages" and #args == 2 then
        return messages(args[2])
    end
    io.stderr:write("usage: luajit tests/site_data.lua pre-push < <pre-push lines>\n"
        .. "       luajit tests/site_data.lua messages <revision range>\n")
    return 2
end

if type(arg) == "table" and type(arg[0]) == "string"
    and arg[0]:gsub("\\", "/"):match("tests/site_data%.lua$") then
    os.exit(M.main(arg))
end

return M
