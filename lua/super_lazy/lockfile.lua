local M = {}

local function get_cache_dir()
  return vim.fn.stdpath("data") .. "/super_lazy"
end

local function get_cache_file()
  return get_cache_dir() .. "/original_lockfile.json"
end

local function get_sync_state_file()
  return get_cache_dir() .. "/last_synced_main_lockfile.json"
end

function M.read(path)
  if vim.fn.filereadable(path) == 0 then
    return {}
  end

  local content = vim.fn.readfile(path)
  local json_str = table.concat(content, "\n")

  local ok, decoded = pcall(vim.json.decode, json_str)
  if not ok or type(decoded) ~= "table" then
    return {}
  end

  return decoded
end

local ENTRY_FIELDS = { "branch", "commit", "source" }

-- Serialize lockfile data exactly like lazy.nvim does (one entry per line, sorted)
function M.encode(data)
  local names = vim.tbl_keys(data)
  table.sort(names)

  if #names == 0 then
    return "{\n}\n"
  end

  local lines = {}
  for _, name in ipairs(names) do
    local info = data[name]
    if type(info) ~= "table" then
      error(("invalid lockfile entry for %q: expected table, got %s"):format(name, type(info)))
    end
    local fields = {}
    for _, field in ipairs(ENTRY_FIELDS) do
      -- Skip missing fields: %q would otherwise emit a bare `nil`, which is invalid JSON
      if type(info[field]) == "string" then
        table.insert(fields, ("%q: %q"):format(field, info[field]))
      end
    end
    table.insert(lines, ("  %q: { %s }"):format(name, table.concat(fields, ", ")))
  end
  return "{\n" .. table.concat(lines, ",\n") .. "\n}\n"
end

function M.write(path, data)
  -- Write through symlinks (e.g. stow-managed dotfiles) instead of replacing them
  path = vim.fn.resolve(path)
  local dir = vim.fn.fnamemodify(path, ":h")
  vim.fn.mkdir(dir, "p")

  -- Encode fully before touching the file, then write to a temp file and rename it
  -- into place, so a failure can never leave a truncated or half-written lockfile
  local content = M.encode(data)
  local tmp_path = path .. ".super_lazy.tmp"
  local f = assert(io.open(tmp_path, "wb"))
  local write_ok, write_err = f:write(content)
  f:close()
  if not write_ok then
    os.remove(tmp_path)
    error("failed to write " .. tmp_path .. ": " .. tostring(write_err))
  end
  local rename_ok, rename_err = os.rename(tmp_path, path)
  if not rename_ok then
    os.remove(tmp_path)
    error("failed to replace " .. path .. ": " .. tostring(rename_err))
  end
end

-- Path of lazy.nvim's main lockfile (the one tracked in the main config repo)
local function get_main_lockfile_path()
  local ok, LazyConfig = pcall(require, "lazy.core.config")
  if ok and LazyConfig.options and LazyConfig.options.lockfile then
    return LazyConfig.options.lockfile
  end
  return vim.fn.stdpath("config") .. "/lazy-lock.json"
end

local function git(dir, args)
  local cmd = { "git", "-C", dir }
  vim.list_extend(cmd, args)
  local result = vim.fn.system(cmd)
  if vim.v.shell_error ~= 0 then
    return nil
  end
  return result
end

local function get_current_commit(lockfile_dir)
  local result = git(lockfile_dir, { "rev-parse", "HEAD" })
  return result and vim.trim(result) or nil
end

local function get_from_git(lockfile_path)
  local lockfile_dir = vim.fn.fnamemodify(lockfile_path, ":h")
  if not git(lockfile_dir, { "rev-parse", "--git-dir" }) then
    return nil
  end

  -- "./" makes the path relative to lockfile_dir rather than the repo root, so this
  -- also works when the config lives in a subdirectory of a larger (e.g. dotfiles) repo
  local result = git(lockfile_dir, { "show", "HEAD:./" .. vim.fn.fnamemodify(lockfile_path, ":t") })
  if not result then
    return nil
  end

  local ok, lockfile_data = pcall(vim.json.decode, result)
  if ok and type(lockfile_data) == "table" then
    return lockfile_data
  end

  return nil
end

local function cache_lockfile(path, commit, lockfile)
  local cache_dir = get_cache_dir()
  local cache_file = get_cache_file()
  vim.fn.mkdir(cache_dir, "p")

  local cache_data = {
    timestamp = os.time(),
    path = path,
    commit = commit,
    lockfile = lockfile,
  }

  local encoded = vim.json.encode(cache_data)
  vim.fn.writefile(vim.split(encoded, "\n"), cache_file)

  return true
end

M.main_lockfile_path = get_main_lockfile_path

local function hash_file(path)
  if vim.fn.filereadable(path) == 0 then
    return nil
  end
  return vim.fn.sha256(table.concat(vim.fn.readfile(path, "b"), "\n"))
end

-- Record the main lockfile's current contents as "already split by super_lazy"
function M.mark_synced()
  local path = vim.fn.fnamemodify(get_main_lockfile_path(), ":p")
  vim.fn.mkdir(get_cache_dir(), "p")
  local encoded = vim.json.encode({ path = path, hash = hash_file(path) })
  vim.fn.writefile({ encoded }, get_sync_state_file())
end

-- True if the main lockfile changed since super_lazy last finished a sync
-- (e.g. lazy.nvim wrote it during bootstrap, before our hooks were installed)
function M.changed_since_sync()
  local path = vim.fn.fnamemodify(get_main_lockfile_path(), ":p")
  local state_file = get_sync_state_file()
  if vim.fn.filereadable(state_file) == 1 then
    local ok, state = pcall(vim.json.decode, table.concat(vim.fn.readfile(state_file), "\n"))
    if ok and type(state) == "table" and state.path == path then
      return state.hash ~= hash_file(path)
    end
  end
  return true
end

-- True if the main lockfile differs from git HEAD (or git can't tell us)
function M.dirty_in_git()
  local path = vim.fn.fnamemodify(get_main_lockfile_path(), ":p")
  local dir = vim.fn.fnamemodify(path, ":h")
  if not git(dir, { "rev-parse", "--git-dir" }) then
    return true
  end
  git(dir, { "diff", "--quiet", "HEAD", "--", path })
  -- exit 0 = clean; 1 = modified; anything else (e.g. no HEAD yet) = treat as dirty
  return vim.v.shell_error ~= 0
end

-- Returns the main lockfile as committed at git HEAD (cached per commit), or nil
function M.get_cached()
  local lockfile_path = vim.fn.fnamemodify(get_main_lockfile_path(), ":p")
  local current_commit = get_current_commit(vim.fn.fnamemodify(lockfile_path, ":h"))
  local cache_file = get_cache_file()
  if current_commit and vim.fn.filereadable(cache_file) == 1 then
    local cache_content = vim.fn.readfile(cache_file)
    local ok, cache_data = pcall(vim.json.decode, table.concat(cache_content, "\n"))

    if
      ok
      and type(cache_data) == "table"
      and cache_data.path == lockfile_path
      and cache_data.commit == current_commit
      and cache_data.lockfile
    then
      return cache_data.lockfile
    end
  end

  local from_git = get_from_git(lockfile_path)
  if from_git then
    cache_lockfile(lockfile_path, current_commit, from_git)
    return from_git
  end

  return nil
end

function M.clear_cache()
  local cache_file = get_cache_file()
  pcall(vim.fn.delete, cache_file)
end

return M
