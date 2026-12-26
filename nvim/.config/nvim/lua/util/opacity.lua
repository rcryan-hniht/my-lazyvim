local M = {}

local TRANSPARENT_GROUPS = {
  "Normal",
  "NormalNC",
  "NormalFloat",
  "FloatBorder",
  "FloatTitle",
  "FloatFooter",
  "SignColumn",
  "FoldColumn",
  "EndOfBuffer",
  "StatusLine",
  "StatusLineNC",
  "TabLine",
  "TabLineFill",
  "WinBar",
  "WinBarNC",
  "Pmenu",
  "PmenuSbar",
  "WinSeparator",
  "SnacksNormal",
  "SnacksNormalNC",
  "SnacksTitle",
  "SnacksFooter",
  "SnacksWinBar",
  "SnacksWinBarNC",
  "SnacksWinSeparator",
  "SnacksPicker",
  "SnacksPickerNormal",
  "SnacksPickerBorder",
  "SnacksPickerTitle",
  "SnacksPickerFooter",
  "SnacksPickerPrompt",
  "SnacksPickerBox",
  "SnacksPickerBoxBorder",
  "SnacksPickerBoxTitle",
  "SnacksPickerBoxFooter",
  "SnacksPickerInput",
  "SnacksPickerInputBorder",
  "SnacksPickerInputTitle",
  "SnacksPickerInputFooter",
  "SnacksPickerList",
  "SnacksPickerListBorder",
  "SnacksPickerListTitle",
  "SnacksPickerListFooter",
  "SnacksPickerPreview",
  "SnacksPickerPreviewBorder",
  "SnacksPickerPreviewTitle",
  "SnacksPickerPreviewFooter",
  "SnacksExplorerNormal",
  "WhichKeyNormal",
  "WhichKeyBorder",
  "WhichKeyTitle",
  "MiniFilesNormal",
  "MiniFilesBorder",
  "MiniFilesBorderModified",
  "MiniFilesTitle",
  "MiniFilesTitleFocused",
}

---@return boolean
local function is_transparent_enabled()
  return vim.g.nvim_transparent ~= false
end

---@param enabled boolean
local function sync_colorscheme_transparency(enabled)
  local oasis_cfg = package.loaded["oasis.config"]
  if oasis_cfg and type(oasis_cfg.get) == "function" then
    local ok, cfg = pcall(oasis_cfg.get)
    if ok and type(cfg) == "table" then
      cfg.transparent = enabled
    end
  end

  local tn_cfg = package.loaded["tokyonight.config"]
  if tn_cfg and type(tn_cfg.options) == "table" then
    tn_cfg.options.transparent = enabled
    if type(tn_cfg.options.styles) == "table" then
      local style = enabled and "transparent" or "dark"
      tn_cfg.options.styles.sidebars = style
      tn_cfg.options.styles.floats = style
    end
  end

  local catppuccin = package.loaded["catppuccin"]
  if catppuccin and type(catppuccin.options) == "table" then
    catppuccin.options.transparent_background = enabled
    if type(catppuccin.options.float) == "table" then
      catppuccin.options.float.transparent = enabled
    end
  end
end

---@param enabled? boolean
function M.apply_transparent(enabled)
  if enabled == nil then
    enabled = is_transparent_enabled()
  end

  if not enabled then
    sync_colorscheme_transparency(false)
    if vim.g.colors_name and vim.g.colors_name ~= "" then
      pcall(vim.cmd.colorscheme, vim.g.colors_name)
    end
    return
  end

  for _, group in ipairs(TRANSPARENT_GROUPS) do
    local ok_raw, raw = pcall(vim.api.nvim_get_hl, 0, { name = group, link = true, create = false })
    if ok_raw and type(raw) == "table" and next(raw) ~= nil then
      local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = group, link = false, create = false })
      if ok and type(hl) == "table" and (not raw.link or hl.bg ~= nil or hl.ctermbg ~= nil) then
        hl.bg = "NONE"
        hl.ctermbg = "NONE"
        hl.link = nil
        pcall(vim.api.nvim_set_hl, 0, group, hl)
      end
    end
  end
end

---@return boolean
function M.toggle_transparent()
  local enabled = not is_transparent_enabled()
  vim.g.nvim_transparent = enabled
  sync_colorscheme_transparency(enabled)

  if enabled then
    M.apply_transparent(true)
  else
    if vim.g.colors_name and vim.g.colors_name ~= "" then
      pcall(vim.cmd.colorscheme, vim.g.colors_name)
    end
  end

  vim.notify(string.format("Neovim transparency: %s", enabled and "ON" or "OFF"), vim.log.levels.INFO)
  return enabled
end

function M.setup()
  if vim.g.nvim_transparent == nil then
    vim.g.nvim_transparent = true
  end

  local group = vim.api.nvim_create_augroup("NvimTransparency", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      if is_transparent_enabled() then
        M.apply_transparent(true)
      end
    end,
  })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = {
      "snacks_layout_box",
      "snacks_picker_input",
      "snacks_picker_list",
      "snacks_picker_preview",
    },
    callback = function()
      if is_transparent_enabled() then
        M.apply_transparent(true)
      end
    end,
  })

  if is_transparent_enabled() and vim.g.colors_name and vim.g.colors_name ~= "" then
    M.apply_transparent(true)
  end
end

return M
