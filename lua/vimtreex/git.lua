-- Git status of the repositories the tree shows (asynchronous, cached)
local config = require('vimtreex.config')
local util = require('vimtreex.util')

local uv = vim.uv

local M = {}

---@alias vimtreex.GitCode 'conflict'|'modified'|'renamed'|'deleted'|'added'|'untracked'|'ignored'

-- Which status a folder shows when its contents differ
local rank = {
  conflict = 5,
  deleted = 4,
  modified = 4,
  renamed = 4,
  added = 3,
  untracked = 2,
  ignored = 0,
}

---@class vimtreex.Repo
---@field top string work tree root
---@field files table<string, vimtreex.GitCode> key(path) -> status of that file or folder
---@field inherit table<string, vimtreex.GitCode> key(folder) -> status of everything in it (untracked / ignored folders)
---@field dirs table<string, vimtreex.GitCode> key(folder) -> highest-ranked status inside it
---@field running boolean
---@field pending boolean
---@field watcher uv.uv_fs_event_t?

---@type table<string, vimtreex.Repo>
local repos = {}

---@type fun()[]
local listeners = {}

---@param fn fun() called after any repository's status changed
function M.on_change(fn)
  listeners[#listeners + 1] = fn
end

local function changed()
  for _, fn in ipairs(listeners) do
    fn()
  end
end

---@param xy string
---@return vimtreex.GitCode
local function classify(xy)
  local x, y = xy:sub(1, 1), xy:sub(2, 2)

  if x == 'D' or y == 'D' then
    return 'deleted'
  elseif x == 'A' then
    return 'added'
  elseif x == 'R' then
    return 'renamed'
  end

  return 'modified'
end

--- Parse `git status --porcelain=v2 -z` output
---@param out string
---@return {path: string, code: vimtreex.GitCode, dir: boolean}[]
function M.parse(out)
  local entries = {}
  local fields = vim.split(out, '\0', { plain = true })
  local i = 1

  while i <= #fields do
    local line = fields[i]
    local kind = line:sub(1, 1)
    local path, code

    if kind == '1' then
      path = line:match('^1 %S+ %S+ %S+ %S+ %S+ %S+ %S+ (.*)$')
      code = classify(line:sub(3, 4))
    elseif kind == '2' then
      path = line:match('^2 %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ (.*)$')
      code = line:sub(3, 3) == 'R' and 'renamed' or classify(line:sub(3, 4))
      i = i + 1 -- the original path follows
    elseif kind == 'u' then
      path = line:match('^u %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ (.*)$')
      code = 'conflict'
    elseif kind == '?' then
      path, code = line:sub(3), 'untracked'
    elseif kind == '!' then
      path, code = line:sub(3), 'ignored'
    end

    if path and path ~= '' then
      local dir = path:sub(-1) == '/'
      entries[#entries + 1] = { path = dir and path:sub(1, -2) or path, code = code, dir = dir }
    end

    i = i + 1
  end

  return entries
end

---@param repo vimtreex.Repo
---@param entries {path: string, code: vimtreex.GitCode, dir: boolean}[]
local function apply(repo, entries)
  local files, inherit, dirs = {}, {}, {}
  local top_key = util.key(repo.top)

  for _, e in ipairs(entries) do
    local path = util.join(repo.top, e.path)
    local key = util.key(path)

    files[key] = e.code

    if e.dir then
      inherit[key] = e.code
    end

    if e.code ~= 'ignored' then
      local parent = path

      while true do
        local next_parent = util.parent(parent)

        if next_parent == parent then
          break
        end

        parent = next_parent

        local pkey = util.key(parent)

        if #pkey < #top_key then
          break
        end

        local cur = dirs[pkey]

        if not cur or rank[e.code] > rank[cur] then
          dirs[pkey] = e.code
        end

        if pkey == top_key then
          break
        end
      end
    end
  end

  repo.files, repo.inherit, repo.dirs = files, inherit, dirs
end

--- The repository a path belongs to (the innermost one known)
---@param path string
---@return vimtreex.Repo?
local function repo_of(path)
  local best

  for _, repo in pairs(repos) do
    if util.under(path, repo.top) and (not best or #repo.top > #best.top) then
      best = repo
    end
  end

  return best
end

--- Run git status for a repository
---@param top string
function M.refresh(top)
  local repo = repos[util.key(top)]

  if not repo then
    return
  end

  if repo.running then
    repo.pending = true
    return
  end

  repo.running = true

  local cmd = {
    config.options.git.cmd, '-C', repo.top, '--no-optional-locks',
    'status', '--porcelain=v2', '-z', '--untracked-files=normal', '--ignored=matching',
  }

  local ok = pcall(vim.system, cmd, { text = true }, function(res)
    vim.schedule(function()
      repo.running = false

      if res.code == 0 then
        apply(repo, M.parse(res.stdout or ''))
        changed()
      end

      if repo.pending then
        repo.pending = false
        M.refresh(repo.top)
      end
    end)
  end)

  if not ok then
    repo.running = false
  end
end

function M.refresh_all()
  for _, repo in pairs(repos) do
    M.refresh(repo.top)
  end
end

local refresh_soon = {}

--- Refresh the repository holding a path after a short delay (coalesces bursts of changes)
---@param path string
function M.refresh_path(path)
  local repo = repo_of(path)

  if not repo then
    return
  end

  local key = util.key(repo.top)

  refresh_soon[key] = refresh_soon[key] or util.debounce(300, function()
    M.refresh(repo.top)
  end)

  refresh_soon[key]()
end

--- The git dir of a work tree (.git may be a file pointing elsewhere, for worktrees and submodules)
---@param top string
---@return string?
local function git_dir(top)
  local dotgit = util.join(top, '.git')
  local stat = uv.fs_stat(dotgit)

  if not stat then
    return nil
  end

  if stat.type == 'directory' then
    return dotgit
  end

  local f = io.open(dotgit, 'rb')

  if not f then
    return nil
  end

  local target = f:read('*l')
  f:close()

  target = target and target:match('^gitdir:%s*(.-)%s*$')

  if not target then
    return nil
  end

  if not target:match('^/') and not target:match('^%a:') then
    target = util.join(top, target)
  end

  return util.normalize(target)
end

---@param repo vimtreex.Repo
local function watch(repo)
  if not config.options.watch then
    return
  end

  local dir = git_dir(repo.top)
  local handle = dir and uv.new_fs_event()

  if not handle then
    return
  end

  local ok = handle:start(dir, {}, function(err, filename)
    -- Lock files come and go during every git command; the real file changes right after
    if err or (filename and filename:match('%.lock$')) then
      return
    end

    vim.schedule(function()
      M.refresh_path(repo.top)
    end)
  end)

  if ok then
    repo.watcher = handle
  else
    handle:close()
  end
end

--- Track the repository rooted at top (no-op when known)
---@param top string
function M.add(top)
  if not config.options.git.enabled or vim.fn.executable(config.options.git.cmd) == 0 then
    return
  end

  top = util.normalize(top)

  local key = util.key(top)

  if repos[key] then
    return
  end

  repos[key] = { top = top, files = {}, inherit = {}, dirs = {}, running = false, pending = false }
  watch(repos[key])
  M.refresh(top)
end

--- The work tree holding path, if any
---@param path string
---@return string?
function M.find_top(path)
  local root = vim.fs.root(path, '.git')
  return root and util.normalize(root) or nil
end

--- Status of a file or folder (a folder's own status: untracked or ignored as a whole)
---@param path string
---@return vimtreex.GitCode?
function M.status(path)
  local repo = repo_of(path)

  -- A nested repository's own folder: the outer one knows whether it is ignored, untracked or a changed submodule
  if repo and util.same(repo.top, path) then
    repo = repo_of(util.parent(path))
  end

  if not repo then
    return nil
  end

  local code = repo.files[util.key(path)]

  if code then
    return code
  end

  local top = util.key(repo.top)
  local parent = path

  while true do
    local next_parent = util.parent(parent)

    if next_parent == parent then
      return nil
    end

    parent = next_parent

    local key = util.key(parent)

    if #key < #top then
      return nil
    end

    code = repo.inherit[key]

    if code then
      return code
    end

    if key == top then
      return nil
    end
  end
end

--- Status a folder shows: its own (untracked / ignored), else the highest-ranked one inside it
---@param path string
---@return vimtreex.GitCode?
function M.dir_status(path)
  local own = M.status(path)

  if own then
    return own
  end

  local repo = repo_of(path)
  return repo and repo.dirs[util.key(path)] or nil
end

--- Stop tracking repositories at or below path (their watchers hold handles that block renames on Windows)
---@param path string
function M.forget(path)
  for key, repo in pairs(repos) do
    if util.under(repo.top, path) then
      if repo.watcher and not repo.watcher:is_closing() then
        repo.watcher:close()
      end

      repos[key] = nil
    end
  end
end

--- Forget every repository (tests)
function M.reset()
  for _, repo in pairs(repos) do
    if repo.watcher then
      repo.watcher:close()
    end
  end

  repos = {}
end

return M
