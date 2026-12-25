-- State shared by the tree view, actions and mouse handling (one tree, shown in any tabpage)

---@class vimtreex.Line
---@field node vimtreex.Node the node the line acts on (the deepest folder of a grouped a/b/c line)
---@field top vimtreex.Node first folder of a grouped line (node itself otherwise)
---@field depth integer
---@field label string displayed name
---@field name_col integer byte column where the name starts

---@class vimtreex.State
local M = {
  root = nil, ---@type vimtreex.Node?
  buf = nil, ---@type integer?
  lines = {}, ---@type vimtreex.Line[]

  selection = {}, ---@type table<string, string> key(path) -> path
  anchor = nil, ---@type string? path shift-click selects from

  clipboard = nil, ---@type {mode: 'cut'|'copy', paths: string[]}?

  filters = nil, ---@type {dotfiles: boolean, gitignored: boolean, custom: string[]}
  filter = nil, ---@type vimtreex.Filter? the tree shows only what matches it
  width = nil, ---@type integer? width the user resized the tree to

  current = nil, ---@type string? path of the file in the last focused editor window
  last_win = {}, ---@type table<integer, integer> tabpage -> last focused editor window
}

return M
