-- Glyph sets (plain / Nerd Font) and file type icons
local config = require('vimtreex.config')

local M = {}

-- Render in any font
M.plain = {
  arrow_closed = '▸',
  arrow_open = '▾',
  folder = '',
  folder_open = '',
  folder_empty = '',
  folder_empty_open = '',
  folder_link = '',
  file = '',
  indent = '│',
  symlink_arrow = ' ➛ ',
  folder_changed = '●',
  unsaved = '●',
  git = {
    modified = 'M',
    renamed = 'R',
    deleted = 'D',
    added = 'A',
    untracked = 'U',
    conflict = '!',
    ignored = '',
  },
  buttons = {
    new_file = '+f',
    new_folder = '+d',
    refresh = '↻',
    collapse = '⊟',
    hide = '«',
    show = '»',
  },
}

-- Nerd Font glyphs (escaped: private-use code points)
M.nerd = vim.tbl_deep_extend('force', M.plain, {
  arrow_closed = '\u{eab6}',
  arrow_open = '\u{eab4}',
  folder = '\u{e5ff}',
  folder_open = '\u{e5fe}',
  folder_empty = '\u{f114}',
  folder_empty_open = '\u{f115}',
  folder_link = '\u{f482}',
  buttons = {
    new_file = '\u{ea7f}',
    new_folder = '\u{ea80}',
    refresh = '\u{eb37}',
    collapse = '\u{eac5}',
    hide = '\u{eab5}',
    show = '\u{eab6}',
  },
})

---@return boolean
function M.enabled()
  return config.options.icons.enabled ~= false
end

--- Glyph set in use: plain or Nerd Font, with the user's overrides
---@return table
function M.glyphs()
  return vim.tbl_deep_extend('force', M.enabled() and M.nerd or M.plain, config.options.glyphs or {})
end

-- Highlight groups for built-in icon colors, created on first use
local color_groups = {}

---@param color string '#RRGGBB'
---@return string
local function color_group(color)
  local name = 'VimtreexIcon' .. color:sub(2)

  if not color_groups[name] then
    vim.api.nvim_set_hl(0, name, { fg = color, default = true })
    color_groups[name] = true
  end

  return name
end

--- Forget created color groups (after :colorscheme cleared them)
function M.reset_colors()
  color_groups = {}
end

local data

---@param name string
---@return string glyph
---@return string hl
local function builtin(name)
  data = data or require('vimtreex.icon_data')

  local entry = data.by_name[name] or data.by_name[name:lower()]

  if not entry then
    -- Longest compound extension first: "foo.test.ts" tries "test.ts", then "ts"
    local lower = name:lower()
    local start = 1

    while true do
      local dot = lower:find('.', start, true)

      if not dot then
        break
      end

      entry = data.by_ext[lower:sub(dot + 1)]

      if entry then
        break
      end

      start = dot + 1
    end
  end

  entry = entry or data.default
  return entry[1], color_group(entry[2])
end

---@type (fun(name: string): string, string)?
local provider

---@return fun(name: string): string, string
local function get_provider()
  if provider then
    return provider
  end

  local pref = config.options.icons.provider

  if (pref == 'auto' or pref == 'mini') and _G.MiniIcons then
    provider = function(name)
      local glyph, hl = _G.MiniIcons.get('file', name)
      return glyph, hl
    end
  elseif pref == 'auto' or pref == 'devicons' then
    local ok, devicons = pcall(require, 'nvim-web-devicons')

    if ok then
      provider = function(name)
        local glyph, hl = devicons.get_icon(name, nil, { default = true })
        return glyph or '', hl or 'VimtreexFile'
      end
    end
  end

  provider = provider or builtin
  return provider
end

--- Icon of a file (Nerd Font glyph and its highlight group)
---@param name string
---@return string glyph
---@return string hl
function M.file(name)
  return get_provider()(name)
end

--- Forget the icon provider (after setup() changes options)
function M.reset()
  provider = nil
end

return M
