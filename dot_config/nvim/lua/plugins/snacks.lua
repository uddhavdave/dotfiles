return {
  {
    "folke/snacks.nvim",
    init = function()
      -- herdr panes can inherit ZELLIJ* vars from the shell that started the server;
      -- snacks would then treat herdr as zellij and disable images.
      -- Needs herdr server >= 0.9.2 (panes answer XTVERSION as libghostty and accept t=f).
      if vim.env.HERDR_PANE_ID then
        vim.env.SNACKS_ZELLIJ = "0"
      end
    end,
    keys = {
      { "<C-`>", function() Snacks.terminal() end, mode = { "n", "t" }, desc = "Toggle Terminal" },
    },
    opts = {
      image = {
        enabled = true,
        doc = {
          inline = true,
          float = true,
          -- caps in cells; images are never upscaled past their PNG size, and never exceed the window
          max_width = 200,
          max_height = 60,
        },
        convert = {
          -- render mermaid at 3x (default: terminal scale, 2 here) so diagrams have more pixels to fill.
          -- Cache is keyed by source, not args: after changing this, `rm -rf ~/.cache/nvim/snacks/image`.
          mermaid = function()
            local theme = vim.o.background == "light" and "neutral" or "dark"
            return { "-i", "{src}", "-o", "{file}", "-b", "transparent", "-t", theme, "-s", "3" }
          end,
        },
      },
      terminal = {
        win = {
          position = "float",
        },
      },
    },
  },
}