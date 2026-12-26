-- Options are automatically loaded before lazy.nvim startup
-- Default options that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/options.lua
-- Add any additional options here

-- Tell LazyVim / mini.icons / which-key that Nerd Font is available
vim.g.have_nerd_font = true

-- Set Clang / Clang++ as default compilers in Neovim
vim.env.CC = "clang"
vim.env.CXX = "clang++"

-- Tự động xuống dòng hiển thị theo độ rộng pane/cửa sổ
vim.opt.wrap = true
vim.opt.linebreak = true
vim.opt.breakindent = true

-- Minimal native UI & transparency defaults
vim.g.snacks_animate = false
vim.g.nvim_transparent = true
vim.o.pumblend = 0
vim.o.winblend = 0
vim.o.laststatus = 3
vim.o.cmdheight = 0
