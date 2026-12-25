local config = require('vimtreex.config')
local state = require('vimtreex.state')
local util = require('vimtreex.util')

local M = {}

local function view()
  return require('vimtreex.view')
end

--- Configure vimtreex (optional: defaults apply without it)
---@param opts table?
function M.setup(opts)
  config.setup(opts)
  require('vimtreex.icons').reset()
  state.filters = vim.deepcopy(config.options.filters)

  -- Remap the keys of an existing tree
  local buf = state.buf

  if buf and vim.api.nvim_buf_is_valid(buf) then
    for _, mode in ipairs({ 'n', 'x' }) do
      for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
        pcall(vim.keymap.del, mode, map.lhs, { buffer = buf })
      end
    end

    require('vimtreex.actions').attach(buf)
  end

  M._init()
  view().render()
end

local initialized = false

function M._init()
  require('vimtreex.hl').setup()
  require('vimtreex.commands').setup()
  require('vimtreex.mouse').setup()

  if initialized then
    return
  end

  initialized = true

  local git = require('vimtreex.git')
  local watch = require('vimtreex.watch')
  local group = vim.api.nvim_create_augroup('vimtreex', { clear = true })

  local function tree_shown()
    return state.buf ~= nil and #vim.fn.win_findbuf(state.buf) > 0
  end

  git.on_change(function()
    view().render()
  end)

  watch.on_change(function(dirs, paths)
    if #dirs > 0 then
      view().reload(dirs)
    end

    for _, p in ipairs(paths) do
      git.refresh_path(p)
    end
  end)

  vim.api.nvim_create_autocmd('WinLeave', {
    group = group,
    callback = function()
      local win = vim.api.nvim_get_current_win()

      if view().is_editor_win(win) then
        state.last_win[vim.api.nvim_get_current_tabpage()] = win
      end
    end,
  })

  vim.api.nvim_create_autocmd('BufEnter', {
    group = group,
    callback = function(ev)
      local name = vim.api.nvim_buf_get_name(ev.buf)

      -- `nvim dir`, `:edit dir`: show the folder in the tree instead
      if config.options.hijack_directories and name ~= '' and vim.bo[ev.buf].buftype == ''
          and vim.fn.isdirectory(name) == 1 then
        vim.schedule(function()
          if not vim.api.nvim_buf_is_valid(ev.buf) then
            return
          end

          for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
            vim.api.nvim_win_call(win, function()
              vim.cmd('enew')
            end)
          end

          pcall(vim.api.nvim_buf_delete, ev.buf, { force = true })
          view().open({ path = name })
        end)

        return
      end

      local path = util.buf_path(ev.buf)

      if not path or (state.current and util.same(state.current, path)) then
        return
      end

      state.current = path

      vim.schedule(function()
        if not tree_shown() or state.current ~= path then
          return
        end

        if config.options.follow and view().win() and view().reveal(path) then
          return
        end

        view().render()
      end)
    end,
  })

  vim.api.nvim_create_autocmd('BufWritePost', {
    group = group,
    callback = function(ev)
      local path = util.buf_path(ev.buf)

      if path and state.root then
        git.refresh_path(path)

        -- A new file: show it (the watcher does too, when on)
        if not config.options.watch then
          view().reload({ util.parent(path) })
        end
      end
    end,
  })

  -- Unsaved markers. BufModifiedSet only tells about the current buffer: `:wall` and `:bdelete!` change others too.
  local unsaved_changed = util.debounce(50, function()
    if tree_shown() then
      view().render()
    end
  end)

  vim.api.nvim_create_autocmd({ 'BufModifiedSet', 'BufWritePost', 'BufUnload' }, {
    group = group,
    callback = function(ev)
      if util.buf_path(ev.buf) and (ev.event ~= 'BufUnload' or vim.bo[ev.buf].modified) then
        unsaved_changed()
      end
    end,
  })

  vim.api.nvim_create_autocmd({ 'FocusGained', 'ShellCmdPost' }, {
    group = group,
    callback = function()
      if tree_shown() then
        view().refresh()
      end
    end,
  })

  local diagnostics_changed = util.debounce(200, function()
    require('vimtreex.diagnostics').update()

    if tree_shown() then
      view().render()
    end
  end)

  vim.api.nvim_create_autocmd('DiagnosticChanged', {
    group = group,
    callback = function()
      diagnostics_changed()
    end,
  })

  vim.api.nvim_create_autocmd('DirChanged', {
    group = group,
    callback = function()
      if config.options.sync_cwd and state.root and vim.v.event.scope ~= 'window' then
        view().set_root(vim.v.event.cwd)
      end
    end,
  })

  vim.api.nvim_create_autocmd('ColorScheme', {
    group = group,
    callback = function()
      require('vimtreex.hl').setup()
      require('vimtreex.icons').reset_colors()
      view().render()
    end,
  })

  -- Remember the width the user drags the tree to. Not the width it gets as the last window in the tabpage
  -- (the whole screen): opening a file next to it would keep almost all of it.
  vim.api.nvim_create_autocmd('WinResized', {
    group = group,
    callback = function()
      for _, win in ipairs(vim.v.event.windows or {}) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == state.buf then
          local width = vim.api.nvim_win_get_width(win)

          if width < vim.o.columns then
            state.width = width
          end
        end
      end
    end,
  })

  -- :q in the last editor window: close the tree (or rail) too, so the tab (or Nvim) closes
  vim.api.nvim_create_autocmd('QuitPre', {
    group = group,
    callback = function()
      local cur = vim.api.nvim_get_current_win()

      if not view().is_editor_win(cur) then
        return
      end

      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local buf = vim.api.nvim_win_get_buf(win)

        if win ~= cur and vim.api.nvim_win_get_config(win).relative == '' and buf ~= state.buf and not view().is_rail(buf) then
          return
        end
      end

      view().close()
    end,
  })

  -- Another buffer switched into the tree (or rail) window: move it to the editor
  vim.api.nvim_create_autocmd('BufWinEnter', {
    group = group,
    callback = function(ev)
      local win = vim.api.nvim_get_current_win()

      if vim.w[win].vimtreex and ev.buf ~= state.buf and not view().is_rail(ev.buf) then
        vim.schedule(function()
          view().redirect(win, ev.buf)
        end)
      end
    end,
  })

  -- :bdelete closing the last editor window (bufferline's close button) while other buffers are
  -- listed: show one of them beside the tree rather than leaving the tree alone
  local closed, deleted = false, false

  vim.api.nvim_create_autocmd('WinClosed', {
    group = group,
    callback = function(ev)
      if closed or not view().is_editor_win(tonumber(ev.match)) then
        return
      end

      closed = true

      vim.schedule(function()
        if deleted then
          view().restore_editor()
        end

        closed, deleted = false, false
      end)
    end,
  })

  vim.api.nvim_create_autocmd('BufDelete', {
    group = group,
    callback = function()
      deleted = deleted or closed
    end,
  })
end

-- API

--- Show / hide the tree (hiding leaves the rail when config.rail is on)
function M.toggle()
  view().toggle()
end

---@param opts {focus: boolean?, path: string?}?
function M.open(opts)
  view().open(opts)
end

--- Collapse to the rail (or close when the rail is off)
function M.hide()
  view().hide()
end

--- Close the tree and the rail
function M.close()
  view().close()
end

--- Show the tree with a file selected (default: the current buffer's file)
---@param path string?
function M.find(path)
  path = path and util.abs(path) or util.buf_path(0)

  if not path then
    view().open()
    return
  end

  if not state.root or not util.under(path, state.root.path) then
    local cwd = util.normalize(vim.fn.getcwd())
    local root = util.under(path, cwd) and cwd or require('vimtreex.git').find_top(path) or util.parent(path)

    view().set_root(root)
  end

  view().open()
  view().reveal(path)
end

function M.refresh()
  view().refresh()
end

--- Show only the files whose path has every word of a text
---@param text string? nil asks for it, '' shows everything
function M.filter(text)
  if text == nil then
    require('vimtreex.filter').prompt()
    return
  end

  view().open()
  require('vimtreex.filter').set(text)
end

--- Show a folder in the tree
---@param path string
function M.set_root(path)
  view().set_root(path)
end

--- A statusline / tabline / winbar segment that toggles the tree when clicked, for your own bars
---@param label string? default: the hide or show glyph
---@return string
function M.button(label)
  local glyphs = require('vimtreex.icons').glyphs()

  label = label or (view().win() and glyphs.buttons.hide or glyphs.buttons.show)

  return '%@v:lua.VimtreexToggle@' .. label:gsub('%%', '%%%%') .. '%X'
end

---@diagnostic disable-next-line: duplicate-set-field
_G.VimtreexToggle = function()
  vim.schedule(M.toggle)
end

return M
