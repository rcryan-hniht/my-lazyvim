local M = {}

local MAX_VISIBLE = 4
local MAX_WIDTH = 60
local MAX_TOAST_HEIGHT = 15
local MAX_HISTORY = 50
local DEFAULT_TIMEOUT = 2500
local WARN_ERROR_TIMEOUT = 4000
local ZINDEX = 200
local TOP_ROW = 1
local TOAST_GAP = 1

---@class NotifyRecord
---@field time string
---@field level integer
---@field title string?
---@field msg string

---@class ActiveToast
---@field win integer
---@field buf integer
---@field height integer
---@field width integer
---@field timer uv.uv_timer_t?

local levels = vim.log.levels

local LEVEL_META = {
  [levels.ERROR] = { name = "ERROR", icon = " ", hl = "DiagnosticError", timeout = WARN_ERROR_TIMEOUT },
  [levels.WARN] = { name = "WARN", icon = " ", hl = "DiagnosticWarn", timeout = WARN_ERROR_TIMEOUT },
  [levels.INFO] = { name = "INFO", icon = " ", hl = "DiagnosticInfo", timeout = DEFAULT_TIMEOUT },
  [levels.DEBUG] = { name = "DEBUG", icon = " ", hl = "Comment", timeout = DEFAULT_TIMEOUT },
  [levels.TRACE] = { name = "TRACE", icon = "󰌵 ", hl = "DiagnosticHint", timeout = DEFAULT_TIMEOUT },
  [levels.OFF] = { name = "OFF", icon = " ", hl = "Comment", timeout = DEFAULT_TIMEOUT },
}

---@type NotifyRecord[]
local history = {}

---@type ActiveToast[]
local active = {}

local ns = vim.api.nvim_create_namespace("native_notify")
local setup_done = false

---@param level integer?
---@return table
local function get_meta(level)
  return LEVEL_META[level or levels.INFO] or LEVEL_META[levels.INFO]
end

---@param text string
---@param max_width integer
---@return string[]
local function wrap_line(text, max_width)
  if text == "" then
    return { "" }
  end
  if vim.fn.strdisplaywidth(text) <= max_width then
    return { text }
  end

  local out = {}
  local indent = text:match("^%s*") or ""
  if vim.fn.strdisplaywidth(indent) >= max_width then
    indent = ""
  end
  local current = indent

  for word, space in text:gmatch("(%S+)(%s*)") do
    local chunk = word .. space
    if current == "" or current == indent then
      if vim.fn.strdisplaywidth(current .. word) <= max_width then
        current = current .. chunk
      else
        -- Hard-wrap a single token wider than max_width by UTF-8 characters.
        local char_count = vim.fn.strchars(word)
        local part = current
        for idx = 0, char_count - 1 do
          local ch = vim.fn.strcharpart(word, idx, 1)
          if vim.fn.strdisplaywidth(part .. ch) > max_width and part ~= "" then
            table.insert(out, part)
            part = ch
          else
            part = part .. ch
          end
        end
        current = part .. space
      end
    elseif vim.fn.strdisplaywidth(current .. word) <= max_width then
      current = current .. chunk
    else
      table.insert(out, (current:gsub("%s+$", "")))
      if vim.fn.strdisplaywidth(word) <= max_width then
        current = chunk
      else
        local char_count = vim.fn.strchars(word)
        local part = ""
        for idx = 0, char_count - 1 do
          local ch = vim.fn.strcharpart(word, idx, 1)
          if vim.fn.strdisplaywidth(part .. ch) > max_width and part ~= "" then
            table.insert(out, part)
            part = ch
          else
            part = part .. ch
          end
        end
        current = part .. space
      end
    end
  end

  if current ~= "" then
    table.insert(out, (current:gsub("%s+$", "")))
  end

  return #out > 0 and out or { "" }
end

