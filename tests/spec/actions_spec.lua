local h = require('helpers')

local function open(t)
  require('vimtreex').open({ path = t.dir })
end

--- Answer the floating input (it starts in insert mode)
local function answer(text)
  h.feed('<End><C-u>' .. text .. '<CR>')
  vim.wait(50)
end

describe('actions', function()
  it('creates files and nested folders, and opens new files', function()
    local t = h.dir({ ['src/keep.txt'] = 'x' })
    open(t)

    h.select('src')
    h.action('create')
    answer('lib/util.lua')

    h.truthy(t.exists('src/lib/util.lua'), 'file created')
    h.eq(t.path('src/lib/util.lua'), require('vimtreex.util').buf_path(0))

    require('vimtreex.view').open()
    h.select('src')
    h.action('create_folder')
    answer('assets')

    h.truthy(vim.fn.isdirectory(t.path('src/assets')) == 1, 'folder created')

    -- A trailing slash makes a folder too
    h.select_path(t.path('src'))
    h.action('create')
    answer('docs/')
    h.truthy(vim.fn.isdirectory(t.path('src/docs')) == 1, 'folder from trailing slash')
  end)

  it('renames a file and the buffer showing it', function()
    local t = h.dir({ ['old.txt'] = 'hello\n' })
    open(t)

    vim.cmd('wincmd l')
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('old.txt')))
    local buf = vim.api.nvim_get_current_buf()

    require('vimtreex.view').open()
    h.select('old.txt')
    h.action('rename')
    answer('new.md')

    h.truthy(t.exists('new.md') and not t.exists('old.txt'), 'renamed on disk')
    h.eq(t.path('new.md'), require('vimtreex.util').buf_path(buf))
    h.eq('markdown', vim.bo[buf].filetype)

    -- :w works without "file exists"
    vim.api.nvim_buf_call(buf, function()
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'edited' })
      vim.cmd('write')
    end)

    h.eq('edited\n', t.read('new.md'))
  end)

  it('copies and pastes, naming duplicates "copy"', function()
    local t = h.dir({ ['a.txt'] = 'a', ['dest/'] = true })
    open(t)

    h.select('a.txt')
    h.action('copy')
    h.select('dest')
    h.action('paste')
    h.truthy(t.exists('dest/a.txt'), 'pasted into dest')

    h.select_path(t.path('a.txt'))
    h.action('paste')
    h.truthy(t.exists('a copy.txt'), 'pasted next to itself')

    h.action('paste')
    h.truthy(t.exists('a copy 2.txt'), 'second copy')
    h.truthy(t.exists('a.txt'), 'original kept')
  end)

  it('cuts and pastes, moving open buffers along', function()
    local t = h.dir({ ['dir/a.txt'] = 'a', ['dest/'] = true })
    open(t)

    vim.cmd('wincmd l')
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('dir/a.txt')))
    local buf = vim.api.nvim_get_current_buf()

    require('vimtreex.view').open()
    h.select('dir')
    h.action('cut')
    h.select('dest')
    h.action('paste')

    h.truthy(t.exists('dest/dir/a.txt') and not t.exists('dir'), 'moved')
    h.eq(t.path('dest/dir/a.txt'), require('vimtreex.util').buf_path(buf))
    h.eq(nil, require('vimtreex.state').clipboard)
  end)

  it('asks about name clashes: keep both', function()
    local t = h.dir({ ['src/a.txt'] = 'new', ['dest/a.txt'] = 'old' })
    open(t)

    h.select('src')
    h.action('open')
    h.select('a.txt')
    h.action('cut')
    h.select('dest')
    h.action('paste')

    -- Menu: Replace / Keep Both / Skip
    h.feed('j<CR>')
    vim.wait(50)

    h.eq('old', t.read('dest/a.txt'))
    h.eq('new', t.read('dest/a copy.txt'))
  end)

  it('asks about name clashes: replace', function()
    local t = h.dir({ ['src/a.txt'] = 'new', ['dest/a.txt'] = 'old' })
    open(t)

    h.select('src')
    h.action('open')
    h.select('a.txt')
    h.action('copy')
    h.select('dest')
    h.action('paste')
    h.feed('<CR>')
    vim.wait(50)

    h.eq('new', t.read('dest/a.txt'))
  end)

  it('keeps both of two pasted items sharing a name', function()
    local t = h.dir({ ['a/x.txt'] = 'from a', ['b/x.txt'] = 'from b', ['dest/'] = true })
    open(t)

    require('vimtreex.actions').transfer({ t.path('a/x.txt'), t.path('b/x.txt') }, t.path('dest'), 'cut')

    h.eq('from a', t.read('dest/x.txt'))
    h.eq('from b', t.read('dest/x copy.txt'))
  end)

  for _, case in ipairs({ { 'replace', '<CR>', 'from a', 'from b' }, { 'keep both', 'j<CR>', 'old', 'from a' } }) do
    it('keeps every pasted item when they share a name that is taken: ' .. case[1], function()
      local t = h.dir({ ['a/x.txt'] = 'from a', ['b/x.txt'] = 'from b', ['dest/x.txt'] = 'old' })
      open(t)

      require('vimtreex.actions').transfer({ t.path('a/x.txt'), t.path('b/x.txt') }, t.path('dest'), 'cut')
      h.feed(case[2])
      vim.wait(50)

      h.eq(case[3], t.read('dest/x.txt'))
      h.eq(case[4], t.read('dest/x copy.txt'))
      h.eq(case[1] == 'replace' and 2 or 3, #vim.fn.readdir(t.path('dest')))
    end)
  end

  it('restores the replaced file when the move fails', function()
    local t = h.dir({ ['src/x.txt'] = 'new', ['dest/x.txt'] = 'old' })
    open(t)

    local fs = require('vimtreex.fs')
    local rename, notify = fs.rename, vim.notify
    local messages = {}

    vim.notify = function(msg) messages[#messages + 1] = msg end
    fs.rename = function(src, dst)
      if src == t.path('src/x.txt') then
        return false, 'EBUSY'
      end

      return rename(src, dst)
    end

    require('vimtreex.actions').transfer({ t.path('src/x.txt') }, t.path('dest'), 'cut')
    h.feed('<CR>')
    vim.wait(50)
    fs.rename, vim.notify = rename, notify

    h.eq(1, #messages)
    h.eq('new', t.read('src/x.txt'))
    h.eq('old', t.read('dest/x.txt'))
    h.eq({ 'x.txt' }, vim.fn.readdir(t.path('dest')))
  end)

  it('acts once on a folder selected together with its contents', function()
    local t = h.dir({ ['dir/a.txt'] = 'a', ['dir/b.txt'] = 'b', ['dest/'] = true })
    open(t)

    h.select('dir')
    h.action('open')

    local actions, view = require('vimtreex.actions'), require('vimtreex.view')
    actions.actions.cut[1](view.ctx(2, { 2, 4 }))
    h.eq({ t.path('dir') }, require('vimtreex.state').clipboard.paths)
  end)

  it('duplicates each selected item next to its original', function()
    local t = h.dir({ ['a/x.txt'] = 'x', ['b/y.txt'] = 'y' })
    open(t)

    require('vimtreex.actions').actions.duplicate[1]({ paths = { t.path('a/x.txt'), t.path('b/y.txt') } })
    h.truthy(t.exists('a/x copy.txt') and t.exists('b/y copy.txt'), 'copied in place')
  end)

  it('opens names with wildcard characters literally', function()
    local t = h.dir({ ['[id].txt'] = 'x', ['i.txt'] = 'x', ['a#b %.txt'] = 'x' })
    open(t)

    for _, how in ipairs({ 'edit', 'vsplit', 'split', 'tab' }) do
      for _, name in ipairs({ '[id].txt', 'a#b %.txt' }) do
        require('vimtreex.actions').open_file(t.path(name), how)
        h.eq(t.path(name), require('vimtreex.util').buf_path(0), how)
      end
    end
  end)

  it('resolves ".." in typed paths', function()
    local t = h.dir({ ['src/a.txt'] = 'x', ['src/b.txt'] = 'x' })
    open(t)

    h.select('src')
    h.action('open')
    h.select('a.txt')
    h.action('rename')
    answer('../moved.txt')

    h.truthy(t.exists('moved.txt'), 'moved up')
    h.eq({ 'src', '  b.txt', 'moved.txt' }, h.labels())
    h.eq('moved.txt', require('vimtreex.view').ctx().node.name)
  end)

  it('refuses to rename a folder into itself', function()
    local t = h.dir({ ['dir/a.txt'] = 'x' })
    open(t)

    h.select('dir')
    h.action('rename')
    answer('dir/x/y')
    h.eq({ 'a.txt' }, vim.fn.readdir(t.path('dir')))
  end)

  it('refuses to move a folder into itself', function()
    local t = h.dir({ ['dir/sub/'] = true })
    open(t)

    require('vimtreex.actions').transfer({ t.path('dir') }, t.path('dir/sub'), 'cut')
    h.truthy(t.exists('dir/sub'), 'unchanged')
  end)

  it('deletes permanently and closes the buffers', function()
    local t = h.dir({ ['gone/a.txt'] = 'a', ['keep.txt'] = 'k' })
    open(t)

    vim.cmd('wincmd l')
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('gone/a.txt')))
    local buf = vim.api.nvim_get_current_buf()

    require('vimtreex.view').open()
    h.select('gone')
    h.action('delete_permanent')
    h.feed('<CR>') -- Delete Permanently
    vim.wait(50)

    h.truthy(not t.exists('gone'), 'deleted')
    h.truthy(not vim.api.nvim_buf_is_valid(buf), 'buffer closed')
    h.eq({ 'keep.txt' }, h.labels())
  end)

  it('moves files to the trash', function()
    if not require('vimtreex.fs').has_trash() then
      return
    end

    local t = h.dir({ ['trash me.txt'] = 'x' })
    open(t)

    h.select('trash me.txt')
    h.action('delete')
    h.feed('<CR>') -- Move to Trash

    h.wait(function()
      return not t.exists('trash me.txt')
    end, 15000, 'trashed')

    h.wait(function()
      return #require('vimtreex.state').lines == 0
    end, 3000, 'tree reloaded')
  end)

  it('acts on the selection and on visual ranges', function()
    local t = h.dir({ ['a.txt'] = 'a', ['b.txt'] = 'b', ['c.txt'] = 'c' })
    open(t)

    h.select('a.txt')
    h.action('toggle_select')
    h.select('c.txt')
    h.action('toggle_select')

    local ctx = require('vimtreex.view').ctx()
    h.eq({ t.path('a.txt'), t.path('c.txt') }, ctx.paths)

    -- The cursor outside the selection acts on its own line
    h.select('b.txt')
    h.eq({ t.path('b.txt') }, require('vimtreex.view').ctx().paths)

    h.eq({ t.path('a.txt'), t.path('b.txt') }, require('vimtreex.view').ctx(2, { 1, 2 }).paths)
  end)

  it('copies paths', function()
    local t = h.dir({ ['dir/a.txt'] = 'a' })
    open(t)

    h.select('dir')
    h.action('open')
    h.select('a.txt')

    h.action('copy_name')
    h.eq('a.txt', vim.fn.getreg('"'))

    h.action('copy_relative_path')
    h.eq(require('vimtreex.util').is_windows and 'dir\\a.txt' or 'dir/a.txt', vim.fn.getreg('"'))
  end)
end)
