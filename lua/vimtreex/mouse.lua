-- Mouse handling for the tree and its rail.
--
-- Buffer-local mouse mappings only fire once the tree window has focus, so a first click into the tree would just
-- move the cursor. vim.on_key sees every click, drag and move wherever it lands, focused or not.
local config = require('vimtreex.config')
local state = require('vimtreex.state')
local util = require('vimtreex.util')

local M = {}

local names = {}

-- A fast second (third, fourth) click comes with its own drag and release codes
for lhs, name in pairs({
  ['<LeftMouse>'] = 'left',
  ['<2-LeftMouse>'] = 'double',
  ['<3-LeftMouse>'] = 'triple',
  ['<4-LeftMouse>'] = 'triple',
  ['<C-LeftMouse>'] = 'ctrl',
  ['<S-LeftMouse>'] = 'shift',
  ['<LeftDrag>'] = 'drag',
  ['<2-LeftDrag>'] = 'drag',
  ['<3-LeftDrag>'] = 'drag',
  ['<4-LeftDrag>'] = 'drag',
  ['<LeftRelease>'] = 'release',
  ['<2-LeftRelease>'] = 'release',
  ['<3-LeftRelease>'] = 'release',
  ['<4-LeftRelease>'] = 'release',
  ['<RightMouse>'] = 'right',
  ['<MiddleMouse>'] = 'middle',
  ['<MouseMove>'] = 'move',
}) do
  names[vim.keycode(lhs)] = name
end

---@class vimtreex.Press
---@field lnum integer
---@field node vimtreex.Node?
---@field win integer?
---@field rail boolean? pressed on the rail

---@type vimtreex.Press?
local press

---@class vimtreex.Drag
---@field paths string[]
---@field target {dest: string?, win: integer?}?

---@type vimtreex.Drag?
local drag

local function view()
  return require('vimtreex.view')
end

local function actions()
  return require('vimtreex.actions')
end

---@param pos vim.fn.getmousepos.ret
---@return boolean
local function in_text(pos)
  return pos.line > 0 and pos.wincol <= vim.api.nvim_win_get_width(pos.winid)
end

--- Tree line under the mouse; past the last line for empty space (getmousepos() reports the last line there)
---@param pos vim.fn.getmousepos.ret
---@return integer
local function tree_line(pos)
  -- From the same topline getmousepos() used (screenpos() can be stale right after the buffer changed)
  local info = vim.fn.getwininfo(pos.winid)[1]
  local row = pos.winrow - (info and info.winbar or 0)

  if info and row > pos.line - info.topline + 1 then
    return #state.lines + 1
  end

  return pos.line
end

--- Where a drag would land: a folder of the tree, or an editor window
---@param d vimtreex.Drag
---@param pos vim.fn.getmousepos.ret
---@return {dest: string?, win: integer?, lnum: integer?}?
local function drop_target(d, pos)
  if pos.winid == 0 or not vim.api.nvim_win_is_valid(pos.winid) then
    return nil
  end

  local buf = vim.api.nvim_win_get_buf(pos.winid)

  if buf == state.buf then
    if pos.line == 0 then
      return nil
    end

    local node = view().node_at(tree_line(pos))
    local dir = node and (node.dir and node or node.parent) or state.root

    if not dir then
      return nil
    end

    for _, src in ipairs(d.paths) do
      -- Into itself, or where it already is
      if util.under(dir.path, src) or util.same(util.parent(src), dir.path) then
        return nil
      end
    end

    return { dest = dir.path, lnum = view().line_of(dir.path) }
  end

  if view().is_editor_win(pos.winid) and in_text(pos) then
    return { win = pos.winid }
  end

  return nil
end

---@param d vimtreex.Drag
local function finish_drag(d)
  view().drop_target(nil)

  local t = d.target

  if not t then
    return
  end

  if t.dest then
    actions().drop(d.paths, t.dest)
    return
  end

  -- Onto an editor window: open the files there
  for _, path in ipairs(d.paths) do
    if not require('vimtreex.fs').is_dir(path) and vim.api.nvim_win_is_valid(t.win) then
      actions().open_file(path, 'edit', t.win)
    end
  end
end

--- Scroll the tree while dragging at its top or bottom edge
---@param pos vim.fn.getmousepos.ret
local function autoscroll(pos)
  local info = vim.fn.getwininfo(pos.winid)[1]

  if not info then
    return
  end

  local key

  if pos.line <= info.topline and info.topline > 1 then
    key = '\25' -- <C-y>
  elseif pos.line >= info.botline and info.botline < vim.api.nvim_buf_line_count(state.buf) then
    key = '\5' -- <C-e>
  end

  if key then
    vim.api.nvim_win_call(pos.winid, function()
      vim.cmd('normal! ' .. key)
    end)
  end
