-- The folder model: nodes load their children lazily and keep their state across reloads
local fs = require('vimtreex.fs')
local git = require('vimtreex.git')
local state = require('vimtreex.state')
local util = require('vimtreex.util')

local uv = vim.uv

local M = {}

---@class vimtreex.Node
---@field path string absolute, normalized
---@field name string
---@field dir boolean
---@field link string? symlink target
---@field parent vimtreex.Node?
---@field children vimtreex.Node[]? nil until loaded
---@field open boolean

---@param path string
---@param parent vimtreex.Node?
---@return vimtreex.Node
function M.new(path, parent)
  path = util.normalize(path)

  local name = util.basename(path)

  if name == '' then
    name = path
  end

  return { path = path, name = name, dir = true, parent = parent, open = false }
end

--- Case-insensitive natural order: "file2" before "file10"
---@param a string
---@param b string
---@return boolean
function M.natural_less(a, b)
  local la, lb = a:lower(), b:lower()
  local i, j = 1, 1

  while i <= #la and j <= #lb do
    local na = la:match('^%d+', i)
    local nb = lb:match('^%d+', j)

    if na and nb then
      local x, y = tonumber(na), tonumber(nb)

      if x ~= y then
        return x < y
      end

      i, j = i + #na, j + #nb
    else
      local ca, cb = la:byte(i), lb:byte(j)

      if ca ~= cb then
        return ca < cb
      end

      i, j = i + 1, j + 1
    end
  end

  if #la - i ~= #lb - j then
    return #la - i < #lb - j
  end

  return a < b
end

---@param a vimtreex.Node
---@param b vimtreex.Node
local function compare(a, b)
  if a.dir ~= b.dir then
    return a.dir
  end

  return M.natural_less(a.name, b.name)
end

--- Folders first, then by name
---@param nodes vimtreex.Node[]
function M.sort(nodes)
  table.sort(nodes, compare)
end

--- Read a folder's entries; existing children keep their state
---@param node vimtreex.Node
function M.load(node)
  local entries, err = fs.scandir(node.path)

  node.error = err

  local old = {}

  for _, c in ipairs(node.children or {}) do
    old[c.name] = c
  end

  local children = {}

  for _, e in ipairs(entries or {}) do
    local path = util.join(node.path, e.name)
    local dir = e.type == 'directory'
    local link

    if e.type == 'link' then
      link = uv.fs_readlink(path)
      dir = fs.is_dir(path)
    elseif e.type == nil or e.type == 'unknown' then
      dir = fs.is_dir(path)
    end

    if e.name == '.git' then
      git.add(node.path)
    end

    local c = old[e.name]

    if c and c.dir == dir then
      c.link = link
    else
      c = { path = path, name = e.name, dir = dir, link = link, parent = node, open = false }
    end

    children[#children + 1] = c
  end

  M.sort(children)
  node.children = children
end

--- Hidden because of its name (dotfiles, custom patterns)
---@param name string
---@return boolean
function M.hidden_name(name)
  local f = state.filters

  if f.dotfiles and name:sub(1, 1) == '.' then
    return true
  end

  for _, pattern in ipairs(f.custom or {}) do
    if name:match(pattern) then
      return true
    end
  end

  return false
end

---@param node vimtreex.Node
---@return boolean
function M.hidden(node)
  return M.hidden_name(node.name) or (state.filters.gitignored and git.status(node.path) == 'ignored') or false
end

--- Children shown in the tree (loaded on demand, filters applied)
---@param node vimtreex.Node
---@return vimtreex.Node[]
function M.visible(node)
  if not node.children then
    M.load(node)
  end

  local out = {}

  for _, c in ipairs(node.children) do
    if not M.hidden(c) then
      out[#out + 1] = c
    end
  end

  return out
end

---@param node vimtreex.Node
---@param name string
---@return vimtreex.Node?
local function child(node, name)
  local key = util.key(name)

  for _, c in ipairs(node.children) do
    if util.key(c.name) == key then
      return c
    end
  end

  return nil
end

--- The node for a path under root
---@param root vimtreex.Node
---@param path string
---@param opts {load: boolean?, open: boolean?}? load folders on the way / open them
---@return vimtreex.Node?
function M.find(root, path, opts)
  opts = opts or {}

  if not util.under(path, root.path) then
    return nil
  end

  local node = root

  for part in util.relative(path, root.path):gmatch('[^/]+') do
    local stale = node.children ~= nil

    if not stale then
      if not opts.load then
        return nil
      end

      M.load(node)
    end

    local found = child(node, part)

    -- Closed folders are not watched: what they had when last read may be out of date
    if not found and stale and opts.load then
      M.load(node)
      found = child(node, part)
    end

    if not found then
      return nil
    end

    if opts.open then
      node.open = true
    end

    node = found
  end

  return node
end

--- Put old (a former root) back into a tree whose root is one of its ancestors, keeping its state
---@param root vimtreex.Node
---@param old vimtreex.Node
function M.graft(root, old)
  local parent = M.find(root, util.parent(old.path), { load = true, open = true })

  if not parent or not parent.dir then
    return
  end

  if not parent.children then
    M.load(parent)
  end

  for i, c in ipairs(parent.children) do
    if util.same(c.path, old.path) then
      parent.children[i] = old
      old.parent = parent
      old.name = c.name
      return
    end
  end
end

---@param node vimtreex.Node
---@param fn fun(node: vimtreex.Node)
function M.each_loaded(node, fn)
  fn(node)

  for _, c in ipairs(node.children or {}) do
    if c.dir and c.children then
      M.each_loaded(c, fn)
    end
  end
end

--- Close every folder below node
---@param node vimtreex.Node
function M.collapse(node)
  M.each_loaded(node, function(n)
    n.open = false
  end)
end

--- Open every folder below node (skipping hidden ones), at most `limit` folders
---@param node vimtreex.Node
---@param limit integer?
---@return boolean complete false when the limit stopped it
function M.expand(node, limit)
  limit = limit or 300

  local count = 0
  local queue = { node }

  while #queue > 0 do
    local n = table.remove(queue, 1)

    n.open = true
    count = count + 1

    if count >= limit then
      return false
    end

    for _, c in ipairs(M.visible(n)) do
      if c.dir and not c.link then
        queue[#queue + 1] = c
      end
    end
  end

  return true
end

return M
