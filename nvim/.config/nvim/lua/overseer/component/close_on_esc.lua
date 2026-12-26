---@type overseer.ComponentFileDefinition
return {
  desc = "Allow closing task output window with <Esc>, <Esc><Esc> or q",
  params = {},
  constructor = function()
    return {
      on_start = function(self, task)
        local bufnr = task:get_bufnr()
        if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
          return
        end
        local close_win = function()
          pcall(vim.cmd, "stopinsert")
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes([[<C-\><C-n>]], true, true, true), "n", false)
          vim.schedule(function()
            local wins = vim.fn.win_findbuf(bufnr)
            if #wins > 0 and #vim.api.nvim_list_wins() > 1 then
              for _, win in ipairs(wins) do
                pcall(vim.api.nvim_win_close, win, true)
              end
            elseif bufnr and vim.api.nvim_buf_is_valid(bufnr) then
              pcall(vim.cmd, "bdelete! " .. bufnr)
            end
          end)
        end

        vim.keymap.set("n", "q", close_win, { buffer = bufnr, nowait = true, desc = "Close task output" })
        vim.keymap.set("n", "<Esc>", close_win, { buffer = bufnr, nowait = true, desc = "Close task output" })
        vim.keymap.set("n", "<Esc><Esc>", close_win, { buffer = bufnr, nowait = true, desc = "Close task output" })

        vim.keymap.set("t", "<Esc><Esc>", function()
          if task:is_complete() then
            close_win()
          else
            vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes([[<C-\><C-n>]], true, true, true), "n", false)
          end
        end, { buffer = bufnr, nowait = true, desc = "Close task output if complete, else exit insert mode" })
      end,
      on_complete = function(self, task)
        vim.schedule(function()
          local bufnr = task:get_bufnr()
          if bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_get_current_buf() == bufnr then
            vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes([[<C-\><C-n>]], true, true, true), "n", false)
          end
        end)
      end,
    }
  end,
}
