local function setup_native_ui()
  _G._native_ui_loaded = _G._native_ui_loaded or {}
  for _, mod in ipairs({
    "util.notify",
    "util.statusline",
    "util.opacity",
    "util.intro",
    "util.markdown_render",
  }) do
    if not _G._native_ui_loaded[mod] then
      local ok, m = pcall(require, mod)
      if ok and type(m) == "table" and type(m.setup) == "function" then
        _G._native_ui_loaded[mod] = true
        m.setup()
      end
    end
  end
end

-- Initialize native UI modules early (before ColorScheme and VimEnter)
setup_native_ui()

return {
  { "folke/noice.nvim", enabled = false },
  { "akinsho/bufferline.nvim", enabled = false },
  { "nvim-lualine/lualine.nvim", enabled = false },
  { "MunifTanjim/nui.nvim", enabled = false },
}
