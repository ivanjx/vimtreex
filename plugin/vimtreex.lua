if vim.g.loaded_vimtreex then
  return
end

vim.g.loaded_vimtreex = true

if vim.fn.has('nvim-0.11') == 0 then
  vim.notify('vimtreex needs Nvim 0.11 or newer', vim.log.levels.ERROR)
  return
end

-- Works with defaults; require('vimtreex').setup({...}) reconfigures
require('vimtreex')._init()
