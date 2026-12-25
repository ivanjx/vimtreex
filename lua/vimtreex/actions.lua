-- Tree actions: keys, menus, winbar buttons and mouse gestures all go through these
local config = require('vimtreex.config')
local filter = require('vimtreex.filter')
local fs = require('vimtreex.fs')
local git = require('vimtreex.git')
local input = require('vimtreex.ui.input')
local menu = require('vimtreex.ui.menu')
local state = require('vimtreex.state')
local tree = require('vimtreex.tree')
local util = require('vimtreex.util')
local view = require('vimtreex.view')
local watch = require('vimtreex.watch')

local M = {}

---@param lnum integer
local function cursor_to(lnum)
  local win = view.win()
  local line = state.lines[lnum]

  if win and line then
    vim.api.nvim_win_set_cursor(win, { lnum, line.name_col })
  end
end

---@param path string
---@return string
local function native(path)
  return util.is_windows and (path:gsub('/', '\\')) or path
end

---@param paths string[]
---@return string
local function describe(paths)
  return #paths == 1 and ("'" .. util.basename(paths[1]) .. "'") or (#paths .. ' items')
end

--- Path typed by the user: absolute, or relative to dir; "." and ".." are resolved
---@param dir string
---@param value string
---@return string
local function typed_path(dir, value)
  value = value:gsub('\\', '/')

  local absolute = value:sub(1, 1) == '/' or (util.is_windows and value:match('^%a:/') ~= nil)
  return util.normalize(vim.fs.normalize(absolute and value or util.join(dir, value), { expand_env = false }))
end

---@param ctx vimtreex.Ctx
---@return 'mouse'|'cursor'
local function at(ctx)
  return ctx.mouse and 'mouse' or 'cursor'
end

-- Opening

--- Open a file
---@param path string
---@param how 'edit'|'vsplit'|'split'|'tab'|'preview'?
---@param win integer? window to open it in (default: the target window)
function M.open_file(path, how, win)
  how = how or 'edit'

  local from = vim.api.nvim_get_current_win()

  -- Without expansion: fnameescape() leaves "[" alone on Windows, where "[id].tsx" would open an existing "i.tsx"
  local function run(cmd)
    local ok, err = pcall(vim.api.nvim_cmd, {
      cmd = cmd,
      args = { path },
      magic = { file = false, bar = false },
      mods = (cmd == 'split' or cmd == 'vsplit') and { split = 'belowright' } or nil,
    }, {})

    if not ok then
      util.error(tostring(err))
    end
  end

  if how == 'tab' then
    run('tabedit')
    return
  end

  -- Already open in this tabpage: go there
  if not win and (how == 'edit' or how == 'preview') then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local p = util.buf_path(vim.api.nvim_win_get_buf(w))

      if p and util.same(p, path) and view.is_editor_win(w) then
        win = w
        break
      end
    end
  end

  win = win or view.target_win()
  vim.api.nvim_set_current_win(win)

  if how == 'vsplit' or how == 'split' then
    run(how)
  elseif not util.same(util.buf_path(vim.api.nvim_get_current_buf()) or '', path) then
    run('edit')
  end

  if how == 'preview' and vim.api.nvim_win_is_valid(from) then
    vim.api.nvim_set_current_win(from)
  end
end

---@param node vimtreex.Node
function M.toggle_dir(node)
  node.open = not node.open

  -- Folders change while closed (only open ones are watched). A filtered folder holds the matches, not its items.
  if node.open and not state.filter then
    tree.load(node)
  end

  view.render()
end

---@param ctx vimtreex.Ctx
---@param how 'edit'|'vsplit'|'split'|'tab'|'preview'
local function open(ctx, how)
  local node = ctx.node

  if not node then
    return
  end

  if node.dir then
    if how == 'edit' or how == 'preview' then
      M.toggle_dir(node)
    end
  else
    M.open_file(node.path, how)
  end
end

-- Creating, renaming, deleting

