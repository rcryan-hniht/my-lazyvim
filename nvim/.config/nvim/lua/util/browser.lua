local M = {}

---@param path string?
---@return boolean
function M.is_html(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  local clean = path:gsub("[?#].*$", "")
  return clean:match("%.[hH][tT][mM][lL]?$") ~= nil
end

---@param target string?
---@return boolean
function M.is_web_url(target)
  if type(target) ~= "string" then
    return false
  end
  return target:match("^https?://") ~= nil or target:match("^file://") ~= nil
end

---@return string|nil
function M.get_browser()
  local candidates = {
    "zen",
    vim.fn.expand("~/.local/bin/zen"),
    vim.fn.expand("~/applications/zen/zen"),
    "firefox",
  }
  for _, bin in ipairs(candidates) do
    if vim.fn.executable(bin) == 1 then
      return bin
    end
  end
  return nil
end

---@param raw string
---@return string|nil
function M.resolve_local_file(raw)
  if type(raw) ~= "string" or raw == "" or raw:match("^%w+://") then
    return nil
  end

  local expanded = vim.fn.expand(raw)
  if expanded == "" then
    return nil
  end

  -- Absolute path
  if expanded:sub(1, 1) == "/" then
    local norm = vim.fs.normalize(expanded)
    if vim.uv.fs_stat(norm) then
      return norm
    end
    return nil
  end

  -- Relative to current buffer directory first
  local buf_dir = vim.fn.expand("%:p:h")
  if buf_dir ~= "" then
    local from_buf = vim.fs.normalize(buf_dir .. "/" .. expanded)
    if vim.uv.fs_stat(from_buf) then
      return from_buf
    end
  end

  -- Fallback: relative to cwd
  local from_cwd = vim.fs.normalize(vim.fn.fnamemodify(expanded, ":p"))
  if vim.uv.fs_stat(from_cwd) then
    return from_cwd
  end

  return nil
end

---@param target string
---@return boolean
function M.open_in_browser(target)
  local browser = M.get_browser()
  if not browser then
    local _, err = vim.ui.open(target)
    if err then
      vim.notify("Failed to open: " .. err, vim.log.levels.ERROR, { title = "Browser" })
      return false
    end
    return true
  end

  local job_id = vim.fn.jobstart({ browser, target }, { detach = true })
  if job_id <= 0 then
    vim.notify("Failed to launch " .. browser, vim.log.levels.ERROR, { title = "Browser" })
    return false
  end
  return true
end

---@param raw string
---@return boolean
function M.open_target(raw)
  raw = vim.trim(raw or "")
  if raw == "" then
    return false
  end

  if M.is_web_url(raw) then
    return M.open_in_browser(raw)
  end

  local resolved = M.resolve_local_file(raw)
  if resolved then
    if M.is_html(resolved) then
      return M.open_in_browser(vim.uri_from_fname(resolved))
    end
    local _, err = vim.ui.open(resolved)
    if err then
      vim.notify(err, vim.log.levels.ERROR, { title = "gx" })
    end
    return true
  end

  return false
end

function M.gx_normal()
  local urls = require("vim.ui")._get_urls()
  local handled = false

  for _, url in ipairs(urls) do
    if M.open_target(url) then
      handled = true
    end
  end

  if handled then
    return
  end

  -- If cursor is not on a URL or file path, open current buffer when it is an HTML file
  local bufname = vim.api.nvim_buf_get_name(0)
  if bufname ~= "" and M.is_html(bufname) and vim.uv.fs_stat(bufname) then
    M.open_in_browser(vim.uri_from_fname(bufname))
    return
  end

  -- Fallback to Neovim's default system handler for any remaining URI (e.g. mailto:)
  if urls[1] and urls[1] ~= "" then
    local _, err = vim.ui.open(urls[1])
    if err then
      vim.notify(err, vim.log.levels.ERROR, { title = "gx" })
    end
  end
end

function M.gx_visual()
  local lines = vim.fn.getregion(vim.fn.getpos("."), vim.fn.getpos("v"), { type = vim.fn.mode() })
  local target = table.concat(vim.iter(lines):map(vim.trim):totable())
  if not M.open_target(target) and target ~= "" then
    local _, err = vim.ui.open(target)
    if err then
      vim.notify(err, vim.log.levels.ERROR, { title = "gx" })
    end
  end
end

return M
