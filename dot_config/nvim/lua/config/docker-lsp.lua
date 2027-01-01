-- docker-lsp.lua
-- Runs rust-analyzer (and other LSPs) inside a claude-agent docker container,
-- and rewrites file URIs so the host nvim sees host paths while the LSP sees
-- container paths.
--
-- Container name is derived the same way as start-claude-agent.sh:
--   name = lowercased basename, non-[a-z0-9-] -> '-'
--   hash = first 4 chars of md5(lowercased full path)
--   container = claude-agent-{name}-{hash}
--
-- The container always bind-mounts the host worktree at /workspace, so we
-- translate <host_root>/... <-> /workspace/... in both directions.

local M = {}

-- ---------------------------------------------------------------------------
-- Container detection
-- ---------------------------------------------------------------------------

---@param path string
---@return string
local function md5_lower(path)
  -- Match start-claude-agent.sh exactly:
  --   echo "$WORKSPACE_DIR" | tr '[:upper:]' '[:lower:]' | md5 | cut -c1-4
  -- `echo` appends a newline, so we feed "<lowercased>\n" via stdin.
  local input = path:lower() .. "\n"
  local out = vim.fn.system({ "bash", "-c", "md5 2>/dev/null || md5sum | cut -d' ' -f1" }, input)
  if vim.v.shell_error ~= 0 then return "" end
  return (out:gsub("%s+", "")):sub(1, 4)
end

---@param worktree string absolute host path to the worktree root
---@return string container_name
function M.container_name(worktree)
  local base = vim.fn.fnamemodify(worktree, ":t"):lower()
  base = base:gsub("[^a-z0-9%-]", "-")
  local hash = md5_lower(worktree)
  return string.format("claude-agent-%s-%s", base, hash)
end

---@param name string
---@return boolean
function M.container_running(name)
  local out = vim.fn.system({ "docker", "ps", "--format", "{{.Names}}", "--filter", "name=^" .. name .. "$" })
  if vim.v.shell_error ~= 0 then return false end
  for line in out:gmatch("[^\r\n]+") do
    if line == name then return true end
  end
  return false
end

-- ---------------------------------------------------------------------------
-- Path translation
-- ---------------------------------------------------------------------------

local CONTAINER_ROOT = "/workspace"
local CONTAINER_CARGO = "/home/user/.cargo"

