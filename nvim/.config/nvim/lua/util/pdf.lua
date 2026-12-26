local M = {}

local zathura_jobs = {} -- filepath -> job_id

function M.is_pdf(path)
  return type(path) == "string" and path:match("%.[pP][dD][fF]$") ~= nil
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

---@param filepath string
---@param opts? { buf?: integer, force?: boolean, quiet_if_open?: boolean }
function M.open(filepath, opts)
  opts = opts or {}
  if not filepath or filepath == "" then
    return
  end

  filepath = vim.fs.normalize(vim.fn.expand(filepath))

  if not vim.uv.fs_stat(filepath) then
    vim.notify("File not found: " .. filepath, vim.log.levels.ERROR, { title = "Zathura" })
    M.delete_buffer(opts.buf)
    return
  end

  if vim.fn.executable("zathura") == 1 then
    if not opts.force and zathura_jobs[filepath] then
      M.delete_buffer(opts.buf)
      return
    end

    local job_id = vim.fn.jobstart({ "zathura", filepath }, {
      detach = true,
      on_exit = function()
        zathura_jobs[filepath] = nil
      end,
    })

    if job_id > 0 then
      zathura_jobs[filepath] = job_id
      vim.notify("Opened " .. vim.fs.basename(filepath), vim.log.levels.INFO, { title = "Zathura" })
    else
      vim.notify("Failed to launch Zathura", vim.log.levels.ERROR, { title = "Zathura" })
    end
    M.delete_buffer(opts.buf)
    return
  end

  if vim.ui.open then
    local _, err = vim.ui.open(filepath)
    if err then
      vim.notify("Failed to open PDF: " .. err, vim.log.levels.ERROR, { title = "PDF" })
    elseif not opts.quiet_if_open then
      vim.notify("Opened " .. vim.fs.basename(filepath), vim.log.levels.INFO, { title = "PDF" })
    end
  else
    vim.notify("Không tìm thấy `zathura` để mở file PDF", vim.log.levels.ERROR, { title = "Zathura" })
  end

  M.delete_buffer(opts.buf)
end

return M
