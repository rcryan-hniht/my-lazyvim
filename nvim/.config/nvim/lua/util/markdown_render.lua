local M = {}

local TMUX_THEME_CONF = vim.fn.expand("~/.config/tmux/themes.conf")
local DEBOUNCE_MS = 18
local VIEWPORT_PAD = 30
local MAX_DIVIDER_WIDTH = 80

local ns = vim.api.nvim_create_namespace("native_markdown_render")

local BULLET_CHARS = { "•", "◦", "▪", "▫" }

local SAKURA_STOPS = {
  deep = "#5c1a3d",
  pink = "#ff5e99",
  petal = "#ffa6c9",
  blush = "#ffe5ec",
}

local STARLIGHT = {
  bg_core = "#faf9f5",
  bg_mantle = "#f2f0e6",
  bg_surface = "#e6e1cc",
  fg_core = "#1e1e14",
  fg_strong = "#484824",
  fg_muted = "#6c747e",
  primary = "#064687",
  primary_strong = "#1e75b1",
  title = "#2c68a5",
  border = "#416891",
  dir = "#306074",
  secondary = "#786e14",
}

local cached_tmux_theme = nil
local cached_tmux_theme_at = 0

---@param force? boolean
---@return "light"|"dark"|nil
local function read_tmux_theme(force)
  if not vim.env.TMUX or vim.env.TMUX == "" then
    return nil
  end
  local now = vim.uv.now()
  if not force and cached_tmux_theme ~= nil and (now - cached_tmux_theme_at) < 1000 then
    return cached_tmux_theme
  end
  local out = vim.fn.system({ "tmux", "display-message", "-p", "#{client_theme}" })
  cached_tmux_theme_at = now
  if vim.v.shell_error == 0 then
    local val = vim.trim(out):lower()
    if val == "light" or val == "dark" then
      cached_tmux_theme = val
      return val
    end
  end
  return nil
end

---@param force? boolean
---@return boolean
local function is_light_theme(force)
  local t = read_tmux_theme(force)
  if t ~= nil then
    return t == "light"
  end
  return vim.o.background == "light"
end

local CALLOUT_META = {
  NOTE = { icon = "󰋽", label = "Note", hl = "NativeMdCalloutInfo", bg = "NativeMdCalloutInfoBg" },
  INFO = { icon = "󰋽", label = "Info", hl = "NativeMdCalloutInfo", bg = "NativeMdCalloutInfoBg" },
  ABSTRACT = { icon = "󰨸", label = "Abstract", hl = "NativeMdCalloutInfo", bg = "NativeMdCalloutInfoBg" },
  SUMMARY = { icon = "󰨸", label = "Summary", hl = "NativeMdCalloutInfo", bg = "NativeMdCalloutInfoBg" },
  TLDR = { icon = "󰨸", label = "TL;DR", hl = "NativeMdCalloutInfo", bg = "NativeMdCalloutInfoBg" },
  TODO = { icon = "󰗡", label = "Todo", hl = "NativeMdCalloutInfo", bg = "NativeMdCalloutInfoBg" },
  TIP = { icon = "󰌶", label = "Tip", hl = "NativeMdCalloutTip", bg = "NativeMdCalloutTipBg" },
  HINT = { icon = "󰌶", label = "Hint", hl = "NativeMdCalloutTip", bg = "NativeMdCalloutTipBg" },
  SUCCESS = { icon = "󰄬", label = "Success", hl = "NativeMdCalloutTip", bg = "NativeMdCalloutTipBg" },
  CHECK = { icon = "󰄬", label = "Check", hl = "NativeMdCalloutTip", bg = "NativeMdCalloutTipBg" },
  DONE = { icon = "󰄬", label = "Done", hl = "NativeMdCalloutTip", bg = "NativeMdCalloutTipBg" },
  IMPORTANT = { icon = "󰅾", label = "Important", hl = "NativeMdCalloutImportant", bg = "NativeMdCalloutImportantBg" },
  WARNING = { icon = "󰀪", label = "Warning", hl = "NativeMdCalloutWarn", bg = "NativeMdCalloutWarnBg" },
  WARN = { icon = "󰀪", label = "Warning", hl = "NativeMdCalloutWarn", bg = "NativeMdCalloutWarnBg" },
  ATTENTION = { icon = "󰀪", label = "Attention", hl = "NativeMdCalloutWarn", bg = "NativeMdCalloutWarnBg" },
  CAUTION = { icon = "󰳦", label = "Caution", hl = "NativeMdCalloutDanger", bg = "NativeMdCalloutDangerBg" },
  DANGER = { icon = "󰳦", label = "Danger", hl = "NativeMdCalloutDanger", bg = "NativeMdCalloutDangerBg" },
  ERROR = { icon = "󰳦", label = "Error", hl = "NativeMdCalloutDanger", bg = "NativeMdCalloutDangerBg" },
  BUG = { icon = "󰨰", label = "Bug", hl = "NativeMdCalloutDanger", bg = "NativeMdCalloutDangerBg" },
  QUOTE = { icon = "󱆨", label = "Quote", hl = "NativeMdCalloutQuote", bg = "NativeMdCalloutQuoteBg" },
  CITE = { icon = "󱆨", label = "Cite", hl = "NativeMdCalloutQuote", bg = "NativeMdCalloutQuoteBg" },
}

local LANG_ICONS = {
  lua = " ",
  python = " ",
  py = " ",
  bash = " ",
  sh = " ",
  zsh = " ",
  javascript = " ",
  js = " ",
  typescript = " ",
  ts = " ",
  rust = " ",
  rs = " ",
  go = " ",
  c = " ",
  cpp = " ",
  json = " ",
  yaml = " ",
  yml = " ",
  toml = " ",
  markdown = " ",
  md = " ",
  html = " ",
  css = " ",
  sql = " ",
}

local setup_done = false
local cached_hl_key = nil

---@type table<integer, uv.uv_timer_t>
local timers = {}

---@type table<integer, table<integer, { conceallevel: integer, concealcursor: string }>>
local saved_win_opts = {}

---@param name string
---@param field "fg"|"bg"
---@return string?
local function hl_hex(name, field)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if ok and type(hl) == "table" and type(hl[field]) == "number" then
    return string.format("#%06x", hl[field])
  end
  return nil
end

---@param hex string
---@return integer, integer, integer
local function hex_to_rgb(hex)
  local clean = hex:gsub("^#", "")
  return tonumber(clean:sub(1, 2), 16) or 0, tonumber(clean:sub(3, 4), 16) or 0, tonumber(clean:sub(5, 6), 16) or 0
end

---@param fg_hex string
---@param bg_hex string
---@param alpha number 0..1 weight of fg_hex
---@return string
local function blend_hex(fg_hex, bg_hex, alpha)
  local fr, fg, fb = hex_to_rgb(fg_hex)
  local br, bg, bb = hex_to_rgb(bg_hex)
  local r = math.floor(fr * alpha + br * (1 - alpha) + 0.5)
  local g = math.floor(fg * alpha + bg * (1 - alpha) + 0.5)
  local b = math.floor(fb * alpha + bb * (1 - alpha) + 0.5)
  return string.format(
    "#%02x%02x%02x",
    math.max(0, math.min(255, r)),
    math.max(0, math.min(255, g)),
    math.max(0, math.min(255, b))
  )
end

---@param is_light? boolean
---@return table?
local function read_tmux_palette(is_light)
  local f = io.open(TMUX_THEME_CONF, "r")
  if not f then
    return nil
  end

  if is_light == nil then
    is_light = is_light_theme(false)
  end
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

---@param hex string
---@return number
local function hex_luma(hex)
  local r, g, b = hex_to_rgb(hex)
  return 0.299 * r + 0.587 * g + 0.114 * b
end

