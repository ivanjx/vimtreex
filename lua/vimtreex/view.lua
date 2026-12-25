-- The tree buffer and its windows: rendering, the collapsed rail, cursor, hover and drop highlights
local config = require('vimtreex.config')
local diagnostics = require('vimtreex.diagnostics')
local git = require('vimtreex.git')
local icons = require('vimtreex.icons')
local state = require('vimtreex.state')
local tree = require('vimtreex.tree')
local util = require('vimtreex.util')
local watch = require('vimtreex.watch')
local winbar = require('vimtreex.ui.winbar')

local M = {}

local ns = vim.api.nvim_create_namespace('vimtreex')
local ns_hover = vim.api.nvim_create_namespace('vimtreex.hover')
local ns_drop = vim.api.nvim_create_namespace('vimtreex.drop')

M.RAIL_WIDTH = 2

local tree_win_opts = {
  number = false,
  relativenumber = false,
  signcolumn = 'no',
  foldcolumn = '0',
  statuscolumn = '',
  cursorline = true,
  wrap = false,
  list = false,
  spell = false,
  foldenable = false,
  colorcolumn = '',
  winfixwidth = true,
  fillchars = 'eob: ',
  statusline = "%!v:lua.require'vimtreex.view'.statusline()",
}

local rail_win_opts = vim.tbl_extend('force', tree_win_opts, {
  cursorline = false,
  statusline = ' ',
})

local git_hl = {
  modified = 'VimtreexGitModified',
  renamed = 'VimtreexGitRenamed',
  deleted = 'VimtreexGitDeleted',
  added = 'VimtreexGitAdded',
  untracked = 'VimtreexGitUntracked',
  conflict = 'VimtreexGitConflict',
  ignored = 'VimtreexGitIgnored',
}

local diag_hl = {
  [vim.diagnostic.severity.ERROR] = 'VimtreexDiagError',
  [vim.diagnostic.severity.WARN] = 'VimtreexDiagWarn',
  [vim.diagnostic.severity.INFO] = 'VimtreexDiagInfo',
  [vim.diagnostic.severity.HINT] = 'VimtreexDiagHint',
}

---@param name string
---@param filetype string
---@return integer
local function scratch(name, filetype)
  local buf = vim.api.nvim_create_buf(false, true)

  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].undolevels = -1
  vim.bo[buf].filetype = filetype
  pcall(vim.api.nvim_buf_set_name, buf, name)

  return buf
end

--- The tree buffer (created on first use)
---@return integer
function M.buf()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    return state.buf
  end

  state.buf = scratch('vimtreex://explorer', 'vimtreex')
  require('vimtreex.actions').attach(state.buf)

  return state.buf
end

local rail_buf

--- The buffer of the collapsed tree: a thin strip; clicking it opens the tree again
---@return integer
function M.rail_buf()
  if rail_buf and vim.api.nvim_buf_is_valid(rail_buf) then
    return rail_buf
  end

  rail_buf = scratch('vimtreex://rail', 'vimtreexrail')

  local label = {}

  for ch in ('EXPLORER'):gmatch('.') do
    label[#label + 1] = ch
  end

  vim.bo[rail_buf].modifiable = true
  vim.api.nvim_buf_set_lines(rail_buf, 0, -1, false, label)
  vim.bo[rail_buf].modifiable = false

  for i = 1, #label do
    vim.api.nvim_buf_set_extmark(rail_buf, ns, i - 1, 0, { end_col = 1, hl_group = 'VimtreexRail' })
  end

  for _, lhs in ipairs({ '<CR>', 'l', 'o', 'q' }) do
    vim.keymap.set('n', lhs, function()
      M.open()
    end, { buffer = rail_buf, nowait = true, desc = 'Show the tree' })
  end

  return rail_buf
end

---@param buf integer?
---@param tab integer?
---@return integer?
local function find_win(buf, tab)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return nil
  end

  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab or 0)) do
    if vim.api.nvim_win_get_buf(win) == buf and vim.api.nvim_win_get_config(win).relative == '' then
      return win
    end
  end

  return nil
end

local function filter()
  return require('vimtreex.filter')
end

--- Root of what is shown: the matches of the filter, else the whole tree
---@return vimtreex.Node
function M.top()
  return state.filter and state.filter.root or state.root
end

