local h = require('helpers')

local function open(dir, opts)
  if opts then
    require('vimtreex').setup(opts)
  end

  require('vimtreex').open({ path = dir })
end

describe('tree', function()
  it('sorts folders first, then names in natural order', function()
    local t = h.dir({ ['b.txt'] = 'x', ['file10.txt'] = 'x', ['file2.txt'] = 'x', ['A.txt'] = 'x', ['zdir/'] = true, ['Adir/'] = true })
    open(t.dir)

    h.eq({ 'Adir', 'zdir', 'A.txt', 'b.txt', 'file2.txt', 'file10.txt' }, h.labels())
  end)

  it('groups single-folder chains and expands them as one line', function()
    local t = h.dir({ ['src/main/java/App.java'] = 'x', ['src/main/java/Lib.java'] = 'x', ['top.txt'] = 'x' })
    open(t.dir)

    h.eq({ 'src/main/java', 'top.txt' }, h.labels())

    h.select('src/main/java')
    h.action('open')
    h.eq({ 'src/main/java', '  App.java', '  Lib.java', 'top.txt' }, h.labels())

    -- Without grouping every folder has its own line
    require('vimtreex').setup({ group_empty = false })
    require('vimtreex.view').render()
    h.eq({ 'src', 'top.txt' }, h.labels())
  end)

  it('aligns files with folder names and indents children', function()
    local t = h.dir({ ['dir/inner.txt'] = 'x', ['dir/x.txt'] = 'x', ['root.txt'] = 'x' })
    open(t.dir, { icons = { enabled = false } })

    h.select('dir')
    h.action('open')
    h.eq({ '▾ dir', '    inner.txt', '    x.txt', '  root.txt' }, h.lines())
  end)

  it('hides dotfiles and custom patterns, and toggles them', function()
    local t = h.dir({ ['.env'] = 'x', ['.git/HEAD'] = 'x', ['main.lua'] = 'x' })
    open(t.dir)

    h.eq({ '.env', 'main.lua' }, h.labels())

    h.action('toggle_dotfiles')
    h.eq({ 'main.lua' }, h.labels())

    h.action('toggle_dotfiles')
    h.eq({ '.env', 'main.lua' }, h.labels())
  end)

  it('reveals a nested file by expanding its folders', function()
    local t = h.dir({ ['a/b/c/deep.txt'] = 'x', ['a/b/other.txt'] = 'x', ['z.txt'] = 'x' })
    open(t.dir)

    h.truthy(require('vimtreex.view').reveal(t.path('a/b/c/deep.txt')))

    local lnum = vim.api.nvim_win_get_cursor(require('vimtreex.view').win())[1]
    h.eq('deep.txt', require('vimtreex.state').lines[lnum].label)
    h.eq({ 'a/b', '  c', '    deep.txt', '  other.txt', 'z.txt' }, h.labels())
  end)

  it('reveals a file created in a closed folder', function()
    local t = h.dir({ ['dir/old.txt'] = 'x', ['z.txt'] = 'x' })
    open(t.dir, { watch = false })

    t.write('dir/new.txt', 'x')
    h.truthy(require('vimtreex.view').reveal(t.path('dir/new.txt')))
    h.eq({ 'dir', '  new.txt', '  old.txt', 'z.txt' }, h.labels())
  end)

  it('splits a grouped line when an item appears in the middle of it', function()
    local t = h.dir({ ['a/b/c.txt'] = 'x' })
    open(t.dir)
    h.eq({ 'a/b' }, h.labels())

    t.write('a/new.txt', 'x')
    h.wait(function()
      return h.labels()[1] == 'a'
    end, 3000, 'watcher reload')
  end)

  it('shows names with line breaks on one line', function()
    local t = h.dir({ ['a.txt'] = 'x' })
    open(t.dir)

    -- Windows cannot create such a file
    require('vimtreex.state').root.children[1].name = 'a\nb'
    require('vimtreex.view').render()
    h.truthy(h.lines()[1]:find('a?b', 1, true), h.lines()[1])
  end)

  it('opens folders with spaces from the command line', function()
    local t = h.dir({ ['my dir/a.txt'] = 'x' })

    vim.cmd('Vtx open ' .. t.path('my dir'))
    h.eq(t.path('my dir'), require('vimtreex.state').root.path)

    vim.cmd('Vtx root ' .. t.dir)
    vim.cmd('Vtx root ' .. t.path('my\\ dir'))
    h.eq(t.path('my dir'), require('vimtreex.state').root.path)
  end)

  it('keeps open folders when the root moves up and back down', function()
    local t = h.dir({ ['proj/src/a.txt'] = 'x', ['proj/src/b.txt'] = 'x', ['proj/readme'] = 'x', ['other/x'] = 'x' })
    open(t.path('proj'))

    h.select('src')
    h.action('open')
    h.action('root_up')

    h.eq({ 'other', 'proj', '  src', '    a.txt', '    b.txt', '  readme' }, h.labels())

    require('vimtreex').set_root(t.path('proj'))
    h.eq({ 'src', '  a.txt', '  b.txt', 'readme' }, h.labels())
  end)

  it('collapses all and expands everything below a folder', function()
    local t = h.dir({ ['a/b/c.txt'] = 'x', ['a/d/e.txt'] = 'x' })
    open(t.dir, { group_empty = false })

    h.select('a')
    h.action('expand_all')
    h.eq({ 'a', '  b', '    c.txt', '  d', '    e.txt' }, h.labels())

    h.action('collapse_all')
    h.eq({ 'a' }, h.labels())
  end)

  it('picks up files created outside Nvim', function()
    local t = h.dir({ ['a.txt'] = 'x' })
    open(t.dir)

    t.write('b.txt', 'x')
    h.wait(function()
      return #require('vimtreex.state').lines == 2
    end, 3000, 'watcher reload')

    h.eq({ 'a.txt', 'b.txt' }, h.labels())
  end)
end)