---@param msg string
---@param max_width integer
---@return string[], integer
local function format_lines(msg, max_width)
  local wrapped = {}
  local raw_lines = vim.split(msg, "\n", { plain = true })
  for _, line in ipairs(raw_lines) do
    local parts = wrap_line(line, max_width)
    for _, part in ipairs(parts) do
      table.insert(wrapped, part)
    end
  end

  if #wrapped > MAX_TOAST_HEIGHT then
    local extra = #wrapped - (MAX_TOAST_HEIGHT - 1)
    while #wrapped >= MAX_TOAST_HEIGHT do
      table.remove(wrapped)
    end
    table.insert(wrapped, string.format("… (+%d more lines)", extra))
  end

  local width = 1
  for _, line in ipairs(wrapped) do
    local w = vim.fn.strdisplaywidth(line)
    if w > width then
      width = w
    end
  end

  return wrapped, math.min(max_width, math.max(width, 1))
end

local function close_timer(timer)
  if timer and not timer:is_closing() then
    pcall(timer.stop, timer)
    pcall(timer.close, timer)
  end
end

local function relayout()
  local cols = vim.o.columns
  local max_row = math.max(1, vim.o.lines - vim.o.cmdheight - 2)
  local row = TOP_ROW

  local kept = {}
  for _, toast in ipairs(active) do
    if vim.api.nvim_win_is_valid(toast.win) then
      local target_row = math.min(row, math.max(TOP_ROW, max_row - toast.height - 1))
      pcall(vim.api.nvim_win_set_config, toast.win, {
        relative = "editor",
        anchor = "NE",
        row = target_row,
        col = math.max(1, cols - 1),
        width = toast.width,
        height = toast.height,
      })
      row = row + toast.height + 2 + TOAST_GAP
      table.insert(kept, toast)
    else
      close_timer(toast.timer)
      if vim.api.nvim_buf_is_valid(toast.buf) then
        pcall(vim.api.nvim_buf_delete, toast.buf, { force = true })
      end
    end
  end
  active = kept
end

---@param toast ActiveToast
local function dismiss_toast(toast)
  close_timer(toast.timer)
  toast.timer = nil

  for i, item in ipairs(active) do
    if item == toast then
      table.remove(active, i)
      break
    end
  end

  if vim.api.nvim_win_is_valid(toast.win) then
    pcall(vim.api.nvim_win_close, toast.win, true)
  end
  if vim.api.nvim_buf_is_valid(toast.buf) then
    pcall(vim.api.nvim_buf_delete, toast.buf, { force = true })
  end

  relayout()
end

---@param msg string
---@param level integer
---@param opts table
local function render_toast(msg, level, opts)
  if #vim.api.nvim_list_uis() == 0 then
    local meta = get_meta(level)
    local prefix = opts.title and (opts.title .. ": ") or ""
    pcall(vim.api.nvim_echo, { { prefix .. msg, meta.hl } }, false, {})
    return
  end

  local meta = get_meta(level)
  local avail_cols = math.max(12, vim.o.columns - 4)
  local max_w = math.min(MAX_WIDTH, avail_cols)

  local title_text = opts.title and tostring(opts.title) or meta.name
  local header = " " .. meta.icon .. title_text .. " "

  local lines, content_width = format_lines(msg, max_w)
  local title_width = vim.fn.strdisplaywidth(header) + 2
  local width = math.min(max_w, math.max(content_width, title_width, 16))
  local max_height = math.max(1, math.min(MAX_TOAST_HEIGHT, vim.o.lines - vim.o.cmdheight - 4))
  local height = math.min(#lines, max_height)

  while #active >= MAX_VISIBLE do
    dismiss_toast(active[1])
  end

  local row = TOP_ROW
  for _, existing in ipairs(active) do
    if vim.api.nvim_win_is_valid(existing.win) then
      row = row + existing.height + 2 + TOAST_GAP
    end
  end

  local max_row = math.max(TOP_ROW, vim.o.lines - vim.o.cmdheight - height - 3)
  while row > max_row and #active > 0 do
    dismiss_toast(active[1])
    row = TOP_ROW
    for _, existing in ipairs(active) do
      if vim.api.nvim_win_is_valid(existing.win) then
        row = row + existing.height + 2 + TOAST_GAP
      end
    end
  end
  row = math.min(row, max_row)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "native_notify"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  local win_ok, win = pcall(vim.api.nvim_open_win, buf, false, {
    relative = "editor",
    anchor = "NE",
    row = row,
    col = math.max(1, vim.o.columns - 1),
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    focusable = false,
    zindex = ZINDEX,
    title = { { header, meta.hl } },
    title_pos = "left",
  })

  if not win_ok then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    return
  end

  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].winhighlight = "NormalFloat:NormalFloat,FloatBorder:" .. meta.hl .. ",FloatTitle:" .. meta.hl

  local timeout = meta.timeout
  if type(opts.timeout) == "number" and opts.timeout > 0 then
    timeout = opts.timeout
  end

  ---@type ActiveToast
  local toast = {
    win = win,
    buf = buf,
    height = height,
    width = width,
    timer = nil,
  }
  table.insert(active, toast)

  local timer = vim.uv.new_timer()
  if timer then
    toast.timer = timer
    timer:start(
      timeout,
      0,
      vim.schedule_wrap(function()
        dismiss_toast(toast)
      end)
    )
  end
