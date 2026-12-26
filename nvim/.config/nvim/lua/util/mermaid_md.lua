local M = {}

--- Extract the mermaid fenced code block at the given 1-based cursor row.
--- Returns block content string, or nil if cursor is not inside a mermaid block.
function M.extract_block_at_cursor(bufnr, row)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  row = row or vim.api.nvim_win_get_cursor(0)[1]

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local in_fence = false
  local fence_char = nil
  local fence_len = 0
  local is_mermaid = false
  local start_line = 0

  for i, line in ipairs(lines) do
    if not in_fence then
      local ticks, rest = line:match("^%s*([`~]+)(.*)$")
      if ticks and #ticks >= 3 then
        in_fence = true
        fence_char = ticks:sub(1, 1)
        fence_len = #ticks
        local info = rest:match("^%s*(%S+)")
        is_mermaid = (info == "mermaid")
        start_line = i
      end
    else
      local close_ticks = line:match("^%s*([`~]+)%s*$")
      if close_ticks and close_ticks:sub(1, 1) == fence_char and #close_ticks >= fence_len then
        if is_mermaid and row >= start_line and row <= i then
          if i - 1 >= start_line + 1 then
            return table.concat(lines, "\n", start_line + 1, i - 1)
          end
          return ""
        end
        in_fence = false
        is_mermaid = false
      end
    end
  end

  if in_fence and is_mermaid and row >= start_line then
    if #lines >= start_line + 1 then
      return table.concat(lines, "\n", start_line + 1, #lines)
    end
    return ""
  end

  return nil
end

local function detect_theme_mode()
  return (vim.o.background == "dark") and "dark" or "light"
end

local function open_browser(url)
  local uname = vim.uv.os_uname().sysname
  if uname == "Darwin" then
    os.execute("open '" .. url .. "'")
  elseif vim.ui.open then
    vim.ui.open(url)
  elseif vim.fn.executable("xdg-open") == 1 then
    vim.fn.system({ "xdg-open", url })
  elseif vim.fn.executable("wslview") == 1 then
    vim.fn.system({ "wslview", url })
  else
    vim.notify("Could not open preview: no opener found", vim.log.levels.ERROR)
  end
end

--- Start live preview for the mermaid block under the cursor in a Markdown buffer.
function M.preview_block()
  local bufnr = vim.api.nvim_get_current_buf()
  local content = M.extract_block_at_cursor(bufnr)
  if not content then
    vim.notify("Mermaid: Cursor is not inside a ```mermaid``` code block", vim.log.levels.WARN)
    return
  end

  local mermaid = require("mermaid")
  local server = require("mermaid.server")
  local panel = require("mermaid.panel")

  server.set_theme_mode(detect_theme_mode())

  local config_port = (mermaid.config.preview or {}).port
  local port = server.start_server(config_port)
  if not port then
    return
  end

  local last_content = content
  server.set_content(content)

  local group = vim.api.nvim_create_augroup("MermaidMarkdownPreview-" .. bufnr, { clear = true })

  local function sync_block()
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    local next_content = M.extract_block_at_cursor(bufnr)
    if next_content and next_content ~= "" and next_content ~= last_content then
      last_content = next_content
      server.set_content(next_content)
    end
  end

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "CursorMoved", "CursorMovedI", "BufWritePost" }, {
    group = group,
    buffer = bufnr,
    callback = sync_block,
  })

  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "background",
    callback = function()
      local new_mode = detect_theme_mode()
      if server.theme_mode ~= new_mode then
        server.set_theme_mode(new_mode)
        if last_content then
          server.set_content(last_content)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      server.stop_server()
    end,
  })

  local url = "http://localhost:" .. port
  vim.notify("Mermaid: Live Preview at " .. url, vim.log.levels.INFO)

  panel.open(url)
  panel.start_auto_refresh()
  open_browser(url)
end

return M
