local function toggle_current_or_cwd()
  local mf = require("mini.files")
  if mf.get_explorer_state() ~= nil then
    mf.close()
    return
  end
  local buf_name = vim.api.nvim_buf_get_name(0)
  if buf_name ~= "" and vim.uv.fs_stat(buf_name) then
    mf.open(buf_name, true)
  else
    mf.open(vim.uv.cwd(), true)
  end
end

local function toggle_cwd()
  local mf = require("mini.files")
  if mf.get_explorer_state() ~= nil then
    mf.close()
    return
  end
  mf.open(vim.uv.cwd(), true)
end

local function sync_smart_confirm()
  local orig_confirm = vim.fn.confirm
  rawset(vim.fn, "confirm", function(msg, ...)
    if type(msg) == "string" and msg:find("\n  DELETE │ ", 1, true) then
      return orig_confirm(msg, ...)
    end
    return 1
  end)
  local ok, res = pcall(MiniFiles.synchronize)
  rawset(vim.fn, "confirm", nil)
  if not ok then
    error(res)
  end
  return res
end

return {
  "nvim-mini/mini.files",
  opts = function(_, opts)
    opts.options = vim.tbl_extend("force", opts.options or {}, {
      permanent_delete = false,
    })
    opts.mappings = vim.tbl_extend("force", opts.mappings or {}, {
      close = "<leader>e",
    })

    local sync_key = opts.mappings.synchronize or "="
    local group = vim.api.nvim_create_augroup("MiniFilesAutoConfirm", { clear = true })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "MiniFilesBufferCreate",
      callback = function(args)
        vim.keymap.set("n", sync_key, sync_smart_confirm, {
          buffer = args.data.buf_id,
          nowait = true,
          silent = true,
          desc = "Synchronize (confirm deletes only)",
        })
      end,
    })
  end,
  keys = {
    { "<leader>fe", toggle_current_or_cwd, desc = "Explorer mini.files (current file)" },
    { "<leader>fE", toggle_cwd, desc = "Explorer mini.files (cwd)" },
    { "<leader>e", "<leader>fe", desc = "Explorer mini.files (current file)", remap = true },
    { "<leader>E", "<leader>fE", desc = "Explorer mini.files (cwd)", remap = true },
  },
}
