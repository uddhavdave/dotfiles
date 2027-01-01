return {
  "dhananjaylatkar/notes.nvim",
  dependencies = {
    {
      "nvim-mini/mini.pick",
      version = false,
      config = function()
        require("mini.pick").setup()
      end,
    },
  },
  opts = {
    root = vim.fn.expand("~/Documents/notes/"),
    picker = "mini-pick",
  },
  keys = {
    { "<leader>mn", "<cmd>NotesNew<cr>", desc = "Create note" },
    { "<leader>mf", "<cmd>NotesFind<cr>", desc = "Find notes" },
    { "<leader>mg", "<cmd>NotesGrep<cr>", desc = "Grep notes" },
  },
}
