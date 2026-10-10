return {
  {
    "swaits/zellij-nav.nvim",
    -- `zellij action` fails outside a Zellij session, and the plugin reports
    -- that as "zellij executable not found in path". Herdr panes navigate
    -- through keymaps.lua instead.
    enabled = function()
      if vim.env.HERDR_PANE_ID and vim.env.HERDR_PANE_ID ~= "" then
        return false
      end
      if vim.fn.filereadable("/.dockerenv") == 1 then
        return false
      end
      return vim.env.ZELLIJ ~= nil and vim.env.ZELLIJ ~= ""
    end,
    lazy = true,
    event = "VeryLazy",
    keys = {
      { "<c-h>", "<cmd>ZellijNavigateLeftTab<cr>", desc = "navigate left or tab" },
      { "<c-j>", "<cmd>ZellijNavigateDown<cr>", desc = "navigate down" },
      { "<c-k>", "<cmd>ZellijNavigateUp<cr>", desc = "navigate up" },
      { "<c-l>", "<cmd>ZellijNavigateRightTab<cr>", desc = "navigate right or tab" },
    },
    opts = {},
  },
}
