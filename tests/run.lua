-- Test runner. Run from the repository root:
--
--   luajit tests/run.lua                          every suite
--   luajit tests/run.lua tests.test_no_site_data  only the suites named
--
-- Exits non-zero if any test fails, if a suite fails to load, or if a suite has
-- no test that passed or failed: one whose only results are SKIPs proves
-- nothing, so it can't make gate green. A SKIP beside passes is shown, on its
-- line and in the summary, and never counted as a pass. A guard runs in a
-- process of its own (CI's gate, before the full run, and .githooks/pre-push),
-- where no other suite can patch os.exit or the harness under it.

package.path = "./?.lua;./?/init.lua;" .. package.path

local SUITES = {
    "tests.test_smoke",
    "tests.test_frame",
    "tests.test_protocol",
    "tests.test_mapping",
    "tests.test_state",
    "tests.test_transport",
    "tests.test_session",
    "tests.test_manifest",
    "tests.test_proxy",
    "tests.test_driver",
    "tests.test_vectors",
    "tests.test_no_site_data",
    "tests.test_no_site_addresses",
}
if arg and arg[1] then SUITES = { unpack(arg) } end

local GREEN, RED, YELLOW, DIM, RESET = "\27[32m", "\27[31m", "\27[33m", "\27[2m", "\27[0m"
if os.getenv("NO_COLOR") then GREEN, RED, YELLOW, DIM, RESET = "", "", "", "", "" end

local passed, failed, failures, skips = 0, 0, {}, {}
local out = print   -- suites replace the global print; keep our own

for _, suiteName in ipairs(SUITES) do
    local ok, suite = pcall(require, suiteName)
    if not ok or type(suite) ~= "table" then
        failed = failed + 1
        table.insert(failures, { name = suiteName, err = "failed to load: " .. tostring(suite) })
        out(RED .. "LOAD FAIL" .. RESET .. "  " .. suiteName)
    else
        out(DIM .. suiteName .. RESET)
        local decided = 0
        for _, test in ipairs(suite) do
            local testOk, err = pcall(test.fn)
            _G.print = out
            if testOk then
                passed = passed + 1
                decided = decided + 1
                out("  " .. GREEN .. "pass" .. RESET .. "  " .. test.name)
            elseif type(err) == "table" and err.skip then
                -- H.skip: a check that could not run says so, here and in the
                -- summary. It is never counted as a pass.
                table.insert(skips, { name = suiteName .. " / " .. test.name, why = err.skip })
                out("  " .. YELLOW .. "SKIP" .. RESET .. "  " .. test.name)
                out("        " .. tostring(err.skip))
            else
                failed = failed + 1
                decided = decided + 1
                table.insert(failures, { name = suiteName .. " / " .. test.name, err = err })
                out("  " .. RED .. "FAIL" .. RESET .. "  " .. test.name)
                out("        " .. tostring(err))
            end
        end
        if decided == 0 then
            failed = failed + 1
            local why = #suite == 0 and "it has no tests" or "its only results are SKIPs"
            table.insert(failures, { name = suiteName, err = "no test passed or failed: " .. why })
            out("  " .. RED .. "FAIL" .. RESET .. "  no test passed or failed: " .. why)
        end
    end
end

if passed + failed == 0 then
    failed = 1
    table.insert(failures, { name = "tests/run.lua", err = "no test passed or failed" })
end

out("")
local summary = passed .. " passed, " .. failed .. " failed"
if #skips > 0 then summary = summary .. ", " .. #skips .. " skipped" end
for _, s in ipairs(skips) do
    out("  " .. YELLOW .. "skipped" .. RESET .. " " .. s.name .. ": " .. tostring(s.why))
end
if failed == 0 then
    out(GREEN .. summary .. RESET)
    os.exit(0)
else
    out(RED .. summary .. RESET)
    for _, f in ipairs(failures) do
        out("  " .. RED .. f.name .. RESET .. ": " .. tostring(f.err))
    end
    os.exit(1)
end
