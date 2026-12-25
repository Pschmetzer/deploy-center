-- Deploy Center for Neovim: what waits, what builds and what failed, from the `deploys` CLI.
-- Reads with `deploys status --json --no-github` and `deploys changed --json`, like the SwiftBar plugin and the prompt
-- segment. The only command that starts anything is :DeploysDeploy, and it asks first. Neovim 0.9 or newer.
local M = {}

local opts = { cli = nil, lang = nil, refresh = 300, timeout = 60 }
local state = { projects = nil, counts = nil, at = 0, tried = 0, loading = false, error = nil }

local function lang()
  local l = opts.lang or vim.env.DEPLOYS_LANG or vim.v.lang or ""
  return l:sub(1, 2) == "de" and "de" or "en"
end

-- Every text a person sees, in English and German.
local function L(en, de) return lang() == "de" and de or en end

local function executable(p) return p and p ~= "" and vim.fn.executable(p) == 1 end

-- The CLI: setup({cli}), then $DEPLOYS, then the one inside the app, then `deploys` on PATH.
function M.cli()
  if executable(opts.cli) then return opts.cli end
  if executable(vim.env.DEPLOYS) then return vim.env.DEPLOYS end
  for _, p in ipairs({ "/Applications/Deploy Center.app/Contents/Resources/deploys",
    vim.fn.expand("~/Applications/Deploy Center.app/Contents/Resources/deploys") }) do
    if executable(p) then return p end
  end
  local path = vim.env.PATH or ""
  for _, d in ipairs({ "/opt/homebrew/bin", "/usr/local/bin" }) do
    if not path:find(d, 1, true) then path = path .. ":" .. d end
  end
  for d in path:gmatch("[^:]+") do
    if executable(d .. "/deploys") then return d .. "/deploys" end
  end
  return nil
end

local function notify(msg, level) vim.notify("Deploy Center: " .. msg, level or vim.log.levels.INFO) end

local function missing()
  notify(L("Deploy Center's CLI was not found. Install the app, or set cli in setup() or $DEPLOYS.",
    "Die CLI von Deploy Center wurde nicht gefunden. Installier die App oder setz cli in setup() oder $DEPLOYS."),
    vim.log.levels.ERROR)
end

-- Runs the CLI with args, without a terminal, and calls done(code, stdout, stderr). Stops it after `timeout` seconds.
local function run(args, done, timeout)
  local bin = M.cli()
  if not bin then missing(); return false end
  local out, err, finished, timed_out = {}, {}, false, false
  local cmd = { bin }
  vim.list_extend(cmd, args)
  local ok, id = pcall(vim.fn.jobstart, cmd, {
    stdout_buffered = true, stderr_buffered = true, stdin = "null",
    env = { NO_COLOR = "1", CLICOLOR_FORCE = "" },
    on_stdout = function(_, data) out = data or {} end,
    on_stderr = function(_, data) err = data or {} end,
    on_exit = function(_, code)
      finished = true
      -- Stopped by the time limit below: exit 124 (as timeout(1)), so a caller can tell "no answer" from "refused".
      if timed_out then
        vim.schedule(function() done(124, table.concat(out, "\n"), L("no answer in time", "keine Antwort in der Zeit")) end)
        return
      end
      vim.schedule(function() done(code, table.concat(out, "\n"), table.concat(err, "\n")) end)
    end,
  })
  if not ok or id <= 0 then
    done(127, "", L("could not start ", "konnte nicht starten: ") .. bin)
    return false
  end
  local timer = vim.loop.new_timer()
  timer:start((timeout or opts.timeout) * 1000, 0, function()
    timer:close()
    if not finished then timed_out = true; vim.schedule(function() vim.fn.jobstop(id) end) end
  end)
  return true
end

local function decode(s)
  local ok, v = pcall(vim.json.decode, s ~= "" and s or "null")
  if ok and type(v) == "table" then return v end
  return nil
end

-- The phase the CLI gives decides (CRASHED, UNHEALTHY, ABANDONED and rejected are failed too); else the raw state.
local failed_words = { "fail", "error", "crash", "unhealthy", "degraded", "abandon", "reject" }
local function is_failed(p)
  if type(p.phase) == "string" then return p.phase == "failed" end
  local s = tostring(p.state or ""):lower()
  for _, w in ipairs(failed_words) do if s:find(w, 1, true) then return true end end
  return false
