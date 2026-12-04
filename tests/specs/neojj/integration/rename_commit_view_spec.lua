local async = require("plenary.async")
local harness = require("tests.util.jj_harness")
local CommitView = require("neojj.buffers.commit_view")

local function run(root, ...)
  local cmd = { "jj", "--no-pager", "-R", root }
  vim.list_extend(cmd, { ... })
  local result = vim.system(cmd):wait()
  assert.are.equal(0, result.code, result.stderr)
  return vim.trim(result.stdout)
end

describe("renamed file commit view navigation", function()
  local cwd, view, opened_buffer
  local source = " old name.txt "
  local destination = " new name.txt "

  before_each(function()
    cwd = vim.fn.getcwd()
  end)

  after_each(function()
    if opened_buffer and vim.api.nvim_buf_is_valid(opened_buffer) then
      vim.api.nvim_buf_delete(opened_buffer, { force = true })
    end
    if view then
      local buf = view.buffer and view.buffer.handle
      view:close()
      if buf and vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end
    view, opened_buffer = nil, nil
    vim.cmd("silent! tabonly")
    vim.cmd("silent! only")
    vim.cmd("enew")
    vim.api.nvim_set_current_dir(cwd)
  end)

  local cases = {
    {
      name = "opens the deleted line in the parent source",
      line = "-line 18",
      key = "<CR>",
      parent = true,
      row = 18,
      content = "line 18",
    },
    {
      name = "opens the added line in the commit destination",
      line = "+new",
      key = "<CR>",
      row = 20,
      content = "new",
    },
    {
      name = "opens the preceding line in the worktree destination for a deletion",
      line = "-line 18",
      key = "a",
      row = 19,
      content = "line 17",
    },
    {
      name = "opens the added line in the worktree destination",
      line = "+new",
      key = "a",
      row = 20,
      content = "new",
    },
  }

  for _, case in ipairs(cases) do
    it(case.name, function()
      if not harness.jj_available() then
        pending("jj binary not available")
        return
      end
      local root = harness.prepare_repository()
      local original = vim.tbl_map(function(line)
        return "line " .. line
      end, vim.fn.range(1, 24))
      vim.fn.writefile(original, root .. "/" .. source)
      vim.fn.writefile({ "wrong source" }, root .. "/" .. vim.trim(source))
      vim.fn.writefile({ "wrong destination" }, root .. "/" .. vim.trim(destination))
      run(root, "new", "-m", "rename navigation fixture")
      assert.are.equal(0, vim.fn.rename(root .. "/" .. source, root .. "/" .. destination))
      -- Snapshot the pure rename before editing so JJ retains its copy tracking.
      run(root, "status")
      local edited = vim.list_extend({ "insert one", "insert two" }, original)
      edited[20] = "new"
      vim.fn.writefile(edited, root .. "/" .. destination)
      run(root, "status")
      require("neojj").setup { disable_hint = true, kind = "split" }
      require("neojj.lib.jj").repo:refresh()
      view = async.util.block_on(function()
        return CommitView.new("@")
      end)
      local renamed
      for _, diff in ipairs(view.commit_info.diffs) do
        if diff.kind == "renamed" and diff.file == destination then
          renamed = diff
        end
      end
      assert.is_not_nil(renamed, "fixture must render a real rename with an unchanged destination path")
      view:open("split")
      view.buffer:focus()
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      assert.is_true(vim.fn.search("^\\V" .. case.line .. "\\m$", "W") > 0, "diff line did not render")
      local mapping = vim.fn.maparg(case.key, "n", false, true)
      assert.is_function(mapping.callback)
      local diff_buffer = vim.api.nvim_get_current_buf()
      async.util.block_on(mapping.callback)
      assert.is_true(
        vim.wait(2000, function()
          return vim.api.nvim_get_current_buf() ~= diff_buffer
        end),
        "did not open a file"
      )
      opened_buffer = vim.api.nvim_get_current_buf()

      local expected_name = root .. "/" .. destination
      if case.key == "<CR>" then
        local revision = view.commit_info.change_id .. (case.parent and "-" or "")
        expected_name = ("neojj://%s/%s"):format(revision, case.parent and source or destination)
      end
      assert.are.equal(expected_name, vim.api.nvim_buf_get_name(opened_buffer))
      assert.are.equal(case.row, vim.api.nvim_win_get_cursor(0)[1])
      assert.are.equal(case.content, vim.api.nvim_get_current_line())
    end)
  end
end)
