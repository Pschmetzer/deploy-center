#!/bin/bash
# Tests for integrations/neovim: headless Neovim against a stand-in `deploys` that answers from fixtures and logs its
# arguments. No network, no real projects. Skipped (exit 0, says so) when nvim is not installed.
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
if ! command -v nvim >/dev/null 2>&1; then echo "skip neovim: nvim is not installed"; exit 0; fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/deploys" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
case "$*" in
  "status --json --no-github")
    [ -n "${FAKE_BROKEN:-}" ] && { echo "Error: no key" >&2; exit 1; }
    echo '[{"platform":"vercel","name":"site","building":false,"state":"READY"},
           {"platform":"render","name":"api","building":false,"state":"build_failed"},
           {"platform":"vercel","name":"app-web","building":false,"state":"READY"},
           {"platform":"vercel","name":"docs-web","building":true,"state":"BUILDING"},
           {"platform":"netlify","name":"site","building":false,"state":"ready"}]' ;;
  "changed --json")
    [ -n "${FAKE_NO_CHANGED:-}" ] && exit 1
    echo '[{"platform":"vercel","name":"app-web","pendingCommits":4},{"platform":"render","name":"api","pendingCommits":1}]' ;;
  "why app-web") echo "app-web: 4 commits wait. Nothing holds it back: deploys deploy app-web" ;;
  "logs render:api"|"logs api") echo "Build failed: missing module" ;;
  "is-live abc1234") echo "abc1234: live on app-web since 10:02"; exit 0 ;;
  "vercel deploy app-web --yes") echo "Started app-web" ;;
  "--version") echo "0.17.1" ;;
  "doctor --json") echo '{"githubLoggedIn":true,"vercelLoggedIn":false,"renderKey":false,"readonly":true}' ;;
  *) echo "unexpected: $*" >&2; exit 2 ;;
esac
SH
chmod +x "$tmp/deploys"
cat > "$tmp/test.lua" <<'LUA'
local fails = 0
local function expect(name, got, want)
  if got == want then print("ok   " .. name) else fails = fails + 1; local m = ("FAIL " .. name .. ": expected [" .. tostring(want) .. "], got [" .. tostring(got) .. "]"):gsub("\n", "\\n"); print(m) end
end
local function log() local f = io.open(os.getenv("FAKE_LOG")); if not f then return "" end; local s = f:read("*a"); f:close(); return s end
local function clear() io.open(os.getenv("FAKE_LOG"), "w"):close() end
local function wait(cond) return vim.wait(5000, cond, 20) end
local function buftext() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end
local msgs = {}
vim.notify = function(m) table.insert(msgs, m) end
local dc = require("deploy-center")
dc.setup({ cli = os.getenv("FAKE_CLI"), lang = "en" })

expect("statusline is empty before the first read", dc.statusline() == "" or dc._state().loading, true)
wait(function() return dc._state().counts ~= nil end)
expect("statusline: failed, building, waiting", dc.statusline(), "✗1 ⚙1 ⏳1")
expect("it reads status without GitHub and changed", log(), "status --json --no-github\nchanged --json\n")

vim.cmd("Deploys")
wait(function() return not dc._state().loading and buftext():find("app%-web") ~= nil end)
local lines = vim.api.nvim_buf_get_lines(0, 3, -1, false)
expect("failed first", lines[1]:match("^✗ api") ~= nil, true)
expect("then building", lines[2]:match("^⚙ docs%-web") ~= nil, true)
expect("then waiting, with its commits", lines[3]:match("^⏳ app%-web.*4 commit%(s%) waiting") ~= nil, true)
expect("a name on two hosts gets its platform", buftext():find("netlify:site", 1, true) ~= nil and buftext():find("vercel:site", 1, true) ~= nil, true)
expect("the list buffer is not modifiable", vim.bo.modifiable, false)

clear()
vim.cmd("DeploysWhy app-web")
wait(function() return buftext():find("Nothing holds it back", 1, true) ~= nil end)
expect(":DeploysWhy shows what the CLI says", buftext():find("4 commits wait", 1, true) ~= nil, true)
expect(":DeploysWhy runs only why", log(), "why app-web\n")
vim.cmd("close")

-- :checkhealth deploy-center: recorded through stand-ins for vim.health
do
  local seen = {}
  local real = vim.health
  local function rec(kind) return function(msg) table.insert(seen, kind .. ":" .. msg) end end
  vim.health = { start = rec("start"), ok = rec("ok"), warn = rec("warn"), error = rec("error") }
  package.loaded["deploy-center.health"] = nil
  clear()
  require("deploy-center.health").check()
  vim.health = real
  local all = table.concat(seen, "\n")
  expect("health: names the CLI and its version", all:find("ok:CLI: ", 1, true) ~= nil and all:find("ok:version 0.17.1", 1, true) ~= nil, true)
  expect("health: the logins it found", all:find("ok:signed in: github", 1, true) ~= nil, true)
  expect("health: observer mode is a warning", all:find("warn:observer mode is on", 1, true) ~= nil, true)
  expect("health: it only reads (--version, doctor)", log(), "--version\ndoctor --json\n")
