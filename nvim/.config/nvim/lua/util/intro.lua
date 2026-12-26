local M = {}

-- Sửa logo tùy ý tại đây (mỗi phần tử là 1 dòng, tự động căn giữa)
local LOGO = {
  "Ｌ   Ａ   Ｚ   Ｙ",
  "─────────────────",
}

local MAX_GIT_WIDTH = 56
local MAX_GIT_COMMITS = 3
local MAX_GIT_ROWS = 5
local TWO_COL_SHORTCUT_MIN_W = 46

local ns = vim.api.nvim_create_namespace("native_intro")
local setup_done = false
local auto_opened = false

---@type { buf: integer?, win: integer?, saved_wo: table<string, any>?, group: integer?, mapped_keys: string[], git_root: string?, git_loaded: boolean, git_data: table?, git_gen: integer }
local state = {
  buf = nil,
  win = nil,
  saved_wo = nil,
  group = nil,
  mapped_keys = {},
  git_root = nil,
  git_loaded = false,
  git_data = nil,
  git_gen = 0,
}

local CLEAN_WO = {
  number = false,
  relativenumber = false,
  signcolumn = "no",
  foldcolumn = "0",
  cursorline = false,
  statuscolumn = "",
  fillchars = "eob: ",
}

local function restore_win_opts()
  local win = state.win
  local saved = state.saved_wo
  if win and saved and vim.api.nvim_win_is_valid(win) then
    for opt, val in pairs(saved) do
      pcall(function()
        vim.wo[win][opt] = val
      end)
    end
  end
  state.saved_wo = nil
end

local function clear_intro()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    for _, lhs in ipairs(state.mapped_keys) do
      pcall(vim.keymap.del, "n", lhs, { buffer = state.buf })
    end
    pcall(vim.api.nvim_buf_clear_namespace, state.buf, ns, 0, -1)
  end
  state.mapped_keys = {}
  state.git_gen = (state.git_gen or 0) + 1
  state.git_root = nil
  state.git_loaded = false
  state.git_data = nil
  restore_win_opts()
  if state.group then
    pcall(vim.api.nvim_del_augroup_by_id, state.group)
    state.group = nil
  end
  state.buf = nil
  state.win = nil
end

---@return table?
local function get_snacks()
  if _G.Snacks then
    return _G.Snacks
  end
  local ok, snacks = pcall(require, "snacks")
  return ok and snacks or nil
end

---@param fn fun(snacks: table)
---@param fallback_msg string
local function with_snacks(fn, fallback_msg)
  local snacks = get_snacks()
  if snacks then
    fn(snacks)
  else
    vim.notify(fallback_msg, vim.log.levels.WARN, { title = "Intro" })
  end
end

---@param snacks table
local function open_projects_picker(snacks)
  local dev = {}
  for _, d in ipairs({ "~/Projects", "~/dev", "~/projects" }) do
    local norm = vim.fs.normalize(d)
    local st = vim.uv.fs_stat(norm)
    if st and st.type == "directory" then
      table.insert(dev, norm)
    end
  end

  local extra = {}
  for _, d in ipairs({ "~/dotfiles", "~/ryan" }) do
    local norm = vim.fs.normalize(d)
    local st = vim.uv.fs_stat(norm)
    if st and st.type == "directory" then
      table.insert(extra, norm)
    end
  end

  snacks.picker.projects({
    dev = dev,
    projects = extra,
    recent = true,
  })
end

