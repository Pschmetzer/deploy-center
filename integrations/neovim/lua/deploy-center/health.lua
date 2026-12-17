-- :checkhealth deploy-center — is the CLI there, does it answer, are jq and a login there? Reads only: it runs
-- `deploys --version` and `deploys doctor --json` and starts nothing.
local M = {}

local h = vim.health
local start = h.start or h.report_start
local ok = h.ok or h.report_ok
local warn = h.warn or h.report_warn
local err = h.error or h.report_error

local function run(cmd)
  local out = vim.fn.system(cmd)
  return vim.v.shell_error, out
end

function M.check()
  start("Deploy Center")
  if vim.fn.has("nvim-0.9") == 1 then ok("Neovim 0.9 or newer") else err("Neovim 0.9 or newer is needed") end

  local dc = require("deploy-center")
  local bin = dc.cli()
  if not bin then
    err("the deploys CLI was not found", { "Install the app, or set cli in setup(), or $DEPLOYS" })
    return
  end
  ok("CLI: " .. bin)

  local code, ver = run({ bin, "--version" })
  if code == 0 then ok("version " .. vim.trim(ver)) else err("`deploys --version` failed (exit " .. code .. ")") end

  if vim.fn.executable("jq") == 1 then ok("jq is installed") else warn("jq is not installed", { "The CLI needs jq: brew install jq" }) end

  local dcode, dout = run({ bin, "doctor", "--json" })
  local parsed, d = pcall(vim.json.decode, dout)
  if dcode ~= 0 and not (parsed and type(d) == "table") then
    warn("`deploys doctor` did not answer (exit " .. dcode .. ")")
    return
  end
  if not parsed or type(d) ~= "table" then warn("`deploys doctor --json` did not print JSON"); return end
  local logins = {}
  for _, k in ipairs({ "githubLoggedIn", "vercelLoggedIn", "renderKey", "gitlabLoggedIn" }) do
    if d[k] == true then logins[#logins + 1] = (k:gsub("LoggedIn$", ""):gsub("Key$", "")) end
  end
  if #logins > 0 then ok("signed in: " .. table.concat(logins, ", ")) else warn("no platform login found", { "Set a key or log in: deploys doctor" }) end
  if d.readonly == true then warn("observer mode is on: commands that change something are refused") end
end

return M
