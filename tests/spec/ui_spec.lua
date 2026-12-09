local ui = require("super_lazy.ui")

describe("ui module", function()
  describe("setup_hooks", function()
    it("should be a function", function()
      assert.is_function(ui.setup_hooks)
    end)

    it("should not error when called", function()
      -- This test verifies that setup_hooks can be called without crashing
      -- The actual hook setup requires lazy.nvim's render module which is mocked
      assert.has_no.errors(function()
        ui.setup_hooks()
      end)
    end)

    it("should handle missing lazy.view.render gracefully", function()
      -- Save original require
      local original_require = require

      -- Mock require to fail for lazy.view.render
      _G.require = function(name)
        if name == "lazy.view.render" then
          error("Module not found")
        end
        return original_require(name)
      end

      -- Should not throw error due to pcall protection
      assert.has_no.errors(function()
        ui.setup_hooks()
      end)

      -- Restore original require
      _G.require = original_require
    end)

    it("should hook into lazy.view.render.details", function()
      local original_require = require
      local render_module_accessed = false

      _G.require = function(name)
        if name == "lazy.view.render" then
          render_module_accessed = true
          return {
            details = function(_self, _plugin)
              -- Original details function
            end,
          }
        end
        return original_require(name)
      end

      ui.setup_hooks()

      _G.require = original_require

      -- The module should have been accessed
      assert.is_true(render_module_accessed)
    end)
  end)

  describe("details hook without a source index", function()
    local source = require("super_lazy.source")
    local config = require("super_lazy.config")
    local render = package.loaded["lazy.view.render"]
    local original_details = render.details
    local original_build_index = source.build_index
    local tmp, autocmd_id

    before_each(function()
      tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp .. "/main/plugins", "p")
      vim.fn.mkdir(tmp .. "/personal/plugins", "p")
      vim.fn.writefile({ 'return { "folke/which-key.nvim" }' }, tmp .. "/main/plugins/editor.lua")
      vim.fn.writefile({ 'return { "nacro90/numb.nvim" }' }, tmp .. "/personal/plugins/extra.lua")
      config.setup({ lockfile_repo_dirs = { tmp .. "/main", tmp .. "/personal" } })
      source.clear_all()
    end)

    after_each(function()
      render.details = original_details
      source.build_index = original_build_index
      source.clear_all()
      if autocmd_id then
        vim.api.nvim_del_autocmd(autocmd_id)
        autocmd_id = nil
      end
      vim.fn.delete(tmp, "rf")
    end)

    local function render_source(plugin_name)
      local view = { nl = function() end }
      local source_line
      function view.props(_, props)
        source_line = props[1]
      end
      render.details(view, { name = plugin_name, dir = tmp .. "/lazy/" .. plugin_name, _ = {} })
      assert.equals("source", source_line[1])
      return source_line[2]
    end

    it("shows a loading state, builds the index once, and re-renders with the real source", function()
      local builds = 0
      source.build_index = function(...)
        builds = builds + 1
        return original_build_index(...)
      end
      local rerenders = 0
      autocmd_id = vim.api.nvim_create_autocmd("User", {
        pattern = "LazyRender",
        callback = function()
          rerenders = rerenders + 1
        end,
      })

      ui.setup_hooks()
      assert.is_nil(source.get_index())

      assert.equals("loading...", render_source("which-key.nvim"))
      assert.equals("loading...", render_source("numb.nvim"))
      assert.equals(1, builds)

      assert.is_true(vim.wait(2000, function()
        return rerenders > 0
      end))
      assert.is_not_nil(source.get_index())

      assert.equals(vim.fn.resolve(tmp .. "/main"), render_source("which-key.nvim"))
      assert.equals(vim.fn.resolve(tmp .. "/personal"), render_source("numb.nvim"))
      assert.equals("unknown", render_source("not-a-plugin.nvim"))
      assert.equals(1, builds)
      assert.equals(1, rerenders)
    end)
  end)
end)
