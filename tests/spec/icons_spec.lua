local h = require('helpers')

describe('icons', function()
  it('looks up icons by name and extension', function()
    local icons = require('vimtreex.icons')
    local data = require('vimtreex.icon_data')

    h.eq(data.by_ext.lua[1], (icons.file('init.lua')))
    h.eq(data.by_name['dockerfile'] and data.by_name['dockerfile'][1] or data.by_ext.Dockerfile[1], (icons.file('Dockerfile')))
    h.eq(data.by_ext.ts[1], (icons.file('app.component.ts')))
    h.eq(data.default[1], (icons.file('noext')))
  end)

  it('shows Nerd Font icons by default and plain glyphs when they are off', function()
    local t = h.dir({ ['main.lua'] = 'x', ['dir/x'] = 'x' })

    require('vimtreex').open({ path = t.dir })
    local lua = require('vimtreex.icon_data').by_ext.lua[1]
    h.eq({ '\u{eab6} \u{e5ff} dir', '  ' .. lua .. ' main.lua' }, h.lines())

    require('vimtreex').setup({ icons = { enabled = false } })
    h.eq({ '▸ dir', '  main.lua' }, h.lines())
  end)
end)