--- Window showing the tree in a tabpage (default: current)
---@param tab integer?
---@return integer?
function M.win(tab)
  return find_win(state.buf, tab)
end

--- Window showing the collapsed rail in a tabpage
---@param tab integer?
---@return integer?
function M.rail_win(tab)
  return find_win(rail_buf, tab)
end

---@param buf integer
---@return boolean
function M.is_rail(buf)
  return buf == rail_buf
end

---@return integer width to give the tree: the remembered one, leaving room for an editor window
function M.width()
  return math.min(state.width or config.options.width, math.max(vim.o.columns - 20, 10))
end

---@param win integer
---@param buf integer
---@param opts table<string, any>
---@param width integer
local function show(win, buf, opts, width)
  -- Width first: in a 2-column window the cursor column would scroll the new buffer sideways
  vim.api.nvim_win_set_width(win, width)

  -- Marks the window as the tree's: other buffers switched into it are moved out (see M.redirect)
  vim.w[win].vimtreex = buf == rail_buf and 'rail' or 'tree'
  vim.api.nvim_win_set_buf(win, buf)

  for name, value in pairs(opts) do
    vim.wo[win][name] = value
  end

  -- Narrowed windows keep their sideways scroll when widened again
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({ leftcol = 0 })
  end)
end

--- Whether files can be opened in a window
---@param win integer
---@return boolean
function M.is_editor_win(win)
  if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_config(win).relative ~= '' then
    return false
  end

  local buf = vim.api.nvim_win_get_buf(win)

  if vim.w[win].vimtreex or buf == state.buf or buf == rail_buf or vim.wo[win].winfixbuf
      or vim.wo[win].previewwindow then
    return false
  end

  return vim.bo[buf].buftype == ''
end

--- A new window beside the tree (or rail) of the current tabpage
---@param buf integer buffer it shows
---@return integer
local function split(buf)
  local side = config.options.side == 'right' and 'left' or 'right'
  local win = vim.api.nvim_open_win(buf, false, { split = side, win = -1 })
  local tree_win = M.win() or M.rail_win()

  if tree_win then
    vim.api.nvim_win_set_width(tree_win, M.win() and M.width() or M.RAIL_WIDTH)
  end

  return win
end

--- The window files open in: the last editor window used in this tabpage, else any, else a new one beside the tree
---@return integer
function M.target_win()
  local tab = vim.api.nvim_get_current_tabpage()
  local last = state.last_win[tab]

  if last and M.is_editor_win(last) and vim.api.nvim_win_get_tabpage(last) == tab then
    return last
  end

  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if M.is_editor_win(win) then
      return win
    end
  end

  return split(vim.api.nvim_create_buf(true, false))
end

--- A tree left alone in the current tabpage after :bdelete closed the last editor window (bufferline's
--- close button): show the most recently used listed buffer beside it
function M.restore_editor()
  if not (M.win() or M.rail_win()) then
    return
  end

  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if M.is_editor_win(win) then
      return
    end
  end

  local best

  for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
    if vim.bo[info.bufnr].buftype == '' and (not best or info.lastused > best.lastused) then
      best = info
    end
  end

  if best then
    vim.api.nvim_set_current_win(split(best.bufnr))
  end
end

--- Move the focus out of a tree or rail window before it goes away
---@param win integer
local function leave(win)
  if vim.api.nvim_get_current_win() ~= win then
    return
  end

  vim.api.nvim_set_current_win(M.target_win())
end

--- Change the tree root, keeping the state of folders the old and new trees share
---@param path string
function M.set_root(path)
  path = util.abs(path)

  state.filters = state.filters or vim.deepcopy(config.options.filters)

  local old = state.root

  if old and util.same(old.path, path) then
    return
  end

  filter().reset()

  local node = old and util.under(path, old.path) and tree.find(old, path, { load = true }) or nil

  if not node or not node.dir then
    node = tree.new(path)

    if old and util.under(old.path, path) then
      tree.graft(node, old)
    end
  end

  node.parent = nil
  node.open = true
  state.root = node
  state.selection = {}
  state.anchor = nil

  local top = git.find_top(path)

  if top then
    git.add(top)
  end

  if not node.children then
    tree.load(node)
  end

  M.render()
end

