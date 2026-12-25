local M = {}

-- Defaults link to standard groups so every colorscheme gives sensible colors; users override any of them
M.links = {
  VimtreexFolder = 'Directory',
  VimtreexFolderIcon = 'Directory',
  VimtreexFile = 'Normal',
  VimtreexArrow = 'NonText',
  VimtreexIndent = 'NonText',
  VimtreexSymlink = 'Comment',
  VimtreexEmpty = 'Comment',

  VimtreexCurrent = { bold = true },
  VimtreexSelected = 'Visual',
  VimtreexHover = 'CursorLine',
  VimtreexDropTarget = 'PmenuSel',
  VimtreexCut = 'Comment',
  VimtreexUnsaved = 'DiagnosticWarn',
  VimtreexFilter = 'Special',
  VimtreexMatch = 'Search',

  VimtreexGitModified = 'Changed',
  VimtreexGitRenamed = 'Changed',
  VimtreexGitDeleted = 'Removed',
  VimtreexGitAdded = 'Added',
  VimtreexGitUntracked = 'Added',
  VimtreexGitConflict = 'DiagnosticError',
  VimtreexGitIgnored = 'Comment',

  VimtreexDiagError = 'DiagnosticError',
  VimtreexDiagWarn = 'DiagnosticWarn',
  VimtreexDiagInfo = 'DiagnosticInfo',
  VimtreexDiagHint = 'DiagnosticHint',

  VimtreexWinbar = 'WinBar',
  VimtreexRoot = 'Title',
  VimtreexButton = 'WinBar',
  VimtreexRail = 'NonText',
  VimtreexRailButton = 'Title',

  VimtreexMenuKey = 'Special',
  VimtreexMenuDisabled = 'Comment',
}

function M.setup()
  for name, target in pairs(M.links) do
    local spec = type(target) == 'string' and { link = target } or vim.deepcopy(target)
    spec.default = true
    vim.api.nvim_set_hl(0, name, spec)
  end
end

return M
