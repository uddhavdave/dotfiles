return {
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "gitcommit" },
    opts = {
      file_types = { "markdown", "gitcommit" },
      heading = {
        icons = { "󰲡 ", "󰲣 ", "󰲥 ", "󰲧 ", "󰲩 ", "󰲫 " },
        width = "full",
      },
      code = {
        width = "full",
        left_pad = 2,
        right_pad = 2,
        border = "thin",
      },
      checkbox = {
        enabled = true,
      },
      pipe_table = {
        preset = "round",
      },
      latex = {
        enabled = false,
      },
    },
  },
}
