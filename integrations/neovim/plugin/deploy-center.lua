-- Commands for Deploy Center. Nothing runs until one is used; :DeploysDeploy asks before it starts anything.
if vim.g.loaded_deploy_center then return end
vim.g.loaded_deploy_center = true

local function dc() return require("deploy-center") end
local function complete(lead) return dc().complete(lead) end

vim.api.nvim_create_user_command("Deploys", function() dc().open() end, { desc = "Deploy Center: what waits, builds and failed" })
vim.api.nvim_create_user_command("DeploysWhy", function(a) dc().why(a.args) end,
  { nargs = 1, complete = complete, desc = "Deploy Center: why a project is not live" })
vim.api.nvim_create_user_command("DeploysLog", function(a) dc().log(a.args) end,
  { nargs = 1, complete = complete, desc = "Deploy Center: the newest build log" })
vim.api.nvim_create_user_command("DeploysLive", function(a) dc().is_live(a.args) end,
  { nargs = "?", desc = "Deploy Center: is this commit (or #PR) live yet?" })
vim.api.nvim_create_user_command("DeploysDeploy", function(a) dc().deploy(a.args) end,
  { nargs = 1, complete = complete, desc = "Deploy Center: deploy a project to production (asks first)" })