--- Refresh NativeMd* highlight groups to stay aligned with the active colorscheme and themes.conf.
function M.refresh_highlights()
  local is_light = is_light_theme(true)
  local pal = read_tmux_palette(is_light)
  if pal and ((hex_luma(pal.bg) >= 128) ~= is_light) then
    pal = nil
  end
  local base_bg = hl_hex("Normal", "bg") or (pal and pal.bg) or (is_light and STARLIGHT.bg_core or "#11131a")
  local surface = (pal and pal.surface) or hl_hex("Visual", "bg") or (is_light and STARLIGHT.bg_surface or "#262833")
  local fg = hl_hex("Normal", "fg") or (pal and pal.fg) or (is_light and STARLIGHT.fg_core or "#d4d4dc")
  local muted = hl_hex("Comment", "fg") or (pal and pal.muted) or (is_light and STARLIGHT.fg_muted or "#6e738d")

  local accent = (pal and pal.accent) or hl_hex("Title", "fg") or hl_hex("Function", "fg") or "#5badff"
  local info = hl_hex("DiagnosticInfo", "fg") or accent
  local ok_col = hl_hex("DiagnosticOk", "fg") or hl_hex("String", "fg") or "#81c995"
  local warn = hl_hex("DiagnosticWarn", "fg") or hl_hex("Constant", "fg") or "#e0af68"
  local err = hl_hex("DiagnosticError", "fg") or "#e26e6e"

  local soft_alpha = is_light and 0.07 or 0.10
  local theme_accent = is_light and STARLIGHT.primary or SAKURA_STOPS.pink
  local theme_soft = is_light and STARLIGHT.border or SAKURA_STOPS.petal
  local important_tint = is_light and STARLIGHT.primary_strong or SAKURA_STOPS.pink
  local code_bg = is_light and blend_hex(STARLIGHT.bg_mantle, base_bg, 0.70) or blend_hex(surface, base_bg, 0.65)
  local inline_bg = is_light and blend_hex(STARLIGHT.bg_surface, base_bg, 0.75)
    or blend_hex(SAKURA_STOPS.pink, code_bg, 0.10)

  local set_hl = vim.api.nvim_set_hl
  if is_light then
    set_hl(
      0,
      "NativeMdH1",
      { fg = STARLIGHT.primary, bg = blend_hex(STARLIGHT.primary_strong, base_bg, 0.16), bold = true }
    )
    set_hl(
      0,
      "NativeMdH2",
      { fg = STARLIGHT.primary_strong, bg = blend_hex(STARLIGHT.title, base_bg, 0.11), bold = true }
    )
    set_hl(0, "NativeMdH3", { fg = STARLIGHT.title, bg = blend_hex(STARLIGHT.border, base_bg, 0.07), bold = true })
    set_hl(0, "NativeMdH4", { fg = STARLIGHT.dir, bg = blend_hex(STARLIGHT.dir, base_bg, 0.04), bold = true })
    set_hl(0, "NativeMdH5", { fg = STARLIGHT.secondary, bold = false })
    set_hl(0, "NativeMdH6", { fg = STARLIGHT.fg_muted, italic = true })
  else
    set_hl(0, "NativeMdH1", { fg = SAKURA_STOPS.pink, bg = blend_hex(SAKURA_STOPS.pink, base_bg, 0.22), bold = true })
    set_hl(0, "NativeMdH2", { fg = "#ff7eb0", bg = blend_hex(SAKURA_STOPS.pink, base_bg, 0.15), bold = true })
    set_hl(0, "NativeMdH3", { fg = SAKURA_STOPS.petal, bg = blend_hex(SAKURA_STOPS.petal, base_bg, 0.09), bold = true })
    set_hl(0, "NativeMdH4", { fg = "#ffc5da", bg = blend_hex(SAKURA_STOPS.petal, base_bg, 0.05), bold = true })
    set_hl(0, "NativeMdH5", { fg = "#e8a8c0", bold = false })
    set_hl(0, "NativeMdH6", { fg = "#c48da3", italic = true })
  end

  set_hl(0, "NativeMdBullet", { fg = theme_accent, bold = true })
  set_hl(0, "NativeMdTodoUnchecked", { fg = muted, bold = true })
  set_hl(0, "NativeMdTodoChecked", { fg = ok_col, bold = true })
  set_hl(0, "NativeMdTodoProgress", { fg = warn, bold = true })
  set_hl(0, "NativeMdTodoDoneText", { fg = muted, strikethrough = true })

  set_hl(0, "NativeMdQuoteBar", { fg = theme_soft })
  set_hl(0, "NativeMdQuoteText", { fg = muted, italic = true })

  set_hl(0, "NativeMdCalloutInfo", { fg = info, bold = true })
  set_hl(0, "NativeMdCalloutInfoBg", { bg = blend_hex(info, base_bg, soft_alpha) })
  set_hl(0, "NativeMdCalloutTip", { fg = ok_col, bold = true })
  set_hl(0, "NativeMdCalloutTipBg", { bg = blend_hex(ok_col, base_bg, soft_alpha) })
  set_hl(0, "NativeMdCalloutImportant", { fg = theme_accent, bold = true })
  set_hl(0, "NativeMdCalloutImportantBg", { bg = blend_hex(important_tint, base_bg, soft_alpha) })
  set_hl(0, "NativeMdCalloutWarn", { fg = warn, bold = true })
  set_hl(0, "NativeMdCalloutWarnBg", { bg = blend_hex(warn, base_bg, soft_alpha) })
  set_hl(0, "NativeMdCalloutDanger", { fg = err, bold = true })
  set_hl(0, "NativeMdCalloutDangerBg", { bg = blend_hex(err, base_bg, soft_alpha) })
  set_hl(0, "NativeMdCalloutQuote", { fg = muted, bold = true })
  set_hl(0, "NativeMdCalloutQuoteBg", { bg = blend_hex(muted, base_bg, soft_alpha * 0.8) })

  set_hl(0, "NativeMdCodeBlock", { bg = code_bg })
  set_hl(0, "NativeMdCodeBorder", { fg = muted, bg = code_bg })
  set_hl(0, "NativeMdCodeLang", { fg = theme_accent, bg = code_bg, bold = true })
  set_hl(0, "NativeMdCodeInline", { fg = fg, bg = inline_bg })

  set_hl(0, "NativeMdDivider", { fg = muted })
  if is_light then
    local table_header_bg = blend_hex(STARLIGHT.primary_strong, base_bg, 0.12)
    local table_border_fg = STARLIGHT.border
    local table_row_div_fg = blend_hex(STARLIGHT.border, base_bg, 0.35)
    set_hl(0, "NativeMdTableBorder", { fg = table_border_fg })
    set_hl(0, "NativeMdTableRowDivider", { fg = table_row_div_fg })
    set_hl(0, "NativeMdTableHeader", { fg = STARLIGHT.primary, bg = table_header_bg, bold = true })
    set_hl(0, "NativeMdTableHeaderBorder", { fg = table_border_fg, bg = table_header_bg })
    set_hl(0, "NativeMdTableHeaderBg", { bg = table_header_bg })
    set_hl(0, "NativeMdTableCell", { fg = fg })
    set_hl(0, "NativeMdTableBold", { fg = STARLIGHT.primary, bold = true })
    set_hl(0, "NativeMdTableItalic", { fg = STARLIGHT.fg_strong, italic = true })
    set_hl(0, "NativeMdTableStrike", { fg = STARLIGHT.fg_muted, strikethrough = true })
  else
    local table_header_bg = blend_hex(SAKURA_STOPS.pink, base_bg, 0.14)
    local table_border_fg = blend_hex(SAKURA_STOPS.petal, muted, 0.35)
    local table_row_div_fg = blend_hex(muted, base_bg, 0.55)
    set_hl(0, "NativeMdTableBorder", { fg = table_border_fg })
    set_hl(0, "NativeMdTableRowDivider", { fg = table_row_div_fg })
    set_hl(0, "NativeMdTableHeader", { fg = SAKURA_STOPS.pink, bg = table_header_bg, bold = true })
    set_hl(0, "NativeMdTableHeaderBorder", { fg = table_border_fg, bg = table_header_bg })
    set_hl(0, "NativeMdTableHeaderBg", { bg = table_header_bg })
    set_hl(0, "NativeMdTableCell", { fg = fg })
    set_hl(0, "NativeMdTableBold", { fg = SAKURA_STOPS.petal, bold = true })
    set_hl(0, "NativeMdTableItalic", { fg = fg, italic = true })
    set_hl(0, "NativeMdTableStrike", { fg = muted, strikethrough = true })
  end

  set_hl(0, "NativeMdLink", { fg = info, underline = true })
  set_hl(0, "NativeMdLinkIcon", { fg = info })

  local st = vim.uv.fs_stat(TMUX_THEME_CONF)
  local mtime = st and (st.mtime.sec .. ":" .. st.mtime.nsec) or ""
  cached_hl_key = (vim.g.colors_name or "")
    .. "|"
    .. vim.o.background
    .. "|"
    .. (is_light and "light" or "dark")
    .. "|"
    .. mtime
