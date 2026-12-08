local Config = require("super_lazy.config")
local Source = require("super_lazy.source")
local Util = require("super_lazy.util")

local M = {}

-- This function is a direct copy of the internals of lazy.view.render.details
local function insert_lazy_props(self, props, plugin)
  local LazyGit = require("lazy.manage.git")
  local LazyUtil = require("lazy.util")

  table.insert(props, { "dir", plugin.dir, "LazyDir" })
  if plugin.url then
    table.insert(props, { "url", (plugin.url:gsub("%.git$", "")), "LazyUrl" })
  end

  local git = LazyGit.info(plugin.dir, true)
  if git then
    git.branch = git.branch or LazyGit.get_branch(plugin)
    if git.version then
      table.insert(props, { "version", tostring(git.version) })
    end
    if git.tag then
      table.insert(props, { "tag", git.tag })
    end
    if git.branch then
      table.insert(props, { "branch", git.branch })
    end
    if git.commit then
      table.insert(props, { "commit", git.commit:sub(1, 7), "LazyCommit" })
    end
  end

  local rocks = require("lazy.pkg.rockspec").deps(plugin)
  if rocks then
    table.insert(props, { "rocks", vim.inspect(rocks) })
  end

  if LazyUtil.file_exists(plugin.dir .. "/README.md") then
    table.insert(props, { "readme", "README.md" })
  end
  LazyUtil.ls(plugin.dir .. "/doc", function(path, name)
    if name:sub(-3) == "txt" then
      local data = LazyUtil.read_file(path)
      local tag = data:match("%*(%S-)%*")
      if tag then
        table.insert(props, { "help", "|" .. tag .. "|" })
      end
    end
  end)

  for handler in pairs(plugin._.handlers or {}) do
    table.insert(props, {
      handler,
      function()
        self:handlers(plugin, handler)
      end,
    })
  end
end

--- Redraws the Lazy window, if it's open, so the details view picks up the source index.
local function refresh_lazy_view()
  local ok, View = pcall(require, "lazy.view")
  if ok and View.visible and View.visible() and View.view then
    View.view:update()
  end
end

function M.setup_hooks()
  -- The index is otherwise only built when lockfiles are written, which no longer happens on
  -- most startups, so build it when the Lazy UI first opens and redraw once it's ready.
  if not Source.get_index() then
    local index_ok, index_err = pcall(Source.ensure_index, function()
      vim.schedule(refresh_lazy_view)
    end)
    if not index_ok and Config.options.debug then
      Util.notify("Failed to build source index: " .. tostring(index_err), vim.log.levels.WARN)
    end
  end

  local ok, err = pcall(function()
    local render = require("lazy.view.render")
    local original_details = render.details

    render.details = function(self, plugin)
      -- Wrap custom logic in error handling, fall back to original if it fails
      local custom_ok, custom_err = pcall(function()
        -- Build props array like the original function does
        local props = {}

        -- Add our source information at the top
        local repo_path, parent, source_err = Source.get_plugin_source(plugin.name)
        local source_info = Source.get_index() and "unknown" or "indexing..."
        if not source_err then
          if parent then
            source_info = repo_path .. " (" .. parent .. ")"
          else
            source_info = repo_path
          end
        end
        table.insert(props, { "source", source_info, "LazyReasonEvent" })

        -- Put in all the same properties as the original details function
        insert_lazy_props(self, props, plugin)

        self:props(props, { indent = 6 })
        self:nl()
      end)

      if not custom_ok then
        if Config.options.debug then
          Util.notify("Error in UI details hook: " .. tostring(custom_err), vim.log.levels.WARN)
        end
        -- Fall back to original details function if custom details logic fails
        original_details(self, plugin)
      end
    end
  end)

  if not ok and Config.options.debug then
    Util.notify("Failed to setup UI hooks: " .. tostring(err), vim.log.levels.WARN)
  end
end

return M
