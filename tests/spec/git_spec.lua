local h = require('helpers')

describe('git', function()
  it('parses porcelain v2 entries', function()
    local out = table.concat({
      '1 .M N... 100644 100644 100644 aaa bbb dir/changed file.txt',
      '1 A. N... 000000 100644 100644 000 bbb added.txt',
      '1 D. N... 100644 000000 000000 aaa 000 gone.txt',
      '2 R. N... 100644 100644 100644 aaa bbb R100 new name.txt',
      'old name.txt',
      'u UU N... 100644 100644 100644 100644 a b c conflict.txt',
      '? new/',
      '! build/',
      '',
    }, '\0')

    local entries = require('vimtreex.git').parse(out)

    h.eq({
      { path = 'dir/changed file.txt', code = 'modified', dir = false },
      { path = 'added.txt', code = 'added', dir = false },
      { path = 'gone.txt', code = 'deleted', dir = false },
      { path = 'new name.txt', code = 'renamed', dir = false },
      { path = 'conflict.txt', code = 'conflict', dir = false },
      { path = 'new', code = 'untracked', dir = true },
      { path = 'build', code = 'ignored', dir = true },
    }, entries)
  end)

  it('marks changed files and their folders, and hides ignored files', function()
    local t = h.repo({ ['src/a.txt'] = 'a\n', ['src/b.txt'] = 'b\n', ['.gitignore'] = 'build/\n' })
    t.write('src/a.txt', 'changed\n')
    t.write('fresh/x.txt', 'x\n')
    t.write('build/out.bin', 'x')

    require('vimtreex').open({ path = t.dir })

    local function line(label)
      for i, l in ipairs(require('vimtreex.state').lines) do
        if l.label == label then
          return i
        end
      end
    end

    h.wait(function()
      return line('src') and h.marks(line('src')) ~= ''
    end, 5000, 'git status')

    h.eq({ 'fresh', 'src', '.gitignore' }, h.labels())
    h.eq('●', h.marks(line('src')))
    h.eq('U', h.marks(line('fresh')))

    h.select('src')
    h.action('open')
    h.eq('M', h.marks(line('a.txt')))
    h.eq('', h.marks(line('b.txt')))

    -- Ignored files show (dimmed, unmarked) when toggled on
    h.action('toggle_gitignored')
    h.truthy(line('build'), 'build shown')
    h.eq('', h.marks(line('build')))
  end)

  it('hides an ignored repository nested in another one', function()
    local t = h.repo({ ['a.txt'] = 'a\n', ['.gitignore'] = 'clone/\n' })
    t.mkdir('clone')
    t.git('init', '-q', 'clone')
    t.write('clone/x.txt', 'x')

    require('vimtreex').open({ path = t.dir })
    h.wait(function()
      return vim.deep_equal({ '.gitignore', 'a.txt' }, h.labels())
    end, 5000, 'nested repository hidden')
  end)

  it('updates after a commit made outside the tree', function()
    local t = h.repo({ ['a.txt'] = 'a\n' })
    t.write('a.txt', 'changed\n')

    require('vimtreex').open({ path = t.dir })
    h.wait(function() return h.marks(1) == 'M' end, 5000, 'modified mark')

    t.git('commit', '-q', '-am', 'change')
    h.wait(function() return h.marks(1) == '' end, 5000, 'mark cleared by the .git watcher')
  end)
end)