end

local function ensure_highlights()
  local is_light = is_light_theme(false)
  local st = vim.uv.fs_stat(TMUX_THEME_CONF)
  local mtime = st and (st.mtime.sec .. ":" .. st.mtime.nsec) or ""
  local key = (vim.g.colors_name or "")
    .. "|"
    .. vim.o.background
    .. "|"
    .. (is_light and "light" or "dark")
    .. "|"
    .. mtime
  if cached_hl_key ~= key then
    M.refresh_highlights()
  end
end

---@param buf integer?
---@return integer
local function resolve_buf(buf)
  if not buf or buf == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return buf
end

---@param buf integer
---@return boolean
local function is_renderable_buffer(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  if vim.bo[buf].filetype ~= "markdown" then
    return false
  end
  local bt = vim.bo[buf].buftype
  return bt == "" or bt == "nofile"
end

---@param buf integer?
---@return boolean
function M.is_enabled(buf)
  local target = resolve_buf(buf)
  if not is_renderable_buffer(target) then
    return false
  end
  return vim.b[target].native_md_render ~= false
end

---@param buf integer
local function apply_window_conceal(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_is_valid(win) then
      saved_win_opts[win] = saved_win_opts[win] or {}
      if not saved_win_opts[win][buf] then
        saved_win_opts[win][buf] = {
          conceallevel = vim.wo[win].conceallevel,
          concealcursor = vim.wo[win].concealcursor,
        }
      end
      if vim.wo[win].conceallevel ~= 2 then
        vim.wo[win].conceallevel = 2
      end
      if vim.wo[win].concealcursor ~= "" then
        vim.wo[win].concealcursor = ""
      end
    end
  end
end

---@param buf integer
local function disable_window_conceal(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_is_valid(win) then
      local saved = saved_win_opts[win] and saved_win_opts[win][buf]
      vim.wo[win].conceallevel = 0
      if saved then
        vim.wo[win].concealcursor = saved.concealcursor
        saved_win_opts[win][buf] = nil
      end
    end
  end
end

---@param buf integer
---@param row0 integer
---@return string
local function get_line(buf, row0)
  return vim.api.nvim_buf_get_lines(buf, row0, row0 + 1, false)[1] or ""
end

---@param sr integer
---@param er integer
---@param ec integer
---@return integer
local function inclusive_end_row(sr, er, ec)
  if ec == 0 and er > sr then
    return er - 1
  end
  return er
end

---@param buf integer
---@param row integer
---@param col integer
---@param opts table
local function set_mark(buf, row, col, opts)
  pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

---@param text string
---@return string
local function concealed_cell_text(text)
  local s = text
  s = s:gsub("%*%*(.-)%*%*", "%1")
  s = s:gsub("__(.-)__", "%1")
  s = s:gsub("~~(.-)~~", "%1")
  s = s:gsub("%*(.-)%*", "%1")
  s = s:gsub("_(.-)_", "%1")
  s = s:gsub("`(.-)`", "%1")
  s = s:gsub("!%[(.-)%]%([^%)]*%)", "%1")
  s = s:gsub("%[(.-)%]%([^%)]*%)", "󰌹 %1")
  s = s:gsub("%[%[[^|%]]+|([^%]]+)%]%]", "󰌷 %1")
  s = s:gsub("%[%[([^%]]+)%]%]", "󰌷 %1")
  return vim.trim(s)
end

---@param lang string
---@return string
local function format_lang_badge(lang)
  local clean = vim.trim(lang):lower()
  if clean == "" then
    return "code"
  end
  local icon = LANG_ICONS[clean]
  if not icon then
    local ok, mini_icons = pcall(require, "mini.icons")
    if ok and type(mini_icons.get) == "function" then
      local ic = mini_icons.get("filetype", clean)
      if type(ic) == "string" and ic ~= "" then
        icon = ic .. " "
      end
    end
  end
  return (icon or "") .. clean
end

---@param buf integer
---@param sr integer
---@param end_row integer
---@param level integer
local function apply_heading_chrome(buf, sr, end_row, level)
  local card_hl = "NativeMdH" .. level

  for r = sr, end_row do
    if level <= 4 then
      set_mark(buf, r, 0, {
        line_hl_group = card_hl,
        hl_eol = true,
        priority = 110,
      })
    end
    local line = get_line(buf, r)
    if #line > 0 then
      set_mark(buf, r, 0, {
        end_col = #line,
        hl_group = card_hl,
        priority = 115,
      })
    end
  end
end

---@param node TSNode
---@param buf integer
---@param cursor_row0 integer
local function render_atx_heading(node, buf, cursor_row0)
  local sr, _, er, ec = node:range()
  local end_row = inclusive_end_row(sr, er, ec)
  local level = 1
  local marker_sr, marker_sc, marker_ec = nil, nil, nil

  for child in node:iter_children() do
    local ctype = child:type()
    local lvl = ctype:match("^atx_h([1-6])_marker$")
    if lvl then
      level = tonumber(lvl) or 1
      local m_sr, m_sc, _, m_ec = child:range()
      marker_sr, marker_sc, marker_ec = m_sr, m_sc, m_ec
      break
    end
  end

  apply_heading_chrome(buf, sr, end_row, level)

  if marker_sr and marker_sr ~= cursor_row0 then
    local line = get_line(buf, marker_sr)
    local conceal_end = marker_ec
    if line:sub(conceal_end + 1, conceal_end + 1):match("[ \t]") then
      conceal_end = conceal_end + 1
    end
    set_mark(buf, marker_sr, marker_sc, {
      end_col = conceal_end,
      conceal = "",
      priority = 120,
    })
  end
end

---@param node TSNode
---@param buf integer
---@param cursor_row0 integer
local function render_setext_heading(node, buf, cursor_row0)
  local sr, _, er, ec = node:range()
  local end_row = inclusive_end_row(sr, er, ec)
  local level = 1
  local underline_row = nil

  for child in node:iter_children() do
    local ctype = child:type()
    if ctype == "setext_h1_underline" then
      level = 1
      underline_row = child:range()
    elseif ctype == "setext_h2_underline" then
      level = 2
      underline_row = child:range()
    end
  end

  local body_end = underline_row and (underline_row - 1) or end_row
  apply_heading_chrome(buf, sr, body_end, level)

  if underline_row and underline_row ~= cursor_row0 then
    local line = get_line(buf, underline_row)
    set_mark(buf, underline_row, 0, {
      end_col = #line,
      conceal = "",
      priority = 115,
    })
  end
end

---@param node TSNode
---@param buf integer
---@param list_depth integer
---@param cursor_row0 integer
local function render_list_item(node, buf, list_depth, cursor_row0)
  local marker_node = nil
  local task_node = nil

  for child in node:iter_children() do
    local ct = child:type()
    if ct == "list_marker_minus" or ct == "list_marker_plus" or ct == "list_marker_star" then
      marker_node = child
    elseif ct == "task_list_marker_unchecked" or ct == "task_list_marker_checked" then
      task_node = child
    end
  end

  if not marker_node then
    return
  end

  local sr, sc, _, ec = marker_node:range()
  if sr == cursor_row0 then
    return
  end

  local line = get_line(buf, sr)

  -- Standard GFM checkboxes: - [ ] / - [x] / - [X]
  if task_node then
    local t_sr, t_sc, _, t_ec = task_node:range()
    local is_checked = task_node:type() == "task_list_marker_checked"
    local icon = is_checked and "󰱒 " or "󰄱 "
    local icon_hl = is_checked and "NativeMdTodoChecked" or "NativeMdTodoUnchecked"

    local replace_end = t_ec
    if line:sub(replace_end + 1, replace_end + 1) == " " then
      replace_end = replace_end + 1
    end

    if t_sr == sr then
      set_mark(buf, sr, sc, {
        end_col = replace_end,
        conceal = "",
        virt_text = { { icon, icon_hl } },
        virt_text_pos = "inline",
        priority = 120,
      })

      if is_checked and replace_end < #line then
        set_mark(buf, sr, replace_end, {
          end_col = #line,
          hl_group = "NativeMdTodoDoneText",
          priority = 105,
        })
      end
    end
    return
  end

  -- Obsidian in-progress / canceled marker: - [-]
  local after = line:sub(ec + 1)
  if after:match("^%[%-%](%s?)") then
    local prog_end = ec + 3
    if line:sub(prog_end + 1, prog_end + 1) == " " then
      prog_end = prog_end + 1
    end
    set_mark(buf, sr, sc, {
      end_col = prog_end,
      conceal = "",
      virt_text = { { "󰅗 ", "NativeMdTodoProgress" } },
      virt_text_pos = "inline",
      priority = 120,
    })
    return
  end

  -- Plain unordered bullet
  local bullet = BULLET_CHARS[((list_depth - 1) % #BULLET_CHARS) + 1]
  local conceal_end = math.min(ec, sc + 1)
  set_mark(buf, sr, sc, {
    end_col = conceal_end,
    conceal = bullet,
    hl_group = "NativeMdBullet",
    priority = 120,
  })
end

---@param node TSNode
---@param buf integer
---@param cursor_row0 integer
local function render_block_quote(node, buf, cursor_row0)
  local sr, _, er, ec = node:range()
  local end_row = inclusive_end_row(sr, er, ec)

  local first_line = get_line(buf, sr)
  local callout_type, title_tail = first_line:match("^%s*>%s*%[!([%a%-_]+)%][+-]?%s*(.*)$")
  local callout = nil
  local custom_key = nil
  if callout_type then
    custom_key = callout_type:upper()
    callout = CALLOUT_META[custom_key]
      or {
        icon = "󰋽",
        label = custom_key:sub(1, 1) .. custom_key:sub(2):lower(),
        hl = "NativeMdCalloutInfo",
        bg = "NativeMdCalloutInfoBg",
      }
  end

  local bar_hl = callout and callout.hl or "NativeMdQuoteBar"

  for r = sr, end_row do
    if callout then
      set_mark(buf, r, 0, {
        line_hl_group = callout.bg,
        hl_eol = true,
        priority = 95,
      })
    end

    if r ~= cursor_row0 then
      local line = get_line(buf, r)
      local gt_s, gt_e = line:find("^%s*>")
      if gt_s then
        local marker_col = gt_e - 1
        set_mark(buf, r, marker_col, {
          end_col = gt_e,
          conceal = "▎",
          hl_group = bar_hl,
          priority = 120,
        })

        if callout and r == sr then
          local tag_s, tag_e = line:find("%[!" .. callout_type .. "%][+-]?", gt_e + 1)
          if tag_s then
            local badge = callout.icon .. " " .. callout.label
            set_mark(buf, r, tag_s - 1, {
              end_col = tag_e,
              conceal = "",
              virt_text = { { badge, callout.hl } },
              virt_text_pos = "inline",
              priority = 125,
            })
          end
        elseif not callout then
          local body_start = gt_e
          if line:sub(gt_e + 1, gt_e + 1) == " " then
            body_start = gt_e + 1
          end
          if body_start < #line then
            set_mark(buf, r, body_start, {
              end_col = #line,
              hl_group = "NativeMdQuoteText",
              priority = 100,
            })
          end
        end
      end
    end
  end
end

---@param node TSNode
---@param buf integer
---@param cursor_row0 integer
---@param text_width integer
local function render_fenced_code_block(node, buf, cursor_row0, text_width)
  local sr, _, er, ec = node:range()
  local end_row = inclusive_end_row(sr, er, ec)
  if end_row <= sr then
    return
  end

  local lang = ""
  for child in node:iter_children() do
    if child:type() == "info_string" then
      for sub in child:iter_children() do
        if sub:type() == "language" then
          lang = vim.treesitter.get_node_text(sub, buf) or ""
          break
        end
      end
      if lang == "" then
        lang = vim.trim(vim.treesitter.get_node_text(child, buf) or "")
      end
      break
    end
  end

  local content_first = sr + 1
  local content_last = end_row - 1
  local max_line_w = 24
  for r = content_first, content_last do
    max_line_w = math.max(max_line_w, vim.fn.strdisplaywidth(get_line(buf, r)))
  end

  local border_w = math.max(32, math.min(math.max(max_line_w + 4, 44), text_width))
  local lang_badge = format_lang_badge(lang)
  local badge_w = vim.fn.strdisplaywidth(lang_badge)
  local top_fill_w = math.max(4, border_w - 4 - badge_w)

  -- Apply code block background across content lines (and fence lines when cursor reveals them)
  for r = sr, end_row do
    if r == cursor_row0 or (r >= content_first and r <= content_last) then
      set_mark(buf, r, 0, {
        line_hl_group = "NativeMdCodeBlock",
        hl_eol = true,
        priority = 95,
      })
    end
  end

  -- Built-in markdown/highlights.scm conceals fence lines via conceal_lines="".
  -- Render virtual top/bottom card borders adjacent to the code content when off-cursor.
  if content_first <= content_last then
    if cursor_row0 ~= sr then
      set_mark(buf, content_first, 0, {
        virt_lines = {
          {
            { "╭─ ", "NativeMdCodeBorder" },
            { lang_badge, "NativeMdCodeLang" },
            { " " .. string.rep("─", top_fill_w), "NativeMdCodeBorder" },
          },
        },
        virt_lines_above = true,
        priority = 115,
      })
    end

    if cursor_row0 ~= end_row then
      set_mark(buf, content_last, 0, {
        virt_lines = {
          {
            { "╰" .. string.rep("─", border_w - 1), "NativeMdCodeBorder" },
          },
        },
        virt_lines_above = false,
        priority = 115,
      })
    end
  end
end

---@param node TSNode
---@param buf integer
---@param cursor_row0 integer
---@param text_width integer
local function render_thematic_break(node, buf, cursor_row0, text_width)
  local sr = node:range()
  if sr == cursor_row0 then
    return
  end
  local line = get_line(buf, sr)
  local hr_w = math.max(20, math.min(text_width, MAX_DIVIDER_WIDTH))
  set_mark(buf, sr, 0, {
    end_col = #line,
    conceal = "",
    virt_text = { { string.rep("─", hr_w), "NativeMdDivider" } },
    virt_text_pos = "overlay",
    priority = 120,
  })
end

---@param row_node TSNode
---@param buf integer
---@return { pipes: integer[], cells: { sc: integer, ec: integer, text: string }[] }
local function parse_table_row_node(row_node, buf)
  local pipes = {}
  local cells = {}
  for child in row_node:iter_children() do
    local ct = child:type()
    if ct == "|" then
      local _, sc = child:range()
      table.insert(pipes, sc)
    elseif ct == "pipe_table_cell" or ct == "pipe_table_delimiter_cell" then
      local _, sc, _, ec = child:range()
      local raw = vim.treesitter.get_node_text(child, buf) or ""
      table.insert(cells, { sc = sc, ec = ec, text = raw })
    end
  end
  return { pipes = pipes, cells = cells }
end

---@param delim_cells { sc: integer, ec: integer, text: string }[]
---@param num_cols integer
---@return ("left"|"center"|"right")[]
local function parse_table_alignments(delim_cells, num_cols)
  local aligns = {}
  for i = 1, num_cols do
    local raw = delim_cells[i] and vim.trim(delim_cells[i].text) or ""
    if raw:match("^:.*:$") then
      aligns[i] = "center"
    elseif raw:match(":$") then
      aligns[i] = "right"
    else
      aligns[i] = "left"
    end
  end
  return aligns
end

---@param spans { text: string, hl: string }[]
---@param text string
---@param hl string
local function push_span(spans, text, hl)
  if text == "" then
    return
  end
  local last = spans[#spans]
  if last and last.hl == hl then
    last.text = last.text .. text
  else
    table.insert(spans, { text = text, hl = hl })
  end
end

---@param raw_text string
---@param default_hl string
---@param bold_hl string
---@return { text: string, hl: string }[]
local function parse_cell_spans(raw_text, default_hl, bold_hl)
  local s = vim.trim(raw_text):gsub("\\|", "|")
  local n = #s
  local i = 1
  local spans = {}

  while i <= n do
    local ch = s:sub(i, i)
    local two = s:sub(i, i + 1)

    if ch == "`" then
      local e = s:find("`", i + 1, true)
      if e then
        push_span(spans, s:sub(i + 1, e - 1), "NativeMdCodeInline")
        i = e + 1
      else
        push_span(spans, ch, default_hl)
        i = i + 1
      end
    elseif two == "**" or two == "__" then
      local e = s:find(two, i + 2, true)
      if e and e > i + 2 then
        push_span(spans, s:sub(i + 2, e - 1), bold_hl)
        i = e + 2
      else
        push_span(spans, ch, default_hl)
        i = i + 1
      end
    elseif two == "~~" then
      local e = s:find("~~", i + 2, true)
      if e and e > i + 2 then
        push_span(spans, s:sub(i + 2, e - 1), "NativeMdTableStrike")
        i = e + 2
      else
        push_span(spans, ch, default_hl)
        i = i + 1
      end
    elseif ch == "*" or ch == "_" then
      local prev_alnum = (i > 1) and s:sub(i - 1, i - 1):match("[%w]") ~= nil
      local e = nil
      if not (ch == "_" and prev_alnum) then
        e = s:find(ch, i + 1, true)
      end
      if e and e > i + 1 then
        local next_alnum = (e < n) and s:sub(e + 1, e + 1):match("[%w]") ~= nil
        if not (ch == "_" and next_alnum) then
          push_span(spans, s:sub(i + 1, e - 1), "NativeMdTableItalic")
          i = e + 1
        else
          push_span(spans, ch, default_hl)
          i = i + 1
        end
      else
        push_span(spans, ch, default_hl)
        i = i + 1
      end
    elseif two == "![" then
      local s1, e1, alt = s:find("^!%[([^%]]*)%]%([^%)]*%)", i)
      if s1 then
        push_span(spans, alt, default_hl)
        i = e1 + 1
      else
        push_span(spans, ch, default_hl)
        i = i + 1
      end
    elseif two == "[[" then
      local s1, e1, inner = s:find("^%[%[([^%[%]]+)%]%]", i)
      if s1 then
        local pipe_pos = inner:find("|", 1, true)
        local label = pipe_pos and inner:sub(pipe_pos + 1) or inner
        push_span(spans, "󰌷 " .. label, "NativeMdLink")
        i = e1 + 1
      else
        push_span(spans, ch, default_hl)
        i = i + 1
      end
    elseif ch == "[" then
      local s1, e1, label = s:find("^%[([^%]]+)%]%([^%)]*%)", i)
      if s1 then
        push_span(spans, "󰌹 " .. label, "NativeMdLink")
        i = e1 + 1
      else
        push_span(spans, ch, default_hl)
        i = i + 1
      end
    else
      local next_special = s:find("[`*_~![%]]", i + 1)
      if next_special then
        push_span(spans, s:sub(i, next_special - 1), default_hl)
        i = next_special
      else
        push_span(spans, s:sub(i), default_hl)
        i = n + 1
      end
    end
  end

  return spans
end

---@param spans { text: string, hl: string }[]
---@return integer
local function spans_display_width(spans)
  local total = 0
  for _, sp in ipairs(spans) do
    total = total + vim.fn.strdisplaywidth(sp.text)
  end
  return total
end

---@param natural_widths integer[]
---@param text_width integer
---@return integer[]
local function compute_col_widths(natural_widths, text_width)
  local num_cols = #natural_widths
  local overhead = 3 * num_cols + 1
  local avail = text_width - overhead

  if avail <= num_cols * 3 then
    local w = math.max(3, math.floor(math.max(num_cols * 3, avail) / num_cols))
    local out = {}
    for i = 1, num_cols do
      out[i] = w
    end
    return out
  end

  local total = 0
  for i = 1, num_cols do
    total = total + natural_widths[i]
  end
  if total <= avail then
    local out = {}
    for i = 1, num_cols do
      out[i] = natural_widths[i]
    end
    return out
  end

  local min_w_floor = math.max(8, math.floor(avail / (num_cols + 1.5)))
  local widths = {}
  local fixed = {}
  local remaining_avail = avail

  for _ = 1, num_cols do
    local rem_nat = 0
    local unfixed = 0
    for i = 1, num_cols do
      if not fixed[i] then
        rem_nat = rem_nat + natural_widths[i]
        unfixed = unfixed + 1
      end
    end
    if unfixed == 0 or rem_nat == 0 then
      break
    end

    local changed = false
    for i = 1, num_cols do
      if not fixed[i] then
        local share = remaining_avail * (natural_widths[i] / rem_nat)
        if natural_widths[i] <= share then
          widths[i] = natural_widths[i]
          fixed[i] = true
          remaining_avail = remaining_avail - widths[i]
          changed = true
        end
      end
    end

    if not changed then
      for i = 1, num_cols do
        if not fixed[i] then
          local share = remaining_avail * (natural_widths[i] / rem_nat)
          local floor_i = math.min(natural_widths[i], min_w_floor)
          if share < floor_i then
            widths[i] = floor_i
            fixed[i] = true
            remaining_avail = remaining_avail - widths[i]
            changed = true
          end
        end
      end
    end

    if not changed then
      local assigned = 0
      local rem_indices = {}
      for i = 1, num_cols do
        if not fixed[i] then
          local share = remaining_avail * (natural_widths[i] / rem_nat)
          widths[i] = math.max(3, math.floor(share))
          assigned = assigned + widths[i]
          table.insert(rem_indices, i)
        end
      end
      local leftover = remaining_avail - assigned
      table.sort(rem_indices, function(a, b)
        return (natural_widths[a] - widths[a]) > (natural_widths[b] - widths[b])
      end)
      local k = 1
      while leftover > 0 and #rem_indices > 0 do
        local idx = rem_indices[((k - 1) % #rem_indices) + 1]
        if widths[idx] < natural_widths[idx] then
          widths[idx] = widths[idx] + 1
          leftover = leftover - 1
        end
        k = k + 1
        if k > #rem_indices * 10 then
          break
        end
      end
      break
    end
  end

  for i = 1, num_cols do
    widths[i] = math.max(3, widths[i] or 3)
  end
  return widths
end

---@param text string
---@param max_w integer
---@return string[]
local function hard_break_token(text, max_w)
  local parts = {}
  local total_chars = vim.fn.strchars(text)
  local pos = 0
  while pos < total_chars do
    local chunk = ""
    local chunk_w = 0
    local taken = 0
    while pos + taken < total_chars do
      local ch = vim.fn.strcharpart(text, pos + taken, 1)
      local cw = vim.fn.strdisplaywidth(ch)
      if taken > 0 and chunk_w + cw > max_w then
        break
      end
      chunk = chunk .. ch
      chunk_w = chunk_w + cw
      taken = taken + 1
    end
    table.insert(parts, chunk)
    pos = pos + math.max(1, taken)
  end
  return parts
end

---@param spans { text: string, hl: string }[]
---@param max_w integer
---@param align "left"|"center"|"right"
---@param default_hl string
---@return { [1]: string, [2]: string }[][]
local function wrap_cell_spans(spans, max_w, align, default_hl)
  -- Tokenize spans into words (lists of {text, hl}) separated by single space tokens
  local words = {}
  local cur_word = nil
  local last_was_space = true

  for _, sp in ipairs(spans) do
    local pos = 1
    local len = #sp.text
    while pos <= len do
      local ws_s, ws_e = sp.text:find("%s+", pos)
      if ws_s == pos then
        if cur_word then
          table.insert(words, cur_word)
          cur_word = nil
        end
        if not last_was_space then
          table.insert(words, { space = true })
          last_was_space = true
        end
        pos = ws_e + 1
      else
        local seg_end = ws_s and (ws_s - 1) or len
        local chunk = sp.text:sub(pos, seg_end)
        if not cur_word then
          cur_word = { { text = chunk, hl = sp.hl } }
        else
          push_span(cur_word, chunk, sp.hl)
        end
        last_was_space = false
        pos = seg_end + 1
      end
    end
  end
  if cur_word then
    table.insert(words, cur_word)
  end
  if #words > 0 and words[#words].space then
    words[#words] = nil
  end

  local lines = {}
  local line_spans = {}
  local line_w = 0
  local pending_space = false

  local function flush_line()
    local chunks = {}
    for _, sp in ipairs(line_spans) do
      table.insert(chunks, { sp.text, sp.hl })
    end
    local pad = math.max(0, max_w - line_w)
    if pad > 0 then
      if align == "right" then
        table.insert(chunks, 1, { string.rep(" ", pad), default_hl })
      elseif align == "center" then
        local left_pad = math.floor(pad / 2)
        local right_pad = pad - left_pad
        if left_pad > 0 then
          table.insert(chunks, 1, { string.rep(" ", left_pad), default_hl })
        end
        if right_pad > 0 then
          table.insert(chunks, { string.rep(" ", right_pad), default_hl })
        end
      else
        table.insert(chunks, { string.rep(" ", pad), default_hl })
      end
    end
    if #chunks == 0 then
      chunks = { { string.rep(" ", max_w), default_hl } }
    end
    table.insert(lines, chunks)
    line_spans = {}
    line_w = 0
    pending_space = false
  end

  for _, tok in ipairs(words) do
    if tok.space then
      if line_w > 0 then
        pending_space = true
      end
    else
      local word_w = spans_display_width(tok)
      local need_space = (pending_space and line_w > 0) and 1 or 0
      if line_w > 0 and line_w + need_space + word_w > max_w then
        flush_line()
        need_space = 0
      end
      if word_w > max_w then
        for _, sp in ipairs(tok) do
          local sp_w = vim.fn.strdisplaywidth(sp.text)
          if line_w + sp_w <= max_w then
            push_span(line_spans, sp.text, sp.hl)
            line_w = line_w + sp_w
          else
            for _, part in ipairs(hard_break_token(sp.text, max_w)) do
              local pw = vim.fn.strdisplaywidth(part)
              if line_w > 0 and line_w + pw > max_w then
                flush_line()
              end
              push_span(line_spans, part, sp.hl)
              line_w = line_w + pw
            end
          end
        end
        pending_space = false
      else
        if need_space == 1 then
          push_span(line_spans, " ", default_hl)
          line_w = line_w + 1
        end
        for _, sp in ipairs(tok) do
          push_span(line_spans, sp.text, sp.hl)
        end
        line_w = line_w + word_w
        pending_space = false
      end
    end
  end

  if #line_spans > 0 or #lines == 0 then
    flush_line()
  end

  return lines
end

---@param left string
---@param mid string
---@param right string
---@param col_widths integer[]
---@param hl string
---@return { [1]: string, [2]: string }[]
local function make_table_rule(left, mid, right, col_widths, hl)
  local parts = {}
  for i = 1, #col_widths do
    table.insert(parts, string.rep("─", col_widths[i] + 2))
  end
  return { { left .. table.concat(parts, mid) .. right, hl } }
end

---@param wrapped_cells { [1]: string, [2]: string }[][][]
---@param col_widths integer[]
---@param num_cols integer
---@param line_idx integer
---@param border_hl string
---@param pad_hl string
---@return { [1]: string, [2]: string }[]
local function build_visual_row_chunks(wrapped_cells, col_widths, num_cols, line_idx, border_hl, pad_hl)
  local chunks = { { "│ ", border_hl } }
  for col = 1, num_cols do
    local cell_lines = wrapped_cells[col]
    local line_chunks = cell_lines and cell_lines[line_idx]
    if line_chunks then
      for _, c in ipairs(line_chunks) do
        table.insert(chunks, c)
      end
    else
      table.insert(chunks, { string.rep(" ", col_widths[col]), pad_hl })
    end
    table.insert(chunks, { col < num_cols and " │ " or " │", border_hl })
  end
  return chunks
end

---@param rows { kind: string, row: integer, cells: { text: string }[] }[]
---@param delim_cells { text: string }[]
---@param num_cols integer
---@param buf integer
---@param cursor_row0 integer
---@param text_width integer
---@param table_rows table<integer, boolean>
---@param handled_table_rows table<integer, boolean>
local function render_table_rows(
  rows,
  delim_cells,
  num_cols,
  buf,
  cursor_row0,
  text_width,
  table_rows,
  handled_table_rows
)
  if #rows == 0 or num_cols == 0 then
    return
  end

  local aligns = parse_table_alignments(delim_cells, num_cols)
  local natural_widths = {}
  for i = 1, num_cols do
    natural_widths[i] = 3
  end

  for _, rinfo in ipairs(rows) do
    handled_table_rows[rinfo.row] = true
    if rinfo.kind ~= "pipe_table_delimiter_row" then
      local is_header = (rinfo.kind == "pipe_table_header")
      local default_hl = is_header and "NativeMdTableHeader" or "NativeMdTableCell"
      local bold_hl = is_header and "NativeMdTableHeader" or "NativeMdTableBold"
      rinfo.cell_spans = {}
      for i = 1, num_cols do
        local raw = rinfo.cells[i] and rinfo.cells[i].text or ""
        local spans = parse_cell_spans(raw, default_hl, bold_hl)
        rinfo.cell_spans[i] = spans
        natural_widths[i] = math.max(natural_widths[i], spans_display_width(spans))
      end
    end
  end

  local col_widths = compute_col_widths(natural_widths, text_width)
  local has_multiline_body = false

  for _, rinfo in ipairs(rows) do
    if rinfo.kind ~= "pipe_table_delimiter_row" then
      local is_header = (rinfo.kind == "pipe_table_header")
      local default_hl = is_header and "NativeMdTableHeader" or "NativeMdTableCell"
      rinfo.wrapped = {}
      rinfo.row_height = 1
      for i = 1, num_cols do
        local wlines = wrap_cell_spans(rinfo.cell_spans[i] or {}, col_widths[i], aligns[i], default_hl)
        rinfo.wrapped[i] = wlines
        rinfo.row_height = math.max(rinfo.row_height, #wlines)
      end
      if rinfo.kind == "pipe_table_row" and rinfo.row_height > 1 then
        has_multiline_body = true
      end
    end
  end

  local top_rule = make_table_rule("╭", "┬", "╮", col_widths, "NativeMdTableBorder")
  local header_sep = make_table_rule("├", "┼", "┤", col_widths, "NativeMdTableBorder")
  local row_div = make_table_rule("├", "┼", "┤", col_widths, "NativeMdTableRowDivider")
  local bottom_rule = make_table_rule("╰", "┴", "╯", col_widths, "NativeMdTableBorder")

  for row_idx, rinfo in ipairs(rows) do
    local r = rinfo.row
    local is_first = (row_idx == 1)
    local is_last = (row_idx == #rows)

    if is_first then
      set_mark(buf, r, 0, {
        virt_lines = { top_rule },
        virt_lines_above = true,
        priority = 120,
      })
    end

    if r == cursor_row0 then
      if rinfo.kind == "pipe_table_header" then
        set_mark(buf, r, 0, {
          line_hl_group = "NativeMdTableHeaderBg",
          hl_eol = true,
          priority = 95,
        })
      end
      if is_last then
        set_mark(buf, r, 0, {
          virt_lines = { bottom_rule },
          virt_lines_above = false,
          priority = 120,
        })
      end
    else
      table_rows[r] = true
      local raw_line = get_line(buf, r)
      if rinfo.kind == "pipe_table_delimiter_row" then
        set_mark(buf, r, 0, {
          end_col = #raw_line,
          conceal = "",
          virt_text = header_sep,
          virt_text_pos = "inline",
          priority = 200,
        })
        if is_last then
          set_mark(buf, r, 0, {
            virt_lines = { bottom_rule },
            virt_lines_above = false,
            priority = 120,
          })
        end
      else
        local is_header = (rinfo.kind == "pipe_table_header")
        local border_hl = is_header and "NativeMdTableHeaderBorder" or "NativeMdTableBorder"
        local pad_hl = is_header and "NativeMdTableHeader" or "NativeMdTableCell"

        set_mark(buf, r, 0, {
          end_col = #raw_line,
          conceal = "",
          virt_text = build_visual_row_chunks(rinfo.wrapped, col_widths, num_cols, 1, border_hl, pad_hl),
          virt_text_pos = "inline",
          priority = 200,
        })

        local below = {}
        for k = 2, rinfo.row_height do
          table.insert(below, build_visual_row_chunks(rinfo.wrapped, col_widths, num_cols, k, border_hl, pad_hl))
        end
        if has_multiline_body and rinfo.kind == "pipe_table_row" and not is_last then
          table.insert(below, row_div)
        end
        if is_last then
          table.insert(below, bottom_rule)
        end
        if #below > 0 then
          set_mark(buf, r, 0, {
            virt_lines = below,
            virt_lines_above = false,
            priority = 120,
          })
        end
      end
    end
  end
end

---@param node TSNode
---@param buf integer
---@param cursor_row0 integer
---@param text_width integer
---@param table_rows table<integer, boolean>
---@param handled_table_rows table<integer, boolean>
local function render_pipe_table(node, buf, cursor_row0, text_width, table_rows, handled_table_rows)
  local rows = {}
  local num_cols = 0
  local delim_cells = {}

  for child in node:iter_children() do
    local ct = child:type()
    if ct == "pipe_table_header" or ct == "pipe_table_delimiter_row" or ct == "pipe_table_row" then
      local sr = child:range()
      local parsed = parse_table_row_node(child, buf)
      num_cols = math.max(num_cols, #parsed.cells)
      if ct == "pipe_table_delimiter_row" then
        delim_cells = parsed.cells
      end
      table.insert(rows, { kind = ct, row = sr, cells = parsed.cells })
    end
  end

  render_table_rows(rows, delim_cells, num_cols, buf, cursor_row0, text_width, table_rows, handled_table_rows)
end

---@param line string
---@return { text: string }[]|nil
local function parse_delim_line(line)
  if not line:find("|", 1, true) then
    return nil
  end
  local trimmed = line:gsub("^%s*|", ""):gsub("|%s*$", "")
  local parts = vim.split(trimmed, "|", { plain = true })
  if #parts < 2 then
    return nil
  end
  local cells = {}
  for _, p in ipairs(parts) do
    local c = vim.trim(p)
    if not c:match("^:?%-+:?$") then
      return nil
    end
    table.insert(cells, { text = c })
  end
  return cells
end

---@param line string
---@param num_cols integer
---@return { text: string }[]
local function split_fallback_table_row(line, num_cols)
  local protected = line:gsub("\\|", "\1")
  local trimmed = protected:gsub("^%s*|", ""):gsub("|%s*$", "")
  local spaced = {}
  local pos = 1
  while true do
    local s, e = trimmed:find("%s+|%s+", pos)
    if not s then
      table.insert(spaced, trimmed:sub(pos))
      break
    end
    table.insert(spaced, trimmed:sub(pos, s - 1))
    pos = e + 1
  end
  local raw_parts = (#spaced == num_cols) and spaced or vim.split(trimmed, "|", { plain = true })
  local cells = {}
  for _, p in ipairs(raw_parts) do
    table.insert(cells, { text = (p:gsub("\1", "|")) })
  end
  return cells
end

---@param buf integer
---@param range_start integer
---@param range_end integer
---@param cursor_row0 integer
---@param text_width integer
---@param code_rows table<integer, boolean>
---@param table_rows table<integer, boolean>
---@param handled_table_rows table<integer, boolean>
local function render_fallback_pipe_tables(
  buf,
  range_start,
  range_end,
  cursor_row0,
  text_width,
  code_rows,
  table_rows,
  handled_table_rows
)
  local line_count = vim.api.nvim_buf_line_count(buf)
  local r = math.max(1, range_start)
  while r <= range_end do
    if not code_rows[r] and not handled_table_rows[r] then
      local delim_cells = parse_delim_line(get_line(buf, r))
      if delim_cells and not code_rows[r - 1] and not handled_table_rows[r - 1] then
        local header_line = get_line(buf, r - 1)
        if header_line:find("%S") and header_line:find("|", 1, true) then
          local num_cols = #delim_cells
          local rows = {
            { kind = "pipe_table_header", row = r - 1, cells = split_fallback_table_row(header_line, num_cols) },
            { kind = "pipe_table_delimiter_row", row = r, cells = delim_cells },
          }
          local last_r = r
          for b = r + 1, line_count - 1 do
            if code_rows[b] or handled_table_rows[b] then
              break
            end
            local bline = get_line(buf, b)
            if not bline:find("%S") or not bline:find("|", 1, true) then
              break
            end
            if bline:match("^%s*#") or bline:match("^%s*```") or bline:match("^%s*~~~") then
              break
            end
            table.insert(rows, {
              kind = "pipe_table_row",
              row = b,
              cells = split_fallback_table_row(bline, num_cols),
            })
            last_r = b
          end
          render_table_rows(rows, delim_cells, num_cols, buf, cursor_row0, text_width, table_rows, handled_table_rows)
          r = last_r + 1
        else
          r = r + 1
        end
      else
        r = r + 1
      end
    else
      r = r + 1
    end
  end
end

---@param buf integer
---@param root TSNode
---@param range_start integer
---@param range_end integer
---@param cursor_row0 integer
---@param text_width integer
---@param code_rows table<integer, boolean>
---@param table_rows table<integer, boolean>
---@param handled_table_rows table<integer, boolean>
local function walk_markdown_ast(
  buf,
  root,
  range_start,
  range_end,
  cursor_row0,
  text_width,
  code_rows,
  table_rows,
  handled_table_rows
)
  local function walk(node, list_depth)
    local sr, _, er, ec = node:range()
    local end_row = inclusive_end_row(sr, er, ec)
    if end_row < range_start or sr > range_end then
      return
    end

    local ntype = node:type()
    if ntype == "atx_heading" then
      render_atx_heading(node, buf, cursor_row0)
      return
    elseif ntype == "setext_heading" then
      render_setext_heading(node, buf, cursor_row0)
      return
    elseif ntype == "fenced_code_block" then
      for r = sr, end_row do
        code_rows[r] = true
      end
      render_fenced_code_block(node, buf, cursor_row0, text_width)
      return
    elseif ntype == "indented_code_block" then
      for r = sr, end_row do
        code_rows[r] = true
        set_mark(buf, r, 0, {
          line_hl_group = "NativeMdCodeBlock",
          hl_eol = true,
          priority = 95,
        })
      end
      return
    elseif ntype == "thematic_break" then
      render_thematic_break(node, buf, cursor_row0, text_width)
      return
    elseif ntype == "pipe_table" then
      render_pipe_table(node, buf, cursor_row0, text_width, table_rows, handled_table_rows)
      return
    elseif ntype == "block_quote" then
      render_block_quote(node, buf, cursor_row0)
    elseif ntype == "list" then
      list_depth = list_depth + 1
    elseif ntype == "list_item" then
      render_list_item(node, buf, list_depth, cursor_row0)
    end

    for child in node:iter_children() do
      walk(child, list_depth)
    end
  end

  walk(root, 0)
end

---@param buf integer
---@param parser vim.treesitter.LanguageTree
---@param range_start integer
---@param range_end integer
---@param cursor_row0 integer
---@param table_rows table<integer, boolean>
local function render_inline_nodes(buf, parser, range_start, range_end, cursor_row0, table_rows)
  local inline_parser = parser:children()["markdown_inline"]
  if not inline_parser then
    return
  end

  local function walk_inline(node)
    local sr, sc, er, ec = node:range()
    local end_row = inclusive_end_row(sr, er, ec)
    if end_row < range_start or sr > range_end then
      return
    end
    if table_rows[sr] then
      return
    end

    local ntype = node:type()
    if ntype == "code_span" then
      set_mark(buf, sr, sc, {
        end_row = er,
        end_col = ec,
        hl_group = "NativeMdCodeInline",
        priority = 115,
      })
      return
    elseif ntype == "inline_link" or ntype == "full_reference_link" then
      set_mark(buf, sr, sc, {
        end_row = er,
        end_col = ec,
        hl_group = "NativeMdLink",
        priority = 110,
      })
      if sr ~= cursor_row0 then
        set_mark(buf, sr, sc, {
          virt_text = { { "󰌹 ", "NativeMdLinkIcon" } },
          virt_text_pos = "inline",
          priority = 115,
        })
      end
    elseif ntype == "shortcut_link" then
      local line = get_line(buf, sr)
      local is_bracket_meta = (sc > 0 and line:sub(sc, sc) == "[")
        or line:sub(sc + 1, sc + 2) == "[!"
        or line:sub(sc + 1, sc + 3) == "[-]"
      if not is_bracket_meta then
        set_mark(buf, sr, sc, {
          end_row = er,
          end_col = ec,
          hl_group = "NativeMdLink",
          priority = 110,
        })
      end
    end

    for child in node:iter_children() do
      walk_inline(child)
    end
  end

  for _, tree in ipairs(inline_parser:trees()) do
    walk_inline(tree:root())
  end
end

---@param buf integer
---@param range_start integer
---@param range_end integer
---@param cursor_row0 integer
---@param code_rows table<integer, boolean>
---@param table_rows table<integer, boolean>
local function render_wikilinks(buf, range_start, range_end, cursor_row0, code_rows, table_rows)
  local lines = vim.api.nvim_buf_get_lines(buf, range_start, range_end + 1, false)
  for idx, line in ipairs(lines) do
    local row = range_start + idx - 1
    if row ~= cursor_row0 and not code_rows[row] and not table_rows[row] and line:find("[[", 1, true) then
      local pos = 1
      while true do
        local s, e, inner = line:find("%[%[([^%[%]]+)%]%]", pos)
        if not s then
          break
        end
        local pipe_pos = inner:find("|", 1, true)
        if pipe_pos then
          local prefix_end = s + 1 + pipe_pos
          set_mark(buf, row, s - 1, {
            end_col = prefix_end,
            conceal = "",
            virt_text = { { "󰌷 ", "NativeMdLinkIcon" } },
            virt_text_pos = "inline",
            priority = 120,
          })
          set_mark(buf, row, prefix_end, {
            end_col = e - 2,
            hl_group = "NativeMdLink",
            priority = 115,
          })
          set_mark(buf, row, e - 2, {
            end_col = e,
            conceal = "",
            priority = 120,
          })
        else
          set_mark(buf, row, s - 1, {
            end_col = s + 1,
            conceal = "",
            virt_text = { { "󰌷 ", "NativeMdLinkIcon" } },
            virt_text_pos = "inline",
            priority = 120,
          })
          set_mark(buf, row, s + 1, {
            end_col = e - 2,
            hl_group = "NativeMdLink",
            priority = 115,
          })
          set_mark(buf, row, e - 2, {
            end_col = e,
            conceal = "",
            priority = 120,
          })
        end
        pos = e + 1
      end
    end
  end
end

---@param buf integer
---@return integer, integer, integer, integer
local function get_viewport_and_cursor(buf)
  local line_count = vim.api.nvim_buf_line_count(buf)
  if line_count == 0 then
    return 0, 0, -1, 72
  end

  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)
  local cursor_row0 = (cur_buf == buf) and (vim.api.nvim_win_get_cursor(cur_win)[1] - 1) or -1

  local wins = vim.fn.win_findbuf(buf)
  if #wins == 0 then
    return 0, math.min(line_count - 1, 200), cursor_row0, 72
  end

  local min_row = line_count - 1
  local max_row = 0
  local text_width = 72

  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) then
      local top = math.max(0, vim.fn.line("w0", win) - 1 - VIEWPORT_PAD)
      local bot = math.min(line_count - 1, vim.fn.line("w$", win) - 1 + VIEWPORT_PAD)
      min_row = math.min(min_row, top)
      max_row = math.max(max_row, bot)
      if win == cur_win or text_width == 72 then
        local info = vim.fn.getwininfo(win)[1]
        if info then
          text_width = math.max(24, info.width - (info.textoff or 0) - 2)
        end
      end
    end
  end

  if min_row > max_row then
    min_row, max_row = 0, line_count - 1
  end
  return min_row, max_row, cursor_row0, text_width
end

---@param buf integer
function M.render(buf)
  buf = resolve_buf(buf)
  if not M.is_enabled(buf) then
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
    return
  end

  ensure_highlights()
  apply_window_conceal(buf)

  local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
  if not ok or not parser then
    return
  end

  local parse_ok, trees = pcall(function()
    return parser:parse(true)
  end)
  if not parse_ok or not trees or not trees[1] then
    return
  end

  local range_start, range_end, cursor_row0, text_width = get_viewport_and_cursor(buf)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

  local code_rows = {}
  local table_rows = {}
  local handled_table_rows = {}
  walk_markdown_ast(
    buf,
    trees[1]:root(),
    range_start,
    range_end,
    cursor_row0,
    text_width,
    code_rows,
    table_rows,
    handled_table_rows
  )
  render_fallback_pipe_tables(
    buf,
    range_start,
    range_end,
    cursor_row0,
    text_width,
    code_rows,
    table_rows,
    handled_table_rows
  )
  render_inline_nodes(buf, parser, range_start, range_end, cursor_row0, table_rows)
  render_wikilinks(buf, range_start, range_end, cursor_row0, code_rows, table_rows)
end

---@param buf integer
local function schedule_render(buf)
  if not M.is_enabled(buf) then
    return
  end
  local t = timers[buf]
  if not t then
    t = vim.uv.new_timer()
    timers[buf] = t
  end
  if not t or t:is_closing() then
    M.render(buf)
    return
  end
  t:stop()
  t:start(
    DEBOUNCE_MS,
    0,
    vim.schedule_wrap(function()
      if vim.api.nvim_buf_is_valid(buf) then
        M.render(buf)
      end
    end)
  )
end

---@param buf integer
local function cleanup_buffer(buf)
  local t = timers[buf]
  if t then
    timers[buf] = nil
    if not t:is_closing() then
      pcall(t.stop, t)
      pcall(t.close, t)
    end
  end
  for _, win_map in pairs(saved_win_opts) do
    win_map[buf] = nil
  end
end

--- Toggle native markdown rendering on/off for the given (or current) buffer.
---@param buf integer?
---@return boolean
function M.toggle(buf)
  buf = resolve_buf(buf)
  if not is_renderable_buffer(buf) then
    vim.notify("MarkdownRender: current buffer is not markdown", vim.log.levels.INFO, { title = "Markdown" })
    return false
  end

  local next_state = vim.b[buf].native_md_render == false
  vim.b[buf].native_md_render = next_state

  if next_state then
    M.render(buf)
  else
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    disable_window_conceal(buf)
  end

  return next_state
end

--- Register autocmds, user command, and render any already-open markdown buffers.
function M.setup()
  if setup_done then
    return
  end
  setup_done = true

  M.refresh_highlights()

  vim.api.nvim_create_user_command("MarkdownRenderToggle", function()
    local enabled = M.toggle(0)
    vim.notify("Markdown render: " .. (enabled and "ON" or "OFF"), vim.log.levels.INFO, { title = "Markdown" })
  end, { desc = "Toggle native markdown rendering" })

  local group = vim.api.nvim_create_augroup("NativeMarkdownRender", { clear = true })

  vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter", "WinEnter" }, {
    group = group,
    callback = function(ev)
      if M.is_enabled(ev.buf) then
        M.render(ev.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertEnter", "InsertLeave", "WinScrolled" }, {
    group = group,
    callback = function(ev)
      if M.is_enabled(ev.buf) then
        M.render(ev.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    callback = function(ev)
      if M.is_enabled(ev.buf) then
        schedule_render(ev.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      cleanup_buffer(ev.buf)
    end,
  })

  vim.api.nvim_create_autocmd({ "ColorScheme", "FocusGained", "WinResized" }, {
    group = group,
    callback = function()
      M.refresh_highlights()
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(win) then
          local b = vim.api.nvim_win_get_buf(win)
          if M.is_enabled(b) then
            M.render(b)
          end
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "background",
    callback = function()
      M.refresh_highlights()
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(win) then
          local b = vim.api.nvim_win_get_buf(win)
          if M.is_enabled(b) then
            M.render(b)
          end
        end
      end
    end,
  })

  -- Attach to any markdown buffers already loaded before setup() ran
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if M.is_enabled(b) and #vim.fn.win_findbuf(b) > 0 then
      M.render(b)
    end
  end
end

return M