---@param ctx vimtreex.Ctx
---@param folder boolean
local function create(ctx, folder)
  local dir = ctx.dir

  -- Show the new item's folder open while typing
  if dir ~= state.root and not dir.open then
    M.toggle_dir(dir)
  end

  local rel = util.relative(dir.path, state.root.path)
  local where = rel == '' and state.root.name or rel
  local lnum = dir ~= state.root and view.line_of(dir.path) or nil

  input.open({
    title = (folder and 'New folder in ' or 'New file in ') .. where .. (folder and '' or ' (end with / for a folder)'),
    win = view.win(),
    lnum = lnum or 1,
    below = lnum ~= nil,
  }, function(value)
    value = value:gsub('\\', '/')

    local is_dir = folder or value:sub(-1) == '/'

    local path = typed_path(dir.path, value)

    if fs.exists(path) then
      util.error(util.basename(path) .. ' already exists')
      return
    end

    local ok, err

    if is_dir then
      ok, err = fs.mkdir(path)
    else
      ok, err = fs.create_file(path)
    end

    if not ok then
      util.error(('Cannot create %s: %s'):format(path, err))
      return
    end

    view.reload({ dir.path })
    view.reveal(path, { unfilter = true })
    git.refresh_path(path)

    if not is_dir then
      M.open_file(path, 'edit')
    end
  end)
end

