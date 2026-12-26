return {
  {
    "christoomey/vim-tmux-navigator",
    init = function()
      vim.g.tmux_navigator_no_mappings = 1
    end,
    cmd = {
      "TmuxNavigateLeft",
      "TmuxNavigateDown",
      "TmuxNavigateUp",
      "TmuxNavigateRight",
      "TmuxNavigatePrevious",
    },
    keys = {
      { "<C-S-h>", "<cmd>TmuxNavigateLeft<cr>", mode = "n", desc = "Navigate Left (Tmux/Nvim)" },
      { "<C-S-j>", "<cmd>TmuxNavigateDown<cr>", mode = "n", desc = "Navigate Down (Tmux/Nvim)" },
      { "<C-S-k>", "<cmd>TmuxNavigateUp<cr>", mode = "n", desc = "Navigate Up (Tmux/Nvim)" },
      { "<C-S-l>", "<cmd>TmuxNavigateRight<cr>", mode = "n", desc = "Navigate Right (Tmux/Nvim)" },
      { "<C-S-h>", [[<C-\><C-n><cmd>TmuxNavigateLeft<cr>]], mode = "t", desc = "Navigate Left (Tmux/Nvim)" },
      { "<C-S-j>", [[<C-\><C-n><cmd>TmuxNavigateDown<cr>]], mode = "t", desc = "Navigate Down (Tmux/Nvim)" },
      { "<C-S-k>", [[<C-\><C-n><cmd>TmuxNavigateUp<cr>]], mode = "t", desc = "Navigate Up (Tmux/Nvim)" },
      { "<C-S-l>", [[<C-\><C-n><cmd>TmuxNavigateRight<cr>]], mode = "t", desc = "Navigate Right (Tmux/Nvim)" },
      { "<c-\\>", "<cmd>TmuxNavigatePrevious<cr>", mode = "n", desc = "Navigate Previous (Tmux/Nvim)" },
    },
  },
}
