local h = require('helpers')

describe('icons', function()
  it('recognizes Nerd Font family names', function()
    local icons = require('vimtreex.icons')

    for _, face in ipairs({ 'Cascadia Mono NF', 'CaskaydiaCove Nerd Font', 'Hack NFM', 'JetBrainsMono NFP', 'FiraCode Nerd Font Mono' }) do
      h.truthy(icons.is_nerd_font(face), face)
    end

    for _, face in ipairs({ 'Cascadia Mono', 'Consolas', 'Fira Code', 'Inconsolata' }) do
      h.truthy(not icons.is_nerd_font(face), face)
    end
  end)

  it("reads the font of Windows Terminal's current profile", function()
    local icons = require('vimtreex.icons')
    local t = h.dir()
    local settings = [[
{
    // comment
    "defaultProfile": "{11111111-1111-1111-1111-111111111111}",
    "profiles": {
        "defaults": { "font": { "face": "Cascadia Mono" } },
        "list": [
            { "guid": "{11111111-1111-1111-1111-111111111111}", "name": "pwsh" },
            { "guid": "{22222222-2222-2222-2222-222222222222}", "font": { "face": "JetBrainsMono NF" } }
        ]
    }
}
]]

    t.write('Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json', settings)

    local saved = { vim.env.LOCALAPPDATA, vim.env.WT_SESSION, vim.env.WT_PROFILE_ID }
    vim.env.LOCALAPPDATA = t.dir
    vim.env.WT_SESSION = 'x'

    local ok, err = pcall(function()
      vim.env.WT_PROFILE_ID = '{22222222-2222-2222-2222-222222222222}'
      h.eq('JetBrainsMono NF', icons.windows_terminal_font())

      vim.env.WT_PROFILE_ID = nil
      h.eq('Cascadia Mono', icons.windows_terminal_font())
    end)

    vim.env.LOCALAPPDATA, vim.env.WT_SESSION, vim.env.WT_PROFILE_ID = saved[1], saved[2], saved[3]
    assert(ok, err)
  end)

  it('looks up icons by name and extension', function()
    local icons = require('vimtreex.icons')
    local data = require('vimtreex.icon_data')

    h.eq(data.by_ext.lua[1], (icons.file('init.lua')))
    h.eq(data.by_name['dockerfile'] and data.by_name['dockerfile'][1] or data.by_ext.Dockerfile[1], (icons.file('Dockerfile')))
    h.eq(data.by_ext.ts[1], (icons.file('app.component.ts')))
    h.eq(data.default[1], (icons.file('noext')))
  end)

  it('shows icons only with a Nerd Font', function()
    local t = h.dir({ ['main.lua'] = 'x', ['dir/x'] = 'x' })

    require('vimtreex').setup({ icons = { enabled = false } })
    require('vimtreex').open({ path = t.dir })
    h.eq({ '▸ dir', '  main.lua' }, h.lines())

    require('vimtreex').setup({ icons = { enabled = true } })
    local lua = require('vimtreex.icon_data').by_ext.lua[1]
    h.eq({ '\u{eab6} \u{e5ff} dir', '  ' .. lua .. ' main.lua' }, h.lines())
  end)
end)