end

-- One row per project: failed first, then building, then waiting, then live; each by name.
-- `complete` is false when `changed` exited with an error: its list then leaves projects out.
local function merge(status, changed, complete)
  local waiting, known = {}, complete and changed ~= nil
  for _, c in ipairs(changed or {}) do
    if type(c) == "table" and c.platform and c.name then waiting[c.platform .. ":" .. c.name] = c end
  end
  local list, seen = {}, {}
  for _, s in ipairs(status) do
    if type(s) == "table" and s.name and s.platform then
      local w = waiting[s.platform .. ":" .. s.name]
      local p = { name = s.name, platform = s.platform, ref = s.name }
      if is_failed(s) then p.kind, p.rank = "failed", 1
      elseif s.building == true then p.kind, p.rank = "building", 2
      elseif w then
        p.kind, p.rank = "waiting", 3
        p.commits = type(w.pendingCommits) == "number" and w.pendingCommits or nil
        local sha = type(w.headSha) == "string" and w.headSha or ""
        p.sha = sha:match("^%x%x%x%x%x%x%x+$") and #sha <= 40 and sha or nil
      else p.kind, p.rank = "live", 4 end
      p.waitKnown = known
      seen[s.name] = (seen[s.name] or 0) + 1
      table.insert(list, p)
    end
  end
  -- A name on two hosts: the CLI takes platform:name.
  for _, p in ipairs(list) do if seen[p.name] > 1 then p.ref = p.platform .. ":" .. p.name end end
  table.sort(list, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.name ~= b.name then return a.name < b.name end
    return a.platform < b.platform
  end)
  local counts = { failed = 0, building = 0, waiting = 0, live = 0 }
  for _, p in ipairs(list) do counts[p.kind] = counts[p.kind] + 1 end
  return list, counts
end

local listeners = {}

