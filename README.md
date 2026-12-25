# vimtreex

A file tree for Neovim, in pure Lua, built to be used with the mouse as much as the keyboard.

It is meant to replace `nvim-tree.lua`. It has no dependencies; when [vimdiffx](https://github.com/ivanjx/vimdiffx) is installed, the tree can open a file's changes and history in it.

## Features

- **Mouse first:** click a file to open it, click a folder to expand it. Right click opens an actions menu. Drag items onto a folder to move or copy them, or onto a window to open them there. Ctrl+click and Shift+click select several items, middle click opens to the side, and the line under the pointer is highlighted. The mouse works on the tree even when it does not have focus.
- **Easy to hide:** hiding the tree leaves a 2-column rail at the edge of the screen. Click the rail (or toggle again) to bring the tree back. The tree keeps the width you drag it to.
- **Winbar:** the root folder name (click it to show a parent folder, the working directory or any other folder) and buttons for new file, new folder, refresh, collapse all and hide.
- **File operations:** create (nested paths, a trailing `/` makes a folder), rename (buffers follow), delete to the trash or permanently, cut / copy / paste, duplicate. Name clashes ask whether to replace, keep both or skip. Confirmations are menus, so they work with the mouse too.
- **Git:** VS Code-style colored names with a right-aligned status letter, `●` on folders with changes. Git-ignored files are hidden (toggle with `I`). Updates when files or `.git` change.
- **Filter:** press `f` and type to narrow the tree to matching files.
- **Unsaved files** show `●`.
- **Diagnostics:** names take the color of their worst problem, files show the count, folders the color.
- **Icons:** Nerd Font file type icons, on by default; `icons.enabled = false` switches to plain glyphs for fonts without them. Uses mini.icons or nvim-web-devicons when installed, else a built-in table.
- **Follows you:** the current file is revealed as you switch buffers, `:cd` changes the root, `nvim dir` and `:edit dir` open the tree on that folder.
- Folders with a single folder inside show as one line (`src/main/java`). Names sort naturally (`file2` before `file10`).
- One tree shared by every tabpage.

## Requirements

- Nvim 0.11 or newer.
- `git` for git status (optional).
- A Nerd Font for icons (optional).
- Trash: Windows uses PowerShell; macOS needs `trash`; Linux uses `gio trash` or `trash-put`.

## Installation

vim-plug:

```lua
Plug('ivanjx/vimtreex')
```

lazy.nvim:

```lua
{ 'ivanjx/vimtreex' }
```

It works without `setup()`. Suggested mappings:

```lua
vim.keymap.set('n', '<leader>e', '<Cmd>Vtx toggle<CR>', { desc = 'File tree' })
vim.keymap.set('n', '<leader>E', '<Cmd>Vtx find<CR>', { desc = 'Show the current file in the tree' })
```

Disable netrw if you want the tree to open folders: `vim.g.loaded_netrwPlugin = 1`.

## Usage

### Commands

| Command | What |
|---|---|
| `:Vtx` / `:Vtx toggle` | Show or hide the tree |
| `:Vtx open [dir]` | Show the tree and focus it |
| `:Vtx hide` | Collapse to the rail |
| `:Vtx close` | Close the tree and the rail |
| `:Vtx find [file]` | Show the tree with the file (default: current buffer) selected |
| `:Vtx refresh` | Reload folders, git status and diagnostics |
| `:Vtx collapse` | Collapse all folders |
| `:Vtx filter [text]` | Show only matching files (asks without text) |
| `:Vtx root [dir]` | Show a folder (default: working directory) |

### Mouse

| Gesture | What |
|---|---|
| Click | Open a file, expand or collapse a folder |
| Middle click | Open to the side |
| Right click | Actions menu (on empty space: folder actions) |
| Ctrl+click | Add to or remove from the selection |
| Shift+click | Select a range |
| Drag onto a folder | Move or copy there (asks first) |
| Drag onto a window | Open the files in that window |
| Click the root name | Show a parent folder, the working directory or another folder |
| Click the rail | Show the tree |

### Keys

`g?` lists the keys, `.` opens the actions menu.

| Key | Action |
|---|---|
| `<CR>` `o` | Open file / toggle folder |
| `<Tab>` | Open file, stay in the tree |
| `<C-v>` `<C-x>` `<C-t>` | Open to the side / below / in a new tab |
| `l` `h` | Expand / collapse (or go to the parent) |
| `<BS>` | Collapse the parent folder |
| `a` `A` | New file / new folder |
| `r` `<F2>` | Rename |
| `d` `<Del>` / `D` | Delete (trash or permanently) / delete permanently |
| `x` `c` `p` | Cut / copy / paste |
| `y` `Y` `gy` | Copy name / relative path / absolute path |
| `s` | Open with the system app |
| `m` / `<Esc>` | Select / clear the selection, else the filter |
| `f` | Filter the tree as you type (`<CR>` keeps it, `<Esc>` ends it) |
| `R` | Refresh |
| `W` `E` | Collapse all / expand all below |
| `H` `I` | Toggle dotfiles / git-ignored files |
| `-` `<C-]>` | Show the parent folder / show only this folder |
| `]c` `[c` | Next / previous git change |
| `gd` `gh` | Changes / history in vimdiffx |
| `q` | Hide |

In visual mode, cut, copy, delete, copy paths and select act on the selected lines.

## Configuration

Defaults:

```lua
require('vimtreex').setup({
  width = 30,
  rail = true,                -- hiding leaves a clickable strip; false: hiding closes
  side = 'left',              -- 'left' | 'right'
  follow = true,              -- reveal the current file
  sync_cwd = true,            -- :cd changes the root
  hijack_directories = true,  -- `nvim dir`, `:edit dir` open the tree
  group_empty = true,         -- a/b/c for single-folder chains
  indent_markers = false,     -- │ guides
  filters = {
    dotfiles = false,         -- hide names starting with a dot (toggle: H)
    gitignored = true,        -- hide git-ignored files (toggle: I)
    custom = { '^%.git$' },   -- Lua patterns matched against names
  },
  git = { enabled = true, cmd = 'git' },
  diagnostics = { enabled = true, min_severity = vim.diagnostic.severity.WARN },
  icons = {
    enabled = true,           -- Nerd Font icons; false: plain glyphs
    provider = 'auto',        -- 'auto' | 'mini' | 'devicons' | 'builtin'
  },
  glyphs = {},                -- override arrows, folder icons, git letters, buttons
  mouse = {
    enabled = true,
    open_on_click = true,     -- false: click selects, double click opens
    hover = true,             -- highlight the line under the pointer
    drag_drop = true,
    confirm_drop = true,
  },
  watch = true,               -- refresh on file system changes
  trash_cmd = nil,            -- e.g. { 'trash' }; the paths are appended
  keymaps = {},               -- action = 'key' | { 'keys' } | false
})
```

Keymaps are per action: `keymaps = { delete = '<Del>', delete_permanent = false, terminal = 'T' }`. Actions without a default key: `duplicate`, `reveal`, `terminal`, `find_files`, `root_menu`.

Highlight groups start with `Vimtreex` (`:h vimtreex-highlights`).

`require('vimtreex').button()` returns a clickable statusline/tabline segment that toggles the tree.

## Development

```sh
nvim --headless --clean -l tests/run.lua              # every spec
nvim --headless --clean -l tests/run.lua mouse_spec   # one file
nvim --headless --clean -l tests/run.lua "" "rename"  # tests whose name contains "rename"
```

`scripts/gen_icons.lua` regenerates `lua/vimtreex/icon_data.lua` from nvim-web-devicons.

## License

MIT. The built-in icon table comes from [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) (MIT).
