local h = require('helpers')

---@param files table<string, string|true>
---@return TestChild, TestDir
local function start(files)
  local t = h.dir(files)
  local c = h.child()

  c.lua('require("vimtreex").open({ path = ... }); vim.cmd("redraw")', t.dir)
  return c, t
end

--- Tree labels in the child
local function labels(c)
  return c.lua('return vim.tbl_map(function(l) return l.label end, require("vimtreex.state").lines)')
end

local function current_file(c)
  return c.lua('return require("vimtreex.util").buf_path(0)')
end

local function float_count(c)
  return c.lua([[
    local n = 0
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(w).relative ~= '' then n = n + 1 end
    end
    return n
  ]])
end

describe('mouse', function()
  it('clicks toggle folders and open files', function()
    local c, t = start({ ['dir/inner.txt'] = 'x', ['dir/b.txt'] = 'x', ['top.txt'] = 'x' })

    -- Row 0 is the winbar; line 1 is "dir"
    c.click(1, 4)
    c.wait('#require("vimtreex.state").lines == 4', 2000, 'folder opened')
    h.eq({ 'dir', 'b.txt', 'inner.txt', 'top.txt' }, labels(c))

    c.click(4, 6)
    c.wait('require("vimtreex.util").buf_path(0) ~= nil', 2000, 'file opened')
    h.eq(t.path('top.txt'), current_file(c))
    h.eq(false, c.lua('return vim.api.nvim_get_current_buf() == require("vimtreex.state").buf'))

    -- A click on the open folder closes it
    c.click(1, 4)
    c.wait('#require("vimtreex.state").lines == 2', 2000, 'folder closed')

    c.stop()
  end)

  it('treats a click that jitters by a cell as a click, in the tree and on the rail', function()
    local c, t = start({ ['dir/inner.txt'] = 'x', ['top.txt'] = 'x' })

    c.lua('require("vimtreex").hide()')

    -- Rail: press, a 1-cell drag, release
    c.mouse('left', 'press', 8, 0)
    c.mouse('left', 'drag', 8, 1)
    c.mouse('left', 'release', 8, 1)
    c.wait('require("vimtreex.view").win() ~= nil', 2000, 'tree back')

    c.mouse('left', 'press', 1, 4)
    c.mouse('left', 'drag', 1, 5)
    c.mouse('left', 'release', 1, 5)
    c.wait('#require("vimtreex.state").lines == 3', 2000, 'folder opened')

    c.mouse('left', 'press', 3, 6)
    c.mouse('left', 'drag', 3, 7)
    c.mouse('left', 'release', 3, 7)
    c.wait('require("vimtreex.util").buf_path(0) ~= nil', 2000, 'file opened')
    h.eq(t.path('top.txt'), current_file(c))
    h.eq('n', c.lua('return vim.api.nvim_get_mode().mode'))

    c.stop()
  end)

  it('toggles a folder on each of two fast clicks', function()
    local c = start({ ['dir/inner.txt'] = 'x', ['top.txt'] = 'x' })

    -- The second press is a double click to Nvim
    c.click(1, 4)
    c.click(1, 4)
    vim.wait(200)
    c.wait('#require("vimtreex.state").lines == 2', 2000, 'opened and closed')
    h.eq(true, c.lua('return not require("vimtreex.state").lines[1].node.open'))

    c.stop()
  end)

  it('clicks work in Visual mode', function()
    local c = start({ ['dir/inner.txt'] = 'x', ['top.txt'] = 'x' })

    c.lua('vim.api.nvim_set_current_win(require("vimtreex.view").win())')
    c.input('V')
    c.wait('vim.api.nvim_get_mode().mode == "V"', 2000, 'visual')

    c.click(1, 4)
    c.wait('#require("vimtreex.state").lines == 3', 2000, 'folder opened')
    h.eq('n', c.lua('return vim.api.nvim_get_mode().mode'))

    c.stop()
  end)

  it('opens files to the side with a middle click', function()
    local c, t = start({ ['a.txt'] = 'x' })

    c.click(1, 4, 'middle')
    c.wait('require("vimtreex.util").buf_path(0) ~= nil', 2000, 'file opened')
    h.eq(t.path('a.txt'), current_file(c))
    h.eq(3, c.lua('return #vim.api.nvim_tabpage_list_wins(0)'))

    c.stop()
  end)

  it('selects with ctrl-click and shift-click', function()
    local c, t = start({ ['a.txt'] = 'x', ['b.txt'] = 'x', ['c.txt'] = 'x', ['d.txt'] = 'x' })
    local selected = 'vim.tbl_count(require("vimtreex.state").selection)'

    c.click(1, 4, 'left', 'C')
    c.click(3, 4, 'left', 'C')
    c.wait(selected .. ' == 2', 2000, 'two selected')
    h.eq({ t.path('a.txt'), t.path('c.txt') }, c.lua('return require("vimtreex.view").ctx(1).paths'))

    c.click(4, 4, 'left', 'S')
    c.wait(('%s == 2 and require("vimtreex.state").selection[require("vimtreex.util").key(%q)] ~= nil'):format(selected, t.path('d.txt')), 2000, 'range from c to d')

    -- A plain click on empty space clears it
    c.click(10, 4)
    c.wait(selected .. ' == 0', 2000, 'cleared')

    c.stop()
  end)

  it('opens the context menu with a right click', function()
    local c, t = start({ ['a.txt'] = 'x' })

    c.click(1, 4, 'right')
    c.wait('#vim.tbl_filter(function(w) return vim.api.nvim_win_get_config(w).relative ~= "" end, vim.api.nvim_list_wins()) == 1', 2000, 'menu')

    local text = c.lua('return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")')
    h.truthy(text:find('Open to the Side', 1, true), text)
    h.truthy(text:find('Rename', 1, true), text)

    -- Pick "Copy Name" with the mouse
    local row = c.lua([[
      local pos = vim.api.nvim_win_get_position(0)
      for i, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
        if l:find('Copy Name', 1, true) then return pos[1] + i end
      end
    ]])
    local col = c.lua('return vim.api.nvim_win_get_position(0)[2] + 3')

    c.click(row, col)
    c.wait('vim.fn.getreg(\'"\') == "a.txt"', 2000, 'name copied')
    h.eq(0, float_count(c))

    -- Right click on empty space: the folder menu
    c.click(12, 4, 'right')
    c.wait('vim.api.nvim_win_get_config(0).relative ~= ""', 2000, 'menu')
    text = c.lua('return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")')
    h.truthy(text:find('New File', 1, true) and not text:find('Rename', 1, true), text)

    c.stop()
    h.truthy(t.exists('a.txt'))
  end)

  it('moves files dragged onto a folder', function()
    local c, t = start({ ['dest/keep.txt'] = 'x', ['a.txt'] = 'x' })

    c.mouse('left', 'press', 2, 4)
    c.mouse('left', 'drag', 2, 6)
    c.mouse('left', 'drag', 1, 6)
    c.mouse('left', 'release', 1, 6)

    c.wait('vim.api.nvim_win_get_config(0).relative ~= ""', 2000, 'drop menu')
    c.input('<CR>') -- Move Here

    h.wait(function()
      return t.exists('dest/a.txt') and not t.exists('a.txt')
    end, 3000, 'moved')

    c.stop()
  end)

  it('opens files dragged onto an editor window', function()
    local c, t = start({ ['a.txt'] = 'x' })

    c.mouse('left', 'press', 1, 4)
    c.mouse('left', 'drag', 1, 6)
    c.mouse('left', 'drag', 1, 40)
    c.mouse('left', 'release', 5, 60)

    c.wait('require("vimtreex.util").buf_path(0) ~= nil', 2000, 'opened')
    h.eq(t.path('a.txt'), current_file(c))

    c.stop()
  end)

  it('hides to the rail from the winbar and comes back with a click on the rail', function()
    local c = start({ ['dir/a.txt'] = 'x', ['b.txt'] = 'x' })

    -- The cursor sits on a name, past the arrow: the 2-column rail must not leave the tree scrolled sideways
    c.lua('vim.api.nvim_set_current_win(require("vimtreex.view").win()); vim.api.nvim_win_set_cursor(0, { 2, 4 })')

    local width = c.lua('return vim.api.nvim_win_get_width(require("vimtreex.view").win())')
    c.click(0, width - 2)
    c.wait('require("vimtreex.view").rail_win() ~= nil', 2000, 'rail shown')
    h.eq(true, c.lua('return require("vimtreex.view").win() == nil'))
    h.eq(2, c.lua('return vim.api.nvim_win_get_width(require("vimtreex.view").rail_win())'))

    c.click(8, 0)
    c.wait('require("vimtreex.view").win() ~= nil', 2000, 'tree back')
    h.eq(width, c.lua('return vim.api.nvim_win_get_width(require("vimtreex.view").win())'))
    c.lua('vim.cmd("redraw")')
    h.eq(0, c.lua('return vim.api.nvim_win_call(require("vimtreex.view").win(), function() return vim.fn.winsaveview().leftcol end)'))

    c.stop()
  end)

  it('opens files next to a tree that was the only window at its own width', function()
    local c, t = start({ ['a.txt'] = 'x' })

    c.lua('vim.cmd("wincmd l"); vim.cmd("close"); vim.cmd("redraw")')
    h.eq(1, c.lua('return #vim.api.nvim_tabpage_list_wins(0)'))

    c.click(1, 4)
    c.wait('require("vimtreex.util").buf_path(0) ~= nil', 2000, 'file opened')
    h.eq(t.path('a.txt'), current_file(c))
    h.eq(30, c.lua('return vim.api.nvim_win_get_width(require("vimtreex.view").win())'))

    -- Same from the rail of a tree that filled the screen
    c.lua('vim.cmd("close"); vim.cmd("redraw"); require("vimtreex").hide(); vim.cmd("redraw")')
    c.click(1, 0)
    c.wait('require("vimtreex.view").win() ~= nil', 2000, 'tree back')
    h.eq(30, c.lua('return vim.api.nvim_win_get_width(require("vimtreex.view").win())'))

    c.stop()
  end)

  it('keeps the width the tree is dragged to', function()
    local c = start({ ['a.txt'] = 'x' })

    -- Drag the separator right of the 30 columns wide tree
    c.mouse('left', 'press', 5, 30)
    c.mouse('left', 'drag', 5, 35)
    c.mouse('left', 'drag', 5, 40)
    c.mouse('left', 'release', 5, 40)
    c.wait('require("vimtreex.state").width == 40', 2000, 'width remembered')

    c.lua('require("vimtreex").toggle(); require("vimtreex").toggle()')
    h.eq(40, c.lua('return vim.api.nvim_win_get_width(require("vimtreex.view").win())'))

    c.stop()
  end)

  it('quits Nvim from the last editor window despite the tree', function()
    local c = start({ ['a.txt'] = 'x' })

    c.lua('require("vimtreex").hide()')
    c.lua('vim.cmd("wincmd l")')
    pcall(c.input, ':q<CR>')

    h.wait(function()
      return vim.fn.jobwait({ c.chan }, 0)[1] ~= -1
    end, 3000, 'child exited')
  end)
end)
