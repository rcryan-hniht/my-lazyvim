---@class overseer.TmuxStrategyOpts
---@field direction? "horizontal"|"vertical" Horizontal = split right (-h), Vertical = split bottom (-v)
---@field size? string|number Pane size, e.g. "40%" or 30
---@field focus? boolean Focus the runner pane after dispatching (default: false)
---@field clear? boolean Clear pane before running new command (default: true)
---@field pane_name? string Title for the runner pane (default: "Overseer")

---@class overseer.TmuxStrategy : overseer.Strategy
---@field opts overseer.TmuxStrategyOpts
---@field task nil|overseer.Task
---@field pane_id nil|string
---@field _fallback nil|overseer.Strategy
local TmuxStrategy = {}

---@param opts? overseer.TmuxStrategyOpts
---@return overseer.Strategy
function TmuxStrategy.new(opts)
  opts = opts or {}
  local direction = opts.direction or "horizontal"
  local default_size = (direction == "vertical") and "30%" or "40%"

  local self = {
    opts = vim.tbl_deep_extend("force", {
      direction = direction,
      size = opts.size or default_size,
      focus = false,
      clear = true,
      pane_name = "Overseer",
    }, opts),
    task = nil,
    pane_id = nil,
    _fallback = nil,
  }
  setmetatable(self, { __index = TmuxStrategy })
  return self
end

function TmuxStrategy:reset()
  if self._fallback then
    self._fallback:reset()
  end
  self.task = nil
end

function TmuxStrategy:get_bufnr()
  if self._fallback then
    return self._fallback:get_bufnr()
  end
  return nil
end

local function find_overseer_pane()
  local panes_out = vim.fn.system({ "tmux", "list-panes", "-F", "#{pane_id}:#{@is_overseer}" })
  if vim.v.shell_error ~= 0 then
    return nil
  end
  for line in vim.gsplit(panes_out, "\n", { trimempty = true }) do
    local id, is_ov = line:match("^([^:]+):(.*)$")
    if is_ov == "1" then
      return id
    end
  end
  return nil
end

local function get_or_create_pane(opts)
  local existing_id = find_overseer_pane()
  if existing_id then
    return existing_id, nil
  end

  local dir_flag = (opts.direction == "vertical") and "-v" or "-h"
  local split_cmd = {
    "tmux",
    "split-window",
    dir_flag,
    "-l",
    tostring(opts.size),
    "-d",
    "-P",
    "-F",
    "#{pane_id}",
  }

  local new_pane_id = vim.fn.system(split_cmd):gsub("%s+", "")
  if vim.v.shell_error ~= 0 or new_pane_id == "" then
    return nil, "Không thể tạo tmux pane"
  end

  vim.fn.system({ "tmux", "set-option", "-p", "-t", new_pane_id, "@is_overseer", "1" })
  vim.fn.system({ "tmux", "select-pane", "-t", new_pane_id, "-T", opts.pane_name })

  return new_pane_id, nil
end

local function format_task_cmd(task)
  local cmd_str = ""
  if type(task.cmd) == "table" then
    if task.cmd[1] == "sh" and task.cmd[2] == "-c" and task.cmd[3] then
      cmd_str = task.cmd[3]
    else
      local escaped = {}
      for _, c in ipairs(task.cmd) do
        table.insert(escaped, vim.fn.shellescape(tostring(c)))
      end
      cmd_str = table.concat(escaped, " ")
    end
  elseif type(task.cmd) == "string" then
    cmd_str = task.cmd
  end

  if task.args and #task.args > 0 then
    local escaped_args = {}
    for _, a in ipairs(task.args) do
      table.insert(escaped_args, vim.fn.shellescape(tostring(a)))
    end
    cmd_str = cmd_str .. " " .. table.concat(escaped_args, " ")
  end

  if task.env and not vim.tbl_isempty(task.env) then
    local env_prefix = {}
    for k, v in pairs(task.env) do
      table.insert(env_prefix, string.format("%s=%s", k, vim.fn.shellescape(tostring(v))))
    end
    cmd_str = table.concat(env_prefix, " ") .. " " .. cmd_str
  end

  if task.cwd and task.cwd ~= "" then
    cmd_str = string.format("cd %s && %s", vim.fn.shellescape(task.cwd), cmd_str)
  end

  return cmd_str
end

---@param task overseer.Task
function TmuxStrategy:start(task)
  self.task = task

  -- Nếu không chạy trong tmux, fallback về terminal mặc định của overseer
  if not vim.env.TMUX then
    vim.notify("Overseer: Không phát hiện session Tmux, fallback về terminal mặc định", vim.log.levels.WARN)
    local jobstart = require("overseer.strategy.jobstart")
    self._fallback = jobstart.new(self.opts)
    self._fallback:start(task)
    return
  end

  local pane_id, err = get_or_create_pane(self.opts)
  if not pane_id then
    vim.notify("Overseer Tmux error: " .. (err or "unknown"), vim.log.levels.ERROR)
    task:on_exit(1)
    return
  end
  self.pane_id = pane_id

  -- Ngắt lệnh đang chạy trước đó trong pane (nếu có)
  vim.fn.system({ "tmux", "send-keys", "-t", pane_id, "C-c" })

  local cmd_str = format_task_cmd(task)
  if self.opts.clear then
    cmd_str = "clear; " .. cmd_str
  end

  -- Gửi lệnh vào tmux pane
  vim.fn.system({ "tmux", "send-keys", "-t", pane_id, cmd_str, "Enter" })

  if self.opts.focus then
    vim.fn.system({ "tmux", "select-pane", "-t", pane_id })
  end

  task:on_exit(0)
end

function TmuxStrategy:stop()
  if self._fallback then
    self._fallback:stop()
    return
  end
  if self.pane_id then
    vim.fn.system({ "tmux", "send-keys", "-t", self.pane_id, "C-c" })
  end
end

function TmuxStrategy:dispose()
  if self._fallback then
    self._fallback:dispose()
  end
  self.task = nil
end

return TmuxStrategy
