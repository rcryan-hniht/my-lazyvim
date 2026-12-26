local M = {}

local TMUX_THEME_CONF = vim.fn.expand("~/.config/tmux/themes.conf")
local MTIME_CHECK_INTERVAL_MS = 1000

local MODE_MAP = {
  ["n"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["no"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["nov"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["noV"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["no\22"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["niI"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["niR"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["niV"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["nt"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["ntT"] = { label = "NORMAL", hl = "NativeStatusModeNormal" },
  ["i"] = { label = "INSERT", hl = "NativeStatusModeInsert" },
  ["ic"] = { label = "INSERT", hl = "NativeStatusModeInsert" },
  ["ix"] = { label = "INSERT", hl = "NativeStatusModeInsert" },
  ["v"] = { label = "VISUAL", hl = "NativeStatusModeVisual" },
  ["vs"] = { label = "VISUAL", hl = "NativeStatusModeVisual" },
  ["V"] = { label = "V-LINE", hl = "NativeStatusModeVisual" },
  ["Vs"] = { label = "V-LINE", hl = "NativeStatusModeVisual" },
  ["\22"] = { label = "V-BLOCK", hl = "NativeStatusModeVisual" },
  ["\22s"] = { label = "V-BLOCK", hl = "NativeStatusModeVisual" },
  ["s"] = { label = "SELECT", hl = "NativeStatusModeVisual" },
  ["S"] = { label = "SELECT", hl = "NativeStatusModeVisual" },
  ["\19"] = { label = "SELECT", hl = "NativeStatusModeVisual" },
  ["R"] = { label = "REPLACE", hl = "NativeStatusModeReplace" },
  ["Rc"] = { label = "REPLACE", hl = "NativeStatusModeReplace" },
  ["Rx"] = { label = "REPLACE", hl = "NativeStatusModeReplace" },
  ["Rv"] = { label = "REPLACE", hl = "NativeStatusModeReplace" },
  ["Rvc"] = { label = "REPLACE", hl = "NativeStatusModeReplace" },
  ["Rvx"] = { label = "REPLACE", hl = "NativeStatusModeReplace" },
  ["c"] = { label = "COMMAND", hl = "NativeStatusModeCommand" },
  ["cv"] = { label = "COMMAND", hl = "NativeStatusModeCommand" },
  ["ce"] = { label = "COMMAND", hl = "NativeStatusModeCommand" },
  ["r"] = { label = "COMMAND", hl = "NativeStatusModeCommand" },
  ["rm"] = { label = "COMMAND", hl = "NativeStatusModeCommand" },
  ["r?"] = { label = "COMMAND", hl = "NativeStatusModeCommand" },
  ["!"] = { label = "COMMAND", hl = "NativeStatusModeCommand" },
  ["t"] = { label = "TERMINAL", hl = "NativeStatusModeTerminal" },
}

local sev = vim.diagnostic.severity

-- Match tmux status-right (" EN " / " VI ") 1-cell trailing padding;
-- mode badge on the left uses " LABEL " flush at col 0, matching tmux status-left (" #S ").
local RIGHT_PAD = " "

local setup_done = false
local cached_mtime = nil
local cached_bg_opt = nil
local cached_transparent = nil
local last_stat_ms = 0

---@param name string
---@return string?
local function hl_hex(name, field)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if ok and type(hl) == "table" and type(hl[field]) == "number" then
    return string.format("#%06x", hl[field])
  end
  return nil
end

---@return table?
local function read_tmux_palette()
  local f = io.open(TMUX_THEME_CONF, "r")
  if not f then
    return nil
  end

  local is_light = vim.o.background == "light"
  local palette = {}

  for line in f:lines() do
    local key = line:match("^set%s+%-g%s+@theme%-([%a]+)%s+")
    if key then
      local hexes = {}
      for hex in line:gmatch("#%x%x%x%x%x%x") do
        table.insert(hexes, hex)
      end
      if #hexes >= 2 then
        palette[key] = is_light and hexes[1] or hexes[2]
      elseif #hexes == 1 then
        palette[key] = hexes[1]
      end
    end
  end
  f:close()

  if palette.bg and palette.fg and palette.accent then
    palette.surface = palette.surface or palette.muted or palette.bg
    palette.muted = palette.muted or palette.fg
    return palette
  end
  return nil
end

---@return table
local function fallback_palette()
  local is_light = vim.o.background == "light"
  return {
    bg = hl_hex("Normal", "bg") or (is_light and "#edeef2" or "#0f1014"),
    surface = hl_hex("Visual", "bg") or (is_light and "#d4d5dc" or "#2a2b36"),
    fg = hl_hex("Normal", "fg") or (is_light and "#282930" or "#c1c1c1"),
    muted = hl_hex("Comment", "fg") or (is_light and "#5f6370" or "#6e738d"),
    accent = hl_hex("Function", "fg") or (is_light and "#2e7de9" or "#7aa2f7"),
  }
end

function M.refresh_highlights()
  local st = vim.uv.fs_stat(TMUX_THEME_CONF)
  cached_mtime = st and (st.mtime.sec .. ":" .. st.mtime.nsec) or ""
  cached_bg_opt = vim.o.background
  cached_transparent = vim.g.nvim_transparent ~= false
  last_stat_ms = vim.uv.now()

  local pal = read_tmux_palette() or fallback_palette()
  local bar_bg = cached_transparent and "NONE" or pal.bg

  local err_fg = hl_hex("DiagnosticError", "fg") or pal.accent
  local warn_fg = hl_hex("DiagnosticWarn", "fg") or pal.accent
  local info_fg = hl_hex("DiagnosticInfo", "fg") or pal.accent
  local hint_fg = hl_hex("DiagnosticHint", "fg") or pal.muted
  local insert_bg = hl_hex("String", "fg") or info_fg

  local set_hl = vim.api.nvim_set_hl
  set_hl(0, "NativeStatusBg", { fg = pal.fg, bg = bar_bg })
  set_hl(0, "NativeStatusFg", { fg = pal.fg, bg = bar_bg })
  set_hl(0, "NativeStatusMuted", { fg = pal.muted, bg = bar_bg })
  set_hl(0, "NativeStatusPill", { fg = pal.accent, bg = pal.surface, bold = true })

  -- Mode badges matching tmux's `#S` (" #S ") pill style
  set_hl(0, "NativeStatusModeNormal", { fg = pal.bg, bg = pal.accent, bold = true })
  set_hl(0, "NativeStatusModeInsert", { fg = pal.bg, bg = insert_bg, bold = true })
  set_hl(0, "NativeStatusModeVisual", { fg = pal.bg, bg = warn_fg, bold = true })
  set_hl(0, "NativeStatusModeReplace", { fg = pal.bg, bg = err_fg, bold = true })
  set_hl(0, "NativeStatusModeCommand", { fg = pal.accent, bg = pal.surface, bold = true })
  set_hl(0, "NativeStatusModeTerminal", { fg = pal.accent, bg = pal.surface, bold = true })

  -- Semantic diagnostics & file flags with transparent-safe bar bg
  set_hl(0, "NativeStatusDiagError", { fg = err_fg, bg = bar_bg })
  set_hl(0, "NativeStatusDiagWarn", { fg = warn_fg, bg = bar_bg })
  set_hl(0, "NativeStatusDiagInfo", { fg = info_fg, bg = bar_bg })
  set_hl(0, "NativeStatusDiagHint", { fg = hint_fg, bg = bar_bg })
end

local function sync_highlights_if_needed()
  local transparent = vim.g.nvim_transparent ~= false
  if cached_mtime == nil or cached_bg_opt ~= vim.o.background or cached_transparent ~= transparent then
    M.refresh_highlights()
    return
  end

  local now = vim.uv.now()
  if now - last_stat_ms < MTIME_CHECK_INTERVAL_MS then
    return
  end
  last_stat_ms = now

  local st = vim.uv.fs_stat(TMUX_THEME_CONF)
  local mtime = st and (st.mtime.sec .. ":" .. st.mtime.nsec) or ""
  if mtime ~= cached_mtime then
    M.refresh_highlights()
  end
end

---@param str string
---@return string
local function escape_stl(str)
  return (str:gsub("%%", "%%%%"))
end

---@param hl string
---@param text string
---@return string
local function seg(hl, text)
  return "%#" .. hl .. "#" .. text .. "%#NativeStatusBg#"
end

---@param buf integer
---@return string
local function git_branch(buf)
  local head = vim.b[buf].gitsigns_head
  if type(head) == "string" and head ~= "" then
    return seg("NativeStatusMuted", " " .. escape_stl(head))
  end
  return ""
end

---@param buf integer
---@return string
local function file_flags(buf)
  local flags = {}
  if vim.bo[buf].modified then
    table.insert(flags, seg("NativeStatusDiagWarn", "[+]"))
  end
  if vim.bo[buf].readonly or not vim.bo[buf].modifiable then
    local bt = vim.bo[buf].buftype
    if bt == "" then
      table.insert(flags, seg("NativeStatusDiagError", "[RO]"))
    end
  end
  return table.concat(flags, " ")
end

---@param buf integer
---@return string
local function diagnostics(buf)
  local counts = vim.diagnostic.count(buf)
  local parts = {}

  local e = counts[sev.ERROR] or 0
  local w = counts[sev.WARN] or 0
  local i = counts[sev.INFO] or 0
  local h = counts[sev.HINT] or 0

  if e > 0 then
    table.insert(parts, seg("NativeStatusDiagError", " " .. e))
  end
  if w > 0 then
    table.insert(parts, seg("NativeStatusDiagWarn", " " .. w))
  end
  if i > 0 then
    table.insert(parts, seg("NativeStatusDiagInfo", " " .. i))
  end
  if h > 0 then
    table.insert(parts, seg("NativeStatusDiagHint", "󰌵 " .. h))
  end

  return table.concat(parts, " ")
end

---@param buf integer
---@return string
local function lsp_or_filetype(buf)
  local clients = vim.lsp.get_clients({ bufnr = buf })
  if #clients > 0 then
    local seen = {}
    local names = {}
    for _, client in ipairs(clients) do
      if client.name and not seen[client.name] then
        seen[client.name] = true
        table.insert(names, escape_stl(client.name))
      end
    end
    if #names > 0 then
      return seg("NativeStatusPill", " " .. table.concat(names, ",") .. " ")
    end
  end

  local ft = vim.bo[buf].filetype
  if ft and ft ~= "" then
    return seg("NativeStatusPill", " " .. escape_stl(ft) .. " ")
  end
  return ""
end

---@return string
function M.render()
  sync_highlights_if_needed()

  local winid = vim.g.statusline_winid
  local buf = (winid and winid ~= 0 and vim.api.nvim_win_is_valid(winid)) and vim.api.nvim_win_get_buf(winid) or 0

  local raw_mode = vim.api.nvim_get_mode().mode
  local mode = MODE_MAP[raw_mode]
    or MODE_MAP[raw_mode:sub(1, 1)]
    or { label = raw_mode:upper(), hl = "NativeStatusModeNormal" }

  local left = {
    seg(mode.hl, " " .. mode.label .. " "),
  }
  local branch = git_branch(buf)
  if branch ~= "" then
    table.insert(left, branch)
  end
  table.insert(left, seg("NativeStatusFg", "%<%f"))
  local flags = file_flags(buf)
  if flags ~= "" then
    table.insert(left, flags)
  end

  local right = {}
  local diag = diagnostics(buf)
  if diag ~= "" then
    table.insert(right, diag)
  end

  local lang = lsp_or_filetype(buf)
  if lang ~= "" then
    table.insert(right, lang)
  end

  table.insert(right, seg("NativeStatusMuted", "%l:%c"))
  table.insert(right, seg("NativeStatusMuted", "%p%%"))

  return "%#NativeStatusBg#" .. table.concat(left, "  ") .. "%=" .. table.concat(right, "  ") .. RIGHT_PAD
end

function M.setup()
  vim.o.cmdheight = 0
  vim.o.statusline = "%!v:lua.require('util.statusline').render()"
  M.refresh_highlights()

  if setup_done then
    return
  end
  setup_done = true

  local group = vim.api.nvim_create_augroup("native_statusline", { clear = true })

  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      M.refresh_highlights()
    end,
  })

  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "background",
    callback = function()
      M.refresh_highlights()
    end,
  })

  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      M.refresh_highlights()
      vim.cmd("redrawstatus")
    end,
  })
end

return M
