local M = {}

M.is_windows = vim.fn.has('win32') == 1
M.is_mac = vim.fn.has('mac') == 1

--- Forward slashes, upper-case drive letter, no trailing slash (except on a drive or file system root)
---@param path string
---@return string
function M.normalize(path)
  if not path or path == '' then
    return path
  end

  path = path:gsub('\\', '/'):gsub('^(%a):', function(drive)
    return drive:upper() .. ':'
  end)

  if #path > 1 and path:sub(-1) == '/' and not path:match('^%a:/$') then
    path = path:sub(1, -2)
  end

  return path
end

--- Absolute, normalized path
---@param path string
---@return string
function M.abs(path)
  return M.normalize(vim.fn.fnamemodify(path, ':p'))
end

--- Comparison key: paths are case-insensitive on Windows and macOS
---@param path string
---@return string
function M.key(path)
  return (M.is_windows or M.is_mac) and path:lower() or path
end

---@param a string
---@param b string
---@return boolean
function M.same(a, b)
  return M.key(a) == M.key(b)
end

---@param dir string
---@param name string
---@return string
function M.join(dir, name)
  if dir:sub(-1) == '/' then
    return dir .. name
  end

  return dir .. '/' .. name
end

---@param path string
---@return string
function M.parent(path)
  return M.normalize(vim.fs.dirname(path))
end

---@param path string
---@return string
function M.basename(path)
  return vim.fs.basename(path)
end

--- path is dir or inside it
---@param path string
---@param dir string
---@return boolean
function M.under(path, dir)
  local p, d = M.key(path), M.key(dir)

  if p == d then
    return true
  end

  if d:sub(-1) ~= '/' then
    d = d .. '/'
  end

  return p:sub(1, #d) == d
end

--- The paths that are not inside another one of them
---@param paths string[]
---@return string[]
function M.outermost(paths)
  local set = {}

  for _, p in ipairs(paths) do
    set[M.key(p)] = true
  end

  return vim.tbl_filter(function(p)
    local parent = M.parent(p)

    while parent ~= p do
      if set[M.key(parent)] then
        return false
      end

      p, parent = parent, M.parent(parent)
    end

    return true
  end, paths)
end

--- path relative to base ('' for base itself); the path unchanged when it is outside base
---@param path string
---@param base string
---@return string
function M.relative(path, base)
  if M.same(path, base) then
    return ''
  end

  if not M.under(path, base) then
    return path
  end

  return path:sub(#base + (base:sub(-1) == '/' and 1 or 2))
end

--- Path of a buffer if it is a normal file buffer
---@param buf integer
---@return string?
function M.buf_path(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= '' then
    return nil
  end

  local name = vim.api.nvim_buf_get_name(buf)

  if name == '' or name:match('^%w[%w+.-]+://') then
    return nil
  end

  return M.normalize(name)
end

---@param msg string
---@param level integer?
function M.notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = 'vimtreex' })
end

function M.warn(msg)
  M.notify(msg, vim.log.levels.WARN)
end

function M.error(msg)
  M.notify(msg, vim.log.levels.ERROR)
end

--- Trailing-edge debounce; the wrapped function runs on the main loop
---@param ms integer
---@param fn function
---@return function
function M.debounce(ms, fn)
  local timer = assert(vim.uv.new_timer())

  return function()
    timer:stop()
    timer:start(ms, 0, vim.schedule_wrap(fn))
  end
end

--- Put text in the unnamed and clipboard registers
---@param text string
function M.copy_text(text)
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, '+', text)
  M.notify('Copied: ' .. text)
end

return M
