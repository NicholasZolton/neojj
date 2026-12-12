local shell = require("neojj.lib.jj.shell")

describe("jj shell change offset support", function()
  local original_exec

  before_each(function()
    original_exec = shell.exec
    shell.clear_cache()
  end)

  after_each(function()
    shell.exec = original_exec
    shell.clear_cache()
  end)

  local function version_output(version)
    shell.exec = function(cmd)
      assert.are.same({ "jj", "--version" }, cmd)
      return { "jj " .. version }, 0, {}
    end
  end

  for _, case in ipairs {
    { "0.35.0", false },
    { "0.36.0", false },
    { "0.37.0", true },
    { "0.47.0", true },
    { "1.0.0", true },
    { "0.36.0-dev+abc123", false },
    { "0.37.0-dev+abc123", true },
    { "0.47.0-abc123", true },
  } do
    it("detects support for " .. case[1], function()
      version_output(case[1])
      assert.are.equal(case[2], shell.supports_change_offset())
    end)
  end

  for _, supported in ipairs { false, true } do
    it("caches " .. tostring(supported) .. " until cleared", function()
      local calls = 0
      shell.exec = function()
        calls = calls + 1
        return { supported and "jj 0.37.0" or "jj 0.36.0" }, 0, {}
      end

      assert.are.equal(supported, shell.supports_change_offset())
      assert.are.equal(supported, shell.supports_change_offset())
      assert.are.equal(1, calls)

      shell.clear_cache()
      assert.are.equal(supported, shell.supports_change_offset())
      assert.are.equal(2, calls)
    end)
  end

  for _, case in ipairs {
    { name = "failed command", lines = { "jj 0.37.0" }, code = 1 },
    { name = "missing output", code = 0 },
    { name = "empty output", lines = {}, code = 0 },
    { name = "unparsable output", lines = { "unknown version" }, code = 0 },
  } do
    it("retries after " .. case.name, function()
      shell.exec = function()
        return case.lines, case.code, {}
      end
      assert.is_false(shell.supports_change_offset())

      version_output("0.37.0")
      assert.is_true(shell.supports_change_offset())
    end)
  end
end)