end

clear()
vim.cmd("DeploysLive abc1234")
wait(function() return buftext():find("live on app-web", 1, true) ~= nil end)
expect(":DeploysLive asks is-live", log(), "is-live abc1234\n")
vim.cmd("close")
clear(); msgs = {}
vim.cmd("DeploysLive nothex!")
expect(":DeploysLive refuses what is not a commit, without the CLI", log() == "" and msgs[1] ~= nil and msgs[1]:find("7 to 40", 1, true) ~= nil, true)

-- Deploy asks first: Cancel starts nothing, Deploy starts the provider's deploy.
clear(); msgs = {}
local asked
vim.fn.confirm = function(q) asked = q; return 2 end
vim.cmd("DeploysDeploy app-web")
expect("deploy asks with the project and host", asked ~= nil and asked:find("app-web (vercel)", 1, true) ~= nil, true)
expect("Cancel starts nothing", log(), "")
vim.fn.confirm = function() return 1 end
vim.cmd("DeploysDeploy app-web")
wait(function() return log():find("vercel deploy app-web --yes", 1, true) ~= nil and log():find("changed --json", 1, true) ~= nil end)
expect("Deploy runs the provider's deploy, then reads again", log(), "vercel deploy app-web --yes\nstatus --json --no-github\nchanged --json\n")
expect("it says it started", table.concat(msgs, "|"):find("Started: app-web", 1, true) ~= nil, true)

clear(); msgs = {}
vim.cmd("DeploysDeploy nope")
wait(function() return #msgs > 0 end)
expect("an unknown project is named, nothing deployed", log():find("deploy nope", 1, true) == nil and msgs[1]:find("No project named nope", 1, true) ~= nil, true)

expect("completion offers the refs", table.concat(dc.complete("app"), ","), "app-web")

-- German.
dc.setup({ lang = "de" }); vim.fn.confirm = function(q) asked = q; return 2 end
vim.cmd("DeploysDeploy app-web")
expect("German question", asked:find("jetzt in Produktion deployen", 1, true) ~= nil, true)

-- A CLI that gives no list.
dc._reset(); dc.setup({ lang = "en" }); vim.env.FAKE_BROKEN = "1"
local done
dc.refresh(function(ok) done = ok end); wait(function() return done ~= nil end)
expect("a failed read says so", done == false and dc._state().error:find("could not read", 1, true) ~= nil, true)
vim.env.FAKE_BROKEN = nil

-- changed fails: live rows say waiting was not read.
dc._reset(); vim.env.FAKE_NO_CHANGED = "1"; done = nil
dc.refresh(function(ok) done = ok end); wait(function() return done ~= nil end)
expect("without changed, nothing counts as waiting", dc.statusline(), "✗1 ⚙1")
vim.env.FAKE_NO_CHANGED = nil

-- No CLI at all.
dc._reset(); dc.setup({ cli = "/nonexistent/deploys" }); vim.env.DEPLOYS = nil; vim.env.PATH = "/nonexistent"; msgs = {}
vim.cmd("Deploys")
expect("no CLI: it says how to fix it", (msgs[1] or ""):find("CLI was not found", 1, true) ~= nil, true)

vim.cmd((fails == 0) and "qa!" or "cq!")
LUA
FAKE_LOG="$tmp/log" FAKE_CLI="$tmp/deploys" nvim --headless --clean -u NONE \
  --cmd "set rtp^=$PWD/neovim" --cmd "runtime plugin/deploy-center.lua" -c "luafile $tmp/test.lua" 2>&1 | tr -d '\r' | grep -E '^(ok|FAIL) '
rc="${PIPESTATUS[0]}"
# The :help page: helptags builds its tags without an error (in a copy, so no tags file lands in the repo).
mkdir -p "$tmp/help" && cp neovim/doc/deploy-center.txt "$tmp/help/"
herr="$(nvim --headless --clean -u NONE -c "helptags $tmp/help" -c "qa!" 2>&1)"
if [ -z "$herr" ] && grep -q '^:DeploysDeploy' "$tmp/help/tags" && grep -q '^deploy-center-statusline' "$tmp/help/tags"; then
  echo "ok   :help deploy-center builds its tags"
else echo "FAIL :help deploy-center: ${herr:-tags missing}"; rc=1; fi
exit "$rc"
