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
