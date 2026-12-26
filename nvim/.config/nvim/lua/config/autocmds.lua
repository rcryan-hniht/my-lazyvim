-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
--
-- Add any additional autocmds here
-- with `vim.api.nvim_create_autocmd`
--
-- Or remove existing autocmds by their group name (which is prefixed with `lazyvim_` for the defaults)
-- e.g. vim.api.nvim_del_augroup_by_name("lazyvim_wrap_spell")

vim.o.autowriteall = true

local autosave_group = vim.api.nvim_create_augroup("SmartAutoSave", { clear = true })
local autosave_timers = {}

---@param buf integer
---@return boolean
local function can_autosave(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  if vim.bo[buf].buftype ~= "" or not vim.bo[buf].modifiable or vim.bo[buf].readonly or not vim.bo[buf].modified then
    return false
  end
  return vim.api.nvim_buf_get_name(buf) ~= ""
end

---@param buf integer
local function stop_autosave_timer(buf)
  local t = autosave_timers[buf]
  if t then
    autosave_timers[buf] = nil
    if not t:is_closing() then
      pcall(t.stop, t)
      pcall(t.close, t)
    end
  end
end

---@param buf integer
local function save_buf_now(buf)
  stop_autosave_timer(buf)
  if not can_autosave(buf) then
    return
  end
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent! update")
  end)
end

vim.api.nvim_create_autocmd({ "InsertLeave", "BufLeave" }, {
  group = autosave_group,
  callback = function(ev)
    save_buf_now(ev.buf)
  end,
})

vim.api.nvim_create_autocmd("FocusLost", {
  group = autosave_group,
  callback = function()
    save_buf_now(vim.api.nvim_get_current_buf())
  end,
})

vim.api.nvim_create_autocmd("TextChanged", {
  group = autosave_group,
  callback = function(ev)
    if not can_autosave(ev.buf) then
      return
    end
    stop_autosave_timer(ev.buf)
    local timer = vim.uv.new_timer()
    if not timer then
      save_buf_now(ev.buf)
      return
    end
    autosave_timers[ev.buf] = timer
    timer:start(
      400,
      0,
      vim.schedule_wrap(function()
        save_buf_now(ev.buf)
      end)
    )
  end,
})

vim.api.nvim_create_autocmd("BufWipeout", {
  group = autosave_group,
  callback = function(ev)
    stop_autosave_timer(ev.buf)
  end,
})

-- vim.api.nvim_create_user_command("OverseerWatchRun", function()
--   local overseer = require("overseer")
--   overseer.run_task({}, function(task)
--     if task then
--       task:add_component({ "restart_on_save", paths = { vim.fn.expand("%:p") } })
--       task:start()
--       task:open_output("vertical")
--     else
--       vim.notify("Watch Run not supported for filetype " .. vim.bo.filetype, vim.log.levels.ERROR)
--     end
--   end)
-- end, {})

-- ── Terminal & Overseer Output Exit Keymaps ───────────────────────────
local term_exit_group = vim.api.nvim_create_augroup("TerminalExit", { clear = true })

local function close_output_window(buf)
  pcall(vim.cmd, "stopinsert")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes([[<C-\><C-n>]], true, true, true), "n", false)
  vim.schedule(function()
    local wins = vim.fn.win_findbuf(buf)
    if #wins > 0 and #vim.api.nvim_list_wins() > 1 then
      for _, win in ipairs(wins) do
        pcall(vim.api.nvim_win_close, win, true)
      end
    elseif buf and vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.cmd, "bdelete! " .. buf)
    end
  end)
end

-- Overseer output buffer (filetype = OverseerOutput)
vim.api.nvim_create_autocmd("FileType", {
  group = term_exit_group,
  pattern = "OverseerOutput",
  desc = "Keymaps to close Overseer output window",
  callback = function(ev)
    vim.keymap.set("n", "q", function()
      close_output_window(ev.buf)
    end, { buffer = ev.buf, nowait = true, desc = "Close output window" })

    vim.keymap.set("n", "<Esc>", function()
      close_output_window(ev.buf)
    end, { buffer = ev.buf, nowait = true, desc = "Close output window" })

    vim.keymap.set("n", "<Esc><Esc>", function()
      close_output_window(ev.buf)
    end, { buffer = ev.buf, nowait = true, desc = "Close output window" })

    vim.keymap.set("t", "<Esc><Esc>", function()
      local task_id = vim.b[ev.buf].overseer_task
      local task = task_id and require("overseer.task_list").get(task_id)
      if not task or task:is_complete() then
        close_output_window(ev.buf)
      else
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes([[<C-\><C-n>]], true, true, true), "n", false)
      end
    end, { buffer = ev.buf, nowait = true, desc = "Close output window if complete, else exit insert mode" })
  end,
})

