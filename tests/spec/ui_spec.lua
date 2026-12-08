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

    it("builds the source index when the Lazy UI opens and redraws once it's ready", function()
      local Source = require("super_lazy.source")
      local original_get, original_ensure = Source.get_index, Source.ensure_index
      local original_view = package.loaded["lazy.view"]
      local finish
      local updates = 0
      Source.get_index = function()
        return nil
      end
      Source.ensure_index = function(callback)
        finish = callback
      end
      package.loaded["lazy.view"] = {
        visible = function()
          return true
        end,
        view = {
          update = function()
            updates = updates + 1
          end,
        },
      }

      ui.setup_hooks()
      assert.is_function(finish)
      finish({})
      vim.wait(200, function()
        return updates > 0
      end)

      Source.get_index, Source.ensure_index = original_get, original_ensure
      package.loaded["lazy.view"] = original_view
      assert.equals(1, updates)
    end)

    it("doesn't rebuild the index when it already exists", function()
      local Source = require("super_lazy.source")
      local original_get, original_ensure = Source.get_index, Source.ensure_index
      local ensured = false
      Source.get_index = function()
        return {}
      end
      Source.ensure_index = function()
        ensured = true
      end

      ui.setup_hooks()

      Source.get_index, Source.ensure_index = original_get, original_ensure
      assert.is_false(ensured)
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
end)