-- Reads the projects again; calls cb(ok) when done. A second call while one runs only adds its callback.
function M.refresh(cb)
  if cb then table.insert(listeners, cb) end
  if state.loading then return end
  state.loading = true
  local function finish(ok)
    state.loading = false
    local l = listeners; listeners = {}
    for _, f in ipairs(l) do f(ok) end
    pcall(vim.cmd, "redrawstatus")
  end
  local started = run({ "status", "--json", "--no-github" }, function(code, out)
    local status = decode(out)
    if not status or (code ~= 0 and #status == 0) then
      state.error = L("could not read the projects (run deploys status in a terminal to see why)",
        "konnte die Projekte nicht lesen (deploys status im Terminal zeigt, warum)")
      return finish(false)
    end
    run({ "changed", "--json" }, function(ccode, cout)
      state.projects, state.counts = merge(status, decode(cout), ccode == 0)
      state.at, state.error = os.time(), nil
      finish(true)
    end)
  end)
  if not started then finish(false) end
end

-- For a statusline: "✗1 ⚙1 ⏳3", nothing when everything is live. Never waits: it shows the last result and starts a
-- refresh in the background when that is older than `refresh` seconds.
function M.statusline()
  -- One try per `refresh` seconds, also when the CLI is missing or fails: a statusline is drawn very often.
  if not state.loading and os.time() - state.tried >= opts.refresh then
    state.tried = os.time()
    if M.cli() then M.refresh() end
  end
  local c = state.counts
  if not c then return "" end
  local parts = {}
  if c.failed > 0 then table.insert(parts, "✗" .. c.failed) end
  if c.building > 0 then table.insert(parts, "⚙" .. c.building) end
  if c.waiting > 0 then table.insert(parts, "⏳" .. c.waiting) end
  return table.concat(parts, " ")
end

-- A scratch window with text; `q` closes it.
local function show(title, text)
  vim.cmd("botright new")
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "wipe", false
  pcall(vim.api.nvim_buf_set_name, buf, "deploys://" .. title .. "#" .. buf)
  local lines = vim.split(text, "\n", { plain = true })
  while #lines > 0 and lines[#lines] == "" do table.remove(lines) end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.keymap.set("n", "q", "<cmd>bwipeout<cr>", { buffer = buf, nowait = true, desc = L("Close", "Schließen") })
  return buf
end

local function text_of(code, out, err)
  local t = out ~= "" and out or err
  if t == "" then t = L("(no output, exit ", "(keine Ausgabe, Exit ") .. code .. ")" end
  return t
end

function M.why(ref)
  run({ "why", ref }, function(code, out, err) show("why", text_of(code, out, err)) end)
end

function M.log(ref)
  run({ "logs", ref }, function(code, out, err) show("logs", text_of(code, out, err)) end)
end

-- Whether a commit or pull request is live yet; without one, the HEAD of the current directory's repo.
function M.is_live(ref)
  if not ref or ref == "" then
    local head = vim.fn.systemlist({ "git", "rev-parse", "HEAD" })
    if vim.v.shell_error ~= 0 or not head[1] then
      return notify(L("Not in a git repo. Give a commit or #42: :DeploysLive abc1234",
        "Kein Git-Repo. Gib einen Commit oder #42 an: :DeploysLive abc1234"), vim.log.levels.WARN)
    end
    ref = head[1]
  end
  if not (ref:match("^%x%x%x%x%x%x%x+$") and #ref <= 40) and not ref:match("^#%d+$") then
    return notify(L("A commit (7 to 40 hex characters) or #42", "Ein Commit (7 bis 40 Hex-Zeichen) oder #42"), vim.log.levels.WARN)
  end
  run({ "is-live", ref }, function(code, out, err) show("is-live", text_of(code, out, err)) end)
end

local function find(ref)
  for _, p in ipairs(state.projects or {}) do
    if p.ref == ref or p.platform .. ":" .. p.name == ref then return p end
  end
  for _, p in ipairs(state.projects or {}) do if p.name == ref then return p end end
  return nil
end

-- `sha` of the waiting head when the host can deploy a given commit, else nil.
local function pinned(p, done)
  if not p.sha then return done(nil) end
  run({ "providers", "--json" }, function(_, out)
    for _, h in ipairs(decode(out) or {}) do
      if type(h) == "table" and (h.id or h.name) == p.platform and type(h.caps) == "table" and h.caps.sha == true then
        return done(p.sha)
      end
    end
    done(nil)
  end)
end

-- Asks first, then `deploys <platform> deploy <name>`: production builds what is on the project's branch.
function M.deploy(ref)
  local function ask(p, sha)
    local q = L(("Deploy %s (%s) to production now?\nIt builds what is on its branch."):format(p.name, p.platform),
      ("%s (%s) jetzt in Produktion deployen?\nEs baut, was auf seinem Branch liegt."):format(p.name, p.platform))
    if sha then
      q = L(("Deploy %s (%s) to production now?\nIt builds commit %s."):format(p.name, p.platform, sha:sub(1, 7)),
        ("%s (%s) jetzt in Produktion deployen?\nEs baut Commit %s."):format(p.name, p.platform, sha:sub(1, 7)))
    end
    if vim.fn.confirm(q, L("&Deploy\n&Cancel", "&Deployen\n&Abbrechen"), 2) ~= 1 then
      return notify(L("Nothing was started.", "Nichts wurde gestartet."))
    end
    notify(L("Starting ", "Starte ") .. p.name .. " …")
    run({ p.platform, "deploy", p.name, "--yes", sha and "--sha" or nil, sha }, function(code, out, err)
      if code == 0 then
        notify(L("Started: ", "Gestartet: ") .. p.name .. ". " .. L("Refresh with r in :Deploys.", "Mit r in :Deploys neu laden."))
      elseif code == 124 then
        -- Stopped after 300 s: the host may have started the build all the same. Not "did not start".
        notify(p.name .. ": " .. L("no answer after 300 s; it may have started. Look in :Deploys before you start it again.",
          "keine Antwort nach 300 s; vielleicht ist es gestartet. Schau in :Deploys, bevor du es noch einmal startest."),
          vim.log.levels.WARN)
      else
        local last = vim.trim(err ~= "" and err or out)
        last = last:match("([^\n]*)$") or last
        notify(p.name .. ": " .. (last ~= "" and last or L("did not start (exit ", "nicht gestartet (Exit ") .. code .. ")"),
          vim.log.levels.ERROR)
      end
      M.refresh()
    end, 300)
  end
  local function go(p) pinned(p, function(sha) vim.schedule(function() ask(p, sha) end) end) end
  -- Always read again: the commit that is asked about must be the one waiting now.
  M.refresh(function(ok)
    local q = ok and find(ref)
    if q then go(q) else notify(L("No project named ", "Kein Projekt namens ") .. ref, vim.log.levels.WARN) end
  end)
end

local function label(p)
  if p.kind == "failed" then return "✗", L("failed", "fehlgeschlagen") end
  if p.kind == "building" then return "⚙", L("building", "baut") end
  if p.kind == "waiting" then
    if p.commits then return "⏳", L(p.commits .. " commit(s) waiting", p.commits .. " Commit(s) warten") end
    return "⏳", L("waiting", "wartet")
  end
  return "✓", p.waitKnown and L("live", "live") or L("live (waiting not read)", "live (Wartendes nicht gelesen)")
end

local function render(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  local lines, rows = {}, {}
  local seg = M.statusline()
  table.insert(lines, "Deploy Center" .. (seg ~= "" and ("  " .. seg) or ""))
  table.insert(lines, L("<CR> actions · d deploy · w why · l log · r refresh · q close",
    "<CR> Aktionen · d deployen · w warum · l Log · r neu laden · q schließen"))
  table.insert(lines, "")
  if state.error then table.insert(lines, state.error)
  elseif not state.projects then table.insert(lines, L("Reading …", "Lese …"))
  elseif #state.projects == 0 then table.insert(lines, L("No projects.", "Keine Projekte."))
  else
    local w = 0
    for _, p in ipairs(state.projects) do w = math.max(w, #p.ref) end
    for _, p in ipairs(state.projects) do
      local icon, text = label(p)
      table.insert(lines, ("%s %-" .. w .. "s  %-10s %s"):format(icon, p.ref, p.platform, text))
      rows[#lines] = p
    end
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  M._rows = M._rows or {}
  M._rows[buf] = rows
end

local function row_at(buf)
  local rows = (M._rows or {})[buf] or {}
  return rows[vim.api.nvim_win_get_cursor(0)[1]]
end

-- :Deploys, the list.
function M.open()
  if not M.cli() then return missing() end
  vim.cmd("botright new")
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "wipe", false
  vim.bo[buf].filetype = "deploys"
  pcall(vim.api.nvim_buf_set_name, buf, "deploys://projects")
  render(buf)
  local function k(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, desc = desc }) end
  local function on_row(fn) return function() local p = row_at(buf); if p then fn(p) end end end
  k("q", "<cmd>bwipeout<cr>", L("Close", "Schließen"))
  k("r", function() M.refresh(function() render(buf) end); render(buf) end, L("Refresh", "Neu laden"))
  k("w", on_row(function(p) M.why(p.ref) end), L("Why is it not live?", "Warum ist es nicht live?"))
  k("l", on_row(function(p) M.log(p.ref) end), L("Build log", "Build-Log"))
  k("d", on_row(function(p) M.deploy(p.ref) end), L("Deploy (asks first)", "Deployen (fragt vorher)"))
  k("<CR>", on_row(function(p)
    local items = {
      { L("Why is it not live?", "Warum ist es nicht live?"), function() M.why(p.ref) end },
      { L("Build log", "Build-Log"), function() M.log(p.ref) end },
      { L("Deploy to production … (asks first)", "In Produktion deployen … (fragt vorher)"), function() M.deploy(p.ref) end },
    }
    vim.ui.select(items, { prompt = p.ref, format_item = function(i) return i[1] end },
      function(choice) if choice then choice[2]() end end)
  end), L("Actions", "Aktionen"))
  vim.api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, callback = function() if M._rows then M._rows[buf] = nil end end })
  M.refresh(function() render(buf) end)
end

-- Project names from the last list, for completion.
function M.complete(lead)
  local out = {}
  for _, p in ipairs(state.projects or {}) do
    if p.ref:sub(1, #lead) == lead then table.insert(out, p.ref) end
  end
  return out
end

function M.setup(o)
  opts = vim.tbl_extend("force", opts, o or {})
end

-- For tests: forget what was read.
function M._reset() state = { projects = nil, counts = nil, at = 0, tried = 0, loading = false, error = nil }; listeners = {} end
function M._state() return state end

return M
