-- No private network address or MAC address reaches this public repository.
--
-- The list-free half of the site-data check (tests/site_data.lua), so it runs in CI, where no
-- local/site-terms.txt exists. A private or link-local IPv4 address (10/8, 172.16/12,
-- 192.168/16, 169.254/16) or a MAC address, in a file git tracks or is about to, or in its path,
-- fails it. What HEAD legitimately has passes: loopback, multicast and the documentation range
-- 192.0.2.x, none of which is private. HEAD has no MAC, so none passes.
--
-- A finding names the file and the line, never the address. The addresses below are assembled
-- when the suite runs, so this file holds none of them.
--
-- Critical-lane, and run in a process of its own by CI's gate, before any other suite, and by
-- .githooks/pre-push. CI's gate also runs `luajit tests/site_data.lua messages`, which checks the
-- PR's commit messages for the same addresses.

local H = require("tests.harness")
local S = require("tests.site_data")

local function ip(a, b, c, d) return table.concat({ a, b, c, d }, ".") end
local function mac(sep, ...) return table.concat({ ... }, sep) end

local function setOf(list)
    local set = {}
    for _, item in ipairs(list) do set[item] = true end
    return function(path) return set[path] == true end
end

local function utf16le(text)
    return "\255\254" .. text:gsub(".", "%0\0")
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
            H.isTrue(names("tests/test_no_site_addresses.lua"), "this suite should be scanned too")
        end,
    },
    {
        name = "private and link-local IPv4 addresses are found, at the edges of each range",
        fn = function()
            -- The disarmed control: a check passes just as happily when its matching is broken.
            local found = {
                ip(10, 0, 0, 1), ip(10, 255, 255, 255), ip(172, 16, 0, 1), ip(172, 31, 255, 254),
                ip(192, 168, 0, 1), ip(192, 168, 255, 255), ip(169, 254, 0, 1), ip(169, 254, 255, 254),
            }
            for i, address in ipairs(found) do
                H.equal(S.addressLine("host = " .. address .. "\n"), 1, "private case " .. i)
                H.equal(S.addressLine(address), 1, "private case " .. i .. ", alone")
            end
            -- In running text, past other numbers, and on the right line.
            H.equal(S.addressLine("at v" .. ip(10, 1, 2, 3) .. ", then"), 1)
            H.equal(S.addressLine(ip(1, 10, 1, 2) .. ".3"), 1, "a private address after a digit and a dot")
            H.equal(S.addressLine("one\ntwo\n" .. ip(192, 168, 1, 20) .. ":80\n"), 3)
        end,
    },
    {
        name = "loopback, multicast, documentation and public addresses pass, and so do near misses",
        fn = function()
            local passes = {
                ip(127, 0, 0, 1), ip(224, 0, 0, 251), ip(239, 255, 255, 250), ip(192, 0, 2, 10),
                ip(172, 15, 0, 1), ip(172, 32, 0, 1), ip(192, 169, 0, 1), ip(169, 253, 0, 1),
                ip(11, 0, 0, 1), ip(110, 1, 2, 3), ip(210, 10, 0, 1), ip(10, 0, 0, 256),
                ip(10, 0, 0, 1000), ip(1000, 10, 0, 1), "10.0.1", "version 1.0.12", "192.0.2.x",
            }
            for i, text in ipairs(passes) do
                H.equal(S.addressLine(text), nil, "passing case " .. i)
            end
        end,
    },
    {
        name = "MAC addresses are found, by colons or hyphens, in any case",
        fn = function()
            local found = {
                mac(":", "02", "00", "5e", "10", "00", "01"), mac("-", "02", "00", "5E", "10", "00", "01"),
                mac(":", "FF", "FF", "FF", "FF", "FF", "FF"), mac(":", "00", "00", "00", "00", "00", "00"),
            }
            for i, address in ipairs(found) do
                H.equal(S.addressLine("mac " .. address .. ";"), 1, "MAC case " .. i)
            end
            local passes = {
                mac(":", "02", "00", "5e", "10", "00") .. "-01",   -- mixed separators
                mac(":", "02", "00", "5e", "10", "00"),            -- five pairs
                mac(":", "2", "0", "5", "1", "0", "1"),            -- single digits
                mac(":", "102", "00", "5e", "10", "00", "01"),     -- a longer hex run
                "12:34:56",
            }
            for i, text in ipairs(passes) do
                H.equal(S.addressLine(text), nil, "passing MAC case " .. i)
            end
        end,
    },
    {
        name = "an address in a UTF-16 file is found",
        fn = function()
            H.equal(S.addressLine(utf16le("host = " .. ip(10, 0, 0, 7) .. "\r\n")), 1)
            H.equal(S.addressLine(utf16le("a\r\nb " .. mac("-", "02", "00", "00", "00", "00", "09"))), 2)
            H.equal(S.addressLine(utf16le("host = " .. ip(127, 0, 0, 1))), nil)
        end,
    },
    {
        name = "an address in a path is found, and that path isn't printed",
        fn = function()
            local leaky = "notes/" .. ip(10, 0, 0, 9) .. ".txt"
            local contents = { ["clean.md"] = "nothing here\n", [leaky] = "nothing here\n",
                               ["docs/leaky.md"] = "line one\nhost " .. ip(172, 20, 0, 1) .. "\n" }
            local found = S.scanFiles({ "clean.md", leaky, "docs/leaky.md" }, S.addressLine,
                function(path) return contents[path] end)
            H.count(found, 2)
            H.equal(found[1].index, 2)
            H.equal(found[2].path, "docs/leaky.md")
            H.equal(found[2].line, 2)
            local report = S.report(found, "the files scanned")
            H.isTrue(report:find("docs/leaky.md, line 2", 1, true), report)
            H.isTrue(report:find("entry 2 of the files scanned", 1, true), report)
            H.equal(S.addressLine(report), nil, "the report should hold no address")
        end,
    },
    {
        name = "the commit-message check finds an address in a message, and names only the commit",
        fn = function()
            local tree = string.rep("f", 40)
            local function commit(sha, ...)
                return table.concat({ "commit " .. sha, "tree " .. tree, "", ... }, "\n")
            end
            local log = table.concat({
                commit("c0ffee", "    fix: clean message", "    "),
                commit("decaf0", "    test: against " .. ip(192, 168, 7, 7), ""),
                commit("bad5ed", "    chore: the unit at " .. mac(":", "02", "00", "00", "00", "00", "05")),
                commit("face00", "    docs: loopback " .. ip(127, 0, 0, 1) .. " and 192.0.2.x"),
            }, "\n") .. "\n"
            local found = S.commitFindings(S.parsePatches(log), function(data)
                return S.addressLine(data) and "an address" or nil
            end)
            H.count(found, 2)
            H.equal(found[1].sha, "decaf0")
            H.equal(found[2].sha, "bad5ed")
        end,
    },
    {
        name = "no tracked file, or its path, holds a private or link-local IPv4 address or a MAC address",
        fn = function()
            local found = S.scanFiles(S.trackedFiles(), S.addressLine, S.readFile)
            if #found > 0 then
                error("a private address or a MAC address in a public repo, in:\n"
                    .. S.report(found, "`git ls-files`, then the untracked files"), 0)
            end
        end,
    },
}
