-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

vim.keymap.set("v", "<leader>yr", function()
  local file = vim.fn.expand("%")
  local start_line = vim.fn.line("v")
  local end_line = vim.fn.line(".")

  if start_line > end_line then
    start_line, end_line = end_line, start_line
  end

  local ref = file .. ":" .. start_line .. "-" .. end_line

  vim.fn.setreg("+", ref)
  print("Copied reference: " .. ref)
end, { desc = "Copy code range reference" })

if vim.env.HERDR_PANE_ID and vim.env.HERDR_PANE_ID ~= "" then
  local function navigate(wincmd, direction)
    local previous_window = vim.api.nvim_get_current_win()
    vim.cmd("wincmd " .. wincmd)
    if vim.api.nvim_get_current_win() ~= previous_window then
      return
    end

    local herdr = vim.env.HERDR_BIN_PATH
    if not herdr or herdr == "" then
      herdr = "herdr"
    end

    vim.fn.system({
      herdr,
      "pane",
      "focus",
      "--direction",
      direction,
      "--pane",
      vim.env.HERDR_PANE_ID,
    })
  end

  local function map(lhs, wincmd, direction, description)
    vim.keymap.set("n", lhs, function()
      navigate(wincmd, direction)
    end, { silent = true, noremap = true, desc = description })
  end

  map("<C-h>", "h", "left", "Navigate left (vim/herdr)")
  map("<C-j>", "j", "down", "Navigate down (vim/herdr)")
  map("<C-k>", "k", "up", "Navigate up (vim/herdr)")
  map("<C-l>", "l", "right", "Navigate right (vim/herdr)")
elseif not (vim.env.ZELLIJ and vim.env.ZELLIJ ~= "") then
  -- No multiplexer owns these chords. Plain window moves; never call zellij.
  vim.keymap.set("n", "<C-h>", "<C-w>h", { silent = true, desc = "navigate left" })
  vim.keymap.set("n", "<C-j>", "<C-w>j", { silent = true, desc = "navigate down" })
  vim.keymap.set("n", "<C-k>", "<C-w>k", { silent = true, desc = "navigate up" })
  vim.keymap.set("n", "<C-l>", "<C-w>l", { silent = true, desc = "navigate right" })
end
