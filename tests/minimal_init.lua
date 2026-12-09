-- Minimal init.lua for running tests with plenary

local plenary_dir = os.getenv("PLENARY_DIR") or "/tmp/plenary.nvim"
local super_lazy_dir = vim.fn.fnamemodify(vim.fn.resolve(debug.getinfo(1, "S").source:sub(2)), ":p:h:h")

vim.opt.rtp:append(plenary_dir)
vim.opt.rtp:append(super_lazy_dir)

vim.cmd("runtime! plugin/plenary.vim")

-- plenary runs each spec file in its own nvim process, all at once. Give each process its own
-- XDG dirs under the ones `make test` sets up, so specs can't overwrite each other's super_lazy
-- state (e.g. ops_spec recording a sync between init_spec's mark_synced() and setup()).
-- stdpath() reads these at call time; child processes inherit the base through the env.
for _, name in ipairs({ "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME" }) do
  local base_name = "SUPER_LAZY_TEST_BASE_" .. name
  local base = os.getenv(base_name) or os.getenv(name)
  if base then
    vim.env[base_name] = base
    vim.env[name] = base .. "/" .. vim.fn.getpid()
  end
end

-- Set up minimal lazy.nvim mock for testing
package.loaded["lazy.core.config"] = {
  options = { lockfile = "/tmp/lazy-lock.json" },
  plugins = {},
  spec = { disabled = {}, plugins = {} },
}

package.loaded["lazy.manage.git"] = {
  info = function(_dir, _refresh)
    return nil
  end,
  get_branch = function(_plugin)
    return "main"
  end,
}

package.loaded["lazy.manage.lock"] = {
  update = function()
    -- Mock update function
  end,
}

package.loaded["lazy.util"] = {
  file_exists = function(path)
    return vim.fn.filereadable(path) == 1
  end,
  ls = function(_dir, _callback)
    -- Mock ls function
  end,
  read_file = function(_path)
    return ""
  end,
}

package.loaded["lazy.pkg.rockspec"] = {
  deps = function(_plugin)
    return nil
  end,
}

package.loaded["lazy.view.render"] = {
  details = function(_self, _plugin)
    -- Mock details function
  end,
}
