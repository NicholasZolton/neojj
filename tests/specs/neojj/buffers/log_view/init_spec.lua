describe("log view variants without change offsets", function()
  local saved_buffer, saved_commit_view, saved_log_view
  local original_buffer, buffer, mappings, viewed_commit
  local variant = { change_id = "shared-change", commit_id = "specific-commit", divergent = true }

  before_each(function()
    saved_buffer = package.loaded["neojj.lib.buffer"]
    saved_commit_view = package.loaded["neojj.buffers.commit_view"]
    saved_log_view = package.loaded["neojj.buffers.log_view"]
    original_buffer = vim.api.nvim_get_current_buf()
    buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buffer)
    vim.api.nvim_buf_set_lines(buffer, 0, -1, false, { "parent", "    specific-commit", "next" })
    viewed_commit = nil
    package.loaded["neojj.lib.buffer"] = {
      create = function(opts)
        mappings = opts.mappings.n
        return {
          get_current_line = function()
            return { vim.api.nvim_get_current_line() }
          end,
          ui = {
            get_commit_item_under_cursor = function()
              return vim.fn.line(".") == 2 and variant or nil
            end,
          },
        }
      end,
    }
    package.loaded["neojj.buffers.commit_view"] = {
      new = function(commit_id)
        viewed_commit = commit_id
        return { open = function() end }
      end,
    }
    package.loaded["neojj.buffers.log_view"] = nil
    require("neojj.buffers.log_view")
      .new({}, {}, {}, function()
        return {}
      end, "Log", {})
      :open()
  end)

  after_each(function()
    vim.api.nvim_set_current_buf(original_buffer)
    vim.api.nvim_buf_delete(buffer, { force = true })
    package.loaded["neojj.lib.buffer"] = saved_buffer
    package.loaded["neojj.buffers.commit_view"] = saved_commit_view
    package.loaded["neojj.buffers.log_view"] = saved_log_view
  end)

  it("lands on variant rows in either direction", function()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    mappings.j()
    assert.are.equal(2, vim.fn.line("."))
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    mappings.k()
    assert.are.equal(2, vim.fn.line("."))
  end)

  it("opens the exact variant commit with dd", function()
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    mappings.dd()
    assert.are.equal("specific-commit", viewed_commit)
  end)
end)
