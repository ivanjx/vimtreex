local h = require('helpers')

local function filter()
  return require('vimtreex.filter')
end

local function wait_labels(expected)
  local ok = vim.wait(5000, function()
    return vim.deep_equal(expected, h.labels())
  end, 20)

  if not ok then
    h.eq(expected, h.labels())
  end
end

describe('filter', function()
  it('matches words in names before paths, with smart case, up to a limit', function()
    local list = { 'user/a.lua', 'lib/User.lua', 'lib/b.lua', 'user/user_b.lua' }

    h.eq({ 'lib/User.lua', 'user/user_b.lua', 'user/a.lua' }, (filter().match(list, 'user', 10)))
    h.eq({ 'lib/User.lua' }, (filter().match(list, 'User', 10)))
    h.eq({ 'user/user_b.lua' }, (filter().match(list, '_b user', 10)))
    h.eq({ 'lib/b.lua' }, (filter().match(list, 'lib\\b', 10)))
    h.eq({ { 'lib/User.lua' }, true }, { filter().match(list, 'user', 1) })
    h.eq({ {}, false }, { filter().match(list, '.*', 10) })
  end)

  it('shows matches in a repository without ignored or deleted files, and restores the tree', function()
    local t = h.repo({
      ['.gitignore'] = 'build/\n',
      ['src/deep/user.lua'] = 'x',
      ['src/other.lua'] = 'x',
      ['gone/user.txt'] = 'x',
    })
    t.write('build/user.lua', 'x')
    t.write('new/user.lua', 'x')
    vim.fn.delete(t.path('gone'), 'rf')

    require('vimtreex').open({ path = t.dir })
    require('vimtreex').filter('user')
    wait_labels({ 'new', '  user.lua', 'src/deep', '  user.lua' })

    h.select_path(t.path('src/deep/user.lua'))
    h.action('clear_selection')
    h.eq({ 'new', 'src', '  deep', '    user.lua', '  other.lua', '.gitignore' }, h.labels())
    h.eq(t.path('src/deep/user.lua'), require('vimtreex.view').ctx().node.path)
  end)

  it('scans folders outside repositories, and lists the repositories in them with git', function()
    local t = h.dir({ ['plain/a.txt'] = 'x', ['repo/.gitignore'] = 'ignored/\n', ['repo/a.txt'] = 'x', ['repo/ignored/a.txt'] = 'x' })
    vim.system({ 'git', 'init', '-q', t.path('repo') }):wait()

    require('vimtreex').open({ path = t.dir })
    require('vimtreex').filter('a.txt')
    wait_labels({ 'plain', '  a.txt', 'repo', '  a.txt' })
  end)

  it('tells when nothing matches or there is more', function()
    local t = h.dir({ ['a1'] = 'x', ['a2'] = 'x', ['a3'] = 'x' })
    require('vimtreex').open({ path = t.dir })

    require('vimtreex').filter('nothing')
    h.wait(function() return h.lines()[1]:find('no matches', 1, true) end)

    local limit = filter().max_matches
    filter().max_matches = 2
    require('vimtreex').filter('a')
    local ok, err = pcall(h.wait, function() return #h.lines() == 3 and h.lines()[3]:find('more matches', 1, true) end)
    filter().max_matches = limit
    assert(ok, err)
  end)

  it('keeps folders closed, and follows deletions and new files', function()
    local t = h.dir({ ['a/x1'] = 'x', ['b/x2'] = 'x', ['b/x3'] = 'x', ['b/other'] = 'x' })
    require('vimtreex').open({ path = t.dir })
    require('vimtreex').filter('x')
    wait_labels({ 'a', '  x1', 'b', '  x2', '  x3' })

    h.select('a')
    h.action('open')
    h.eq({ 'a', 'b', '  x2', '  x3' }, h.labels())

    h.select('x2')
    h.action('delete_permanent')
    h.feed('<CR>')
    wait_labels({ 'a', 'b', '  x3' })

    t.write('b/x4', 'x')
    wait_labels({ 'a', 'b', '  x3', '  x4' })

    -- Opening again shows the matches, not everything in the folder
    h.select('b')
    h.action('open')
    h.action('open')
    h.eq({ 'a', 'b', '  x3', '  x4' }, h.labels())
  end)

  it('ends when an item is created or the root changes', function()
    local t = h.dir({ ['a/x'] = 'x', ['b'] = 'x' })
    require('vimtreex').open({ path = t.dir })
    require('vimtreex').filter('x')
    wait_labels({ 'a', '  x' })

    h.action('create')
    h.feed('<End><C-u>new.txt<CR>')
    vim.wait(50)
    h.eq(nil, require('vimtreex.state').filter)
    h.eq({ 'a', '  new.txt', '  x', 'b' }, h.labels())

    require('vimtreex').filter('x')
    require('vimtreex').set_root(t.path('a'))
    h.eq(nil, require('vimtreex.state').filter)
    vim.wait(300)
    h.eq({ 'new.txt', 'x' }, h.labels())
  end)

  it('narrows the tree while typing; Enter keeps, Esc ends, a click picks a match', function()
    local t = h.dir({ ['a/one.txt'] = 'x', ['a/two.txt'] = 'x', ['b/one.md'] = 'x' })
    local c = h.child()
    local count = '#require("vimtreex.state").lines == '
    c.lua('require("vimtreex").open({ path = ... }); vim.cmd("redraw")', t.dir)

    c.input('fone')
    c.wait(count .. '4', 3000, 'matches while typing')
    h.eq('i', c.lua('return vim.api.nvim_get_mode().mode'))

    c.input('.md')
    c.wait(count .. '2', 3000, 'narrowed')
    c.input('<CR>')
    c.wait('vim.api.nvim_get_current_win() == require("vimtreex.view").win()', 2000, 'focus back')
    h.eq(t.path('b/one.md'), c.lua('return require("vimtreex.view").ctx().node.path'))
    h.truthy(c.lua('return require("vimtreex.state").filter ~= nil'), 'kept')

    c.input('f<Esc>')
    c.wait('require("vimtreex.state").filter == nil', 2000, 'ended')
    h.eq({ 'a', 'b', 'one.md' }, c.lua('return vim.tbl_map(function(l) return l.label end, require("vimtreex.state").lines)'))

    -- Row 0 is the winbar, 1 "a", 2 "two.txt"
    c.input('ftwo')
    c.wait(count .. '2', 3000, 'two')
    c.click(2, 8)
    c.wait('require("vimtreex.util").buf_path(0) ~= nil', 2000, 'opened')
    h.eq(t.path('a/two.txt'), c.lua('return require("vimtreex.util").buf_path(0)'))
    h.truthy(c.lua('return require("vimtreex.state").filter ~= nil'), 'kept by leaving')
    c.stop()
  end)
end)

describe('unsaved marker', function()
  it('shows while a buffer has unsaved changes', function()
    local t = h.dir({ ['a.txt'] = 'x\n', ['b.txt'] = 'x\n' })
    local c = h.child()

    c.lua([[
      vim.o.hidden = true
      require('vimtreex').open({ path = ... })
      require('vimtreex.actions').open_file(... .. '/a.txt')

      function _G.marks(lnum)
        local ns = vim.api.nvim_create_namespace('vimtreex')
        local out = ''
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(require('vimtreex.state').buf, ns, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true })) do
          for _, chunk in ipairs(m[4].virt_text or {}) do out = out .. chunk[1] end
        end
        return vim.trim(out)
      end
    ]], t.dir)

    h.eq('', c.lua('return marks(1)'))
    c.input('ohello<Esc>')
    c.wait('marks(1) == "●"', 2000, 'marked')
    h.eq('', c.lua('return marks(2)'))

    c.input('u')
    c.wait('marks(1) == ""', 2000, 'cleared by undo')

    -- Written, or thrown away, while another file is current
    c.input('ohello<Esc>:edit b.txt<CR>')
    c.lua('require("vimtreex.actions").open_file(...)', t.path('b.txt'))
    c.wait('marks(1) == "●"', 2000, 'marked again')
    c.input(':wall<CR>')
    c.wait('marks(1) == ""', 2000, 'cleared by :wall')

    c.input(':bprevious<CR>')
    c.lua('vim.api.nvim_buf_set_lines(vim.fn.bufadd(...), 0, 0, false, { "y" }); require("vimtreex.view").render()', t.path('a.txt'))
    h.eq('●', c.lua('return marks(1)'))
    c.lua('vim.cmd("bdelete! " .. vim.fn.bufadd(...))', t.path('a.txt'))
    c.wait('marks(1) == ""', 2000, 'cleared by :bdelete!')
    c.stop()
  end)
end)
