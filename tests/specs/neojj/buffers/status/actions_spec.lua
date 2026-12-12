describe("status tag popup context", function()
  local saved_popups, saved_actions
  local opened

  before_each(function()
    saved_popups = package.loaded["neojj.popups"]
    saved_actions = package.loaded["neojj.buffers.status.actions"]
    opened = {}
    package.loaded["neojj.popups"] = {
      open = function(name, callback)
        return function()
          callback(function(env)
            opened[name] = env
          end)
        end
      end,
    }
    package.loaded["neojj.buffers.status.actions"] = nil
  end)

  after_each(function()
    package.loaded["neojj.popups"] = saved_popups
    package.loaded["neojj.buffers.status.actions"] = saved_actions
  end)

  for _, case in ipairs {
    { name = "parent header", context = { kind = "change", change_id = "parent" }, expected = "parent" },
    {
      name = "working-copy header",
      context = { kind = "change", change_id = "working" },
      expected = "working",
    },
    {
      name = "bookmark",
      context = { kind = "bookmark" },
      item = { change_id = "bookmark-target" },
      expected = "bookmark-target",
    },
    {
      name = "tag",
      context = { kind = "tag" },
      item = { change_id = "tag-target" },
      expected = "tag-target",
    },
    {
      name = "divergent graph node",
      context = { kind = "change" },
      item = { change_id = "shared-change", commit_id = "specific-commit", change_offset = 0 },
      expected = "specific-commit",
    },
    { name = "graph connector", context = { kind = "graph_connector" }, expected = "@" },
    { name = "root", context = { kind = "change", change_id = "zzzz" }, expected = "zzzz" },
    { name = "file", context = { kind = "file" }, expected = "@" },
    { name = "empty line", expected = "@" },
  } do
    it("preserves " .. case.name .. " through direct and help tag paths", function()
      local status = {
        buffer = {
          ui = {
            get_selection = function()
              error("Normal tag actions must not read stale visual selection")
            end,
            get_current_section = function()
              return nil
            end,
            get_item_under_cursor = function()
              return case.item
            end,
            context_under_cursor = function()
              return case.context
            end,
            get_commit_under_cursor = function()
              return nil
            end,
            get_yankable_under_cursor = function()
              return nil
            end,
          },
        },
      }
      local actions = require("neojj.buffers.status.actions")
      actions.n_tag_popup(status)()
      local direct_env = opened.tag
      assert.are.same({ revision = case.expected }, direct_env)

      actions.n_help_popup(status)()
      opened.tag = nil
      for _, popup in ipairs(require("neojj.popups.help.actions").popups(opened.help)) do
        if popup.name == "Tag" then
          popup.fn()
        end
      end
      assert.are.same(direct_env, opened.tag)
    end)
  end
end)

