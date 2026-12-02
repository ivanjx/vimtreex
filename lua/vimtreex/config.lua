local M = {}

---@class vimtreex.Config
M.defaults = {
  width = 30,
  -- Hiding the tree leaves a thin strip at the edge: click it (or toggle again) to bring the tree back.
  -- false: hiding closes the tree window.
  rail = true,

  side = 'left',              -- 'left' | 'right'

  follow = true,              -- reveal the current file in the tree when switching buffers
  sync_cwd = true,            -- :cd changes the tree root
  hijack_directories = true,  -- `nvim dir` and `:edit dir` open the tree on that folder
  group_empty = true,         -- show a/b/c for folders whose only child is a folder
  indent_markers = false,     -- vertical guides instead of plain indentation

  filters = {
    dotfiles = false,         -- hide names starting with a dot
    gitignored = true,        -- hide files git ignores (toggle with I)
    custom = { '^%.git$' },   -- Lua patterns matched against names
  },

  git = {
    enabled = true,
    cmd = 'git',
  },

  diagnostics = {
    enabled = true,
    min_severity = vim.diagnostic.severity.WARN,
  },

  icons = {
    -- 'auto': Nerd Font icons when the terminal font is a Nerd Font (see :h vimtreex-icons), else plain glyphs
    enabled = 'auto',
    provider = 'auto',        -- 'auto' | 'mini' | 'devicons' | 'builtin'
  },

  -- Overrides for the glyph set in use (plain or Nerd Font); see :h vimtreex-glyphs
  glyphs = {},

  mouse = {
    enabled = true,
    open_on_click = true,     -- one click opens files (false: click selects, double click opens)
    hover = true,             -- highlight the line under the pointer (sets 'mousemoveevent')
    drag_drop = true,         -- drag items onto folders to move them, onto editor windows to open them
    confirm_drop = true,      -- ask before moving dropped items
  },

  watch = true,               -- refresh on file system changes
  trash_cmd = nil,            -- command (list) that moves the paths appended to it to the trash; nil picks one per OS

  -- action name -> key (string), keys (list) or false to disable; see :h vimtreex-keys
  keymaps = {},
}

---@type vimtreex.Config
M.options = vim.deepcopy(M.defaults)

---@param opts table?
function M.setup(opts)
  M.options = vim.tbl_deep_extend('force', vim.deepcopy(M.defaults), opts or {})
end

--- Keymaps: user overrides merged over the defaults, every value a list of keys
---@param defaults table<string, string|string[]|false>
---@return table<string, string[]>
function M.keymaps(defaults)
  local merged = vim.tbl_extend('force', defaults, M.options.keymaps or {})
  local out = {}

  for action, keys in pairs(merged) do
    if keys then
      out[action] = type(keys) == 'table' and keys or { keys }
    end
  end

  return out
end

return M
