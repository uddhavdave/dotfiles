-- Bridge between Neovim and an omp agent running in the same herdr tab.
--
-- Neovim listens on a socket derived from HERDR_TAB_ID; the omp extension
-- (~/.omp/agent/extensions/nvim-bridge.ts) computes the same path and calls
-- `context_json()` / `goto_json()` through `nvim --server <sock> --remote-expr`.
-- The first Neovim in a tab owns the socket; later ones in the same tab skip it.

local M = {}

local uv = vim.uv or vim.loop
local ns = vim.api.nvim_create_namespace("herdr_omp_goto")
local MAX_SELECTION_CHARS = 4000
local MAX_BUFFERS = 20
local FLASH_MS = 5000

local function socket_path()
  local tab = vim.env.HERDR_TAB_ID
  if not tab or tab == "" then
    return nil
  end
  local dir = (vim.env.TMPDIR or "/tmp"):gsub("/+$", "") .. "/herdr-nvim"
  return dir .. "/" .. tab:gsub("[^%w_-]", "-") .. ".sock", dir
end

function M.setup()
  local path, dir = socket_path()
  if not path or vim.tbl_contains(vim.fn.serverlist(), path) then
    return
  end
  vim.fn.mkdir(dir, "p", "0700")
  if uv.fs_stat(path) then
    local ok, chan = pcall(vim.fn.sockconnect, "pipe", path, { rpc = true })
    if ok and chan > 0 then
      vim.fn.chanclose(chan) -- live socket: another Neovim in this tab owns it
      return
    end
    os.remove(path) -- stale socket left by a crashed Neovim
  end
  if pcall(vim.fn.serverstart, path) then
    M.socket = path
  end
end

local function is_file_buf(buf)
  return vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= ""
end

-- Window the user is "looking at": the current one if it shows a file, else the
-- first non-floating window in this tabpage that does (skips explorers, pickers).
local function target_win()
  local cur = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(cur).relative == "" and is_file_buf(vim.api.nvim_win_get_buf(cur)) then
    return cur
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative == "" and is_file_buf(vim.api.nvim_win_get_buf(win)) then
      return win
    end
  end
  return nil
end

-- Live selection when the target window is in visual mode; otherwise the last
-- visual selection, but only while the cursor is still inside it (the user just
-- pressed <Esc>), so an old selection does not ride along forever.
local function selection(win, buf)
  local mode = vim.api.nvim_get_mode().mode
  local active = win == vim.api.nvim_get_current_win() and (mode == "v" or mode == "V" or mode == "\22")
  local s, e, vmode
  if active then
    s, e, vmode = vim.fn.getpos("v"), vim.fn.getpos("."), mode
  else
    local marks = vim.api.nvim_win_call(win, function()
      return { vim.fn.getpos("'<"), vim.fn.getpos("'>") }
    end)
    s, e, vmode = marks[1], marks[2], vim.fn.visualmode()
    local cursor_line = vim.api.nvim_win_get_cursor(win)[1]
    if s[2] == 0 or e[2] == 0 or cursor_line < math.min(s[2], e[2]) or cursor_line > math.max(s[2], e[2]) then
      return nil
    end
  end
  s[1], e[1] = buf, buf
  if s[2] > e[2] or (s[2] == e[2] and s[3] > e[3]) then
    s, e = e, s
  end
  local ok, lines = pcall(vim.fn.getregion, s, e, { type = vmode ~= "" and vmode or "v" })
  local text = ok and table.concat(lines, "\n") or nil
  local truncated = false
  if text and #text > MAX_SELECTION_CHARS then
    text, truncated = text:sub(1, MAX_SELECTION_CHARS), true
  end
  return {
    active = active,
    mode = vmode == "V" and "line" or vmode == "\22" and "block" or "char",
    start_line = s[2],
    start_col = s[3],
    end_line = e[2],
    end_col = e[3],
    text = text,
    truncated = truncated,
  }
end

function M.context()
  local win = target_win()
  local ctx = { cwd = vim.fn.getcwd(), pane_id = vim.env.HERDR_PANE_ID, mode = vim.api.nvim_get_mode().mode }
  if not win then
    return ctx
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local cursor = vim.api.nvim_win_get_cursor(win)
  ctx.file = vim.api.nvim_buf_get_name(buf)
  ctx.filetype = vim.bo[buf].filetype
  ctx.modified = vim.bo[buf].modified
  ctx.line, ctx.col = cursor[1], cursor[2] + 1
  ctx.line_count = vim.api.nvim_buf_line_count(buf)
  ctx.visible = vim.api.nvim_win_call(win, function()
    return { top = vim.fn.line("w0"), bottom = vim.fn.line("w$") }
  end)
  ctx.selection = selection(win, buf)
  ctx.diagnostics = vim.tbl_map(function(d)
    return { line = d.lnum + 1, severity = vim.diagnostic.severity[d.severity], message = d.message }
  end, vim.diagnostic.get(buf, { lnum = cursor[1] - 1 }))
  ctx.buffers = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= buf and vim.bo[b].buflisted and is_file_buf(b) then
      table.insert(ctx.buffers, vim.api.nvim_buf_get_name(b))
      if #ctx.buffers >= MAX_BUFFERS then
        break
      end
    end
  end
  return ctx
end

function M.context_json()
  return vim.json.encode(M.context())
end

-- opts: { file = abs path, line = 1-based, col? = 1-based, end_line? }
function M.goto(opts)
  local win = target_win() or vim.api.nvim_get_current_win()
  vim.api.nvim_set_current_win(win)
  local path = vim.fn.fnamemodify(opts.file, ":p")
  if vim.api.nvim_buf_get_name(0) ~= path then
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  end
  vim.cmd("normal! m'") -- jumplist entry: <C-o> returns to where the user was
  local buf = vim.api.nvim_get_current_buf()
  local count = vim.api.nvim_buf_line_count(buf)
  local line = math.max(1, math.min(opts.line or 1, count))
  local end_line = math.max(line, math.min(opts.end_line or line, count))
  vim.api.nvim_win_set_cursor(win, { line, math.max(0, (opts.col or 1) - 1) })
  vim.cmd(end_line > line and "normal! zt" or "normal! zz")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
    end_row = end_line,
    end_col = 0,
    hl_group = "Visual",
    hl_eol = true,
    strict = false,
  })
  vim.defer_fn(function()
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end, FLASH_MS)
  vim.cmd("redraw")
  return { file = path, line = line, end_line = end_line, pane_id = vim.env.HERDR_PANE_ID }
end

function M.goto_json(json)
  return vim.json.encode(M.goto(vim.json.decode(json)))
end

return M
