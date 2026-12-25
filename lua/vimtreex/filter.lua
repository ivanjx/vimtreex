-- Live filter: the tree narrowed to the files whose path has the typed words.
--
-- The file list comes from `git ls-files` (a bounded folder scan outside repositories). It is only held while the
-- prompt is open; the shown matches are a small tree of their own (state.filter.root), so the real one keeps its state.
local config = require('vimtreex.config')
local fs = require('vimtreex.fs')
local git = require('vimtreex.git')
local input = require('vimtreex.ui.input')
local state = require('vimtreex.state')
local tree = require('vimtreex.tree')
local util = require('vimtreex.util')

local uv = vim.uv

local M = {}

M.max_files = 50000
M.max_matches = 300

---@class vimtreex.Filter
---@field text string
---@field root vimtreex.Node folders and files that match
---@field loading boolean? the file list is not in yet
---@field more boolean? there are more matches, or files, than the limits

---@type string[]? paths relative to the root
local files
local truncated = false

---@type table<string, string|false> path -> type of the entries looked at (false: gone)
local kinds = {}

local typing = false

---@type table? token of the listing in progress
local listing
local again = false

local function view()
  return require('vimtreex.view')
end

--- List the files below root in the background
---@param root string
---@param cancelled fun(): boolean
---@param done fun(list: string[], truncated: boolean)
local function collect(root, cancelled, done)
  local use_git = config.options.git.enabled and vim.fn.executable(config.options.git.cmd) == 1
  local list, full = {}, false
  local queue, head = { { dir = root, git = use_git and git.find_top(root) ~= nil } }, 1
  local step

  local function add(path)
    if #list >= M.max_files then
      full = true
    else
      list[#list + 1] = path
    end
  end

  ---@param dir string
  ---@return string prefix of the paths in it
  local function prefix_of(dir)
    local rel = util.relative(dir, root)
    return rel == '' and '' or rel .. '/'
  end

  local function from_git(dir)
    local cmd = { config.options.git.cmd, '-C', dir, 'ls-files', '-z', '--cached', '--others', '--exclude-standard' }

    local ok = pcall(vim.system, cmd, {}, function(res)
      vim.schedule(function()
        if cancelled() then
          return
        end

        local prefix, last = prefix_of(dir), nil

        for path in (res.code == 0 and res.stdout or ''):gmatch('[^%z]+') do
          if full then
            break
          end

          if path:sub(-1) == '/' then
            queue[#queue + 1] = { dir = util.join(dir, path:sub(1, -2)) } -- a nested repository
          elseif path ~= last then
            add(prefix .. path) -- conflicted files come once per stage
          end

          last = path
        end

        -- Failed, or a folder the repository ignores as a whole
        if not last then
          queue[#queue + 1] = { dir = dir, scan = true }
        end

        step()
      end)
    end)

    if not ok then
      queue[#queue + 1] = { dir = dir, scan = true }
      step()
    end
  end

  function step()
    if cancelled() then
      return
    end

    local start = uv.hrtime()

    while queue[head] and not full do
      local item = queue[head]
      queue[head] = false
      head = head + 1

      if item.git then
        from_git(item.dir)
        return
      end

      local entries = fs.scandir(item.dir) or {}

      if use_git and not item.scan then
        for _, e in ipairs(entries) do
          if e.name == '.git' then
            from_git(item.dir)
            return
          end
        end
      end

      local prefix = prefix_of(item.dir)

      for _, e in ipairs(entries) do
        if e.name ~= '.git' and not tree.hidden_name(e.name) then
          local path = util.join(item.dir, e.name)

          if e.type == 'directory' or ((e.type == nil or e.type == 'unknown') and fs.is_dir(path)) then
            queue[#queue + 1] = { dir = path }
          else
            add(prefix .. e.name)
          end
        end
      end

      -- Let Nvim handle keys in between
      if uv.hrtime() - start > 5e6 then
        vim.defer_fn(step, 1)
        return
      end
    end

    done(list, full)
  end

  step()
end

--- Words of a filter text, and whether to match them without case (they are all lower case)
---@param text string
---@return string[] words
---@return boolean ignore_case
function M.words(text)
  return vim.split(text:gsub('\\', '/'), '%s+', { trimempty = true }), not text:find('%u')
end

--- Paths having every word, those having them all in the name first
---@param list string[]
---@param text string
---@param limit integer
---@param keep (fun(path: string): boolean)? further condition
---@return string[] matches
---@return boolean more
function M.match(list, text, limit, keep)
  local words, ignore_case = M.words(text)
  local in_name, in_path = {}, {}

  for _, path in ipairs(list) do
    local subject = ignore_case and path:lower() or path
    local name = subject:match('[^/]*$')
    local all, named = true, true

    for _, word in ipairs(words) do
      if not subject:find(word, 1, true) then
        all = false
        break
      end

      named = named and name:find(word, 1, true) ~= nil
    end

    local out = named and in_name or in_path

    if all and #out <= limit and (not keep or keep(path)) then
      out[#out + 1] = path

      if #in_name > limit then
        break
      end
    end
  end

  vim.list_extend(in_name, in_path)

  local more = #in_name > limit
  return more and vim.list_slice(in_name, 1, limit) or in_name, more
end

---@param rel string
---@return boolean
local function shown(rel)
  for name in rel:gmatch('[^/]+') do
    if tree.hidden_name(name) then
      return false
    end
  end

  if kinds[rel] == nil then
    local stat = uv.fs_lstat(util.join(state.root.path, rel))
    kinds[rel] = stat and stat.type or false -- git also lists deleted files
  end

  return kinds[rel] ~= false
end

--- Tree of the matches; folders in `closed` stay closed
---@param matches string[]
---@param closed table<string, boolean>
---@return vimtreex.Node
local function build(matches, closed)
  local root = tree.new(state.root.path)
  root.name, root.open, root.children = state.root.name, true, {}

  local dirs = { [''] = root }

  local function add(rel, node)
    local parent_rel, name = rel:match('^(.*)/([^/]+)$')
    local parent = dirs[parent_rel or '']

    if not parent then
      parent = add(parent_rel, { dir = true, children = {} })
      parent.open = not closed[util.key(parent.path)]
      dirs[parent_rel] = parent
    end

    node.name = name or rel
    node.path = util.join(parent.path, node.name)
    node.parent = parent
    node.open = false
    parent.children[#parent.children + 1] = node

    return node
  end

  for _, rel in ipairs(matches) do
    local node = add(rel, { dir = kinds[rel] == 'directory' }) -- a submodule: its items load when it is opened

    if kinds[rel] == 'link' then
      node.link = uv.fs_readlink(node.path)
      node.dir = fs.is_dir(node.path)
    end
  end

  for _, dir in pairs(dirs) do
    tree.sort(dir.children)
  end

  return root
end

--- Match the listed files and show the result
local function apply()
  local f = state.filter

  if f and files then
    local closed = {}

    if not f.loading and not typing then
      tree.each_loaded(f.root, function(node)
        closed[util.key(node.path)] = not node.open
      end)
    end

    local matches, more = M.match(files, f.text, M.max_matches, shown)

    f.root = build(matches, closed)
    f.more = more or truncated
    f.loading = nil

    view().render()

    if typing then
      view().select_first_file()
    end
  end

  if not typing then
    files, kinds = nil, {}
  end
end

--- List the files, then match them
local function load()
  if listing then
    again = true
    return
  end

  local token = {}
  listing = token

  collect(state.root.path, function()
    return listing ~= token
  end, function(list, full)
    if listing ~= token then
      return
    end

    listing = nil
    files, truncated, kinds = list, full, {}
    apply()

    if again then
      again = false

      if state.filter or typing then
        load()
      end
    end
  end)
end

--- Show only the files matching a text ('' shows everything)
---@param text string
function M.set(text)
  text = vim.trim(text)

  if text == '' then
    if state.filter then
      state.filter = nil
      view().render()
    end

    return
  end

  if state.filter then
    state.filter.text = text
  else
    local root = tree.new(state.root.path)
    root.children = {}
    state.filter = { text = text, root = root, loading = true }
  end

  if files then
    apply()
    return
  end

  view().render()

  if not listing then
    load()
  end
end

--- Forget the filter without redrawing
function M.reset()
  state.filter = nil
  typing, listing, again = false, nil, false
  files, kinds = nil, {}
end

--- Show the whole tree again, with the cursor on the same item
function M.clear()
  local node = state.filter and view().ctx().node

  M.reset()

  if not node or not view().reveal(node.path) then
    view().render()
  end
end

local update_soon = util.debounce(200, function()
  if state.filter and state.root then
    load()
  end
end)

--- Look for new and deleted files soon
function M.update()
  if state.filter then
    update_soon()
  end
end

--- Ask for the text, filtering as it is typed. Enter (or leaving) keeps the filter, Esc clears it.
function M.prompt()
  view().open()

  local function keep()
    typing = false

    if not listing then
      files, kinds = nil, {}
    end
  end

  typing = true
  load()

  input.open({
    title = 'Filter',
    default = state.filter and state.filter.text or nil,
    win = view().win(),
    bottom = true,
    on_change = M.set,
    on_cancel = M.clear,
    on_leave = keep,
  }, keep)
end

return M