--- Point buffers of old (or below it) at new
---@param old string
---@param new string
local function rename_buffers(old, new)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = util.buf_path(buf)

    if name and util.under(name, old) then
      local target = new .. name:sub(#old + 1)

      if pcall(vim.api.nvim_buf_set_name, buf, target) and vim.api.nvim_buf_is_loaded(buf) and not vim.bo[buf].modified then
        -- Re-read under the new name: clears "file exists" on the next :w, and the filetype follows the new name
        vim.api.nvim_buf_call(buf, function()
          vim.cmd('silent! edit!')
        end)
      end
    end
  end
end

--- Close the unmodified buffers of a path (or below it); windows showing them switch to another buffer
---@param path string
local function close_buffers(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = util.buf_path(buf)

    if name and util.under(name, path) and not vim.bo[buf].modified then
      for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        pcall(vim.api.nvim_win_call, win, function()
          local alt = vim.fn.bufnr('#')

          if alt > 0 and alt ~= buf and vim.fn.buflisted(alt) == 1 then
            vim.cmd('buffer ' .. alt)
          else
            vim.cmd('enew')
          end
        end)
      end

      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
end

--- Let go of everything holding a path before it is moved or deleted
---@param path string
local function release(path)
  watch.release(path)
  git.forget(path)

  for key, p in pairs(state.selection) do
    if util.under(p, path) then
      state.selection[key] = nil
    end
  end
end

--- Move or copy one path; buffers follow moves
---@param src string
---@param dst string
---@param mode 'cut'|'copy'
---@return boolean ok
local function transfer_one(src, dst, mode)
  local ok, err

  if mode == 'cut' then
    release(src)
    ok, err = fs.rename(src, dst)
  else
    ok, err = fs.copy(src, dst)
  end

  if not ok then
    util.error(('Cannot %s %s: %s'):format(mode == 'cut' and 'move' or 'copy', src, err))
    return false
  end

  if mode == 'cut' then
    rename_buffers(src, dst)
  end

  return true
end

---@param ctx vimtreex.Ctx
function M.rename(ctx)
  local node = ctx.node

  if not node or node == state.root then
    return
  end

  local parent = util.parent(node.path)
  local dot = not node.dir and node.name:match('^.+()%.[^.]+$')

  input.open({
    title = 'Rename',
    default = node.name,
    cursor = dot and dot - 1 or nil, -- before the extension
    win = view.win(),
    lnum = ctx.lnum,
  }, function(value)
    local dst = typed_path(parent, value)

    if dst == node.path then
      return
    end

    if node.dir and util.under(dst, node.path) and not util.same(dst, node.path) then
      util.error(('Cannot move %s into itself'):format(node.name))
      return
    end

    -- A case-only rename is the same path on case-insensitive file systems
    if fs.exists(dst) and not util.same(dst, node.path) then
      util.error(util.basename(dst) .. ' already exists')
      return
    end

    if transfer_one(node.path, dst, 'cut') then
      view.reload({ parent, util.parent(dst) })
      view.reveal(dst, { unfilter = true })
      git.refresh_path(dst)
    end
  end)
end

--- The paths of a context without the root and without items whose folder is among them too
---@param ctx vimtreex.Ctx
---@return string[]
local function deletable(ctx)
  return util.outermost(vim.tbl_filter(function(p)
    return not util.same(p, state.root.path)
  end, ctx.paths))
end

---@param paths string[]
local function after_delete(paths)
  local dirs = {}

  for _, p in ipairs(paths) do
    dirs[#dirs + 1] = util.parent(p)
    git.refresh_path(p)
  end

  view.reload(dirs)
end

---@param paths string[]
local function remove(paths)
  for _, p in ipairs(paths) do
    release(p)
    close_buffers(p)

    local ok, err = fs.remove(p)

    if not ok then
      util.error(('Cannot delete %s: %s'):format(p, err))
    end
  end

  after_delete(paths)
end

---@param paths string[]
local function trash(paths)
  for _, p in ipairs(paths) do
    release(p)
    close_buffers(p)
  end

  fs.trash(paths, function(ok, err)
    if not ok then
      util.error('Cannot move to the trash: ' .. tostring(err))
    end

    after_delete(paths)
  end)
end

---@param ctx vimtreex.Ctx
---@param permanent boolean? skip the trash
function M.delete(ctx, permanent)
  local paths = deletable(ctx)

  if #paths == 0 then
    return
  end

  local entries = {}

  if not permanent and fs.has_trash() then
    entries[#entries + 1] = { label = 'Move to Trash', action = function() trash(paths) end }
  end

  entries[#entries + 1] = { label = 'Delete Permanently', action = function() remove(paths) end }
  entries[#entries + 1] = '-'
  entries[#entries + 1] = { label = 'Cancel', action = function() end }

  menu.open(entries, { title = 'Delete ' .. describe(paths) .. '?', at = at(ctx) })
end

-- Cut, copy, paste, drag and drop

--- Transfer src over an existing dst, which is only deleted once src is in place
---@param src string
---@param dst string
---@param mode 'cut'|'copy'
---@return boolean ok
local function replace_one(src, dst, mode)
  if util.under(src, dst) then
    util.error(('Cannot replace %s: it contains %s'):format(dst, src))
    return false
  end

  release(dst)
  close_buffers(dst)

  local backup = fs.unique(util.parent(dst), util.basename(dst) .. '.replaced')
  local ok, err = fs.rename(dst, backup)

  if not ok then
    util.error(('Cannot replace %s: %s'):format(dst, err))
    return false
  end

  if transfer_one(src, dst, mode) then
    ok, err = fs.remove(backup)

    if not ok then
      util.error(('Cannot delete the replaced %s: %s'):format(backup, err))
    end

    return true
  end

  -- A partial copy stays: after a move across devices it may be all that is left of some files
  if fs.exists(dst) then
    util.error(('The replaced %s was kept as %s'):format(util.basename(dst), backup))
    return false
  end

  ok, err = fs.rename(backup, dst)

  if not ok then
    util.error(('Cannot restore %s from %s: %s'):format(dst, backup, err))
  end

  return false
end

--- Move or copy paths into a folder; asks what to do with name clashes
---@param paths string[]
---@param dest string folder
---@param mode 'cut'|'copy'
---@param opts {mouse: boolean?, done: fun()?}?
function M.transfer(paths, dest, mode, opts)
  opts = opts or {}

  local plan, conflicts = {}, {}

  for _, src in ipairs(paths) do
    local name = util.basename(src)
    local dst = util.join(dest, name)

    if not fs.exists(src) then
      util.warn(src .. ' no longer exists')
    elseif util.under(dest, src) then
      util.error(('Cannot %s %s into itself'):format(mode == 'cut' and 'move' or 'copy', name))
    elseif util.same(dst, src) then
      if mode == 'copy' then
        plan[#plan + 1] = { src = src, dst = dst }
      end
    elseif fs.exists(dst) then
      conflicts[#conflicts + 1] = { src = src, dst = dst }
    else
      plan[#plan + 1] = { src = src, dst = dst }
    end
  end

  local function run(extra)
    vim.list_extend(plan, extra)

    local dirs, last = { dest }, nil
    local written = {}

    for _, p in ipairs(plan) do
      local dst, replace = p.dst, false

      -- Checked now, not while planning: items from different folders may share a name, and must not
      -- overwrite each other
      if fs.exists(dst) then
        if p.replace and not written[util.key(dst)] then
          replace = true
        else
          dst = fs.unique(dest, util.basename(dst))
        end
      end

      if (replace and replace_one or transfer_one)(p.src, dst, mode) then
        last = dst
        written[util.key(dst)] = true

        if mode == 'cut' then
          dirs[#dirs + 1] = util.parent(p.src)
          git.refresh_path(p.src)
        end
      end
    end

    view.reload(dirs)
    git.refresh_path(dest)

    if last then
      view.reveal(last, { unfilter = true })
    end

    if opts.done then
      opts.done()
    end
  end

  if #conflicts == 0 then
    run({})
    return
  end

  local function each(fn)
    return function()
      run(vim.tbl_map(fn, conflicts))
    end
  end

  menu.open({
    { label = 'Replace', action = each(function(c) return { src = c.src, dst = c.dst, replace = true } end) },
    { label = 'Keep Both', action = each(function(c) return { src = c.src, dst = c.dst } end) },
    { label = 'Skip', action = function() run({}) end },
    '-',
    { label = 'Cancel', action = function() end },
  }, {
    title = describe(vim.tbl_map(function(c) return c.dst end, conflicts))
      .. (#conflicts == 1 and ' exists' or ' exist')
      .. ' in ' .. util.basename(dest),
    at = opts.mouse and 'mouse' or 'cursor',
  })
end

---@param mode 'cut'|'copy'
---@param ctx vimtreex.Ctx
local function set_clipboard(mode, ctx)
  local paths = deletable(ctx)

  if #paths == 0 then
    return
  end

  state.clipboard = { mode = mode, paths = paths }
  view.render()
  util.notify(('%s %s: paste with p'):format(mode == 'cut' and 'Cut' or 'Copied', describe(paths)))
end

---@param ctx vimtreex.Ctx
function M.paste(ctx)
  local clip = state.clipboard

  if not clip then
    util.warn('Nothing to paste: cut (x) or copy (c) first')
    return
  end

  M.transfer(clip.paths, ctx.dir.path, clip.mode, {
    mouse = ctx.mouse,
    done = function()
      if clip.mode == 'cut' then
        state.clipboard = nil
        view.render()
      end
    end,
  })
end

--- Items dropped onto a folder
---@param paths string[]
---@param dest string
function M.drop(paths, dest)
  paths = util.outermost(paths)

  if not config.options.mouse.confirm_drop then
    M.transfer(paths, dest, 'cut', { mouse = true })
    return
  end

  menu.open({
    { label = 'Move Here', action = function() M.transfer(paths, dest, 'cut', { mouse = true }) end },
    { label = 'Copy Here', action = function() M.transfer(paths, dest, 'copy', { mouse = true }) end },
    '-',
    { label = 'Cancel', action = function() end },
  }, { title = describe(paths) .. ' → ' .. util.basename(dest), at = 'mouse' })
end

-- Paths to the clipboard

---@param ctx vimtreex.Ctx
---@param fn fun(path: string): string
local function copy_paths(ctx, fn)
  if #ctx.paths > 0 then
    util.copy_text(table.concat(vim.tbl_map(fn, ctx.paths), '\n'))
  end
end

-- Selection

---@param ctx vimtreex.Ctx
function M.toggle_select(ctx)
  local paths = ctx.visual and ctx.paths or (ctx.node and { ctx.node.path } or {})

  for _, p in ipairs(paths) do
    local key = util.key(p)
    state.selection[key] = not state.selection[key] and p or nil
  end

  if ctx.node then
    state.anchor = ctx.node.path
  end

  view.render()
end

--- Select the lines from the anchor (last clicked or marked) to lnum
---@param lnum integer
function M.select_range(lnum)
  local from = state.anchor and view.line_of(state.anchor) or lnum

  state.selection = {}

  for i = math.min(from, lnum), math.max(from, lnum) do
    local node = view.node_at(i)

    if node then
      state.selection[util.key(node.path)] = node.path
    end
  end

  view.render()
end

function M.clear_selection()
  if next(state.selection) then
    state.selection = {}
    view.render()
  elseif state.filter then
    filter.clear()
  end
end

-- Mouse gestures (called by the mouse module; focus and cursor have moved already)

--- Left click on a line (nil node: empty space)
---@param lnum integer
function M.click(lnum)
  local node = view.node_at(lnum)
  local had_selection = next(state.selection) ~= nil

  state.selection = {}

  if not node then
    if had_selection then
      view.render()
    end

    return
  end

  state.anchor = node.path

  if node.dir then
    M.toggle_dir(node)
  elseif config.options.mouse.open_on_click then
    if had_selection then
      view.render()
    end

    M.open_file(node.path, 'edit')
  elseif had_selection then
    view.render()
  end
end

---@param lnum integer
function M.double_click(lnum)
  local node = view.node_at(lnum)

  -- With open_on_click the first click already did it
  if not node or config.options.mouse.open_on_click then
    return
  end

  if node.dir then
    M.toggle_dir(node)
  else
    M.open_file(node.path, 'edit')
  end
end

---@param lnum integer
function M.middle_click(lnum)
  local node = view.node_at(lnum)

  if node and not node.dir then
    M.open_file(node.path, 'vsplit')
  end
end

-- Menus

local function has_vimdiffx()
  return pcall(require, 'vimdiffx')
end

---@param ctx vimtreex.Ctx
function M.root_menu(ctx)
  local entries = {}
  local path = state.root.path

  for _ = 1, 15 do
    local parent = util.parent(path)

    if parent == path then
      break
    end

    path = parent

    local p = path
    entries[#entries + 1] = { label = vim.fn.fnamemodify(p, ':~'), action = function() view.set_root(p) end }
  end

  local cwd = util.normalize(vim.fn.getcwd())

  if #entries > 0 then
    entries[#entries + 1] = '-'
  end

  entries[#entries + 1] = { label = 'Working Directory', action = function() view.set_root(cwd) end, disabled = util.same(cwd, state.root.path) }
  entries[#entries + 1] = {
    label = 'Other Folder…',
    action = function()
      input.open({ title = 'Tree root', default = native(state.root.path) .. (util.is_windows and '\\' or '/') }, function(value)
        local dir = util.abs(vim.fn.expand(value))

        if fs.is_dir(dir) then
          view.set_root(dir)
        else
          util.error(value .. ' is not a folder')
        end
      end)
    end,
  }

  menu.open(entries, { title = 'Show folder', at = at(ctx) })
end

--- Key hint for an action in menus
---@param name string
---@return string?
local function key(name)
  local keys = M.keys and M.keys[name]
  return keys and keys[1] or nil
end

---@param name string
---@param label string
---@param ctx vimtreex.Ctx
---@param disabled boolean?
---@return vimtreex.MenuItem
local function item(name, label, ctx, disabled)
  return {
    label = label,
    key = key(name),
    disabled = disabled,
    action = function()
      M.actions[name][1](ctx)
    end,
  }
end

--- Context menu entries for a context
---@param ctx vimtreex.Ctx
---@return vimtreex.MenuEntry[]
function M.menu_entries(ctx)
  local node = ctx.node
  local e = {}
  local clip = state.clipboard
  local paste_label = clip and ('Paste ' .. describe(clip.paths)) or 'Paste'

  local function add(...)
    for _, entry in ipairs({ ... }) do
      e[#e + 1] = entry
    end
  end

  if #ctx.paths > 1 then
    add(
      item('cut', 'Cut ' .. #ctx.paths .. ' Items', ctx),
      item('copy', 'Copy ' .. #ctx.paths .. ' Items', ctx),
      '-',
      item('copy_path', 'Copy Paths', ctx),
      item('copy_relative_path', 'Copy Relative Paths', ctx),
      '-',
      item('delete', 'Delete ' .. #ctx.paths .. ' Items…', ctx),
      '-',
      item('clear_selection', 'Clear Selection', ctx)
    )

    return e
  end

  if not node then
    add(
      item('create', 'New File…', ctx),
      item('create_folder', 'New Folder…', ctx),
      item('paste', paste_label, ctx, not clip),
      '-',
      item('filter', 'Filter…', ctx),
      item('refresh', 'Refresh', ctx),
      item('collapse_all', 'Collapse All', ctx),
      '-',
      item('toggle_dotfiles', state.filters.dotfiles and 'Show Dotfiles' or 'Hide Dotfiles', ctx),
      item('toggle_gitignored', state.filters.gitignored and 'Show Git Ignored' or 'Hide Git Ignored', ctx),
      '-',
      item('root_up', 'Show Parent Folder', ctx),
      item('terminal', 'Open in Terminal', ctx),
      item('reveal', util.is_mac and 'Reveal in Finder' or util.is_windows and 'Reveal in Explorer' or 'Open in File Manager', ctx)
    )

    return e
  end

  if node.dir then
    add(item('open', node.open and 'Collapse' or 'Expand', ctx), item('expand_all', 'Expand All', ctx), '-')
  else
    add(
      item('open', 'Open', ctx),
      item('vsplit', 'Open to the Side', ctx),
      item('split', 'Open Below', ctx),
      item('tabnew', 'Open in New Tab', ctx),
      item('system_open', 'Open with System App', ctx),
      '-'
    )
  end

  add(
    item('create', 'New File…', ctx),
    item('create_folder', 'New Folder…', ctx),
    '-',
    item('cut', 'Cut', ctx),
    item('copy', 'Copy', ctx),
    item('paste', paste_label, ctx, not clip),
    item('duplicate', 'Duplicate', ctx),
    '-',
    item('copy_path', 'Copy Path', ctx),
    item('copy_relative_path', 'Copy Relative Path', ctx),
    item('copy_name', 'Copy Name', ctx),
    '-',
    item('rename', 'Rename…', ctx),
    item('delete', 'Delete…', ctx),
    '-'
  )

  if node.dir then
    add(item('set_root', 'Show Only This Folder', ctx))

    if vim.fn.exists(':Files') == 2 then
      add(item('find_files', 'Find Files in Folder', ctx))
    end
  end

  add(
    item('terminal', 'Open in Terminal', ctx),
    item('reveal', util.is_mac and 'Reveal in Finder' or util.is_windows and 'Reveal in Explorer' or 'Open in File Manager', ctx)
  )

  if has_vimdiffx() and git.find_top(node.path) then
    add('-', item('git_diff', 'Open Changes', ctx), item('git_history', 'File History', ctx))
  end

  return e
end

---@param ctx vimtreex.Ctx
function M.open_menu(ctx)
  menu.open(M.menu_entries(ctx), { at = at(ctx) })
end

-- Help

function M.help()
  local rows = {}

  for name, keys in pairs(M.keys) do
    local action = M.actions[name]

    if action then
      rows[#rows + 1] = { table.concat(keys, ' '), action.desc }
    end
  end

  table.sort(rows, function(a, b)
    return a[2] < b[2]
  end)

  local mouse_rows = {
    { 'Click', 'Open file / expand or collapse folder' },
    { 'Double click', 'Open (when mouse.open_on_click is off)' },
    { 'Middle click', 'Open to the side' },
    { 'Ctrl+click', 'Add to / remove from the selection' },
    { 'Shift+click', 'Select a range' },
    { 'Right click', 'Actions menu' },
    { 'Drag', 'Onto a folder: move or copy; onto a window: open there' },
    { 'Winbar', 'Root name: show another folder; buttons: new file, new folder, refresh, collapse, hide' },
  }

  local key_w = 0

  for _, row in ipairs(vim.list_extend(vim.deepcopy(rows), mouse_rows)) do
    key_w = math.max(key_w, vim.api.nvim_strwidth(row[1]))
  end

  local lines, keyed = {}, {}

  local function add(row)
    lines[#lines + 1] = ' ' .. row[1] .. string.rep(' ', key_w - vim.api.nvim_strwidth(row[1])) .. '  ' .. row[2] .. ' '
    keyed[#lines] = #row[1]
  end

  for _, row in ipairs(rows) do
    add(row)
  end

  lines[#lines + 1] = ''
  lines[#lines + 1] = ' Mouse'

  for _, row in ipairs(mouse_rows) do
    add(row)
  end

  local width = 0

  for _, l in ipairs(lines) do
    width = math.max(width, vim.api.nvim_strwidth(l))
  end

  width = math.min(width, vim.o.columns - 4)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = 'wipe'

  local ns = vim.api.nvim_create_namespace('vimtreex.help')

  for i, len in pairs(keyed) do
    vim.hl.range(buf, ns, 'VimtreexMenuKey', { i - 1, 1 }, { i - 1, 1 + len })
  end

  vim.hl.range(buf, ns, 'Title', { #rows + 1, 0 }, { #rows + 1, -1 })

  local height = math.min(#lines, vim.o.lines - 6)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = height,
    style = 'minimal',
    border = 'rounded',
    title = ' vimtreex keys ',
  })

  local function close()
    pcall(vim.api.nvim_win_close, win, true)
  end

  for _, lhs in ipairs({ 'q', '<Esc>', 'g?' }) do
    vim.keymap.set('n', lhs, close, { buffer = buf, nowait = true })
  end

  vim.api.nvim_create_autocmd('WinLeave', { buffer = buf, once = true, callback = close })
end

-- Action table: name -> { fn(ctx), desc, multi = also mapped in visual mode }

---@class vimtreex.Action
---@field [1] fun(ctx: vimtreex.Ctx)
---@field desc string
---@field multi boolean? applies to several items (mapped in visual mode too)

---@type table<string, vimtreex.Action>
M.actions = {
  open = { function(ctx) open(ctx, 'edit') end, desc = 'Open file / toggle folder' },
  preview = { function(ctx) open(ctx, 'preview') end, desc = 'Open file, stay in the tree' },
  vsplit = { function(ctx) open(ctx, 'vsplit') end, desc = 'Open to the side' },
  split = { function(ctx) open(ctx, 'split') end, desc = 'Open below' },
  tabnew = { function(ctx) open(ctx, 'tab') end, desc = 'Open in a new tab' },

  expand = {
    function(ctx)
      local node = ctx.node

      if not node then
        return
      end

      if not node.dir then
        M.open_file(node.path, 'edit')
      elseif not node.open then
        M.toggle_dir(node)
      elseif state.lines[ctx.lnum + 1] and state.lines[ctx.lnum + 1].depth > state.lines[ctx.lnum].depth then
        cursor_to(ctx.lnum + 1)
      end
    end,
    desc = 'Expand folder / go to its first item / open file',
  },

  collapse = {
    function(ctx)
      local node = ctx.node

      if not node then
        return
      end

      if node.dir and node.open then
        M.toggle_dir(node)
        return
      end

      local parent = state.lines[ctx.lnum].top.parent

      if parent and parent.parent then
        cursor_to(view.line_of(parent.path) or ctx.lnum)
      end
    end,
    desc = 'Collapse folder / go to the parent folder',
  },

  close_parent = {
    function(ctx)
      local line = state.lines[ctx.lnum]
      local parent = line and line.top.parent

      if not parent or not parent.parent then
        return
      end

      local lnum = view.line_of(parent.path)
      local target = lnum and state.lines[lnum].node or parent

      target.open = false
      view.render()
      cursor_to(view.line_of(target.path) or 1)
    end,
    desc = 'Collapse the parent folder',
  },

  create = { function(ctx) create(ctx, false) end, desc = 'New file (end with / for a folder)' },
  create_folder = { function(ctx) create(ctx, true) end, desc = 'New folder' },
  rename = { M.rename, desc = 'Rename / move' },
  delete = { function(ctx) M.delete(ctx) end, desc = 'Delete (trash or permanently)', multi = true },
  delete_permanent = { function(ctx) M.delete(ctx, true) end, desc = 'Delete permanently', multi = true },

  cut = { function(ctx) set_clipboard('cut', ctx) end, desc = 'Cut', multi = true },
  copy = { function(ctx) set_clipboard('copy', ctx) end, desc = 'Copy', multi = true },
  paste = { M.paste, desc = 'Paste into the folder' },
  duplicate = {
    function(ctx)
      -- Each copy goes next to its original
      for _, path in ipairs(deletable(ctx)) do
        M.transfer({ path }, util.parent(path), 'copy', { mouse = ctx.mouse })
      end
    end,
    desc = 'Duplicate',
  },

  copy_name = { function(ctx) copy_paths(ctx, util.basename) end, desc = 'Copy name', multi = true },
  copy_relative_path = {
    function(ctx)
      copy_paths(ctx, function(p)
        return native(util.relative(p, state.root.path))
      end)
    end,
    desc = 'Copy path relative to the root',
    multi = true,
  },
  copy_path = { function(ctx) copy_paths(ctx, native) end, desc = 'Copy absolute path', multi = true },

  system_open = { function(ctx) if ctx.node then fs.system_open(ctx.node.path) end end, desc = 'Open with the system app' },
  reveal = { function(ctx) fs.reveal(ctx.node and ctx.node.path or state.root.path) end, desc = 'Show in the system file manager' },
  terminal = {
    function(ctx)
      vim.api.nvim_set_current_win(view.target_win())
      vim.cmd('belowright split')
      vim.cmd('enew')
      vim.fn.jobstart(vim.o.shell, { term = true, cwd = ctx.dir.path })
      vim.cmd.startinsert()
    end,
    desc = 'Terminal in the folder',
  },
  find_files = {
    function(ctx)
      vim.api.nvim_set_current_win(view.target_win())
      vim.cmd('Files ' .. vim.fn.fnameescape(ctx.dir.path))
    end,
    desc = 'Find files in the folder (fzf.vim)',
  },

  toggle_select = { M.toggle_select, desc = 'Select / unselect', multi = true },
  clear_selection = { M.clear_selection, desc = 'Clear the selection, else the filter' },
  filter = { function() filter.prompt() end, desc = 'Filter the tree by name or path' },

  refresh = { function() view.refresh() end, desc = 'Refresh' },
  collapse_all = {
    function()
      local top = view.top()

      tree.collapse(top)
      top.open = true
      view.render()
    end,
    desc = 'Collapse all folders',
  },
  expand_all = {
    function(ctx)
      local node = ctx.node and ctx.node.dir and ctx.node or view.top()

      if not tree.expand(node) then
        util.warn('Stopped expanding after 300 folders')
      end

      view.render()
    end,
    desc = 'Expand all folders below',
  },

  toggle_dotfiles = {
    function()
      state.filters.dotfiles = not state.filters.dotfiles
      view.render()
      filter.update()
    end,
    desc = 'Show / hide dotfiles',
  },
  toggle_gitignored = {
    function()
      state.filters.gitignored = not state.filters.gitignored
      view.render()
      filter.update()
    end,
    desc = 'Show / hide git ignored files',
  },

  root_up = {
    function()
      view.set_root(util.parent(state.root.path))
    end,
    desc = 'Show the parent folder',
  },
  set_root = { function(ctx) view.set_root(ctx.dir.path) end, desc = 'Show only this folder' },
  root_menu = { M.root_menu, desc = 'Pick the folder to show' },

  next_git = {
    function(ctx)
      M.jump_git(ctx, 1)
    end,
    desc = 'Next git change',
  },
  prev_git = {
    function(ctx)
      M.jump_git(ctx, -1)
    end,
    desc = 'Previous git change',
  },

  git_diff = {
    function(ctx)
      if not ctx.node or not has_vimdiffx() then
        return
      end

      require('vimdiffx.views.status').open(nil, 'changes', { path = ctx.node.path })
    end,
    desc = 'Open changes in vimdiffx',
  },
  git_history = {
    function(ctx)
      if not ctx.node or not has_vimdiffx() then
        return
      end

      require('vimdiffx.views.log').history(ctx.node.path)
    end,
    desc = 'File history in vimdiffx',
  },

  hide = { function() view.hide() end, desc = 'Hide the tree' },
  help = { function() M.help() end, desc = 'Show keys' },
  menu = { M.open_menu, desc = 'Actions menu' },
}

M.defaults = {
  open = { '<CR>', 'o' },
  preview = '<Tab>',
  vsplit = '<C-v>',
  split = '<C-x>',
  tabnew = '<C-t>',
  expand = 'l',
  collapse = 'h',
  close_parent = '<BS>',

  create = 'a',
  create_folder = 'A',
  rename = { 'r', '<F2>' },
  delete = { 'd', '<Del>' },
  delete_permanent = 'D',

  cut = 'x',
  copy = { 'c', '<C-c>' },
  paste = 'p',
  duplicate = false,

  copy_name = 'y',
  copy_relative_path = 'Y',
  copy_path = 'gy',

  system_open = 's',
  reveal = false,
  terminal = false,
  find_files = false,

  toggle_select = 'm',
  clear_selection = '<Esc>',
  filter = 'f',

  refresh = 'R',
  collapse_all = 'W',
  expand_all = 'E',
  toggle_dotfiles = 'H',
  toggle_gitignored = 'I',

  root_up = '-',
  set_root = '<C-]>',
  root_menu = false,

  next_git = ']c',
  prev_git = '[c',

  git_diff = 'gd',
  git_history = 'gh',

  hide = 'q',
  help = 'g?',
  menu = '.',
}

---@param ctx vimtreex.Ctx
---@param step integer
function M.jump_git(ctx, step)
  local n = #state.lines

  for i = 1, n do
    local lnum = (ctx.lnum - 1 + step * i) % n + 1
    local node = state.lines[lnum].node
    local code = node.dir and git.dir_status(node.path) or git.status(node.path)

    if code and code ~= 'ignored' then
      cursor_to(lnum)
      return
    end
  end
end

--- Run an action on the tree cursor (winbar buttons, commands)
---@param name string
---@param mouse boolean?
function M.run(name, mouse)
  if not state.root then
    return
  end

  M.actions[name][1](view.ctx(nil, nil, mouse))
end

--- Map the keys in the tree buffer
---@param buf integer
function M.attach(buf)
  M.keys = config.keymaps(M.defaults)

  for name, keys in pairs(M.keys) do
    local action = M.actions[name]

    if action then
      for _, lhs in ipairs(keys) do
        vim.keymap.set('n', lhs, function()
          action[1](view.ctx())
        end, { buffer = buf, nowait = true, desc = action.desc })

        if action.multi then
          vim.keymap.set('x', lhs, function()
            local range = { vim.fn.line('v'), vim.fn.line('.') }
            vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
            action[1](view.ctx(range[2], range))
          end, { buffer = buf, nowait = true, desc = action.desc })
        end
      end
    end
  end
end

return M
