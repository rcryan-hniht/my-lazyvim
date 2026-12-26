local M = {}

local RYAN_DIR = vim.uv.fs_realpath(vim.fn.expand("~/ryan")) or vim.fs.normalize(vim.fn.expand("~/ryan"))
local renumber_group = vim.api.nvim_create_augroup("RyanMarkdownAutoRenumber", { clear = true })

---@class RyanMdListSnapshotItem
---@field indent integer
---@field delim string
---@field num integer

---@class RyanMdListState
---@field last_undo_seq integer
---@field last_undo_cur integer
---@field last_changedtick integer
---@field prev_line_count integer
---@field prev_items table<integer, RyanMdListSnapshotItem>
---@field renumbering boolean

---@type table<integer, RyanMdListState>
local buf_states = {}

---@param buf integer
---@return boolean
function M.is_ryan_markdown(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
    return false
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or not name:lower():match("%.md$") then
    return false
  end
  local path = vim.uv.fs_realpath(name) or vim.fs.normalize(name)
  return vim.startswith(path, RYAN_DIR .. "/")
end

---@param ws string
---@param tabstop integer
---@return integer
local function indent_width(ws, tabstop)
  local w = 0
  for i = 1, #ws do
    if ws:byte(i) == 9 then
      w = w + tabstop - (w % tabstop)
    else
      w = w + 1
    end
  end
  return w
end

---@param line string
---@return string|nil ch, integer len, string rest
local function match_fence(line)
  local ticks, rest = line:match("^%s*(`+)(.*)$")
  if not ticks then
    ticks, rest = line:match("^%s*(~+)(.*)$")
  end
  if ticks and #ticks >= 3 then
    return ticks:sub(1, 1), #ticks, rest
  end
  return nil, 0, ""
end

---@param buf integer
---@param row0 integer 0-based line index
---@return boolean
local function in_fenced_code_block(buf, row0)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, row0, false)
  local fence_char, fence_len = nil, 0
  for _, l in ipairs(lines) do
    local ch, len, rest = match_fence(l)
    if ch then
      if not fence_char then
        -- Opening fence (backtick fences cannot contain backticks in info string)
        if ch == "~" or not rest:find("`", 1, true) then
          fence_char, fence_len = ch, len
        end
      elseif ch == fence_char and len >= fence_len and rest:match("^%s*$") then
        fence_char, fence_len = nil, 0
      end
    end
  end
  return fence_char ~= nil
end

---@param lines string[]
---@return integer start_idx 1-based line index after frontmatter (1 if no frontmatter)
local function find_frontmatter_end(lines)
  if not lines[1] or not lines[1]:match("^%-%-%-%s*$") then
    return 1
  end
  for i = 2, #lines do
    if lines[i]:match("^%-%-%-%s*$") or lines[i]:match("^%.%.%.%s*$") then
      return i + 1
    end
  end
  return 1
end

---@param line string
---@return boolean
local function is_horizontal_rule(line)
  local ch = line:match("^%s*([%-%*_])")
  if not ch then
    return false
  end
  local count = 0
  for i = 1, #line do
    local c = line:sub(i, i)
    if c == ch then
      count = count + 1
    elseif c ~= " " and c ~= "\t" then
      return false
    end
  end
  return count >= 3
end

---@param line string
---@return string|nil ws, string|nil num_str, string|nil delim
local function match_ordered_item(line)
  local ws, num_str, delim = line:match("^(%s*)(%d+)([%.%)])%s+")
  if not ws then
    ws, num_str, delim = line:match("^(%s*)(%d+)([%.%)])$")
  end
  return ws, num_str, delim
end

