local M = {}

local pending = {} -- filepath -> true (avoid duplicate prompts from BufReadCmd + BufEnter)

function M.is_docx(path)
  return type(path) == "string" and path:match("%.[dD][oO][cC][xX]$") ~= nil
end

function M.delete_buffer(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.schedule(function()
    if vim.api.nvim_buf_is_valid(buf) then
      if package.loaded["snacks"] and Snacks.bufdelete then
        Snacks.bufdelete({ buf = buf, wipe = true })
      else
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
  end)
end

local function refresh_explorer(dir)
  local ok_tree, Tree = pcall(require, "snacks.explorer.tree")
  if ok_tree then
    Tree:refresh(dir)
    local ok_actions, Actions = pcall(require, "snacks.explorer.actions")
    if ok_actions and package.loaded["snacks"] and Snacks.picker then
      for _, picker in ipairs(Snacks.picker.get({ source = "explorer" })) do
        Actions.update(picker, { refresh = true })
      end
    end
  end
end

---@param docx_path string
---@param target_ext "md"|"pdf"
---@param opts { buf?: integer }
local function convert_docx(docx_path, target_ext, opts)
  local out_path = docx_path:gsub("%.[dD][oO][cC][xX]$", "." .. target_ext)
  local media_dir = vim.fs.dirname(docx_path)
  local filename = vim.fs.basename(docx_path)
  local out_name = vim.fs.basename(out_path)

  vim.notify("Converting " .. filename .. " -> " .. out_name .. "...", vim.log.levels.INFO, { title = "Pandoc" })

  local cmd
  if target_ext == "md" then
    cmd = {
      "pandoc",
      docx_path,
      "-f",
      "docx",
      "-t",
      "gfm",
      "--wrap=none",
      "--extract-media=" .. media_dir,
      "-o",
      out_path,
    }
  else
    cmd = {
      "pandoc",
      docx_path,
      "--pdf-engine=tectonic",
      "--extract-media=" .. media_dir,
      "-o",
      out_path,
    }
  end

  vim.system(cmd, { text = true }, function(obj)
    vim.schedule(function()
      pending[docx_path] = nil

      local ok = (
        target_ext == "md" and obj.code == 0 or target_ext == "pdf" and (obj.code == 0 or vim.uv.fs_stat(out_path))
      ) and vim.uv.fs_stat(out_path) ~= nil

      if ok then
        -- Rename in-place: remove original .docx after successful conversion
        vim.uv.fs_unlink(docx_path)
        refresh_explorer(media_dir)
        vim.notify("Converted " .. filename .. " -> " .. out_name, vim.log.levels.INFO, { title = "Pandoc" })

        if target_ext == "md" then
          vim.cmd("edit " .. vim.fn.fnameescape(out_path))
        else
          require("util.pdf").open(out_path)
        end
      else
        vim.notify(
          "Pandoc error:\n" .. (obj.stderr or obj.stdout or "Unknown error"),
          vim.log.levels.ERROR,
          { title = "Pandoc" }
        )
      end

      M.delete_buffer(opts.buf)
    end)
  end)
end

---@param filepath string
---@param opts? { buf?: integer }
function M.open(filepath, opts)
  opts = opts or {}
  if not filepath or filepath == "" then
    return
  end

  filepath = vim.fs.normalize(vim.fn.expand(filepath))

  if not vim.uv.fs_stat(filepath) then
    vim.notify("File not found: " .. filepath, vim.log.levels.ERROR, { title = "Pandoc" })
    M.delete_buffer(opts.buf)
    return
  end

  if pending[filepath] then
    M.delete_buffer(opts.buf)
    return
  end

  pending[filepath] = true
  local filename = vim.fs.basename(filepath)
  local stem = filename:gsub("%.[dD][oO][cC][xX]$", "")

  vim.ui.select({ "md", "pdf" }, {
    prompt = "Convert " .. filename .. " to:",
    format_item = function(item)
      if item == "md" then
        return "Markdown (" .. stem .. ".md)"
      end
      return "PDF (" .. stem .. ".pdf)"
    end,
  }, function(choice)
    if not choice then
      pending[filepath] = nil
      M.delete_buffer(opts.buf)
      return
    end
    convert_docx(filepath, choice, opts)
  end)
end

return M
