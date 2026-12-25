local M = {}

--- Assert deep equality with a readable message
function M.eq(expected, actual, msg)
  if not vim.deep_equal(expected, actual) then
    error(('%sexpected:\n%s\ngot:\n%s'):format(msg and (msg .. '\n') or '', vim.inspect(expected), vim.inspect(actual)), 2)
  end
end

function M.truthy(value, msg)
  if not value then
    error(msg or 'expected a truthy value', 2)
  end
end

--- Wait until fn() is truthy (processing events meanwhile)
function M.wait(fn, timeout, msg)
  if not vim.wait(timeout or 5000, fn, 20) then
    error('timed out' .. (msg and (': ' .. msg) or ''), 2)
  end
end

---@class TestDir
---@field dir string
---@field path fun(rel: string): string
---@field write fun(rel: string, content: string?)
---@field mkdir fun(rel: string)
---@field exists fun(rel: string): boolean
---@field read fun(rel: string): string
---@field git fun(...: string): string

--- A temp folder with files: { ['a/b.txt'] = 'text', ['empty/'] = true }
---@param files table<string, string|true>?
---@return TestDir
function M.dir(files)
  local util = require('vimtreex.util')
  local dir = util.normalize(vim.fn.tempname())
  vim.fn.mkdir(dir, 'p')

  local t = { dir = dir }

  function t.path(rel)
    return dir .. '/' .. rel
  end

  function t.write(rel, content)
    local path = t.path(rel)
    vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
    local f = assert(io.open(path, 'wb'))
    f:write(content or '')
    f:close()
  end

  function t.mkdir(rel)
    vim.fn.mkdir(t.path(rel), 'p')
  end

  function t.exists(rel)
    return vim.uv.fs_lstat(t.path(rel)) ~= nil
  end

  function t.read(rel)
    local f = assert(io.open(t.path(rel), 'rb'))
    local data = f:read('*a')
    f:close()
    return data
  end

  function t.git(...)
    local res = vim.system({ 'git', ... }, { cwd = dir }):wait()

    if res.code ~= 0 then
      error(('git %s failed: %s'):format(table.concat({ ... }, ' '), res.stderr), 2)
    end

    return res.stdout
  end

  for rel, content in pairs(files or {}) do
    if rel:sub(-1) == '/' then
      t.mkdir(rel)
    else
      t.write(rel, content == true and '' or content)
    end
  end

  return t
end

--- A temp git repository with the files committed
---@param files table<string, string|true>?
---@return TestDir
function M.repo(files)
  local t = M.dir(files)

  t.git('init', '-q', '-b', 'main')
  t.git('config', 'user.name', 'Test')
  t.git('config', 'user.email', 'test@example.com')
  t.git('config', 'core.autocrlf', 'false')
  t.git('config', 'commit.gpgsign', 'false')
  t.git('add', '.')
  t.git('commit', '-q', '-m', 'initial', '--allow-empty')

  return t
end

--- Text of the tree buffer
---@return string[]
function M.lines()
  local state = require('vimtreex.state')
  return vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
end

--- Labels of the tree lines, indented by depth
---@return string[]
function M.labels()
  return vim.tbl_map(function(l)
    return string.rep('  ', l.depth) .. l.label
  end, require('vimtreex.state').lines)
end

