-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

local map = vim.keymap.set
-- ── Buffer ──────────────────────────────────────────────────────────
local wk = require("which-key")
map("n", "<leader>bD", function()
  Snacks.bufdelete()
end, { desc = "Delete Buffer" })
map("n", "<leader>bd", "<cmd>bd<cr>", { desc = "Delete Buffer and Window" })
map("x", "p", [["_dP]], { desc = "Paste over selection without losing yanked text" })

-- ── Restart ──────────────────────────────────────────────────────────

map("n", "<leader>re", "<cmd>restart<cr>", { desc = "Restart" })

-- Search without jumping
vim.keymap.set("n", "*", "*N", { desc = "Search word without jumping" })

-- ── Navigation ────────────────────────────────────────────────────────

local ctrl_e = vim.api.nvim_replace_termcodes("<C-e>", true, false, true)

map("n", "G", function()
  local count = vim.v.count
  if count > 0 then
    vim.cmd.normal({ args = { count .. "G" }, bang = true })
    return
  end

  vim.cmd.normal({ args = { "G" }, bang = true })

  local bt = vim.bo.buftype
  if bt ~= "" and bt ~= "help" then
    return
  end

  local win_h = vim.api.nvim_win_get_height(0)
  local eff_so = math.min(vim.wo.scrolloff, math.floor(math.max(0, win_h - 1) / 2))
  local max_below = win_h - 1 - eff_so
  local target = math.min(20, max_below)
  if target <= 0 then
    return
  end

  local cur_row = vim.fn.winline()
  local last_line = vim.api.nvim_buf_line_count(0)
  local tail_rows = vim.api.nvim_win_text_height(0, {
    start_row = last_line - 1,
    end_row = last_line - 1,
    start_vcol = math.max(0, vim.fn.virtcol(".") - 1),
  }).all
  local extra_wrap = math.max(0, tail_rows - 1)
  local rows_below = win_h - (cur_row + extra_wrap)
  local max_scroll = cur_row - (eff_so + 1)
  local delta = math.min(target - rows_below, max_scroll)

  if delta > 0 then
    vim.cmd.normal({ args = { delta .. ctrl_e }, bang = true })
  end
end, { desc = "Go to last line with 20 scroll lines below" })

-- ── Overseer ──────────────────────────────────────────────────────────

wk.add({
  { "<leader>o", group = "Overseer" },
})
map("n", "<leader>or", "<cmd>OverseerRun<cr>", { desc = "Run template" })
map("n", "<leader>oR", function()
  vim.ui.input({ prompt = "Run args: " }, function(input)
    if input == nil then
      return
    end
    require("overseer").run_task({ params = { args = input } })
  end)
end, { desc = "Run template with args" })
map("n", "<leader>oa", "<cmd>OverseerTaskAction<cr>", { desc = "Task Action" })
map("n", "<leader>oc", "<cmd>OverseerClose<cr>", { desc = "Close" })
map("n", "<leader>os", "<cmd>OverseerShell<cr>", { desc = "Open Shell" })
map("n", "<leader>ot", function()
  require("overseer").toggle({ direction = "right", enter = false })
end, { desc = "Toggle" })
map("n", "<leader>ol", function()
  local tasks = require("overseer").list_tasks({ recent_first = true })
  if tasks[1] then
    require("overseer").run_action(tasks[1], "restart")
  else
    vim.notify("No overseer tasks to restart", vim.log.levels.WARN)
  end
end, { desc = "Restart Last Task" })
map("n", "<leader>of", function()
  local tasks = require("overseer").list_tasks({ recent_first = true })
  if tasks[1] then
    tasks[1]:open_output("float")
  else
    vim.notify("No overseer tasks found", vim.log.levels.WARN)
  end
end, { desc = "Open Last Output (Float)" })
map("n", "<leader>oh", function()
  local tasks = require("overseer").list_tasks({ recent_first = true })
  if tasks[1] then
    tasks[1]:open_output("horizontal")
  else
    vim.notify("No overseer tasks found", vim.log.levels.WARN)
  end
end, { desc = "Open Last Output (Split)" })

Snacks.toggle
  .new({
    id = "overseer",
    name = "Task List",
    get = function()
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.bo[buf].filetype == "OverseerList" then
          return true
        end
      end
      return false
    end,
    set = function(state)
      if state then
        require("overseer").open({ direction = "right", enter = false })
      else
        require("overseer").close()
      end
    end,
  })
  :map("<leader>oo")

-- ── UI / Transparency ─────────────────────────────────────────────────

map("n", "<leader>uT", function()
  require("util.opacity").toggle_transparent()
end, { desc = "Toggle Transparency" })

map("n", "<leader>um", function()
  require("util.markdown_render").toggle()
end, { desc = "Toggle Markdown Render" })

-- ── Browser / gx (Zen Browser with Firefox fallback) ─────────────────

map("n", "gx", function()
  require("util.browser").gx_normal()
end, { desc = "Open URL or HTML file (Zen/Firefox)" })

map("x", "gx", function()
  require("util.browser").gx_visual()
end, { desc = "Open selected URL or HTML file (Zen/Firefox)" })

-- ── Zathura Command ───────────────────────────────────────────────────

vim.api.nvim_create_user_command("Zathura", function(opts)
  if opts.args and opts.args ~= "" then
    vim.cmd("edit " .. vim.fn.fnameescape(opts.args))
  else
    vim.ui.input({
      prompt = "Path to .pdf file: ",
      completion = "file",
    }, function(input)
      if input and input:match("%S") then
        vim.cmd("edit " .. vim.fn.fnameescape(input))
      end
    end)
  end
end, {
  nargs = "?",
  complete = "file",
  desc = "Open PDF with Zathura",
})
