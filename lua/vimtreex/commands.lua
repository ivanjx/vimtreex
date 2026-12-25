local M = {}

local function api()
  return require('vimtreex')
end

---@type table<string, fun(arg: string?)>
local subcommands = {
  toggle = function()
    api().toggle()
  end,
  open = function(arg)
    api().open({ path = arg })
  end,
  hide = function()
    api().hide()
  end,
  close = function()
    api().close()
  end,
  find = function(arg)
    api().find(arg)
  end,
  refresh = function()
    api().refresh()
  end,
  collapse = function()
    require('vimtreex.actions').run('collapse_all')
  end,
  filter = function(arg)
    api().filter(arg)
  end,
  root = function(arg)
    api().set_root(arg or vim.fn.getcwd())
  end,
}

local with_path = { open = true, find = true, root = true }

function M.setup()
  vim.api.nvim_create_user_command('Vtx', function(opts)
    local sub = opts.fargs[1] or 'toggle'
    local fn = subcommands[sub]

    if not fn then
      require('vimtreex.util').error('Unknown subcommand: ' .. sub)
      return
    end

    -- Paths may have unescaped spaces (completion inserts them that way)
    local arg = opts.fargs[2] and vim.fn.expand(table.concat(opts.fargs, ' ', 2)) or nil
    fn(arg)
  end, {
    nargs = '*',
    desc = 'vimtreex file tree',
    complete = function(lead, line)
      local args = vim.split(line, '%s+', { trimempty = true })
      local count = #args - (line:match('%s$') and 0 or 1)

      if count <= 1 then
        return vim.tbl_filter(function(s)
          return s:find(lead, 1, true) == 1
        end, vim.tbl_keys(subcommands))
      end

      if with_path[args[2]] then
        return vim.fn.getcompletion(lead, 'file')
      end

      return {}
    end,
  })
end

return M
