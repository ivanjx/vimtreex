-- Worst diagnostic per file and folder
local config = require('vimtreex.config')
local util = require('vimtreex.util')

local M = {}

---@class vimtreex.Diag
---@field severity integer vim.diagnostic.severity (1 = error)
---@field count integer problems in the file (0 for folders)

---@type table<string, vimtreex.Diag>
local map = {}

function M.update()
  map = {}

  local opts = config.options.diagnostics

  if not opts.enabled then
    return
  end

  for _, d in ipairs(vim.diagnostic.get(nil, { severity = { min = opts.min_severity } })) do
    local path = util.buf_path(d.bufnr)

    if path then
      local key = util.key(path)
      local entry = map[key]

      if entry then
        entry.severity = math.min(entry.severity, d.severity)
        entry.count = entry.count + 1
      else
        map[key] = { severity = d.severity, count = 1 }
      end

      local parent = path

      while true do
        local next_parent = util.parent(parent)

        if next_parent == parent then
          break
        end

        parent = next_parent

        local pkey = util.key(parent)
        local dir = map[pkey]

        if dir and dir.severity <= d.severity then
          break -- already marked at least this badly, and so are its parents
        end

        map[pkey] = { severity = d.severity, count = dir and dir.count or 0 }
      end
    end
  end
end

---@param path string
---@return vimtreex.Diag?
function M.get(path)
  return map[util.key(path)]
end

return M