---@return vimtreex.Line[]
local function build()
  local lines = {}
  local group = config.options.group_empty

  local function add(node, depth)
    for _, child in ipairs(tree.visible(node)) do
      local last, label = child, child.name

      -- a/b/c: follow folders whose only visible child is a folder
      if group and child.dir and not child.link then
        while true do
          local kids = tree.visible(last)

          if #kids ~= 1 or not kids[1].dir or kids[1].link then
            break
          end

          last = kids[1]
          label = label .. '/' .. last.name
        end
      end

      lines[#lines + 1] = { node = last, top = child, depth = depth, label = label, name_col = 0 }

      if last.dir and last.open then
        add(last, depth + 1)
      end
    end
  end

  add(M.top(), 0)
  return lines
end

---@class vimtreex.LineMarks
---@field hls {[1]: integer, [2]: integer, [3]: string, [4]: integer?}[] start col, end col, group, priority
---@field right {[1]: string, [2]: string?}[]?
---@field line_hl string?

---@param line vimtreex.Line
---@param ctx {g: table, icons: boolean, arrow_w: integer, cut: table<string, boolean>, unsaved: table<string, boolean>, words: string[], ignore_case: boolean}
---@return string
---@return vimtreex.LineMarks
local function format(line, ctx)
  local g = ctx.g
  local node = line.node
  local key = util.key(node.path)
  local parts, hls = {}, {}
  local col = 0

  local function add(s, hl, priority)
    if s == '' then
      return
    end

    -- Unix file names may hold line breaks; buffer lines may not
    if s:find('\n', 1, true) then
      s = s:gsub('\n', '?')
    end

    parts[#parts + 1] = s

    if hl then
      hls[#hls + 1] = { col, col + #s, hl, priority or 100 }
    end

    col = col + #s
  end

  if config.options.indent_markers then
    for _ = 1, line.depth do
      add(g.indent .. ' ', 'VimtreexIndent')
    end
  else
    add(string.rep('  ', line.depth))
  end

  local indent_end = col

  if node.dir then
    add((node.open and g.arrow_open or g.arrow_closed) .. ' ', 'VimtreexArrow')
  else
    add(string.rep(' ', ctx.arrow_w + 1))
  end

  local glyph, glyph_hl

  if node.dir then
    local empty = node.children and #node.children == 0

    if node.link then
      glyph = g.folder_link
    elseif empty then
      glyph = node.open and g.folder_empty_open or g.folder_empty
    else
      glyph = node.open and g.folder_open or g.folder
    end

    glyph_hl = 'VimtreexFolderIcon'
  elseif ctx.icons then
    glyph, glyph_hl = icons.file(node.name)
  else
    glyph, glyph_hl = g.file, 'VimtreexFile'
  end

  if glyph and glyph ~= '' then
    add(glyph .. ' ', glyph_hl)
  end

  local code = node.dir and git.dir_status(node.path) or git.status(node.path)
  local diag = diagnostics.get(node.path)
  local name_hl = (diag and diag_hl[diag.severity])
    or (code and git_hl[code])
    or (node.dir and 'VimtreexFolder' or 'VimtreexFile')

  line.name_col = col
  add(line.label, name_hl)

  local name_end = col

  -- What the filter found in the name
  for _, word in ipairs(ctx.words) do
    local label = ctx.ignore_case and line.label:lower() or line.label
    local first, last = label:find(word:match('[^/]*$'), 1, true)

    if first and last >= first then
      hls[#hls + 1] = { line.name_col + first - 1, line.name_col + last, 'VimtreexMatch', 130 }
    end
  end

  if node.link then
    add(g.symlink_arrow .. node.link, 'VimtreexSymlink')
  end

  if state.current and util.key(state.current) == key then
    hls[#hls + 1] = { line.name_col, name_end, 'VimtreexCurrent', 110 }
  end

  if ctx.cut[key] then
    hls[#hls + 1] = { indent_end, col, 'VimtreexCut', 120 }
  end

  local right = {}

  if diag and diag.count > 0 then
    right[#right + 1] = { tostring(diag.count), diag_hl[diag.severity] }
    right[#right + 1] = { ' ' }
  end

  if ctx.unsaved[key] and ctx.g.unsaved ~= '' then
    right[#right + 1] = { ctx.g.unsaved, 'VimtreexUnsaved' }
    right[#right + 1] = { ' ' }
  end

  if code and code ~= 'ignored' then
    local mark = node.dir and (code == 'untracked' and g.git.untracked or g.folder_changed) or g.git[code]

    if mark and mark ~= '' then
      right[#right + 1] = { mark, git_hl[code] }
      right[#right + 1] = { ' ' }
    end
  end

  return table.concat(parts), {
    hls = hls,
    right = #right > 0 and right or nil,
    line_hl = state.selection[key] and 'VimtreexSelected' or nil,
  }
end

local hover_lnum, drop_lnum

--- Redraw the tree; cursors stay on their nodes
function M.render()
  local buf = state.buf

  if not state.root or not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local keep = {}

  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local lnum = vim.api.nvim_win_get_cursor(win)[1]
    local line = state.lines[lnum]
    keep[win] = { path = line and line.node.path, lnum = lnum }
  end

  local g = icons.glyphs()
  local ctx = {
    g = g,
    icons = icons.enabled(),
    arrow_w = math.max(vim.api.nvim_strwidth(g.arrow_open), vim.api.nvim_strwidth(g.arrow_closed)),
    cut = {},
    unsaved = {},
    words = {},
    ignore_case = false,
  }

  if state.filter then
    ctx.words, ctx.ignore_case = filter().words(state.filter.text)
  end

  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].modified then
      local path = util.buf_path(b)

      if path then
        ctx.unsaved[util.key(path)] = true
      end
    end
  end

  if state.clipboard and state.clipboard.mode == 'cut' then
    for _, p in ipairs(state.clipboard.paths) do
      ctx.cut[util.key(p)] = true
    end
  end

  local lines = build()
  local text, marks = {}, {}

  for i, line in ipairs(lines) do
    text[i], marks[i] = format(line, ctx)
  end

  -- A line of its own below the items (or instead of them)
  local note

  if state.filter then
    note = state.filter.loading and 'Searching…' or #lines == 0 and '(no matches)' or state.filter.more and '… more matches' or nil
  elseif #lines == 0 then
    note = state.root.error or '(empty folder)'
  end

  if note then
    text[#lines + 1] = '  ' .. note
  end

  state.lines = lines

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
  vim.bo[buf].modifiable = false

  for _, n in ipairs({ ns, ns_hover, ns_drop }) do
    vim.api.nvim_buf_clear_namespace(buf, n, 0, -1)
  end

  hover_lnum, drop_lnum = nil, nil

  if note then
    vim.api.nvim_buf_set_extmark(buf, ns, #lines, 0, { end_col = #text[#lines + 1], hl_group = 'VimtreexEmpty' })
  end

  for i, m in ipairs(marks) do
    for _, h in ipairs(m.hls) do
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, h[1], { end_col = h[2], hl_group = h[3], priority = h[4] })
    end

    if m.right or m.line_hl then
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
        virt_text = m.right,
        virt_text_pos = m.right and 'right_align' or nil,
        line_hl_group = m.line_hl,
        priority = 50,
      })
    end
  end

  for win, k in pairs(keep) do
    local lnum = k.path and M.line_of(k.path) or math.min(k.lnum, #text)
    local line = state.lines[lnum]
    pcall(vim.api.nvim_win_set_cursor, win, { lnum, line and line.name_col or 0 })
  end

  M.update_winbars()

  local open_dirs = {}

  local function add_open(n)
    if n.open then
      open_dirs[#open_dirs + 1] = n.path
    end
  end

  tree.each_loaded(state.root, add_open)

  if state.filter then
    tree.each_loaded(state.filter.root, add_open)
  end

  -- The folders of a grouped a/b/c line are shown too: a new item in one of them splits the line
  for _, line in ipairs(lines) do
    local n = line.node

    while n ~= line.top do
      n = n.parent
      open_dirs[#open_dirs + 1] = n.path
    end
  end

  watch.sync(state.root.path, open_dirs)
end

--- Line showing a path (a grouped a/b/c line shows each of its folders)
---@param path string
---@return integer?
function M.line_of(path)
  local key = util.key(path)

  for i, line in ipairs(state.lines) do
    if util.key(line.node.path) == key then
      return i
    end

    if line.top ~= line.node and util.under(path, line.top.path) and util.under(line.node.path, path) then
      return i
    end
  end

  return nil
end

--- Put the tree cursor on the first file shown
function M.select_first_file()
  local win = M.win()

  for lnum, line in ipairs(win and state.lines or {}) do
    if not line.node.dir then
      vim.api.nvim_win_set_cursor(win, { lnum, line.name_col })
      return
    end
  end
end

---@param lnum integer
---@return vimtreex.Node?
function M.node_at(lnum)
  local line = state.lines[lnum]
  return line and line.node
end

---@class vimtreex.Ctx
---@field node vimtreex.Node? node under the cursor or pointer (nil: empty space)
---@field lnum integer
---@field paths string[] what the action applies to: the visual range, else the selection when node is in it, else node
---@field dir vimtreex.Node folder new items go in: node if it is a folder, else node's folder, else the root
---@field mouse boolean? opened by a mouse click
---@field visual boolean paths come from a visual range

--- Context for an action at a line (default: the tree cursor)
---@param lnum integer?
---@param range integer[]? visual range
---@param mouse boolean?
---@return vimtreex.Ctx
function M.ctx(lnum, range, mouse)
  if not lnum then
    local win = M.win()
    lnum = win and vim.api.nvim_win_get_cursor(win)[1] or 1
  end

  local node = M.node_at(lnum)
  local paths = {}

  if range then
    for i = math.min(range[1], range[2]), math.max(range[1], range[2]) do
      local n = M.node_at(i)

      if n then
        paths[#paths + 1] = n.path
      end
    end
  elseif node and state.selection[util.key(node.path)] then
    local seen = {}

    for _, line in ipairs(state.lines) do
      local key = util.key(line.node.path)

      if state.selection[key] then
        paths[#paths + 1] = line.node.path
        seen[key] = true
      end
    end

    for key, path in pairs(state.selection) do
      if not seen[key] then
        paths[#paths + 1] = path
      end
    end
  elseif node then
    paths = { node.path }
  end

  local dir = state.root

  if node then
    dir = node.dir and node or node.parent or state.root
  end

  return { node = node, lnum = lnum, paths = paths, dir = dir, mouse = mouse, visual = range ~= nil }
end

--- Highlight the line under the pointer (nil clears)
---@param lnum integer?
function M.hover(lnum)
  local buf = state.buf

  if lnum == hover_lnum or not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  hover_lnum = lnum
  vim.api.nvim_buf_clear_namespace(buf, ns_hover, 0, -1)

  if lnum and state.lines[lnum] then
    vim.api.nvim_buf_set_extmark(buf, ns_hover, lnum - 1, 0, { line_hl_group = 'VimtreexHover', priority = 10 })
  end
end

--- Highlight the folder a drag would drop into (nil clears)
---@param lnum integer?
function M.drop_target(lnum)
  local buf = state.buf

  if lnum == drop_lnum or not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  drop_lnum = lnum
  vim.api.nvim_buf_clear_namespace(buf, ns_drop, 0, -1)

  if lnum and state.lines[lnum] then
    vim.api.nvim_buf_set_extmark(buf, ns_drop, lnum - 1, 0, { line_hl_group = 'VimtreexDropTarget', priority = 300 })
  end
end

--- Winbar of the tree: root folder (click: pick a parent as root) and buttons
---@return string
function M.winbar()
  winbar.clear('tree')

  local g = icons.glyphs()
  local actions = require('vimtreex.actions')
  local b = g.buttons

  local function button(label, action)
    return winbar.button('tree', ' ' .. label .. ' ', function()
      actions.run(action)
    end)
  end

  local root = state.root and state.root.name or ''
  local title

  if state.filter then
    title = winbar.button('tree', ' /' .. state.filter.text .. ' × ', function()
      filter().clear()
    end, 'VimtreexFilter')
  else
    title = winbar.button('tree', ' ' .. root .. ' ', function()
      actions.run('root_menu', true)
    end, 'VimtreexRoot')
  end

  return table.concat({
    title,
    '%<%=',
    button(b.new_file, 'create'),
    button(b.new_folder, 'create_folder'),
    button(b.refresh, 'refresh'),
    button(b.collapse, 'collapse_all'),
    button(b.hide, 'hide'),
  })
end

function M.update_winbars()
  local bar = M.winbar()

  for _, win in ipairs(vim.fn.win_findbuf(state.buf)) do
    vim.wo[win].winbar = bar
  end
end

---@return string
local function rail_winbar()
  winbar.clear('rail')

  return winbar.button('rail', ' ' .. icons.glyphs().buttons.show, function()
    M.open()
  end, 'VimtreexRailButton')
end

---@return string
function M.statusline()
  local parts = {}
  local count = vim.tbl_count(state.selection)

  if count > 0 then
    parts[#parts + 1] = count .. ' selected'
  end

  local clip = state.clipboard

  if clip then
    parts[#parts + 1] = ('%d to %s'):format(#clip.paths, clip.mode == 'cut' and 'move' or 'copy')
  end

  local root = state.root and vim.fn.fnamemodify(state.root.path, ':~') or ''

  return ' ' .. winbar.escape(root) .. '%<%=' .. table.concat(parts, ' · ') .. ' '
end

--- Show the tree in the current tabpage (expanding the rail if collapsed)
---@param opts {focus: boolean?, path: string?}?
---@return integer win
function M.open(opts)
  opts = opts or {}

  if opts.path or not state.root then
    M.set_root(opts.path or vim.fn.getcwd())
  end

  local win = M.win()

  if not win then
    win = M.rail_win()

    if not win then
      local side = config.options.side == 'right' and 'right' or 'left'
      win = vim.api.nvim_open_win(M.buf(), false, { split = side, win = -1 })
    end

    show(win, M.buf(), tree_win_opts, M.width())
    M.render()
  end

  if opts.focus ~= false then
    vim.api.nvim_set_current_win(win)
  end

  return win
end

--- Collapse the tree to the rail (or close it when the rail is off)
function M.hide()
  local win = M.win()

  if not win then
    return
  end

  if not config.options.rail then
    M.close()
    return
  end

  leave(win)
  show(win, M.rail_buf(), rail_win_opts, M.RAIL_WIDTH)
  vim.wo[win].winbar = rail_winbar()
end

--- Close the tree (and the rail) in the current tabpage
function M.close()
  for _, win in pairs({ tree = M.win(), rail = M.rail_win() }) do
    leave(win)
    pcall(vim.api.nvim_win_close, win, true)
  end
end

--- A buffer was switched into the tree (or rail) window (:buffer, :bnext, a bufferline click):
--- put the tree back and show the buffer in the editor instead
---@param win integer
---@param buf integer
function M.redirect(win, buf)
  if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf
      or vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage() then
    return
  end

  if vim.w[win].vimtreex == 'rail' then
    show(win, M.rail_buf(), rail_win_opts, M.RAIL_WIDTH)
    vim.wo[win].winbar = rail_winbar()
  else
    show(win, M.buf(), tree_win_opts, M.width())
    M.render()
  end

  local target = M.target_win()

  vim.api.nvim_win_set_buf(target, buf)
  vim.api.nvim_set_current_win(target)
end

--- Show / hide the tree (hiding leaves the rail when it is on)
function M.toggle()
  if M.win() then
    M.hide()
  else
    M.open()
  end
end

--- Reload folders (only those already loaded) and redraw
---@param dirs string[]
function M.reload(dirs)
  if not state.root then
    return
  end

  for _, dir in ipairs(dirs) do
    local node = tree.find(state.root, dir)

    if node and node.dir and node.children then
      tree.load(node)
    end
  end

  M.render()
  filter().update()
end

--- Reload every loaded folder, git status and diagnostics
function M.refresh()
  if not state.root then
    return
  end

  tree.each_loaded(state.root, tree.load)
  git.refresh_all()
  diagnostics.update()
  M.render()
  filter().update()
end

--- Expand the folders down to a path and put the tree cursor on it
---@param path string
---@param opts {unfilter: boolean?}? unfilter: end the filter, which may not match the path
---@return boolean found
function M.reveal(path, opts)
  if not state.root or not util.under(path, state.root.path) then
    return false
  end

  if opts and opts.unfilter then
    filter().reset()
  end

  if not tree.find(state.root, path, { load = true, open = true }) then
    return false
  end

  M.render()

  local lnum = M.line_of(path)
  local win = M.win()

  if lnum and win then
    vim.api.nvim_win_set_cursor(win, { lnum, state.lines[lnum].name_col })
  end

  return lnum ~= nil
end

return M
