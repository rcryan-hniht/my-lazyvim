return {
  "saghen/blink.cmp",
  opts = {
    enabled = function()
      return not vim.tbl_contains({ "markdown", "text", "plaintext" }, vim.bo.filetype)
    end,
    keymap = {
      preset = "super-tab",
    },
    sources = {
      per_filetype = {
        markdown = {},
        text = {},
        plaintext = {},
      },
    },
  },
}