--- Right-aligned marks (git, diagnostics) of a tree line
---@param lnum integer
---@return string
function M.marks(lnum)
  local state = require('vimtreex.state')
  local ns = vim.api.nvim_create_namespace('vimtreex')
  local out = {}

  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(state.buf, ns, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true })) do
    for _, chunk in ipairs(m[4].virt_text or {}) do
      out[#out + 1] = chunk[1]
    end
  end

  return vim.trim(table.concat(out))
end

--- Put the tree cursor on the line showing a label
---@param label string
---@return integer lnum
function M.select(label)
  local state = require('vimtreex.state')

  for i, l in ipairs(state.lines) do
    if l.label == label then
      vim.api.nvim_win_set_cursor(require('vimtreex.view').win(), { i, 0 })
      return i
    end
  end

  error('no line ' .. label .. ' in ' .. vim.inspect(M.labels()), 2)
end

--- Put the tree cursor on the line of a path
---@param path string
---@return integer lnum
function M.select_path(path)
  local lnum = require('vimtreex.view').line_of(path)

  if not lnum then
    error('no line for ' .. path .. ' in ' .. vim.inspect(M.labels()), 2)
  end

  vim.api.nvim_win_set_cursor(require('vimtreex.view').win(), { lnum, 0 })
  return lnum
end

--- Run a tree action on the cursor line
---@param name string
function M.action(name)
  require('vimtreex.actions').run(name)
end

--- Type keys into the current (floating) window, e.g. pick a menu entry or answer an input
---@param keys string
function M.feed(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), 'xt', false)
end

--- Back to a single empty window and a fresh tree between tests
function M.cleanup()
  local state = require('vimtreex.state')

  vim.cmd.stopinsert()

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= '' then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end

  pcall(vim.cmd, 'silent! tabonly!')
  pcall(vim.cmd, 'silent! only!')

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    vim.w[win].vimtreex = nil
  end

  pcall(vim.cmd, 'silent! enew!')

  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if buf ~= vim.api.nvim_get_current_buf() then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end

  require('vimtreex.watch').stop_all()
  require('vimtreex.git').reset()
  require('vimtreex.filter').reset()
  require('vimtreex.config').setup()

  state.root = nil
  state.lines = {}
  state.selection = {}
  state.anchor = nil
  state.clipboard = nil
  state.filters = nil
  state.width = nil
  state.current = nil
  state.last_win = {}
end

---@class TestChild
---@field chan integer
---@field lua fun(code: string, ...): any run Lua in the child (`...` as its varargs) and return its result
---@field input fun(keys: string) type keys
---@field mouse fun(button: string, action: string, row: integer, col: integer, mods: string?) one mouse event, 0-based screen cell
---@field click fun(row: integer, col: integer, button: string?, mods: string?) press + release
---@field wait fun(code: string, timeout: integer?, msg: string?) wait until the Lua expression `code` is truthy in the child
---@field stop fun()

--- An embedded Nvim with a UI attached (needed for typed keys and mouse input) and vimtreex loaded
---@param opts {width: integer?, height: integer?}?
---@return TestChild
function M.child(opts)
  opts = opts or {}

  local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
  local chan = vim.fn.jobstart({ vim.v.progpath, '--embed', '--clean', '-n' }, { rpc = true })
  vim.rpcrequest(chan, 'nvim_ui_attach', opts.width or 100, opts.height or 30, { rgb = true })
  vim.rpcrequest(chan, 'nvim_exec_lua', [[
    vim.opt.rtp:prepend(...)
    vim.o.shadafile = 'NONE'
    vim.o.swapfile = false
    vim.cmd('runtime plugin/vimtreex.lua')
  ]], { root })

  local c = { chan = chan }

  function c.lua(code, ...)
    return vim.rpcrequest(chan, 'nvim_exec_lua', code, { ... })
  end

  function c.input(keys)
    vim.rpcrequest(chan, 'nvim_input', keys)
  end

  function c.mouse(button, action, row, col, mods)
    vim.rpcrequest(chan, 'nvim_input_mouse', button, action, mods or '', 0, row, col)
  end

  function c.click(row, col, button, mods)
    button = button or 'left'
    c.mouse(button, 'press', row, col, mods)
    c.mouse(button, 'release', row, col, mods)
  end

  function c.wait(code, timeout, msg)
    local ok = vim.wait(timeout or 5000, function()
      local value = vim.rpcrequest(chan, 'nvim_exec_lua', 'return ' .. code, {})
      return value ~= vim.NIL and value ~= false and value ~= nil
    end, 30)

    if not ok then
      error('timed out waiting for ' .. (msg or code), 2)
    end
  end

  function c.stop()
    vim.fn.jobstop(chan)
  end

  return c
end

return M
