return {
  "stevearc/overseer.nvim",
  cmd = {
    "OverseerOpen",
    "OverseerClose",
    "OverseerToggle",
    "OverseerRun",
    "OverseerShell",
    "OverseerTaskAction",
  },
  ---@module 'overseer'
  ---@type overseer.SetupOpts
  opts = {
    disable_template_modules = { "overseer.template.make", "overseer.template.npm" },
    task_win = {
      border = "rounded",
    },
    task_list = {
      keymaps = {
        -- Default 'o' replaces current window buffer; open in float instead to preserve code buffer
        ["o"] = { "keymap.open", opts = { dir = "float" }, desc = "Open task output in float" },
        ["<C-f>"] = { "keymap.open", opts = { dir = "float" }, desc = "Open task output in float" },
        ["<C-s>"] = { "keymap.open", opts = { dir = "split" }, desc = "Open task output in split" },
        ["<C-v>"] = { "keymap.open", opts = { dir = "vsplit" }, desc = "Open task output in vsplit" },
      },
    },
    component_aliases = {
      default = {
        "close_on_esc",
        "on_exit_set_status",
        "on_complete_notify",
        { "on_complete_dispose", require_view = { "SUCCESS", "FAILURE" } },
      },
    },
    actions = {
      ["close output"] = {
        desc = "Close the output window for this task",
        condition = function(task)
          local bufnr = task:get_bufnr()
          return bufnr and #vim.fn.win_findbuf(bufnr) > 0
        end,
        run = function(task)
          local bufnr = task:get_bufnr()
          if bufnr then
            for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
              pcall(vim.api.nvim_win_close, win, true)
            end
          end
        end,
      },
    },
  },
}
