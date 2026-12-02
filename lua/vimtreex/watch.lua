-- File system watchers: reload the folders that changed
--
-- Windows and macOS watch the whole root with one recursive watcher. On Windows an open handle on a folder blocks
-- renaming or deleting its parents, so one handle on the root is much less in the way than one per open folder.
-- Linux (inotify) has no recursive mode: there every open folder gets its own watcher.
local config = require('vimtreex.config')
local util = require('vimtreex.util')

local uv = vim.uv

local M = {}

local recursive = util.is_windows or util.is_mac

---@type table<string, uv.uv_fs_event_t> key(path) -> watcher
local watchers = {}

---@type table<string, string> key(folder) -> folder shown open in the tree
local open_dirs = {}

---@type table<string, string>
local dirty = {}

local changed_paths = {}

---@type fun(dirs: string[], paths: string[])?
local handler

local flush = util.debounce(100, function()
  local dirs, paths = vim.tbl_values(dirty), vim.tbl_values(changed_paths)

  dirty, changed_paths = {}, {}

  if handler and (#dirs > 0 or #paths > 0) then
    handler(dirs, paths)
  end
end)

--- Called (debounced) with the open folders whose contents changed, and the changed paths
---@param fn fun(dirs: string[], paths: string[])
function M.on_change(fn)
  handler = fn
end

---@param key string
local function stop(key)
  local w = watchers[key]

  if w then
    watchers[key] = nil

    if not w:is_closing() then
      w:close()
    end
  end
end

-- Runs in a fast event context: plain Lua only
---@param base string
---@param err string?
---@param filename string?
local function on_event(base, err, filename)
  if err then
    -- The folder went away: drop its watcher (sync starts it again if it comes back)
    vim.schedule(function()
      stop(util.key(base))
    end)

    return
  end

  local path = (filename and filename ~= '') and util.join(base, (filename:gsub('\\', '/'))) or base

  -- Git internals: the git module watches the git dir itself
  if path:find('/%.git/') or path:match('/%.git$') then
    return
  end

  for _, p in ipairs({ path, util.parent(path) }) do
    local key = util.key(p)

    if open_dirs[key] then
      dirty[key] = open_dirs[key]
    end
  end

  -- Files in closed folders still change git decorations
  changed_paths[util.key(path)] = path
  flush()
end

---@param path string
local function start(path)
  local w = uv.new_fs_event()

  if not w then
    return
  end

  local ok = w:start(path, { recursive = recursive }, function(err, filename)
    on_event(path, err, filename)
  end)

  if ok then
    watchers[util.key(path)] = w
  else
    w:close()
  end
end

--- Watch the open folders of the tree
---@param root string
---@param dirs string[] folders shown open (root included)
function M.sync(root, dirs)
  if not config.options.watch then
    M.stop_all()
    return
  end

  open_dirs = {}

  for _, d in ipairs(dirs) do
    open_dirs[util.key(d)] = d
  end

  local want = recursive and { [util.key(root)] = root } or open_dirs

  for key in pairs(watchers) do
    if not want[key] then
      stop(key)
    end
  end

  for key, path in pairs(want) do
    if not watchers[key] then
      start(path)
    end
  end
end

--- Release the handles on path and below (before renaming or deleting it; the next sync restarts what's needed)
---@param path string
function M.release(path)
  for key in pairs(watchers) do
    if util.under(key, util.key(path)) then
      stop(key)
    end
  end
end

function M.stop_all()
  for key in pairs(watchers) do
    stop(key)
  end
end

return M
