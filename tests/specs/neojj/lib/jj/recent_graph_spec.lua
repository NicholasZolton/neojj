local config = require("neojj.config")
local log = require("neojj.lib.jj.log")
local shell = require("neojj.lib.jj.shell")

local function state()
  return {
    worktree_root = "/workspace",
    head = { commit_id = "abc", description = "" },
    parent = { commit_id = "def" },
    recent = { items = {} },
  }
end

local function entry(commit_id, offset)
  return vim.json.encode {
    change_id = "abcdefgh",
    commit_id = commit_id,
    description = "description with {braces}\nand another line\n",
  } .. "\t0\t0\t0\t1\t\t\tab\t" .. offset .. "\t0"
end

describe("recent commit modes", function()
  local original_config, original_exec, original_supports_offset
  local calls, output, exit_code

  before_each(function()
    original_config = config.values
    original_exec = shell.exec
    original_supports_offset = shell.supports_change_offset
    shell.supports_change_offset = function()
      return true
    end
    config.values = config.get_default_values()
    calls, output, exit_code = {}, {}, 0
    shell.exec = function(command, cwd)
      table.insert(calls, { command = command, cwd = cwd })
      return output, exit_code
    end
  end)

  after_each(function()
    config.values = original_config
    shell.exec = original_exec
    shell.supports_change_offset = original_supports_offset
  end)

  it("uses jj's log revset when the graph revset is empty", function()
    config.values.status.recent_commit_mode = "graph"
    config.values.status.recent_commit_revset = ""
    config.values.status.recent_commit_count = 2
    output = { "@  \30" .. entry("abc123", 1), "| o  \30" .. entry("def456", 0), "|/ ", "~" }
    local repo = state()
    log.meta.update(repo)

    assert.are.equal(1, #calls)
    assert.are.equal("/workspace", calls[1].cwd)
    local command = calls[1].command
    assert.is_false(vim.tbl_contains(command, "--no-graph"))
    assert.is_false(vim.tbl_contains(command, "-r"))
    assert.are.same({ "--limit", "2" }, { command[#command - 1], command[#command] })
    assert.are.equal(4, #repo.recent.items)
    assert.are.equal("abc123", repo.recent.items[1].commit_id)
    assert.are.equal("def456", repo.recent.items[2].commit_id)
    assert.are.equal(1, repo.recent.items[1].change_offset)
    assert.is_nil(repo.recent.items[1].variants)
    assert.are.same({ graph = "|/ " }, repo.recent.items[3])
    assert.are.equal("description with {braces}", repo.head.description)
    assert.are.equal("ab", repo.head.shortest_prefix)
    assert.are.equal("ab", repo.parent.shortest_prefix)
  end)

  it("separates custom graph nodes from JSON records", function()
    config.values.status.recent_commit_mode = "graph"
    output = { "{  \30" .. entry("abc123", 1), "| {  \30" .. entry("def456", 0), "|/ " }
    local repo = state()
    log.meta.update(repo)

    assert.are.equal(3, #repo.recent.items)
    assert.are.equal("abc123", repo.recent.items[1].commit_id)
    assert.are.equal("{  ", repo.recent.items[1].graph)
    assert.are.equal("def456", repo.recent.items[2].commit_id)
    assert.are.equal("| {  ", repo.recent.items[2].graph)
    assert.are.equal("description with {braces}", repo.recent.items[1].description)
    assert.are.same({ graph = "|/ " }, repo.recent.items[3])
  end)

  it("keeps classic ancestor selection and divergent grouping unchanged", function()
    config.values.status.recent_commit_count = 4
    config.values.status.recent_commit_revset = "all()"
    output = { entry("abc123", 1), entry("def456", 0) }
    local repo = state()
    log.meta.update(repo)

    assert.are.equal(2, #calls)
    assert.is_true(vim.tbl_contains(calls[1].command, "--no-graph"))
    assert.is_true(vim.tbl_contains(calls[1].command, "ancestors(@, 4)"))
    assert.is_false(vim.tbl_contains(calls[1].command, "all()"))
    assert.are.equal(1, #repo.recent.items)
    assert.are.equal(2, #repo.recent.items[1].variants)
  end)

  it("keeps the offset field empty on jj versions without change offsets", function()
    shell.supports_change_offset = function()
      return false
    end
    config.values.status.recent_commit_mode = "graph"
    output = { "@  \30" .. entry("abc123", "") }
    local repo = state()
    log.meta.update(repo)

    local template = calls[1].command[7]
    assert.is_nil(template:find("self.change_offset()", 1, true))
    assert.are.equal("abc123", repo.recent.items[1].commit_id)
    assert.is_true(repo.recent.items[1].divergent)
    assert.is_nil(repo.recent.items[1].change_offset)
  end)

  it("clears stale entries on command failure", function()
    config.values.status.recent_commit_mode = "graph"
    output, exit_code = nil, 1
    local repo = state()
    repo.recent.items = { { change_id = "stale" } }
    log.meta.update(repo)
    assert.are.same({}, repo.recent.items)
  end)

  it("passes a zero limit without treating it as unlimited", function()
    config.values.status.recent_commit_mode = "graph"
    config.values.status.recent_commit_count = 0
    local repo = state()
    log.meta.update(repo)
    local command = calls[1].command
    assert.are.same({ "--limit", "0" }, { command[#command - 1], command[#command] })
    assert.are.same({}, repo.recent.items)
  end)
end)

local harness = require("tests.util.jj_harness")
local util = require("tests.util.util")

describe("recent graph with jj", function()
  local original_config, original_cwd

  before_each(function()
    original_config = config.values
    original_cwd = vim.fn.getcwd()
    config.values = config.get_default_values()
    config.values.status.recent_commit_mode = "graph"
  end)

  after_each(function()
    config.values = original_config
    vim.api.nvim_set_current_dir(original_cwd)
  end)

  it(
    "limits ancestors by default and respects a narrow jj log revset on opt-out",
    harness.in_prepared_repo(function(root)
      util.system { "jj", "config", "set", "--repo", "revsets.log", vim.json.encode("@") }
      local repo = state()
      repo.worktree_root = root
      config.values.status.recent_commit_count = 2

      local function commits()
        log.meta.update(repo)
        return vim.tbl_filter(function(item)
          return item.commit_id ~= nil
        end, repo.recent.items)
      end

      local rows = commits()
      assert.are.equal(2, #rows)
      assert.is_true(rows[1].current_working_copy)
      assert.are.equal("initial commit", rows[2].description)

      config.values.status.recent_commit_revset = ""
      assert.are.equal(1, #commits())
    end)
  )

  it(
    "shows the trunk tip without pulling in its separate history",
    harness.in_prepared_repo(function(root)
      util.system { "jj", "describe", "-m", "intermediate" }
      util.system { "jj", "new", "-m", "trunk tip" }
      util.system { "jj", "bookmark", "create", "upstream" }
      util.system { "jj", "new", "main", "-m", "working copy" }
      util.system { "jj", "config", "set", "--repo", 'revset-aliases."trunk()"', "upstream" }

      local repo = state()
      repo.worktree_root = root
      log.meta.update(repo)

      local subjects = {}
      for _, item in ipairs(repo.recent.items) do
        if item.commit_id then
          table.insert(subjects, item.description)
        end
      end
      assert.is_true(vim.tbl_contains(subjects, "working copy"))
      assert.is_true(vim.tbl_contains(subjects, "initial commit"))
      assert.is_true(vim.tbl_contains(subjects, "trunk tip"))
      assert.is_false(vim.tbl_contains(subjects, "intermediate"))
    end)
  )

  it(
    "keeps commit rows when the configured log node contains an opening brace",
    harness.in_prepared_repo(function(root)
      util.system { "jj", "config", "set", "--repo", "templates.log_node", vim.json.encode('"{"') }
      local repo = state()
      repo.worktree_root = root
      config.values.status.recent_commit_count = 2
      log.meta.update(repo)

      local commits = vim.tbl_filter(function(item)
        return item.commit_id ~= nil
      end, repo.recent.items)
      assert.are.equal(2, #commits)
      assert.is_truthy(commits[1].graph:find("{", 1, true))
      assert.is_true(commits[1].current_working_copy)
      assert.are.equal("initial commit", commits[2].description)
      assert.are.same({ "main" }, commits[2].bookmarks)
    end)
  )

  it(
    "loads divergent variants in graph, classic and log views on supported jj versions",
    harness.in_prepared_repo(function(root)
      util.system { "jj", "describe", "-m", "original variant" }
      local original = vim.trim(util.system { "jj", "log", "--no-graph", "-r", "@", "-T", "commit_id" })
      util.system { "jj", "describe", "-m", "rewritten variant" }
      util.system { "jj", "new", original }
      config.values.status.recent_commit_revset = "all()"

      local function check_variants(items)
        local variants = {}
        for _, item in ipairs(items) do
          if item.variants then
            vim.list_extend(variants, item.variants)
          elseif item.divergent then
            table.insert(variants, item)
          end
        end
        assert.are.equal(2, #variants)
        assert.are.equal(variants[1].change_id, variants[2].change_id)
        assert.are_not.equal(variants[1].commit_id, variants[2].commit_id)
        for _, variant in ipairs(variants) do
          assert.is_true(require("neojj.buffers.common").is_divergent_variant(variant))
          if shell.supports_change_offset() then
            assert.is_number(variant.change_offset)
          else
            assert.is_nil(variant.change_offset)
          end
        end
      end

      local repo = state()
      repo.worktree_root = root
      log.meta.update(repo)
      check_variants(repo.recent.items)
      config.values.status.recent_commit_mode = "classic"
      log.meta.update(repo)
      check_variants(repo.recent.items)
      require("plenary.async").util.block_on(function()
        check_variants(log.list("all()"))
        check_variants(log.list_with_graph("all()"))
      end)
    end)
  )

  it(
    "keeps merge connectors and limits commits rather than graph lines",
    harness.in_prepared_repo(function(root)
      util.system { "jj", "new", "@-", "-m", "side branch" }
      util.system { "jj", "bookmark", "create", "side" }
      util.system { "jj", "new", "main", "-m", "other branch" }
      util.system { "jj", "new", "@", "side", "-m", "merge" }
      util.system { "jj", "config", "set", "--repo", "revsets.log", "all()" }
      util.system { "jj", "config", "set", "--repo", "ui.graph.style", "ascii" }
      util.system { "jj", "config", "set", "--repo", "ui.log-word-wrap", "true" }

      local repo = state()
      repo.worktree_root = root
      config.values.status.recent_commit_count = 3
      log.meta.update(repo)

      local commits, connectors = {}, {}
      for _, item in ipairs(repo.recent.items) do
        assert.is_string(item.graph)
        if item.change_id then
          table.insert(commits, item)
        else
          table.insert(connectors, item)
        end
      end
      assert.are.equal(3, #commits)
      assert.is_true(#connectors > 0)
      assert.are.equal("merge", commits[1].description)
      assert.is_true(commits[1].current_working_copy)
      local subjects = { commits[2].description, commits[3].description }
      assert.is_true(vim.tbl_contains(subjects, "side branch"))
      assert.is_true(vim.tbl_contains(subjects, "other branch"))
      assert.are.same(
        { "side" },
        (commits[2].description == "side branch" and commits[2] or commits[3]).bookmarks
      )

      config.values.status.recent_commit_count = 0
      log.meta.update(repo)
      assert.are.same({}, repo.recent.items)
    end)
  )
end)