local SHORTCUTS = {
  {
    key = "f",
    desc = "Files",
    action = function()
      with_snacks(function(snacks)
        snacks.picker.files()
      end, "Snacks picker unavailable")
    end,
  },
  {
    key = "r",
    desc = "Recent",
    action = function()
      with_snacks(function(snacks)
        snacks.picker.recent()
      end, "Snacks picker unavailable")
    end,
  },
  {
    key = "p",
    desc = "Projects",
    action = function()
      with_snacks(open_projects_picker, "Snacks picker unavailable")
    end,
  },
  {
    key = "g",
    desc = "Grep",
    action = function()
      with_snacks(function(snacks)
        snacks.picker.grep()
      end, "Snacks picker unavailable")
    end,
  },
  {
    key = "n",
    desc = "New",
    action = function()
      local cur = vim.api.nvim_get_current_buf()
      local is_empty = vim.api.nvim_buf_is_valid(cur)
        and vim.api.nvim_buf_get_name(cur) == ""
        and not vim.bo[cur].modified
        and vim.bo[cur].buftype == ""
        and vim.api.nvim_buf_line_count(cur) == 1
        and (vim.api.nvim_buf_get_lines(cur, 0, 1, false)[1] or "") == ""
      clear_intro()
      if is_empty then
        vim.cmd("startinsert")
      else
        vim.cmd("ene | startinsert")
      end
    end,
  },
  {
    key = "c",
    desc = "Config",
    action = function()
      with_snacks(function(snacks)
        snacks.picker.files({ cwd = vim.fn.stdpath("config") })
      end, "Snacks picker unavailable")
    end,
  },
  {
    key = "b",
    desc = "Repo",
    action = function()
      with_snacks(function(snacks)
        snacks.gitbrowse()
      end, "Snacks gitbrowse unavailable")
    end,
  },
  {
    key = "s",
    desc = "Session",
    action = function()
      local ok, persistence = pcall(require, "persistence")
      if ok then
        persistence.load()
      else
        vim.notify("persistence.nvim unavailable", vim.log.levels.WARN, { title = "Intro" })
      end
    end,
  },
  {
    key = "x",
    desc = "Extras",
    action = function()
      vim.cmd("LazyExtras")
    end,
  },
  {
    key = "l",
    aliases = { "L" },
    desc = "Lazy",
    action = function()
      vim.cmd("Lazy")
    end,
  },
  {
    key = "q",
    desc = "Quit",
    action = function()
      vim.cmd("qa")
    end,
  },
}

