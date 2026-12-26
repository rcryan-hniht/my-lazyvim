return {
  {
    "mason-org/mason.nvim",
    opts = function(_, opts)
      if vim.fn.executable("dotnet") == 0 and type(opts.ensure_installed) == "table" then
        opts.ensure_installed = vim.tbl_filter(function(pkg)
          return pkg ~= "csharpier" and pkg ~= "fantomas" and pkg ~= "fsautocomplete"
        end, opts.ensure_installed)
      end
    end,
  },
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        pyright = {
          -- Tự động nhận diện .venv / venv / env trong thư mục project (bổ trợ cho lang.python)
          before_init = function(_, config)
            local root = config.root_dir
            if not root then
              return
            end
            for _, name in ipairs({ ".venv", "venv", "env" }) do
              local py = vim.fs.joinpath(root, name, "bin", "python")
              if vim.fn.executable(py) == 1 then
                config.settings = vim.tbl_deep_extend("force", config.settings or {}, {
                  python = { pythonPath = py },
                })
                return
              end
            end
          end,
        },
        -- Đồng bộ position encoding với pyright để tránh cảnh báo :checkhealth
        ruff = {
          capabilities = {
            general = { positionEncodings = { "utf-16" } },
          },
        },
        -- Chỉ kích hoạt harper_ls cho file Markdown và lọc riêng các đoạn tiếng Anh
        harper_ls = {
          filetypes = { "markdown" },
          settings = {
            ["harper-ls"] = {
              isolateEnglish = true,
              linters = {
                SpellCheck = false,
                UseTitleCase = false,
              },
            },
          },
          handlers = {
            -- Không hiện bất kỳ warning nào từ Harper trên các dòng heading (# ...)
            ["textDocument/publishDiagnostics"] = function(err, result, ctx, config)
              if result and result.diagnostics and result.uri then
                local buf = vim.uri_to_bufnr(result.uri)
                if vim.api.nvim_buf_is_loaded(buf) then
                  result.diagnostics = vim.tbl_filter(function(diag)
                    local lnum = diag.range and diag.range.start and diag.range.start.line
                    if not lnum then
                      return true
                    end
                    local line = vim.api.nvim_buf_get_lines(buf, lnum, lnum + 1, false)[1]
                    if not line then
                      return true
                    end
                    local hashes = line:match("^%s*(#+)%s") or line:match("^%s*(#+)$")
                    return not (hashes and #hashes <= 6)
                  end, result.diagnostics)
                end
              end
              return vim.lsp.handlers["textDocument/publishDiagnostics"](err, result, ctx, config)
            end,
          },
        },
        marksman = {},
      },
    },
  },
}
