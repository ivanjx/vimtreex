-- File system operations
local config = require('vimtreex.config')
local util = require('vimtreex.util')

local uv = vim.uv

local M = {}

---@class vimtreex.Entry
---@field name string
---@field type string? 'file' | 'directory' | 'link' | ...

---@param dir string
---@return vimtreex.Entry[]? entries
---@return string? err
function M.scandir(dir)
  local handle, err = uv.fs_scandir(dir)

  if not handle then
    return nil, err
  end

  local out = {}

  while true do
    local name, type = uv.fs_scandir_next(handle)

    if not name then
      break
    end

    out[#out + 1] = { name = name, type = type }
  end

  return out
end

---@param path string
---@return boolean
function M.exists(path)
  return uv.fs_lstat(path) ~= nil
end

---@param path string
---@return boolean
function M.is_dir(path)
  local stat = uv.fs_stat(path)
  return stat ~= nil and stat.type == 'directory'
end

---@param path string
---@return boolean ok
---@return string? err
function M.mkdir(path)
  if M.is_dir(path) then
    return true
  end

  local ok, err = pcall(vim.fn.mkdir, path, 'p')

  if not ok or not M.is_dir(path) then
    return false, err or ('cannot create ' .. path)
  end

  return true
end

--- Create an empty file (and its missing parent folders); fails if it exists
---@param path string
---@return boolean ok
---@return string? err
function M.create_file(path)
  local ok, err = M.mkdir(util.parent(path))

  if not ok then
    return false, err
  end

  local fd
  fd, err = uv.fs_open(path, 'wx', tonumber('644', 8))

  if not fd then
    return false, err
  end

  uv.fs_close(fd)
  return true
end

--- Copy a file or folder (recursively); the destination must not exist
---@param src string
---@param dst string
---@return boolean ok
---@return string? err
function M.copy(src, dst)
  local stat, err = uv.fs_lstat(src)

  if not stat then
    return false, err
  end

  if stat.type == 'directory' then
    local ok
    ok, err = uv.fs_mkdir(dst, stat.mode)

    if not ok then
      return false, err
    end

    local entries
    entries, err = M.scandir(src)

    if not entries then
      return false, err
    end

    for _, e in ipairs(entries) do
      ok, err = M.copy(util.join(src, e.name), util.join(dst, e.name))

      if not ok then
        return false, err
      end
    end

    return true
  end

  if stat.type == 'link' then
    local target = uv.fs_readlink(src)

    if target and uv.fs_symlink(target, dst, { dir = M.is_dir(src) }) then
      return true
    end

    -- No permission to create links (Windows without developer mode): copy what it points to
    if M.is_dir(src) then
      return false, 'cannot copy the folder link ' .. src
    end
  end

  local ok
  ok, err = uv.fs_copyfile(src, dst, { excl = true })
  return ok ~= nil, err
end

--- Delete a file or folder (recursively); links are removed, not followed
---@param path string
---@return boolean ok
---@return string? err
function M.remove(path)
  local stat, err = uv.fs_lstat(path)

  if not stat then
    return false, err
  end

  local ok

  if stat.type == 'directory' then
    for _, e in ipairs(M.scandir(path) or {}) do
      ok, err = M.remove(util.join(path, e.name))

      if not ok then
        return false, err
      end
    end

    ok, err = uv.fs_rmdir(path)
  else
    ok, err = uv.fs_unlink(path)
  end

  return ok ~= nil, err
end

--- Move a file or folder; falls back to copy + delete across devices
---@param src string
---@param dst string
---@return boolean ok
---@return string? err
function M.rename(src, dst)
  local ok, err = M.mkdir(util.parent(dst))

  if not ok then
    return false, err
  end

  ok, err = uv.fs_rename(src, dst)

  if ok then
    return true
  end

  if err and err:match('^EXDEV') then
    ok, err = M.copy(src, dst)

    if ok then
      return M.remove(src)
    end
  end

  return false, err
end

--- A free name in dir based on name: "a copy.txt", "a copy 2.txt", ...
---@param dir string
---@param name string
---@return string path
function M.unique(dir, name)
  local stem, ext = name:match('^(.+)(%.[^.]+)$')

  if not stem or M.is_dir(util.join(dir, name)) then
    stem, ext = name, ''
  end

  local i = 1

  while true do
    local candidate = util.join(dir, ('%s copy%s%s'):format(stem, i > 1 and (' ' .. i) or '', ext))

    if not M.exists(candidate) then
      return candidate
    end

    i = i + 1
  end
end

--- The command that moves paths to the trash (paths are appended), or nil when none is available
---@return string[]?
---@return table? opts vim.system options
function M.trash_cmd()
  if config.options.trash_cmd then
    return config.options.trash_cmd
  end

  if util.is_windows then
    local shell = vim.fn.executable('pwsh') == 1 and 'pwsh' or 'powershell'

    -- Paths go through the environment: no quoting issues. Script arguments come after the script.
    local script = table.concat({
      "$ErrorActionPreference = 'Stop'",
      'Add-Type -AssemblyName Microsoft.VisualBasic',
      'foreach ($p in $env:VIMTREEX_TRASH -split "`n") {',
      '  if (Test-Path -LiteralPath $p -PathType Container) {',
      "    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin')",
      '  } else {',
      "    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin')",
      '  }',
      '}',
    }, '\n')

    return { shell, '-NoProfile', '-NonInteractive', '-Command', script }, { env_paths = true }
  end

  if util.is_mac and vim.fn.executable('trash') == 1 then
    return { 'trash' }
  end

  if vim.fn.executable('gio') == 1 then
    return { 'gio', 'trash' }
  end

  if vim.fn.executable('trash-put') == 1 then
    return { 'trash-put' }
  end

  return nil
end

---@return boolean
function M.has_trash()
  return M.trash_cmd() ~= nil
end

--- Move paths to the trash (asynchronously)
---@param paths string[]
---@param cb fun(ok: boolean, err: string?)
function M.trash(paths, cb)
  local cmd, opts = M.trash_cmd()

  if not cmd then
    cb(false, 'no trash command found (set trash_cmd)')
    return
  end

  local args = vim.deepcopy(cmd)
  local sys_opts = { text = true }

  if opts and opts.env_paths then
    local native = vim.tbl_map(function(p)
      return (p:gsub('/', '\\'))
    end, paths)

    sys_opts.env = { VIMTREEX_TRASH = table.concat(native, '\n') }
  else
    vim.list_extend(args, paths)
  end

  local ok, err = pcall(vim.system, args, sys_opts, function(res)
    vim.schedule(function()
      local msg = vim.trim((res.stderr or '') .. (res.stdout or ''))
      cb(res.code == 0, res.code ~= 0 and (msg ~= '' and msg or ('exit code ' .. res.code)) or nil)
    end)
  end)

  if not ok then
    cb(false, tostring(err))
  end
end

--- Show a path in the system file manager
---@param path string
function M.reveal(path)
  local cmd

  if util.is_windows then
    cmd = { 'explorer.exe', '/select,' .. path:gsub('/', '\\') }
  elseif util.is_mac then
    cmd = { 'open', '-R', path }
  else
    local _, err = vim.ui.open(M.is_dir(path) and path or util.parent(path))

    if err then
      util.error(err)
    end

    return
  end

  vim.fn.jobstart(cmd, { detach = true })
end

--- Open a path with its default application
---@param path string
function M.system_open(path)
  local _, err = vim.ui.open(path)

  if err then
    util.error(err)
  end
end

return M