end

---@param key string
---@return string?
local function on_key(key)
  local name = names[key]

  if not name or not config.options.mouse.enabled then
    return
  end

  local mode = vim.api.nvim_get_mode().mode
  local pos = vim.fn.getmousepos()

  -- The rest of a press that started in the tree or on the rail: never Nvim's own drag (Visual mode, a
  -- resized window) and never a drag for a click that jittered by a cell
  if press and (name == 'drag' or name == 'release') then
    local p = press

    if name == 'drag' then
      if p.rail or not p.node or not config.options.mouse.drag_drop then
        return ''
      end

      if not drag then
        -- A drag starts once the pointer leaves the pressed line
        if pos.winid == p.win and in_text(pos) and tree_line(pos) == p.lnum then
          return ''
        end

        drag = { paths = view().ctx(p.lnum).paths }
      end

      local d = drag
      d.target = drop_target(d, pos)

      vim.schedule(function()
        view().drop_target(d.target and d.target.lnum)

        if pos.winid ~= 0 and vim.api.nvim_win_is_valid(pos.winid) and vim.api.nvim_win_get_buf(pos.winid) == state.buf then
          autoscroll(pos)
        end
      end)

      return ''
    end

    local d = drag
    press, drag = nil, nil

    vim.schedule(function()
      if d then
        finish_drag(d)
      elseif not p.rail then
        actions().click(p.lnum)
      end
    end)

    return ''
  end

  -- Any other key ends a drag
  if drag then
    press, drag = nil, nil
    vim.schedule(function()
      view().drop_target(nil)
    end)
  end

  if name == 'release' or name == 'drag' then
    return
  end

  -- Visual mode: a click in the tree ends it and still counts
  local visual = mode == 'v' or mode == 'V' or mode == '\22'

  if mode ~= 'n' and mode ~= 'i' and not visual then
    return
  end

  local valid = pos.winid ~= 0 and vim.api.nvim_win_is_valid(pos.winid)
  local buf = valid and vim.api.nvim_win_get_buf(pos.winid)

  if name == 'move' then
    if config.options.mouse.hover and state.buf then
      local lnum = buf == state.buf and in_text(pos) and tree_line(pos) or nil

      vim.schedule(function()
        view().hover(lnum)
      end)
    end

    return
  end

  press = nil

  if not valid then
    return
  end

  -- The collapsed rail: any click opens the tree
  if view().is_rail(buf) then
    if pos.line == 0 then
      return -- winbar button
    end

    press = { rail = true, lnum = 0 }

    vim.schedule(function()
      view().open()
    end)

    return ''
  end

  if buf ~= state.buf or not in_text(pos) then
    return
  end

  local lnum = tree_line(pos)
  local node = view().node_at(lnum)

  local function later(fn)
    vim.schedule(function()
      if mode == 'i' then
        vim.cmd.stopinsert()
      elseif visual then
        vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
      end

      if vim.api.nvim_win_is_valid(pos.winid) then
        vim.api.nvim_set_current_win(pos.winid)

        if node then
          pcall(vim.api.nvim_win_set_cursor, pos.winid, { lnum, 0 })
        end
      end

      fn()
    end)
  end

  -- The release decides between a click and a drag. With open_on_click, a fast second click is a click too
  -- (folders toggle back), not a double click.
  if name == 'left' or ((name == 'double' or name == 'triple') and config.options.mouse.open_on_click) then
    press = { lnum = lnum, node = node, win = pos.winid }
    later(function() end)

    return ''
  end

  if name == 'double' or name == 'triple' then
    if name == 'double' then
      later(function()
        actions().double_click(lnum)
      end)
    end

    return '' -- no word selection
  end

  if name == 'ctrl' then
    later(function()
      if node then
        actions().toggle_select(require('vimtreex.view').ctx(lnum))
      end
    end)

    return ''
  end

  if name == 'shift' then
    later(function()
      actions().select_range(lnum)
    end)

    return ''
  end

  if name == 'right' then
    later(function()
      actions().open_menu(view().ctx(node and lnum or #state.lines + 1, nil, true))
    end)

    return ''
  end

  if name == 'middle' then
    later(function()
      actions().middle_click(lnum)
    end)

    return '' -- no paste
  end
end

local ns

function M.setup()
  if not ns then
    ns = vim.on_key(on_key, nil)
  end

  if config.options.mouse.enabled and config.options.mouse.hover then
    vim.o.mousemoveevent = true
  end
end

return M
