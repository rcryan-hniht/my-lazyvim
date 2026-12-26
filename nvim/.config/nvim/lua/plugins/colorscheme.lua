return {
  {
    "uhs-robert/oasis.nvim",
    lazy = false,
    priority = 1000,
    config = function()
      require("oasis").setup({
        style = "abyss",
        light_style = "starlight",
        light_intensity = 1,
        transparent = true,
        highlight_overrides = {
          light = {
            Cursor = { bg = "#1c6eb3", fg = "#faf7f2" },
            Visual = { bg = "#cbe2f7", fg = "#1f242d" },
          },
        },
      })
    end,
  },

  {
    "folke/tokyonight.nvim",
    optional = true,
    opts = {
      transparent = true,
      styles = {
        sidebars = "transparent",
        floats = "transparent",
      },
    },
  },

  {
    "catppuccin/nvim",
    name = "catppuccin",
    optional = true,
    opts = {
      transparent_background = true,
      float = {
        transparent = true,
      },
    },
  },

  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "oasis",
    },
  },
}
