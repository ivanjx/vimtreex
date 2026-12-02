-- Glyph sets (plain / Nerd Font) and file type icons
local config = require('vimtreex.config')
local util = require('vimtreex.util')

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

---@param face string font family name
---@return boolean
function M.is_nerd_font(face)
  return face:lower():find('nerd%s*font') ~= nil
    or face:find('%f[%w]NF[MP]?%f[%W]') ~= nil -- "Cascadia Mono NF", "Hack NFM", "JetBrainsMono NFP"
    or face:find('%f[%w]Nerd%f[%W]') ~= nil
end

--- JSON with comments (Windows Terminal's settings.json allows them)
---@param text string
---@return table?
local function decode_jsonc(text)
  local ok, data = pcall(vim.json.decode, text, { skip_comments = true })

  if ok then
    return data
  end

  -- Older Nvim without skip_comments: drop // and /* */ comments outside strings
  local out, i, n = {}, 1, #text

  while i <= n do
    local c = text:sub(i, i)

    if c == '"' then
      local j = i + 1

      while j <= n do
        local d = text:sub(j, j)

        if d == '\\' then
          j = j + 2
        elseif d == '"' then
          break
        else
          j = j + 1
        end
      end

      out[#out + 1] = text:sub(i, j)
      i = j + 1
    elseif text:sub(i, i + 1) == '//' then
      i = text:find('\n', i, true) or (n + 1)
    elseif text:sub(i, i + 1) == '/*' then
      i = (select(2, text:find('*/', i + 2, true)) or n) + 1
    else
      out[#out + 1] = c
      i = i + 1
    end
  end

  ok, data = pcall(vim.json.decode, table.concat(out))
  return ok and data or nil
end

---@param path string
---@return string?
local function read(path)
  local f = io.open(path, 'rb')

  if not f then
    return nil
  end

  local data = f:read('*a')
  f:close()
  return data
end

--- Font of the Windows Terminal profile this Nvim runs in
---@return string?
function M.windows_terminal_font()
  if not vim.env.WT_SESSION or not vim.env.LOCALAPPDATA then
    return nil
  end

  local base = util.normalize(vim.env.LOCALAPPDATA)
  local files = {
    base .. '/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json',
    base .. '/Packages/Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe/LocalState/settings.json',
    base .. '/Microsoft/Windows Terminal/settings.json', -- unpackaged installs (scoop, portable)
  }

  for _, file in ipairs(files) do
    local text = read(file)
    local data = text and decode_jsonc(text)

    if type(data) == 'table' then
      local profiles = data.profiles or {}
      local list = profiles.list or (vim.islist(profiles) and profiles) or {}
      local id = (vim.env.WT_PROFILE_ID or data.defaultProfile or ''):lower()
      local face

      local function face_of(p)
        if type(p) ~= 'table' then
          return nil
        end

        return type(p.font) == 'table' and p.font.face or p.fontFace
      end

      for _, p in ipairs(list) do
        if type(p) == 'table' and type(p.guid) == 'string' and p.guid:lower() == id then
          face = face_of(p)
          break
        end
      end

      face = face or face_of(profiles.defaults)

      -- Windows Terminal's own default font
      return face or 'Cascadia Mono'
    end
  end

  return nil
end

--- Whether the terminal (or GUI) draws Nerd Font glyphs
---@return boolean
function M.detect()
  local have = vim.g.have_nerd_font

  if have ~= nil then
    return have == true or have == 1
  end

  if vim.o.guifont ~= '' then
    return M.is_nerd_font(vim.o.guifont)
  end

  -- These terminals bundle the Nerd Font symbols as a fallback font
  local term = vim.env.TERM_PROGRAM or ''

  if term == 'WezTerm' or term == 'ghostty' or vim.env.KITTY_WINDOW_ID then
    return true
  end

  local face = M.windows_terminal_font()
  return face ~= nil and M.is_nerd_font(face)
end

local detected

---@return boolean
function M.enabled()
  local opt = config.options.icons.enabled

  if opt ~= 'auto' then
    return opt == true
  end

  if detected == nil then
    detected = M.detect()
  end

  return detected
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

--- Forget the detected font and icon provider (after setup() changes options)
function M.reset()
  detected = nil
  provider = nil
end

return M