-- Standard Neovim terminal when process exits (TermClose)
vim.api.nvim_create_autocmd("TermClose", {
  group = term_exit_group,
  desc = "Close terminal window on <Esc><Esc> or q after process exits",
  callback = function(ev)
    if not vim.api.nvim_buf_is_valid(ev.buf) then
      return
    end

    local opts = { buffer = ev.buf, nowait = true, desc = "Close terminal window" }

    vim.keymap.set({ "n", "t" }, "<Esc><Esc>", function()
      close_output_window(ev.buf)
    end, opts)

    vim.keymap.set("n", "<Esc>", function()
      close_output_window(ev.buf)
    end, opts)

    vim.keymap.set("n", "q", function()
      close_output_window(ev.buf)
    end, opts)
  end,
})

-- ── PDF Viewer (Zathura) ──────────────────────────────────────────────
local pdf_group = vim.api.nvim_create_augroup("PdfViewer", { clear = true })

vim.api.nvim_create_autocmd({ "BufReadCmd", "BufEnter" }, {
  group = pdf_group,
  pattern = { "*.pdf", "*.PDF" },
  callback = function(ev)
    vim.bo[ev.buf].buftype = "nofile"
    require("util.pdf").open(ev.file, { buf = ev.buf, quiet_if_open = ev.event == "BufEnter" })
  end,
})

-- Handle PDF buffers if opened before autocmd was loaded
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  local name = vim.api.nvim_buf_get_name(buf)
  if require("util.pdf").is_pdf(name) then
    vim.bo[buf].buftype = "nofile"
    require("util.pdf").open(name, { buf = buf })
  end
end

-- ── Auto-convert DOCX (.docx -> .md / .pdf) ───────────────────────────
local docx_group = vim.api.nvim_create_augroup("DocxConverter", { clear = true })

vim.api.nvim_create_autocmd({ "BufReadCmd", "BufEnter" }, {
  group = docx_group,
  pattern = { "*.docx", "*.DOCX" },
  callback = function(ev)
    vim.bo[ev.buf].buftype = "nofile"
    require("util.docx").open(ev.file, { buf = ev.buf })
  end,
})

-- Handle DOCX buffers if opened before autocmd was loaded
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  local name = vim.api.nvim_buf_get_name(buf)
  if require("util.docx").is_docx(name) then
    vim.bo[buf].buftype = "nofile"
    require("util.docx").open(name, { buf = buf })
  end
end

-- ── Text / Markdown Settings ──────────────────────────────────────────
-- Xóa autocmd bật spell mặc định của LazyVim
vim.api.nvim_del_augroup_by_name("lazyvim_wrap_spell")

-- Chỉ bật tự động xuống dòng (wrap) cho file văn bản, tắt spell
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("custom_wrap_nospell", { clear = true }),
  pattern = { "text", "plaintex", "typst", "gitcommit", "markdown" },
  callback = function()
    vim.opt_local.wrap = true
    vim.opt_local.spell = false
  end,
})

-- Tự động tiếp tục & tăng số danh sách (như Obsidian) cho file .md trong ~/ryan
local md_list_group = vim.api.nvim_create_augroup("RyanMarkdownAutoList", { clear = true })

vim.api.nvim_create_autocmd({ "FileType", "BufReadPost", "BufNewFile", "BufFilePost" }, {
  group = md_list_group,
  callback = function(ev)
    require("util.markdown_list").attach(ev.buf)
  end,
})

-- Defer attaching to already-open buffers until after VeryLazy plugins (e.g. mini.pairs) finish setup
vim.schedule(function()
  local md_list = require("util.markdown_list")
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    md_list.attach(buf)
  end
end)

-- ── Native UI Modules (fallback if not already initialized at startup) ──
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