end

---@param msg any
---@param level integer?
---@param opts table?
function M.notify(msg, level, opts)
  opts = type(opts) == "table" and opts or {}
  level = type(level) == "number" and level or levels.INFO
  local text = type(msg) == "string" and msg or vim.inspect(msg)

  table.insert(history, {
    time = os.date("%H:%M:%S"),
    level = level,
    title = opts.title and tostring(opts.title) or nil,
    msg = text,
  })
  if #history > MAX_HISTORY then
    table.remove(history, 1)
  end

  local function show()
    render_toast(text, level, opts)
  end

  if vim.in_fast_event() then
    vim.schedule(show)
  else
    local ok = pcall(show)
    if not ok then
      vim.schedule(show)
    end
  end
end

function M.show_history()
  if #vim.api.nvim_list_uis() == 0 then
    return
  end

  local lines = {}
  local highlights = {}

  if #history == 0 then
    table.insert(lines, "No notifications recorded yet.")
    table.insert(highlights, { line = 0, col = 0, end_col = #lines[1], hl = "Comment" })
  else
    for i = #history, 1, -1 do
      local rec = history[i]
      local meta = get_meta(rec.level)
      local header = string.format("%s  %s%s", rec.time, meta.icon, rec.title or meta.name)
      local header_line = #lines
      table.insert(lines, header)
      table.insert(highlights, { line = header_line, col = 0, end_col = #rec.time, hl = "Comment" })
      table.insert(highlights, { line = header_line, col = #rec.time + 2, end_col = #header, hl = meta.hl })

      for _, msg_line in ipairs(vim.split(rec.msg, "\n", { plain = true })) do
        table.insert(lines, "  " .. msg_line)
      end

      if i > 1 then
        table.insert(lines, "")
      end
    end
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "notifications"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

  for _, item in ipairs(highlights) do
    pcall(vim.api.nvim_buf_set_extmark, buf, ns, item.line, item.col, {
      end_col = item.end_col,
      hl_group = item.hl,
    })
  end

  vim.bo[buf].modifiable = false

  local width = math.max(30, math.min(84, vim.o.columns - 8))
  local height = math.max(5, math.min(math.max(#lines, 1), math.floor(vim.o.lines * 0.7)))
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " Notifications (q / <Esc> to close) ",
    title_pos = "center",
  })

  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].cursorline = true

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  vim.keymap.set("n", "q", close, { buffer = buf, nowait = true, silent = true, desc = "Close Notifications" })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, nowait = true, silent = true, desc = "Close Notifications" })
end

function M.setup()
  vim.notify = M.notify

  if setup_done then
    return
  end
  setup_done = true

  vim.api.nvim_create_user_command("Notifications", function()
    M.show_history()
  end, { desc = "Show recent notifications" })

  local group = vim.api.nvim_create_augroup("native_notify", { clear = true })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      relayout()
    end,
  })
end

return M
