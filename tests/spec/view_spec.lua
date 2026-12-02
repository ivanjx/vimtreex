local h = require('helpers')

local function view()
  return require('vimtreex.view')
end

describe('view', function()
  it('toggles between the tree and the rail', function()
    local t = h.dir({ ['a.txt'] = 'x' })
    require('vimtreex').open({ path = t.dir })
    require('vimtreex').toggle()
    h.eq(nil, view().win())
    h.eq(2, vim.api.nvim_win_get_width(view().rail_win()))

    require('vimtreex').toggle()
    h.eq(nil, view().rail_win())
    h.eq(30, vim.api.nvim_win_get_width(view().win()))
  end)

  it('closes instead of leaving a rail when the rail is off', function()
    local t = h.dir({ ['a.txt'] = 'x' })
    require('vimtreex').setup({ rail = false })
    require('vimtreex').open({ path = t.dir })

    require('vimtreex').toggle()
    h.eq(nil, view().win())
    h.eq(nil, view().rail_win())
    h.eq(1, #vim.api.nvim_tabpage_list_wins(0))
  end)

  it('follows the current file', function()
    local t = h.dir({ ['a/deep/file.txt'] = 'x', ['b.txt'] = 'x' })
    require('vimtreex').open({ path = t.dir })

    vim.cmd('wincmd l')
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('a/deep/file.txt')))

    h.wait(function()
      local lnum = vim.api.nvim_win_get_cursor(view().win())[1]
      local line = require('vimtreex.state').lines[lnum]
      return line and line.label == 'file.txt'
    end, 2000, 'cursor on the current file')
  end)

  it('finds a file outside the root by showing its folder', function()
    local t = h.dir({ ['proj/a.txt'] = 'x', ['elsewhere/x/b.txt'] = 'x' })
    require('vimtreex').open({ path = t.path('proj') })

    require('vimtreex').find(t.path('elsewhere/x/b.txt'))

    local lnum = vim.api.nvim_win_get_cursor(view().win())[1]
    h.eq('b.txt', require('vimtreex.state').lines[lnum].label)
  end)

  it('shows folders opened with :edit in the tree', function()
    local t = h.dir({ ['dir/a.txt'] = 'x' })

    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('dir')))

    h.wait(function()
      return view().win() ~= nil
    end, 2000, 'tree opened')

    h.eq(t.path('dir'), require('vimtreex.state').root.path)
    h.eq({ 'a.txt' }, h.labels())
    h.eq(-1, vim.fn.bufnr(t.path('dir')))
  end)

  it('marks files with diagnostics and their folders', function()
    local t = h.dir({ ['src/bad.lua'] = 'x', ['src/good.lua'] = 'x' })
    require('vimtreex').open({ path = t.dir })

    local buf = vim.fn.bufadd(t.path('src/bad.lua'))
    vim.fn.bufload(buf)
    vim.diagnostic.set(vim.api.nvim_create_namespace('test'), buf, {
      { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = 'boom' },
      { lnum = 0, col = 0, severity = vim.diagnostic.severity.WARN, message = 'meh' },
    })

    h.select('src')
    h.action('open')

    h.wait(function()
      return h.marks(2) ~= ''
    end, 2000, 'diagnostics rendered')

    h.eq({ 'src', '  bad.lua', '  good.lua' }, h.labels())
    h.eq('2', h.marks(2))
    h.eq('', h.marks(3))

    -- The folder name takes the worst severity's color
    local hls = {}
    local ns = vim.api.nvim_create_namespace('vimtreex')

    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(require('vimtreex.state').buf, ns, { 0, 0 }, { 0, -1 }, { details = true })) do
      hls[#hls + 1] = m[4].hl_group
    end

    h.truthy(vim.tbl_contains(hls, 'VimtreexDiagError'), vim.inspect(hls))
  end)

  it('moves a buffer switched into the tree window to the editor', function()
    local t = h.dir({ ['a.txt'] = 'x', ['b.txt'] = 'x' })
    require('vimtreex').open({ path = t.dir })

    vim.cmd('wincmd l')
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('a.txt')))
    local editor = vim.api.nvim_get_current_win()
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('b.txt')))
    local a = vim.fn.bufnr(t.path('a.txt'))

    -- What bufferline runs on a click while the tree has the focus
    vim.api.nvim_set_current_win(view().win())
    vim.cmd('buffer ' .. a)

    h.wait(function()
      return view().win() ~= nil and vim.api.nvim_win_get_buf(editor) == a
    end, 2000, 'buffer moved to the editor')
    h.eq(editor, vim.api.nvim_get_current_win())
    h.eq(30, vim.api.nvim_win_get_width(view().win()))

    -- Same into the rail
    require('vimtreex').hide()
    vim.api.nvim_set_current_win(view().rail_win())
    vim.cmd('bnext')

    h.wait(function()
      return view().rail_win() ~= nil and vim.api.nvim_get_current_win() == editor
    end, 2000, 'rail back')
    h.eq(2, vim.api.nvim_win_get_width(view().rail_win()))
  end)

  it('keeps an editor window beside the tree when :bdelete closes the last one', function()
    local t = h.dir({ ['a.txt'] = 'x', ['b.txt'] = 'x' })
    require('vimtreex').open({ path = t.dir })

    vim.cmd('wincmd l')
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('a.txt')))
    vim.cmd('edit ' .. vim.fn.fnameescape(t.path('b.txt')))

    -- bufferline's close button while the tree has the focus: :bdelete closes the editor window
    vim.api.nvim_set_current_win(view().win())
    vim.cmd('bdelete! ' .. vim.fn.bufnr(t.path('b.txt')))

    h.wait(function()
      return #vim.api.nvim_tabpage_list_wins(0) == 2
    end, 2000, 'editor window back')
    h.eq(t.path('a.txt'), require('vimtreex.util').buf_path(0))
    h.eq(30, vim.api.nvim_win_get_width(view().win()))

    -- :close keeps the buffer: the tree stays alone
    vim.cmd('close')
    vim.wait(100)
    h.eq(1, #vim.api.nvim_tabpage_list_wins(0))
  end)
end)