---@param text string
---@param max_width integer
---@param ellipsis boolean
---@return string
local function clip_text(text, max_width, ellipsis)
  if max_width <= 0 then
    return ""
  end
  if vim.fn.strdisplaywidth(text) <= max_width then
    return text
  end

  local limit = (ellipsis and max_width > 1) and (max_width - 1) or max_width
  local total_chars = vim.fn.strchars(text)
  local out = {}
  local width = 0

  for idx = 0, total_chars - 1 do
    local ch = vim.fn.strcharpart(text, idx, 1)
    local cw = vim.fn.strdisplaywidth(ch)
    if width + cw > limit then
      break
    end
    out[#out + 1] = ch
    width = width + cw
  end

  if ellipsis and max_width > 1 then
    out[#out + 1] = "…"
  end
  return table.concat(out)
end

---@param path string
---@param max_width integer
---@return string
local function smart_truncate_path(path, max_width)
  if max_width <= 0 then
    return ""
  end
  if vim.fn.strdisplaywidth(path) <= max_width then
    return path
  end

  local parts = vim.split(path, "/", { plain = true })
  if #parts >= 3 then
    local last2 = "…/" .. parts[#parts - 1] .. "/" .. parts[#parts]
    if vim.fn.strdisplaywidth(last2) <= max_width then
      return last2
    end
  end
  if #parts >= 2 then
    local last1 = "…/" .. parts[#parts]
    if vim.fn.strdisplaywidth(last1) <= max_width then
      return last1
    end
  end

  return clip_text(path, max_width, true)
end

---@param chunks table[]
---@param max_width integer
---@return table[]
local function clip_chunks(chunks, max_width)
  if max_width <= 0 then
    return {}
  end
  local out = {}
  local used = 0
  for _, chunk in ipairs(chunks) do
    local text = chunk[1] or ""
    local hl = chunk[2]
    local tw = vim.fn.strdisplaywidth(text)
    if used + tw <= max_width then
      if text ~= "" then
        out[#out + 1] = { text, hl }
      end
      used = used + tw
    else
      local rem = max_width - used
      if rem > 0 then
        local clipped = clip_text(text, rem, true)
        if clipped ~= "" then
          out[#out + 1] = { clipped, hl }
        end
      end
      break
    end
  end
  return out
end

---@param n integer
---@return string
local function format_compact_num(n)
  if n >= 10000 then
    return string.format("%dk", math.floor(n / 1000 + 0.5))
  elseif n >= 1000 then
    return string.format("%.1fk", n / 1000)
  end
  return tostring(n)
end

---@param rel string
---@return string
local function compact_rel_time(rel)
  local n, unit = rel:match("^(%d+)%s+(%a+)")
  if not n or not unit then
    return clip_text(rel, 6, false)
  end
  unit = unit:lower()
  if unit:match("^sec") then
    return n .. "s"
  elseif unit:match("^min") then
    return n .. "m"
  elseif unit:match("^hour") then
    return n .. "h"
  elseif unit:match("^day") then
    return n .. "d"
  elseif unit:match("^week") then
    return n .. "w"
  elseif unit:match("^mon") then
    return n .. "mo"
  elseif unit:match("^year") then
    return n .. "y"
  end
  return n .. unit:sub(1, 1)
end

---@param kind string
---@return string
local function status_hl(kind)
  if kind == "M" then
    return "DiagnosticWarn"
  elseif kind == "A" then
    return "DiagnosticOk"
  elseif kind == "D" then
    return "DiagnosticError"
  end
  return "Comment"
end

local function branch_pill_hl()
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = "NativeStatusPill", link = false })
  if ok and type(hl) == "table" and (hl.bg or hl.fg) then
    return "NativeStatusPill"
  end
  return "Title"
end

---@param raw_path string
---@return string
local function normalize_numstat_path(raw_path)
  local prefix, mid, suffix = raw_path:match("^(.-){(.-)}(.*)$")
  if mid then
    local rhs = mid:match("=>%s*(.*)$")
    if rhs then
      return (prefix .. rhs .. suffix):gsub("//+", "/")
    end
  end
  local arrow_rhs = raw_path:match("%s=>%s(.+)$")
  if arrow_rhs then
    return arrow_rhs
  end
  return raw_path
end

---@param stdout string?
---@param numstat table<string, { add: integer, del: integer }>
local function parse_numstat(stdout, numstat)
  if not stdout or stdout == "" then
    return
  end
  for _, line in ipairs(vim.split(stdout, "\n", { plain = true })) do
    local a, d, path = line:match("^([^\t]+)\t([^\t]+)\t(.+)$")
    if path then
      path = normalize_numstat_path(path:gsub("\r", ""))
      local add = tonumber(a) or 0
      local del = tonumber(d) or 0
      local entry = numstat[path]
      if entry then
        entry.add = entry.add + add
        entry.del = entry.del + del
      else
        numstat[path] = { add = add, del = del }
      end
    end
  end
end

---@param path string
---@return string?
local function rollup_dir_key(path)
  local clean = path:gsub("/+$", "")
  local parts = vim.split(clean, "/", { plain = true })
  if #parts <= 1 then
    return nil
  elseif #parts == 2 then
    return parts[1] .. "/"
  else
    return parts[1] .. "/" .. parts[2] .. "/"
  end
end

---@param counts table<string, integer>
---@return string
local function dominant_status(counts)
  local order = { "M", "A", "D", "?" }
  local best = "M"
  local best_n = -1
  for _, k in ipairs(order) do
    local n = counts[k] or 0
    if n > best_n then
      best_n = n
      best = k
    end
  end
  return best
end

---@param status_out string?
---@param unstaged_out string?
---@param staged_out string?
---@param log_out string?
---@return table
local function parse_git_data(status_out, unstaged_out, staged_out, log_out)
  local branch = "HEAD"
  local oid_short = nil
  local ahead = 0
  local behind = 0
  local counts = { M = 0, A = 0, D = 0, ["?"] = 0 }
  local files = {}

  if status_out and status_out ~= "" then
    for _, raw in ipairs(vim.split(status_out, "\n", { plain = true })) do
      local line = raw:gsub("\r", "")
      if line:sub(1, 13) == "# branch.oid " then
        oid_short = line:sub(14, 20)
      elseif line:sub(1, 14) == "# branch.head " then
        branch = line:sub(15)
      elseif line:sub(1, 12) == "# branch.ab " then
        local a, b = line:match("^# branch%.ab %+(%d+) %-(%d+)")
        ahead = tonumber(a) or 0
        behind = tonumber(b) or 0
      elseif line:sub(1, 2) == "1 " then
        local xy, path = line:match("^1 (%S%S) %S+ %S+ %S+ %S+ %S+ %S+ (.+)$")
        if xy and path then
          local x, y = xy:sub(1, 1), xy:sub(2, 2)
          local kind = (x == "D" or y == "D") and "D" or (x == "A" and "A" or "M")
          counts[kind] = counts[kind] + 1
          files[#files + 1] = { path = path, kind = kind }
        end
      elseif line:sub(1, 2) == "2 " then
        local xy, path = line:match("^2 (%S%S) %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ ([^\t]+)")
        if xy and path then
          local x, y = xy:sub(1, 1), xy:sub(2, 2)
          local kind = (x == "D" or y == "D") and "D" or (x == "A" and "A" or "M")
          counts[kind] = counts[kind] + 1
          files[#files + 1] = { path = path, kind = kind }
        end
      elseif line:sub(1, 2) == "u " then
        local path = line:match("^u %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ (.+)$")
        if path then
          counts.M = counts.M + 1
          files[#files + 1] = { path = path, kind = "M" }
        end
      elseif line:sub(1, 2) == "? " then
        local path = line:sub(3)
        if path ~= "" then
          counts["?"] = counts["?"] + 1
          files[#files + 1] = { path = path, kind = "?" }
        end
      end
    end
  end

  if branch == "(detached)" and oid_short and oid_short ~= "(initia" then
    branch = oid_short
  end

  local numstat = {}
  parse_numstat(unstaged_out, numstat)
  parse_numstat(staged_out, numstat)

  local total_add = 0
  local total_del = 0
  for _, st in pairs(numstat) do
    total_add = total_add + st.add
    total_del = total_del + st.del
  end

  local dir_groups = {}
  local standalone = {}

  for _, f in ipairs(files) do
    local ns_entry = numstat[f.path] or { add = 0, del = 0 }
    f.add = ns_entry.add
    f.del = ns_entry.del

    local key = rollup_dir_key(f.path)
    if key then
      dir_groups[key] = dir_groups[key] or {}
      dir_groups[key][#dir_groups[key] + 1] = f
    else
      standalone[#standalone + 1] = f
    end
  end

  local rows = {}
  for dir_key, list in pairs(dir_groups) do
    if #list >= 2 then
      local g_add = 0
      local g_del = 0
      local g_counts = { M = 0, A = 0, D = 0, ["?"] = 0 }
      for _, f in ipairs(list) do
        g_add = g_add + f.add
        g_del = g_del + f.del
        g_counts[f.kind] = (g_counts[f.kind] or 0) + 1
      end
      rows[#rows + 1] = {
        is_dir = true,
        label = dir_key,
        count = #list,
        kind = dominant_status(g_counts),
        add = g_add,
        del = g_del,
      }
    else
      standalone[#standalone + 1] = list[1]
    end
  end

  for _, f in ipairs(standalone) do
    rows[#rows + 1] = {
      is_dir = false,
      label = f.path,
      count = 1,
      kind = f.kind,
      add = f.add,
      del = f.del,
    }
  end

  table.sort(rows, function(a, b)
    local ca = a.add + a.del
    local cb = b.add + b.del
    if ca ~= cb then
      return ca > cb
    end
    if a.count ~= b.count then
      return a.count > b.count
    end
    return a.label < b.label
  end)

  local commits = {}
  if log_out and log_out ~= "" then
    for _, raw in ipairs(vim.split(log_out, "\n", { plain = true })) do
      local line = raw:gsub("\r", "")
      if line ~= "" then
        local parts = vim.split(line, "\31", { plain = true })
        if #parts >= 3 then
          commits[#commits + 1] = {
            hash = parts[1],
            subject = parts[2],
            rel = compact_rel_time(parts[3]),
          }
          if #commits >= MAX_GIT_COMMITS then
            break
          end
        end
      end
    end
  end

  return {
    branch = branch,
    ahead = ahead,
    behind = behind,
    counts = counts,
    total_files = #files,
    total_add = total_add,
    total_del = total_del,
    rows = rows,
    commits = commits,
  }
end

---@param add integer
---@param del integer
---@param max_churn integer
---@return integer, integer, integer
local function sparkbar_counts(add, del, max_churn)
  local churn = add + del
  if churn <= 0 or max_churn <= 0 then
    return 0, 0, 5
  end
  local filled = math.max(1, math.min(5, math.floor((churn / max_churn) * 5 + 0.5)))
  local g, r
  if add > 0 and del == 0 then
    g, r = filled, 0
  elseif del > 0 and add == 0 then
    g, r = 0, filled
  elseif filled == 1 then
    if add >= del then
      g, r = 1, 0
    else
      g, r = 0, 1
    end
  else
    g = math.max(1, math.min(filled - 1, math.floor((filled * add) / churn + 0.5)))
    r = filled - g
  end
  return g, r, 5 - g - r
end

---@param git table
---@return table[]
local function build_git_header_chunks(git)
  local chunks = {
    { " ", "Special" },
    { "Git Status", "Title" },
    { "  ", "Normal" },
  }

  local ab = ""
  if git.ahead > 0 then
    ab = ab .. " ↑" .. git.ahead
  end
  if git.behind > 0 then
    ab = ab .. " ↓" .. git.behind
  end
  local branch_text = " " .. clip_text(git.branch, 14, true) .. ab .. " "
  chunks[#chunks + 1] = { branch_text, branch_pill_hl() }
  chunks[#chunks + 1] = { "  ", "Normal" }

  if git.total_files == 0 then
    chunks[#chunks + 1] = { "clean", "Comment" }
  else
    local first = true
    for _, kind in ipairs({ "M", "A", "D", "?" }) do
      local n = git.counts[kind] or 0
      if n > 0 then
        if not first then
          chunks[#chunks + 1] = { " ", "Normal" }
        end
        first = false
        chunks[#chunks + 1] = { tostring(n) .. kind, status_hl(kind) }
      end
    end
  end

  return chunks
end

---@param commit table
---@param width integer
---@return table[]
local function build_git_commit_chunks(commit, width)
  local hash = clip_text(commit.hash, 7, false)
  local rel = commit.rel
  local rel_w = vim.fn.strdisplaywidth(rel)
  local subj_w = math.max(10, width - 2 - #hash - 2 - 2 - rel_w)
  local subj = clip_text(commit.subject, subj_w, true)
  local pad = math.max(2, width - 2 - #hash - 2 - vim.fn.strdisplaywidth(subj) - rel_w)

  return {
    { "  ", "Normal" },
    { hash, "Comment" },
    { "  ", "Normal" },
    { subj, "Normal" },
    { string.rep(" ", pad), "Normal" },
    { rel, "Comment" },
  }
end

---@param row table
---@param max_churn integer
---@param width integer
---@return table[]
local function build_git_rollup_chunks(row, max_churn, width)
  local badge_w = 4
  local bar_w = 5
  local stat_w = 11
  local fixed_right = 1 + badge_w + 1 + bar_w + 1 + stat_w
  local path_w = math.max(10, width - 4 - fixed_right)

  local chunks = { { "  ", "Normal" } }
  if row.is_dir then
    chunks[#chunks + 1] = { " ", "Directory" }
  else
    chunks[#chunks + 1] = { "● ", status_hl(row.kind) }
  end

  local label = smart_truncate_path(row.label, path_w)
  local label_w = vim.fn.strdisplaywidth(label)
  chunks[#chunks + 1] = { label, row.is_dir and "Directory" or "Normal" }
  chunks[#chunks + 1] = { string.rep(" ", math.max(1, path_w - label_w + 1)), "Normal" }

  if row.is_dir then
    local tag = tostring(row.count) .. row.kind
    local pad = math.max(0, badge_w - #tag)
    if pad > 0 then
      chunks[#chunks + 1] = { string.rep(" ", pad), "Normal" }
    end
    chunks[#chunks + 1] = { tag, status_hl(row.kind) }
  else
    chunks[#chunks + 1] = { string.rep(" ", badge_w), "Normal" }
  end

  chunks[#chunks + 1] = { " ", "Normal" }

  if row.add == 0 and row.del == 0 then
    chunks[#chunks + 1] = { string.rep(" ", bar_w), "Normal" }
  else
    local g, r, e = sparkbar_counts(row.add, row.del, max_churn)
    if g > 0 then
      chunks[#chunks + 1] = { string.rep("▪", g), "DiagnosticOk" }
    end
    if r > 0 then
      chunks[#chunks + 1] = { string.rep("▪", r), "DiagnosticError" }
    end
    if e > 0 then
      chunks[#chunks + 1] = { string.rep("·", e), "Comment" }
    end
  end

  chunks[#chunks + 1] = { " ", "Normal" }

  if row.add == 0 and row.del == 0 then
    local lbl = row.kind == "?" and "new" or row.kind
    chunks[#chunks + 1] = { lbl, status_hl(row.kind) }
  else
    local add_s = row.add > 0 and ("+" .. format_compact_num(row.add)) or ""
    local del_s = row.del > 0 and ("-" .. format_compact_num(row.del)) or ""
    if add_s ~= "" then
      chunks[#chunks + 1] = { add_s, "DiagnosticOk" }
    end
    if add_s ~= "" and del_s ~= "" then
      chunks[#chunks + 1] = { " ", "Normal" }
    end
    if del_s ~= "" then
      chunks[#chunks + 1] = { del_s, "DiagnosticError" }
    end
  end

  return chunks
end

---@param w integer
---@param h integer
---@return table[]
local function build_git_rows(w, h)
  if not state.git_root then
    return {}
  end

  local git_w = math.min(MAX_GIT_WIDTH, math.max(24, w - 4))
  local left_pad = string.rep(" ", math.max(0, math.floor((w - git_w) / 2)))
  local max_commits = h < 28 and 2 or MAX_GIT_COMMITS
  local max_rows = h < 28 and 3 or MAX_GIT_ROWS

  local raw_rows = {}
  if not state.git_loaded then
    raw_rows[#raw_rows + 1] = {
      { " ", "Special" },
      { "Git Status", "Title" },
    }
    raw_rows[#raw_rows + 1] = {
      { "  Loading...", "Comment" },
    }
  elseif state.git_data then
    local git = state.git_data
    raw_rows[#raw_rows + 1] = build_git_header_chunks(git)

    if #git.commits > 0 then
      raw_rows[#raw_rows + 1] = { { "  Recent Commits", "Comment" } }
      local n_commits = math.min(#git.commits, max_commits)
      for i = 1, n_commits do
        raw_rows[#raw_rows + 1] = build_git_commit_chunks(git.commits[i], git_w)
      end
    end

    if #git.rows > 0 then
      if #git.commits > 0 then
        raw_rows[#raw_rows + 1] = { { "", "Normal" } }
      end
      raw_rows[#raw_rows + 1] = { { "  Top Changes", "Comment" } }

      local shown = math.min(#git.rows, max_rows)
      local max_churn = 0
      for i = 1, shown do
        local churn = git.rows[i].add + git.rows[i].del
        if churn > max_churn then
          max_churn = churn
        end
      end

      for i = 1, shown do
        raw_rows[#raw_rows + 1] = build_git_rollup_chunks(git.rows[i], max_churn, git_w)
      end

      if #git.rows > shown then
        raw_rows[#raw_rows + 1] = {
          { string.format("  … +%d more", #git.rows - shown), "Comment" },
        }
      end
    end
  end

  local out = {}
  for _, row in ipairs(raw_rows) do
    local clipped = clip_chunks(row, git_w)
    if #clipped == 0 then
      out[#out + 1] = { { "", "Normal" } }
    else
      local padded = { { left_pad, "Normal" } }
      for _, chunk in ipairs(clipped) do
        padded[#padded + 1] = chunk
      end
      out[#out + 1] = padded
    end
  end
  return out
end

---@param text string
---@param width integer
---@return integer
local function center_pad(text, width)
  local tw = vim.fn.strdisplaywidth(text)
  return math.max(0, math.floor((width - tw) / 2))
end

---@param w integer
---@return table[]?
local function build_startup_footer_row(w)
  local ok, lazy = pcall(require, "lazy")
  if not ok or type(lazy.stats) ~= "function" then
    return nil
  end
  local stats = lazy.stats()
  local ms = math.floor((stats.startuptime or 0) * 100 + 0.5) / 100
  local icon = "⚡ "
  local body = string.format("Neovim loaded %d/%d plugins in %.2fms", stats.loaded or 0, stats.count or 0, ms)
  local pad = string.rep(" ", center_pad(icon .. body, w))
  return {
    { pad, "Normal" },
    { icon, "Special" },
    { body, "Comment" },
  }
end

---@param buf integer
---@param win integer
local function render_intro(buf, win)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(win) then
    return
  end

  local w = vim.api.nvim_win_get_width(win)
  local h = vim.api.nvim_win_get_height(win)

  local rows = {}
  for _, line in ipairs(LOGO) do
    rows[#rows + 1] = { { string.rep(" ", center_pad(line, w)) .. line, "Title" } }
  end
  rows[#rows + 1] = { { "", "Normal" } }

  local git_rows = build_git_rows(w, h)
  if #git_rows > 0 then
    for _, gr in ipairs(git_rows) do
      rows[#rows + 1] = gr
    end
    rows[#rows + 1] = { { "", "Normal" } }
  end

  if w >= TWO_COL_SHORTCUT_MIN_W then
    local half = math.ceil(#SHORTCUTS / 2)
    local left_desc_w = 0
    local right_desc_w = 0
    for i = 1, half do
      left_desc_w = math.max(left_desc_w, vim.fn.strdisplaywidth(SHORTCUTS[i].desc))
    end
    for i = half + 1, #SHORTCUTS do
      right_desc_w = math.max(right_desc_w, vim.fn.strdisplaywidth(SHORTCUTS[i].desc))
    end
    local col_gap = 6
    local block_w = 1 + 3 + left_desc_w + col_gap + 1 + 3 + right_desc_w
    local left_pad = string.rep(" ", math.max(0, math.floor((w - block_w) / 2)))
    local gap = string.rep(" ", col_gap)

    for i = 1, half do
      local l = SHORTCUTS[i]
      local r = SHORTCUTS[i + half]
      local l_pad = string.rep(" ", left_desc_w - vim.fn.strdisplaywidth(l.desc))
      local row = {
        { left_pad, "Normal" },
        { l.key, "Special" },
        { "   ", "Normal" },
        { l.desc .. l_pad, "Comment" },
      }
      if r then
        row[#row + 1] = { gap, "Normal" }
        row[#row + 1] = { r.key, "Special" }
        row[#row + 1] = { "   ", "Normal" }
        row[#row + 1] = { r.desc, "Comment" }
      end
      rows[#rows + 1] = row
    end
  else
    local max_key = 0
    local max_desc = 0
    for _, item in ipairs(SHORTCUTS) do
      max_key = math.max(max_key, vim.fn.strdisplaywidth(item.key))
      max_desc = math.max(max_desc, vim.fn.strdisplaywidth(item.desc))
    end
    local block_w = max_key + 3 + max_desc
    local left_pad = string.rep(" ", math.max(0, math.floor((w - block_w) / 2)))

    for _, item in ipairs(SHORTCUTS) do
      local key, desc = item.key, item.desc
      local key_pad = string.rep(" ", max_key - vim.fn.strdisplaywidth(key))
      rows[#rows + 1] = {
        { left_pad, "Normal" },
        { key .. key_pad, "Special" },
        { "   ", "Normal" },
        { desc, "Comment" },
      }
    end
  end

  local footer_row = build_startup_footer_row(w)
  if footer_row then
    rows[#rows + 1] = { { "", "Normal" } }
    rows[#rows + 1] = footer_row
  end

  local top_pad = math.max(0, math.floor((h - #rows) / 2) - 1)
  local virt_lines = {}
  for _ = 1, top_pad do
    virt_lines[#virt_lines + 1] = { { "", "Normal" } }
  end
  for _, r in ipairs(rows) do
    virt_lines[#virt_lines + 1] = r
  end

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, {
    virt_lines = virt_lines,
    virt_lines_above = false,
  })
end

---@param buf integer
---@return boolean
local function is_empty_unnamed(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  if vim.api.nvim_buf_get_name(buf) ~= "" then
    return false
  end
  if vim.bo[buf].modified or vim.bo[buf].buftype ~= "" then
    return false
  end
  if vim.api.nvim_buf_line_count(buf) ~= 1 then
    return false
  end
  local first_line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
  return first_line == ""
end

---@param buf integer
---@param git_root string
local function fetch_git_status(buf, git_root)
  local gen = (state.git_gen or 0) + 1
  state.git_gen = gen

  local results = {}
  local remaining = 4

  local function on_part(key, res)
    results[key] = (res.code == 0 and res.stdout) or ""
    remaining = remaining - 1
    if remaining == 0 then
      vim.schedule(function()
        if state.buf ~= buf or state.git_gen ~= gen or not vim.api.nvim_buf_is_valid(buf) then
          return
        end
        if not state.win or not vim.api.nvim_win_is_valid(state.win) then
          return
        end
        state.git_loaded = true
        state.git_data = parse_git_data(results.status, results.unstaged, results.staged, results.log)
        render_intro(buf, state.win)
      end)
    end
  end

  local sys_opts = { text = true, cwd = git_root }
  vim.system(
    { "git", "-c", "core.quotepath=false", "--no-pager", "status", "--porcelain=v2", "--branch" },
    sys_opts,
    function(res)
      on_part("status", res)
    end
  )
  vim.system({ "git", "-c", "core.quotepath=false", "--no-pager", "diff", "--numstat" }, sys_opts, function(res)
    on_part("unstaged", res)
  end)
  vim.system(
    { "git", "-c", "core.quotepath=false", "--no-pager", "diff", "--cached", "--numstat" },
    sys_opts,
    function(res)
      on_part("staged", res)
    end
  )
  vim.system(
    { "git", "--no-pager", "log", "-n", tostring(MAX_GIT_COMMITS), "--format=%h%x1f%s%x1f%cr" },
    sys_opts,
    function(res)
      on_part("log", res)
    end
  )
end

---@param buf? integer
---@param win? integer
function M.show(buf, win)
  clear_intro()

  buf = buf or vim.api.nvim_get_current_buf()
  win = win or vim.api.nvim_get_current_win()
  if not is_empty_unnamed(buf) or not vim.api.nvim_win_is_valid(win) then
    return
  end

  local saved = {}
  for opt, val in pairs(CLEAN_WO) do
    saved[opt] = vim.wo[win][opt]
    pcall(function()
      vim.wo[win][opt] = val
    end)
  end

  state.buf = buf
  state.win = win
  state.saved_wo = saved
  state.mapped_keys = {}
  local cwd = vim.uv.cwd() or vim.fn.getcwd()
  state.git_root = vim.fs.root(cwd, ".git")
  state.git_loaded = false
  state.git_data = nil

  for _, sc in ipairs(SHORTCUTS) do
    local opts = { buffer = buf, nowait = true, silent = true, desc = "Intro: " .. sc.desc }
    vim.keymap.set("n", sc.key, sc.action, opts)
    state.mapped_keys[#state.mapped_keys + 1] = sc.key
    if sc.aliases then
      for _, alias in ipairs(sc.aliases) do
        vim.keymap.set("n", alias, sc.action, opts)
        state.mapped_keys[#state.mapped_keys + 1] = alias
      end
    end
  end

  local group = vim.api.nvim_create_augroup("native_intro_active", { clear = true })
  state.group = group

  vim.api.nvim_create_autocmd(
    { "InsertEnter", "TextChanged", "TextChangedI", "BufReadPre", "BufFilePost", "BufWinLeave" },
    {
      group = group,
      buffer = buf,
      callback = function()
        clear_intro()
      end,
    }
  )

  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(ev)
      if ev.buf ~= state.buf and vim.api.nvim_win_get_config(0).relative == "" then
        clear_intro()
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "VimResized", "WinResized" }, {
    group = group,
    callback = function()
      if state.buf and state.win then
        render_intro(state.buf, state.win)
      end
    end,
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "LazyVimStarted", "LazyDone" },
    callback = function()
      if state.buf and state.win then
        render_intro(state.buf, state.win)
      end
    end,
  })

  render_intro(buf, win)
  if state.git_root then
    fetch_git_status(buf, state.git_root)
  end
end

local function maybe_show_on_startup()
  if auto_opened then
    return
  end

  local argc = vim.fn.argc()
  if argc == 1 then
    local arg0 = vim.fn.argv(0)
    if vim.fn.isdirectory(arg0) == 1 then
      auto_opened = true
      pcall(vim.cmd.cd, vim.fn.fnameescape(vim.fn.fnamemodify(arg0, ":p")))
      local old = vim.api.nvim_get_current_buf()
      vim.cmd("enew")
      pcall(vim.api.nvim_buf_delete, old, { force = true })
      M.show()
    end
    return
  end

  if argc ~= 0 then
    return
  end

  local buf = vim.api.nvim_get_current_buf()
  if is_empty_unnamed(buf) then
    auto_opened = true
    M.show(buf, vim.api.nvim_get_current_win())
  end
end

function M.setup()
  if not setup_done then
    setup_done = true

    vim.api.nvim_create_user_command("Intro", function()
      if not is_empty_unnamed(vim.api.nvim_get_current_buf()) then
        vim.cmd("enew")
      end
      M.show()
    end, { desc = "Show minimal custom intro" })

    local group = vim.api.nvim_create_augroup("native_intro", { clear = true })
    vim.api.nvim_create_autocmd("VimEnter", {
      group = group,
      nested = true,
      callback = maybe_show_on_startup,
    })
  end

  if vim.v.vim_did_enter == 1 then
    maybe_show_on_startup()
  end
end

return M
