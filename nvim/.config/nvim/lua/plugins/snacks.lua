return -- lazy.nvim
{
  "folke/snacks.nvim",
  init = function()
    local left_image_bufs = {}
    local group = vim.api.nvim_create_augroup("SnacksImageReattachFix", { clear = true })

    vim.api.nvim_create_autocmd("BufWinLeave", {
      group = group,
      callback = function(ev)
        if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].filetype == "image" then
          left_image_bufs[ev.buf] = true
        end
      end,
    })

    vim.api.nvim_create_autocmd("BufWinEnter", {
      group = group,
      callback = function(ev)
        if not left_image_bufs[ev.buf] then
          return
        end
        left_image_bufs[ev.buf] = nil
        vim.schedule(function()
          if
            not vim.api.nvim_buf_is_valid(ev.buf)
            or vim.bo[ev.buf].filetype ~= "image"
            or #vim.fn.win_findbuf(ev.buf) == 0
          then
            return
          end
          if _G.Snacks and Snacks.image and Snacks.image.buf then
            if Snacks.image.placement and Snacks.image.placement.ns then
              vim.api.nvim_buf_clear_namespace(ev.buf, Snacks.image.placement.ns, 0, -1)
            end
            Snacks.image.buf.attach(ev.buf)
          end
        end)
      end,
    })

    vim.api.nvim_create_autocmd("BufWipeout", {
      group = group,
      callback = function(ev)
        left_image_bufs[ev.buf] = nil
      end,
    })
  end,
  keys = {
    { "<leader>fe", false },
    { "<leader>fE", false },
    { "<leader>e", false },
    { "<leader>E", false },
  },
  ---@type snacks.Config
  opts = {
    dashboard = { enabled = false },
    explorer = { enabled = false, replace_netrw = false },
    image = {
      enabled = true,
      doc = {
        enabled = true,
        inline = false,
        float = true,
        max_width = 80,
        max_height = 35,
      },
      math = {
        enabled = true,
      },
      convert = {
        notify = true,
      },
    },
    styles = {
      snacks_image = {
        relative = "editor",
        col = -1,
        row = 1,
        border = "rounded",
        focusable = false,
        backdrop = false,
      },
    },
    scroll = { enabled = false },
    indent = { enabled = false },
    notifier = { enabled = false },
  },
}
