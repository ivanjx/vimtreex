-- One-line floating input placed over the tree (new file, rename): Enter accepts, Esc or clicking elsewhere cancels
local M = {}

---@class vimtreex.InputOpts
---@field title string
---@field default string?
---@field cursor integer? byte column the cursor starts at (default: end of the text)
---@field win integer? window to place the input in
---@field lnum integer? line of `win` the input covers (default: centered on the editor)
---@field below boolean? place it below `lnum` instead of over it

---@param opts vimtreex.InputOpts
---@param cb fun(value: string) called with the trimmed text unless cancelled or empty
function M.open(opts, cb)
  local default = opts.default or ''
  local buf = vim.api.nvim_create_buf(false, true)

  vim.bo[buf].bufhidden = 'wipe'
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { default })

  local width = math.max(30, vim.api.nvim_strwidth(default) + 4, vim.api.nvim_strwidth(opts.title) + 4)
  local cfg = { relative = 'editor', height = 1, width = width, style = 'minimal', border = 'rounded', zindex = 250 }
  local pos = opts.win and vim.api.nvim_win_is_valid(opts.win) and opts.lnum and vim.fn.screenpos(opts.win, opts.lnum, 1)

  if pos and pos.row > 0 then
    local col = vim.fn.win_screenpos(opts.win)[2] - 1

    cfg.width = math.max(width, vim.api.nvim_win_get_width(opts.win) - 2)
    cfg.row = pos.row - (opts.below and 1 or 2)
    cfg.col = col
  else
    cfg.row = math.floor((vim.o.lines - 3) / 2)
    cfg.col = math.floor((vim.o.columns - width) / 2)
  end

  cfg.width = math.min(cfg.width, vim.o.columns - 2)
  cfg.title = ' ' .. opts.title .. ' '

  local win = vim.api.nvim_open_win(buf, true, cfg)
  local done = false

  local function finish(value)
    if done then
      return
    end

    done = true
    vim.cmd.stopinsert()
    pcall(vim.api.nvim_win_close, win, true)

    if value then
      value = vim.trim(value)

      if value ~= '' then
        vim.schedule(function()
          cb(value)
        end)
      end
    end
  end

  local function accept()
    finish(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or '')
  end

  local function cancel()
    finish(nil)
  end

  for _, mode in ipairs({ 'i', 'n' }) do
    vim.keymap.set(mode, '<CR>', accept, { buffer = buf, nowait = true })
    vim.keymap.set(mode, '<Esc>', cancel, { buffer = buf, nowait = true })
    vim.keymap.set(mode, '<C-c>', cancel, { buffer = buf, nowait = true })
  end

  vim.keymap.set('n', 'q', cancel, { buffer = buf, nowait = true })

  vim.api.nvim_create_autocmd('WinLeave', {
    buffer = buf,
    once = true,
    callback = cancel,
  })

  local col = opts.cursor or #default

  if col >= #default then
    vim.cmd('startinsert!')
  else
    vim.api.nvim_win_set_cursor(win, { 1, col })
    vim.cmd.startinsert()
  end
end

return M