---@param lines string[]
---@param tabstop integer
---@return table[] blocks, table<integer, RyanMdListSnapshotItem> snapshot
local function scan_ordered_blocks(lines, tabstop)
  local blocks = {}
  local snapshot = {}
  local stack = {}

  local start_idx = find_frontmatter_end(lines)
  local fence_char, fence_len = nil, 0

  local function pop_ge(indent)
    while #stack > 0 and stack[#stack].indent >= indent do
      stack[#stack] = nil
    end
  end

  local function pop_gt(indent)
    while #stack > 0 and stack[#stack].indent > indent do
      stack[#stack] = nil
    end
  end

  for i = start_idx, #lines do
    local line = lines[i]
    local row0 = i - 1

    if fence_char then
      local ch, len, rest = match_fence(line)
      if ch == fence_char and len >= fence_len and rest:match("^%s*$") then
        fence_char, fence_len = nil, 0
      end
    else
      local ch, len, rest = match_fence(line)
      if ch and (ch == "~" or not rest:find("`", 1, true)) then
        local ws = line:match("^(%s*)") or ""
        pop_ge(indent_width(ws, tabstop))
        fence_char, fence_len = ch, len
      elseif line:match("^%s*$") then
        for _, frame in ipairs(stack) do
          frame.saw_blank = true
        end
      elseif is_horizontal_rule(line) then
        local ws = line:match("^(%s*)") or ""
        pop_ge(indent_width(ws, tabstop))
      elseif line:match("^%s*#+%s") or line:match("^%s*#+$") or line:match("^%s*>") then
        local ws = line:match("^(%s*)") or ""
        pop_ge(indent_width(ws, tabstop))
      else
        local ws, num_str, delim = match_ordered_item(line)
        if ws and num_str and delim then
          local indent = indent_width(ws, tabstop)
          local num = tonumber(num_str)
          if num then
            local item = {
              row0 = row0,
              indent = indent,
              delim = delim,
              num = num,
              num_start = #ws,
              num_end = #ws + #num_str,
            }
            snapshot[row0] = { indent = indent, delim = delim, num = num }

            pop_gt(indent)
            local top = stack[#stack]
            local continues = top
              and top.kind == "ordered"
              and top.indent == indent
              and top.delim == delim
              and not (top.saw_blank and num == 1)

            if continues then
              top.saw_blank = false
              table.insert(top.block.items, item)
            else
              if top and top.indent == indent then
                stack[#stack] = nil
              end
              local block = { indent = indent, delim = delim, items = { item } }
              table.insert(blocks, block)
              table.insert(stack, {
                kind = "ordered",
                indent = indent,
                delim = delim,
                saw_blank = false,
                block = block,
              })
            end
          end
        else
          local uws = line:match("^(%s*)[%-%*%+]%s+") or line:match("^(%s*)[%-%*%+]$")
          if uws then
            local indent = indent_width(uws, tabstop)
            pop_ge(indent)
            table.insert(stack, {
              kind = "unordered",
              indent = indent,
              saw_blank = false,
            })
          else
            local pws = line:match("^(%s*)") or ""
            pop_ge(indent_width(pws, tabstop))
          end
        end
      end
    end
  end

  return blocks, snapshot
end

---@param buf integer
---@return integer seq_last, integer seq_cur
local function get_undo_info(buf)
  local ut = vim.api.nvim_buf_call(buf, function()
    return vim.fn.undotree()
  end)
  return ut.seq_last or 0, ut.seq_cur or 0
end

---@param buf integer
---@return RyanMdListState
local function ensure_state(buf)
  local state = buf_states[buf]
  if not state then
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local ts = math.max(1, vim.bo[buf].tabstop or 4)
    local _, snapshot = scan_ordered_blocks(lines, ts)
    local seq_last, seq_cur = get_undo_info(buf)
    state = {
      last_undo_seq = seq_last,
      last_undo_cur = seq_cur,
      last_changedtick = vim.api.nvim_buf_get_changedtick(buf),
      prev_line_count = #lines,
      prev_items = snapshot,
      renumbering = false,
    }
    buf_states[buf] = state
  end
  return state
end

---@param buf integer
local function refresh_snapshot(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local state = ensure_state(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local ts = math.max(1, vim.bo[buf].tabstop or 4)
  local _, snapshot = scan_ordered_blocks(lines, ts)
  local seq_last, seq_cur = get_undo_info(buf)
  state.last_undo_seq = seq_last
  state.last_undo_cur = seq_cur
  state.last_changedtick = vim.api.nvim_buf_get_changedtick(buf)
  state.prev_line_count = #lines
  state.prev_items = snapshot
end

---@param buf integer
---@param opts? { join_undo?: boolean, force?: boolean }
---@return boolean changed
function M.renumber(buf, opts)
  opts = opts or {}
  if not M.is_ryan_markdown(buf) or not vim.bo[buf].modifiable then
    return false
  end

  local state = ensure_state(buf)
  if state.renumbering then
    return false
  end

  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local seq_last, seq_cur = get_undo_info(buf)
  if not opts.force and tick == state.last_changedtick then
    return false
  end

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local ts = math.max(1, vim.bo[buf].tabstop or 4)
  local blocks, snapshot = scan_ordered_blocks(lines, ts)

  local is_undo_or_redo = seq_last == state.last_undo_seq and seq_cur ~= state.last_undo_cur
  if not opts.force and is_undo_or_redo then
    state.last_undo_seq = seq_last
    state.last_undo_cur = seq_cur
    state.last_changedtick = tick
    state.prev_line_count = #lines
    state.prev_items = snapshot
    return false
  end

  local deleted = #lines < state.prev_line_count
  local edits = {}

  for _, block in ipairs(blocks) do
    local first = block.items[1]
    local start_num = first.num
    if deleted then
      local prev = state.prev_items[first.row0]
      if prev and prev.indent == first.indent and prev.delim == first.delim and prev.num < first.num then
        start_num = prev.num
      end
    end

    for idx, item in ipairs(block.items) do
      local expected = start_num + idx - 1
      if item.num ~= expected then
        table.insert(edits, {
          row0 = item.row0,
          num_start = item.num_start,
          num_end = item.num_end,
          text = tostring(expected),
        })
        snapshot[item.row0].num = expected
      end
    end
  end

  if #edits == 0 then
    state.last_undo_seq = seq_last
    state.last_undo_cur = seq_cur
    state.last_changedtick = tick
    state.prev_line_count = #lines
    state.prev_items = snapshot
    return false
  end

  state.renumbering = true
  local ok = pcall(function()
    if opts.join_undo ~= false then
      vim.api.nvim_buf_call(buf, function()
        pcall(vim.cmd, "undojoin")
      end)
    end
    for _, e in ipairs(edits) do
      vim.api.nvim_buf_set_text(buf, e.row0, e.num_start, e.row0, e.num_end, { e.text })
    end
  end)
  state.renumbering = false

  local new_seq_last, new_seq_cur = get_undo_info(buf)
  state.last_undo_seq = new_seq_last
  state.last_undo_cur = new_seq_cur
  state.last_changedtick = vim.api.nvim_buf_get_changedtick(buf)
  state.prev_line_count = #lines
  state.prev_items = snapshot

  if
    ok
    and vim.o.autowriteall
    and not vim.bo[buf].readonly
    and vim.api.nvim_buf_get_name(buf) ~= ""
    and not vim.startswith(vim.api.nvim_get_mode().mode, "i")
  then
    vim.api.nvim_buf_call(buf, function()
      pcall(vim.cmd, "silent! update")
    end)
  end

  return ok
end

---@param line string
---@param allow_bare_ordered boolean
---@return { indent: string, next_prefix: string, prefix_len: integer, empty: boolean }|nil
function M.parse_list_line(line, allow_bare_ordered)
  -- Task list: - [ ] item / * [x] item
  local indent, bullet, rest = line:match("^(%s*)([%-%*%+])%s+%[[ xX]%]%s+(.*)$")
  if indent then
    return {
      indent = indent,
      next_prefix = indent .. bullet .. " [ ] ",
      prefix_len = #line - #rest,
      empty = rest:match("^%s*$") ~= nil,
    }
  end

  -- Bare task list marker: - [ ]
  indent, bullet = line:match("^(%s*)([%-%*%+])%s+%[[ xX]%]$")
  if indent then
    return {
      indent = indent,
      next_prefix = indent .. bullet .. " [ ] ",
      prefix_len = #line,
      empty = true,
    }
  end

  -- Ordered list: 29. item / 29) item
  local num_str, delim
  indent, num_str, delim, rest = line:match("^(%s*)(%d+)([%.%)])%s+(.*)$")
  if indent then
    return {
      indent = indent,
      next_prefix = indent .. tostring(tonumber(num_str) + 1) .. delim .. " ",
      prefix_len = #line - #rest,
      empty = rest:match("^%s*$") ~= nil,
    }
  end

  if allow_bare_ordered then
    indent, num_str, delim = line:match("^(%s*)(%d+)([%.%)])$")
    if indent then
      return {
        indent = indent,
        next_prefix = indent .. tostring(tonumber(num_str) + 1) .. delim .. " ",
        prefix_len = #line,
        empty = true,
      }
    end
  end

  -- Unordered list: - item / * item / + item
  indent, bullet, rest = line:match("^(%s*)([%-%*%+])%s+(.*)$")
  if indent then
    return {
      indent = indent,
      next_prefix = indent .. bullet .. " ",
      prefix_len = #line - #rest,
      empty = rest:match("^%s*$") ~= nil,
    }
  end

  return nil
end

local function fallback_cr()
  local keys = "\r"
  if type(_G.MiniPairs) == "table" and type(_G.MiniPairs.cr) == "function" then
    keys = _G.MiniPairs.cr()
  end
  vim.api.nvim_feedkeys(keys, "in", false)
end

function M.handle_insert_cr()
  if vim.fn.pumvisible() == 1 then
    fallback_cr()
    return
  end

  local buf = vim.api.nvim_get_current_buf()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  if in_fenced_code_block(buf, row - 1) then
    fallback_cr()
    return
  end

  local line = vim.api.nvim_get_current_line()
  local info = M.parse_list_line(line, false)
  if not info or col < info.prefix_len then
    fallback_cr()
    return
  end

  if info.empty then
    vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { "" })
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    M.renumber(buf, { join_undo = false, force = true })
    return
  end

  local before = line:sub(1, col)
  local after = line:sub(col + 1)
  local next_prefix = before:match(":%s*$") and (info.indent .. "  ") or info.next_prefix
  vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { before, next_prefix .. after })
  vim.api.nvim_win_set_cursor(0, { row + 1, #next_prefix })
  M.renumber(buf, { join_undo = false, force = true })
end

function M.handle_normal_o()
  if vim.v.count1 > 1 then
    vim.api.nvim_feedkeys(vim.v.count1 .. "o", "in", false)
    return
  end

  local buf = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  if in_fenced_code_block(buf, row - 1) then
    vim.api.nvim_feedkeys("o", "in", false)
    return
  end

  local line = vim.api.nvim_get_current_line()
  local info = M.parse_list_line(line, true)
  if not info then
    vim.api.nvim_feedkeys("o", "in", false)
    return
  end

  local next_prefix = (not info.empty and line:match(":%s*$")) and (info.indent .. "  ") or info.next_prefix
  vim.api.nvim_buf_set_lines(buf, row, row, false, { next_prefix })
  vim.api.nvim_win_set_cursor(0, { row + 1, #next_prefix })
  M.renumber(buf, { join_undo = false, force = true })
  vim.cmd("startinsert!")
end

---@param buf integer
function M.attach(buf)
  if not M.is_ryan_markdown(buf) or vim.b[buf].ryan_md_autolist then
    return
  end
  vim.b[buf].ryan_md_autolist = true
  refresh_snapshot(buf)

  vim.keymap.set("i", "<CR>", M.handle_insert_cr, {
    buffer = buf,
    silent = true,
    desc = "Auto-continue markdown lists (Obsidian-style)",
  })
  vim.keymap.set("n", "o", M.handle_normal_o, {
    buffer = buf,
    silent = true,
    desc = "Open line below continuing markdown list",
  })

  vim.api.nvim_create_autocmd("BufReadPost", {
    group = renumber_group,
    buffer = buf,
    callback = function(ev)
      refresh_snapshot(ev.buf)
    end,
  })

  vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, {
    group = renumber_group,
    buffer = buf,
    callback = function(ev)
      M.renumber(ev.buf, { join_undo = true })
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = renumber_group,
    buffer = buf,
    once = true,
    callback = function(ev)
      buf_states[ev.buf] = nil
    end,
  })
end

return M