---@param host_root string absolute host path (no trailing slash)
---@param host_cargo? string absolute host cargo home path (optional, auto-detected)
local function make_translators(host_root, host_cargo)
  host_cargo = host_cargo or os.getenv("CARGO_HOME") or (os.getenv("HOME") .. "/.cargo")
  
  local host_uri = vim.uri_from_fname(host_root)            -- file:///Users/.../foo
  local cont_uri = "file://" .. CONTAINER_ROOT              -- file:///workspace
  local host_cargo_uri = vim.uri_from_fname(host_cargo)     -- file:///Users/uddhav/.cargo
  local cont_cargo_uri = "file://" .. CONTAINER_CARGO       -- file:///home/user/.cargo

  local function host_to_container(s)
    if type(s) ~= "string" then return s end
    -- URIs first (more specific), then raw paths. Check cargo before workspace
    -- (in case someone's cargo is nested under workspace, though unlikely).
    s = s:gsub(vim.pesc(host_cargo_uri), cont_cargo_uri)
    s = s:gsub(vim.pesc(host_cargo), CONTAINER_CARGO)
    s = s:gsub(vim.pesc(host_uri), cont_uri)
    s = s:gsub(vim.pesc(host_root), CONTAINER_ROOT)
    return s
  end

  local function container_to_host(s)
    if type(s) ~= "string" then return s end
    -- Translate cargo registry/git paths AND workspace paths
    s = s:gsub(vim.pesc(cont_cargo_uri), host_cargo_uri)
    s = s:gsub(vim.pesc(CONTAINER_CARGO), host_cargo)
    s = s:gsub(vim.pesc(cont_uri), host_uri)
    s = s:gsub(vim.pesc(CONTAINER_ROOT), host_root)
    return s
  end

  return host_to_container, container_to_host
end

-- Recursively deep-copy a value while applying `fn` to every string.
-- Used to rewrite URIs/paths inside LSP request/response payloads WITHOUT
-- mutating the original table (callers like nvim retain references to the
-- payload tables and read them back later).
local function transform(value, fn, seen)
  if type(value) == "string" then
    return fn(value)
  elseif type(value) == "table" then
    seen = seen or {}
    if seen[value] then return seen[value] end
    local out = {}
    seen[value] = out
    for k, v in pairs(value) do
      out[transform(k, fn, seen)] = transform(v, fn, seen)
    end
    -- Preserve metatable (e.g. cjson arrays) so empty arrays don't become objects
    local mt = getmetatable(value)
    if mt then setmetatable(out, mt) end
    return out
  end
  return value
end

-- ---------------------------------------------------------------------------
-- Custom RPC dispatcher: docker exec + URI rewriting
-- ---------------------------------------------------------------------------

---@param container string
---@param host_root string
---@param server_cmd string[] command to run *inside* the container, e.g. {"rust-analyzer"}
---@return fun(dispatchers: vim.lsp.rpc.Dispatchers): vim.lsp.rpc.PublicClient
function M.make_cmd(container, host_root, server_cmd)
  local host_to_container, container_to_host = make_translators(host_root)

  local docker_cmd = { "docker", "exec", "-i", container }
  for _, a in ipairs(server_cmd) do
    table.insert(docker_cmd, a)
  end

  return function(dispatchers)
    -- Wrap dispatchers so messages coming FROM the server get container->host
    local wrapped = vim.deepcopy(dispatchers) or {}

    local orig_notification = dispatchers.notification
    wrapped.notification = function(method, params)
      params = transform(params, container_to_host)
      if orig_notification then return orig_notification(method, params) end
    end

    local orig_server_request = dispatchers.server_request
    wrapped.server_request = function(method, params)
      params = transform(params, container_to_host)

      -- Special handling for client/registerCapability: rust-analyzer asks
      -- nvim to watch directories like /shared-target/debug/build/*/out which
      -- only exist inside the container. After URI translation those still
      -- point at container-only paths and libuv will fail with ENOENT.
      -- Filter them out so nvim only watches paths that exist on the host.
      if method == "client/registerCapability" and params and params.registrations then
        for _, reg in ipairs(params.registrations) do
          if reg.method == "workspace/didChangeWatchedFiles"
              and reg.registerOptions and reg.registerOptions.watchers then
            local kept = {}
            for _, w in ipairs(reg.registerOptions.watchers) do
              local gp = w.globPattern
              local base
              if type(gp) == "string" then
                base = gp
              elseif type(gp) == "table" then
                local b = gp.baseUri
                base = type(b) == "string" and b or (b and b.uri)
                if base then base = base:gsub("^file://", "") end
              end
              -- Keep the watcher if its path exists on the host filesystem.
              if base and vim.fn.isdirectory(base) == 1 or (base and vim.fn.filereadable(base) == 1) then
                table.insert(kept, w)
              end
            end
            reg.registerOptions.watchers = kept
          end
        end
      end

      if orig_server_request then return orig_server_request(method, params) end
      return nil, vim.lsp.rpc_response_error(vim.lsp.protocol.ErrorCodes.MethodNotFound)
    end

    -- Spawn the underlying RPC client (docker_cmd is the full argv list)
    local client = vim.lsp.rpc.start(docker_cmd, wrapped)

    -- Wrap outgoing requests/notifications to rewrite host->container
    local orig_request = client.request
    client.request = function(method, params, callback, notify_reply_callback)
      params = transform(params, host_to_container)
      local wrapped_cb = callback and function(err, result)
        result = transform(result, container_to_host)
        if err and err.data then err.data = transform(err.data, container_to_host) end
        return callback(err, result)
      end or nil
      return orig_request(method, params, wrapped_cb, notify_reply_callback)
    end

    local orig_notify = client.notify
    client.notify = function(method, params)
      params = transform(params, host_to_container)
      return orig_notify(method, params)
    end

    return client
  end
end

-- ---------------------------------------------------------------------------
-- High-level helper
-- ---------------------------------------------------------------------------

--- Walk up from `start_dir` looking for an ancestor whose derived container
--- name is currently running. Returns the worktree path and container name,
--- or nil if no ancestor matches.
---@param start_dir string
---@return string|nil worktree, string|nil container
function M.find_worktree(start_dir)
  local dir = start_dir:gsub("/+$", "")
  -- Reasonable bound to avoid runaway loops
  for _ = 1, 12 do
    if dir == "" or dir == "/" then break end
    local container = M.container_name(dir)
    if M.container_running(container) then
      return dir, container
    end
    local parent = vim.fn.fnamemodify(dir, ":h")
    if parent == dir then break end
    dir = parent
  end
  return nil, nil
end

--- Build a rustaceanvim/lspconfig-compatible `cmd` for the current buffer.
--- Returns nil if we're already inside the container (so nvim launches
--- rust-analyzer directly) or if no matching container is running.
---
---@param opts? { start_dir?: string, server?: string[], binary?: string, silent?: boolean }
---@return function|string[]|nil cmd, string|nil container, string|nil worktree
function M.rust_analyzer_cmd(opts)
  opts = opts or {}

  -- If we're inside the container, just run the binary directly.
  if vim.fn.filereadable("/.dockerenv") == 1 then
    return { opts.binary or "rust-analyzer" }, nil, nil
  end

  local start = opts.start_dir or vim.fn.getcwd()
  local worktree, container = M.find_worktree(start)
  if not worktree then
    if not opts.silent then
      vim.notify(
        "[docker-lsp] no running claude-agent container found for " .. start
          .. "; falling back to host rust-analyzer",
        vim.log.levels.WARN
      )
    end
    return nil, nil, nil
  end

  -- Verify we can actually exec into the container before returning the docker cmd.
  -- If docker exec fails (daemon down, permissions, etc.), fall back to host.
  local test = vim.fn.system({ "docker", "exec", container, "true" })
  if vim.v.shell_error ~= 0 then
    if not opts.silent then
      vim.notify(
        string.format("[docker-lsp] docker exec into %s failed (%s); falling back to host rust-analyzer",
          container, test:gsub("%s+$", "")),
        vim.log.levels.WARN
      )
    end
    return nil, nil, nil
  end

  local server = opts.server
      or { opts.binary or "/home/user/.local/share/nvim/mason/bin/rust-analyzer" }

  -- Verify the rust-analyzer binary exists inside the container
  local server_path = type(server) == "table" and server[1] or server
  local check = vim.fn.system({ "docker", "exec", container, "test", "-x", server_path })
  if vim.v.shell_error ~= 0 then
    if not opts.silent then
      vim.notify(
        string.format("[docker-lsp] rust-analyzer not found at %s in %s; falling back to host",
          server_path, container),
        vim.log.levels.WARN
      )
    end
    return nil, nil, nil
  end

  return M.make_cmd(container, worktree, server), container, worktree
end

return M
