return {
  "kevalin/mermaid.nvim",
  ft = { "mermaid", "markdown" },
  cmd = {
    "MermaidPreview",
    "MermaidPreviewBlock",
    "MermaidPreviewStop",
    "MermaidFormat",
    "MermaidRender",
    "MermaidCopyURL",
  },
  dependencies = { "nvim-treesitter/nvim-treesitter" },
  opts = {
    format = {
      shift_width = 4,
    },
    lint = {
      enabled = true,
      command = "mmdc",
    },
    preview = {
      port = 0,
      renderer = "beautiful-mermaid",
      theme = "github-light",
      -- zinc-light (default)
      -- tokyo-night-light
      -- catppuccin-latte
      -- nord-light
      -- github-light
      -- solarized-light
    },
  },
  config = function(_, opts)
    require("mermaid").setup(opts)
    vim.api.nvim_create_user_command("MermaidPreviewBlock", function()
      require("util.mermaid_md").preview_block()
    end, { desc = "Preview mermaid code block under cursor in Markdown" })
  end,
  keys = {
    {
      "<leader>mp",
      function()
        if vim.bo.filetype == "mermaid" then
          vim.cmd("MermaidPreview")
        else
          require("util.mermaid_md").preview_block()
        end
      end,
      ft = { "mermaid", "markdown" },
      desc = "Mermaid Live Preview",
    },
    { "<leader>mx", "<cmd>MermaidPreviewStop<cr>", ft = { "mermaid", "markdown" }, desc = "Mermaid Stop Preview" },
    { "<leader>mc", "<cmd>MermaidCopyURL<cr>", ft = { "mermaid", "markdown" }, desc = "Mermaid Copy URL" },
    { "<leader>mf", "<cmd>MermaidFormat<cr>", ft = "mermaid", desc = "Mermaid Format" },
    { "<leader>mr", "<cmd>MermaidRender<cr>", ft = "mermaid", desc = "Mermaid Inline Render" },
  },
}