describe("status graph revision actions", function()
  local saved_jj, saved_actions, saved_notification, saved_client, saved_input, saved_config
  local saved_remote, saved_forge, saved_open
  local called_revision, editor_revision, prompted, refreshed, opened_url
  local config = require("neojj.config")

  local function status_for(context, item)
    return {
      dispatch_refresh = function()
        refreshed = true
      end,
      buffer = {
        ui = {
          context_under_cursor = function()
            return context
          end,
          get_item_under_cursor = function()
            return item
          end,
          get_current_section = function()
            return { options = { section = "recent" } }
          end,
          get_yankable_under_cursor = function()
            return item and item.commit_id
          end,
        },
      },
    }
  end

  before_each(function()
    saved_jj = package.loaded["neojj.lib.jj"]
    saved_actions = package.loaded["neojj.buffers.status.actions"]
    saved_notification = package.loaded["neojj.lib.notification"]
    saved_client = package.loaded["neojj.client"]
    saved_input = package.loaded["neojj.lib.input"]
    saved_config = config.values
    saved_remote = package.loaded["neojj.lib.jj.remote"]
    saved_forge = package.loaded["neojj.lib.forge"]
    saved_open = vim.ui.open
    config.values = config.get_default_values()
    called_revision, editor_revision, prompted, refreshed, opened_url = nil, nil, false, false, nil
    local function target(...)
      local args = { ... }
      called_revision = args[#args]
      return {
        call = function()
          return { code = 0 }
        end,
      }
    end
    package.loaded["neojj.lib.jj"] = {
      repo = { state = { head = { description = "working copy", commit_id = "working-commit" } } },
      cli = {
        edit = { args = target },
        new = { revisions = target, insert_before = { revisions = target } },
        describe = {
          args = target,
          no_edit = {
            message = function()
              return {
                args = target,
                call = function()
                  called_revision = "@"
                end,
              }
            end,
          },
        },
        log = {
          no_graph = {
            template = function()
              return {
                revisions = function(revision)
                  assert.are.equal("specific-commit", revision)
                  return {
                    limit = function()
                      return {
                        call = function()
                          return { code = 0, stdout = { "old description" } }
                        end,
                      }
                    end,
                  }
                end,
              }
            end,
          },
        },
      },
    }
    package.loaded["neojj.lib.jj.remote"] = {
      get = function()
        return { browser_url = "https://example.com/repo" }
      end,
    }
    package.loaded["neojj.lib.forge"] = { pr_for_branch = function() end }
    vim.ui.open = function(url)
      opened_url = url
    end
    package.loaded["neojj.client"] = {
      wrap = function(_, opts)
        editor_revision = opts.revision or "@"
      end,
    }
    package.loaded["neojj.lib.input"] = {
      get_user_input = function()
        prompted = true
        return "new description"
      end,
    }
    package.loaded["neojj.lib.notification"] = { info = function() end, warn = function() end }
    package.loaded["neojj.buffers.status.actions"] = nil
  end)

  after_each(function()
    package.loaded["neojj.lib.jj"] = saved_jj
    package.loaded["neojj.buffers.status.actions"] = saved_actions
    package.loaded["neojj.lib.notification"] = saved_notification
    package.loaded["neojj.client"] = saved_client
    package.loaded["neojj.lib.input"] = saved_input
    config.values = saved_config
    package.loaded["neojj.lib.jj.remote"] = saved_remote
    package.loaded["neojj.lib.forge"] = saved_forge
    vim.ui.open = saved_open
  end)

  it("targets exact divergent commits when jj does not provide offsets", function()
    local item = { change_id = "shared-change", commit_id = "specific-commit", divergent = true }
    local status = status_for({ kind = "change" }, item)
    local actions = require("neojj.buffers.status.actions")
    for _, action in ipairs { "n_describe", "n_edit_change", "n_new_change_on", "n_new_change_before" } do
      called_revision = nil
      actions[action](status)()
      assert.are.equal("specific-commit", called_revision)
    end
    assert.are.equal("specific-commit", editor_revision)
    config.values.commit_editor.describe_editor = false
    called_revision = nil
    actions.n_describe(status)()
    assert.are.equal("specific-commit", called_revision)
    actions.n_open_in_browser(status)()
    assert.are.equal("https://example.com/repo/commit/specific-commit", opened_url)
  end)

  it("opens the exact divergent commit in the browser", function()
    local item = { change_id = "shared-change", commit_id = "specific-commit", change_offset = 0 }
    require("neojj.buffers.status.actions").n_open_in_browser(status_for({ kind = "change" }, item))()
    assert.are.equal("https://example.com/repo/commit/specific-commit", opened_url)
  end)

  for _, use_editor in ipairs { true, false } do
    it("ignores describe on connectors with describe_editor=" .. tostring(use_editor), function()
      config.values.commit_editor.describe_editor = use_editor
      local status = status_for { kind = "graph_connector" }
      require("neojj.buffers.status.actions").n_describe(status)()
      assert.is_nil(called_revision)
      assert.is_nil(editor_revision)
      assert.is_false(prompted)
      assert.is_false(refreshed)
    end)

    it("describes the exact divergent commit with describe_editor=" .. tostring(use_editor), function()
      config.values.commit_editor.describe_editor = use_editor
      local item = { change_id = "shared-change", commit_id = "specific-commit", change_offset = 0 }
      local status = status_for({ kind = "change" }, item)
      require("neojj.buffers.status.actions").n_describe(status)()
      assert.are.equal("specific-commit", called_revision)
      if use_editor then
        assert.are.equal("specific-commit", editor_revision)
      else
        assert.is_true(prompted)
      end
      assert.is_true(refreshed)
    end)
  end

  for _, action in ipairs {
    "n_edit_change",
    "n_new_change_on",
    "n_new_change_before",
    "n_context_delete",
    "n_open_in_browser",
  } do
    it(action .. " ignores graph connectors", function()
      local status = status_for { kind = "graph_connector" }
      require("neojj.buffers.status.actions")[action](status)()
      assert.is_nil(called_revision)
      assert.is_nil(opened_url)
      assert.is_false(prompted)
      assert.is_false(refreshed)
    end)
  end

  for _, action in ipairs { "n_edit_change", "n_new_change_on", "n_new_change_before" } do
    it(action .. " targets the selected divergent commit rather than its shared change ID", function()
      local item = { change_id = "shared-change", commit_id = "specific-commit", change_offset = 0 }
      local status = status_for({ kind = "change" }, item)
      require("neojj.buffers.status.actions")[action](status)()
      assert.are.equal("specific-commit", called_revision)
    end)
  end
end)
