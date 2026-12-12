local Ui = require("neojj.lib.ui")
local Component = require("neojj.lib.ui.component")
local util = require("neojj.lib.util")
local common = require("neojj.buffers.common")
local a = require("plenary.async")
local event = require("neojj.lib.event")

local col = Ui.col
local row = Ui.row
local text = Ui.text

local map = util.map

local EmptyLine = common.EmptyLine
local List = common.List
local DiffHunks = common.DiffHunks

local M = {}

---PR annotation for a bookmark with a matching open PR on the forge.
---@param bookmark string
---@param seen_prs table<integer, boolean>|nil PR numbers already annotated on this line; a PR is annotated at most once
---@return table[]
local function pr_annotation_parts(bookmark, seen_prs)
  local forge = require("neojj.lib.forge")
  local root = require("neojj.lib.jj").repo.state.worktree_root

  local pr = forge.pr_for_branch(root, bookmark)
  if not pr then
    return {}
  end

  if seen_prs then
    if seen_prs[pr.number] then
      return {}
    end
    seen_prs[pr.number] = true
  end

  return { text(" "), text.highlight("NeojjForgePR")("#" .. pr.number) }
end

---Render bookmark labels for a change line, annotating local and remote
---bookmarks that have a matching open PR on the forge. When several
---bookmarks on the line resolve to the same PR (e.g. `name` and
---`name@origin`), only the first carries the annotation.
---@param bookmarks string[]|nil
---@param remote_bookmarks string[]|nil
---@param current boolean|nil
---@return table[]
local function bookmark_parts(bookmarks, remote_bookmarks, current)
  local parts = {}
  local seen_prs = {}
  for _, bm in ipairs(bookmarks or {}) do
    table.insert(parts, text(" "))
    table.insert(parts, text.highlight(current and "NeojjBranchHead" or "NeojjBranch")(bm))
    vim.list_extend(parts, pr_annotation_parts(bm, seen_prs))
  end
  for _, bm in ipairs(remote_bookmarks or {}) do
    table.insert(parts, text(" "))
    table.insert(parts, text.highlight("NeojjRemote")(bm))
    vim.list_extend(parts, pr_annotation_parts(bm, seen_prs))
  end

  return parts
end

local HINT = Component.new(function(props)
  ---@return table<string, string[]>
  local function reversed_lookup(tbl)
    local result = {}
    for k, v in pairs(tbl) do
      if v then
        local current = result[v]
        if current then
          table.insert(current, k)
        else
          result[v] = { k }
        end
      end
    end

    return result
  end

  local reversed_status_map = reversed_lookup(props.config.mappings.status)
  local reversed_popup_map = reversed_lookup(props.config.mappings.popup)

  local entry = function(name, hint)
    local keys = reversed_status_map[name] or reversed_popup_map[name]
    local key_hint

    if keys and #keys > 0 then
      key_hint = table.concat(keys, " ")
    else
      key_hint = "<unmapped>"
    end

    return row {
      text.highlight("NeojjPopupActionKey")(key_hint),
      text(" "),
      text(hint),
    }
  end

  return row {
    text.highlight("NeojjSubtleText")("Hint: "),
    entry("Toggle", "toggle"),
    text.highlight("NeojjSubtleText")(" | "),
    entry("Discard", "discard"),
    text.highlight("NeojjSubtleText")(" | "),
    entry("CommitPopup", "change"),
    text.highlight("NeojjSubtleText")(" | "),
    entry("RebasePopup", "rebase"),
    text.highlight("NeojjSubtleText")(" | "),
    entry("BookmarkPopup", "bookmark"),
    text.highlight("NeojjSubtleText")(" | "),
    entry("HelpPopup", "help"),
  }
end)

--- Project header showing workspace name
local ProjectHeader = Component.new(function(props)
  local project_name = vim.fn.fnamemodify(props.root, ":t")
  return row({
    text.highlight("NeojjSectionHeader")(project_name),
  }, { kind = "project" })
end)

--- Head/Parent section showing current change and its parent
local JJHead = Component.new(function(props)
  local change_id = props.change_id or ""
  local commit_id = props.commit_id or ""
  local short_change = change_id:sub(1, 8)
  local short_commit = commit_id:sub(1, 8)

  -- Split change_id into shortest unique prefix and rest
  local prefix_len = props.shortest_prefix and #props.shortest_prefix or #short_change
  local change_prefix = short_change:sub(1, prefix_len)
  local change_rest = short_change:sub(prefix_len + 1)

  local status_parts = {}
  if props.empty then
    table.insert(status_parts, "empty")
  end
  if props.conflict then
    table.insert(status_parts, "conflict")
  end
  local status_text = #status_parts > 0 and " (" .. table.concat(status_parts, ", ") .. ")" or ""

  local header_parts = {
    text.highlight("NeojjStatusHEAD")(util.pad_right(props.name .. ": ", props.HEAD_padding or 10)),
    text.highlight("NeojjBranch")(props.symbol .. " "),
    text.highlight("NeojjChangeIdPrefix")(change_prefix),
    text.highlight("NeojjChangeIdRest")(change_rest),
    text(" "),
    text.highlight("NeojjObjectId")(short_commit),
  }
  vim.list_extend(header_parts, bookmark_parts(props.bookmarks, nil, props.current))
  table.insert(
    header_parts,
    text.highlight(props.conflict and "NeojjConflict" or "NeojjSubtleText")(status_text)
  )

  return col({
    row(header_parts),
    row {
      text("  "),
      text(props.description ~= "" and vim.split(props.description, "\n")[1] or "(no description)"),
    },
  }, {
    kind = "change",
    yankable = change_id,
    oid = change_id,
    commit_id = commit_id,
    bookmarks = props.bookmarks,
  })
end)

local SectionTitle = Component.new(function(props)
  return { text.highlight(props.highlight or "NeojjSectionHeader")(props.title) }
end)

local Section = Component.new(function(props)
  local count
  if props.count then
    count = { text(" ("), text.highlight("NeojjSectionHeaderCount")(#props.items), text(")") }
  end

  return col.tag("Section")({
    row(util.merge(props.title, count or {})),
    col(map(props.items, props.render)),
    EmptyLine(),
  }, {
    foldable = true,
    folded = props.folded,
    section = props.name,
    id = props.name,
  })
end)

local file_mode_highlights = {
  M = "NeojjChangeModified",
  A = "NeojjChangeAdded",
  N = "NeojjChangeNewFile",
  D = "NeojjChangeDeleted",
  R = "NeojjChangeRenamed",
  C = "NeojjChangeCopied",
  U = "NeojjChangeUpdated",
  T = "NeojjChangeUpdated",
  DD = "NeojjChangeUnmerged",
  AU = "NeojjChangeUnmerged",
  UD = "NeojjChangeUnmerged",
  UA = "NeojjChangeUnmerged",
  DU = "NeojjChangeUnmerged",
  AA = "NeojjChangeUnmerged",
  UU = "NeojjChangeUnmerged",
}

local SectionItemFile = function(section, config)
  return Component.new(function(item)
    local load_diff = function(item)
      ---@param this Component
      ---@param ui Ui
      ---@param prefix string|nil
      return a.void(function(this, ui, prefix)
        this.options.on_open = nil
        this.options.folded = false

        local row, _ = this:row_range_abs()
        row = row + 1 -- Filename row

        local diff = item.diff
        for _, hunk in ipairs(diff.hunks) do
          hunk.first = row
          hunk.last = row + hunk.length
          row = hunk.last + 1

          -- Set fold state when called from ui:update()
          if prefix then
            local key = ("%s--%s"):format(prefix, hunk.hash)
            if ui._node_fold_state and ui._node_fold_state[key] then
              hunk._folded = ui._node_fold_state[key].folded
            end
          end
        end

        ui.buf:with_locked_viewport(function()
          this:append(DiffHunks(diff))
          ui:update()
        end)

        event.send("DiffLoaded", {
          item = {
            absolute_path = item.absolute_path,
            relative_path = item.escaped_path,
            row_start = item.first,
            row_end = item.last,
            mode = item.mode,
          },
          diff = {
            kind = diff.kind,
            lines = diff.lines,
            hunks = util.map(diff.hunks, function(hunk)
              local original_lines = util.filter_map(hunk.lines, function(line)
                if not (vim.startswith(line, "+") or vim.startswith(line, "-")) then
                  return line
                end
              end)

              local modified_lines = util.map(hunk.lines, function(line)
                return line:gsub("^[+-]", " ")
              end)

              return {
                lines = hunk.lines,
                original_lines = original_lines,
                modified_lines = modified_lines,
                row_start = hunk.first,
                row_end = hunk.last,
                header = hunk.line,
              }
            end),
          },
        })
      end)
    end

    local mode = config.status.mode_text[item.mode]
    local mode_text
    if mode == "" then
      mode_text = ""
    elseif mode and config.status.mode_padding > 0 then
      mode_text = util.pad_right(
        mode,
        util.max_length(vim.tbl_values(config.status.mode_text)) + config.status.mode_padding
      )
    else
      mode_text = item.mode .. " "
    end

    local name = item.original_name and ("%s -> %s"):format(item.original_name, item.name) or item.name
    local highlight = file_mode_highlights[item.mode] or "NeojjFileMode"

    return col.tag("Item")({
      row {
        text.highlight(highlight)(mode_text),
        text(vim.fn.strtrans(name)),
      },
    }, {
      foldable = true,
      folded = true,
      on_open = load_diff(item),
      context = true,
      id = ("%s--%s"):format(section, item.name),
      kind = "file",
      yankable = item.absolute_path and item.name,
      filename = item.absolute_path and item.name,
      item = item,
    })
  end)
end

local SectionItemChange = Component.new(function(item, with_graph)
  if with_graph and not item.change_id then
    return row({ text.highlight("NeojjSubtleText")(item.graph or "") }, { kind = "graph_connector" })
  end

  -- Divergent parent: render parent row + indented variant rows
  if item.variants then
    local change_id = (item.change_id or ""):sub(1, 8)
    local prefix_len = item.shortest_prefix and #item.shortest_prefix or #change_id
    local change_prefix = change_id:sub(1, prefix_len)
    local change_rest = change_id:sub(prefix_len + 1)

    local prefix_highlight = item.current_working_copy and "NeojjWorkingCopy" or "NeojjChangeIdPrefix"
    local parent_parts = {
      text.highlight(prefix_highlight)(change_prefix),
      text.highlight("NeojjChangeIdRest")(change_rest),
      text(" "),
      text.highlight("NeojjDivergent")("<divergent>"),
    }
    vim.list_extend(
      parent_parts,
      bookmark_parts(item.bookmarks, item.remote_bookmarks, item.current_working_copy)
    )
    if item.immutable then
      table.insert(parent_parts, text.highlight("NeojjImmutable")(" (immutable)"))
    end

    local children = {
      row(parent_parts, {
        kind = "change",
        yankable = item.change_id,
        oid = item.change_id,
        item = item,
      }),
    }
    for _, v in ipairs(item.variants) do
      table.insert(children, common.DivergentVariantRow(v))
    end

    return col(children)
  end

  -- Non-divergent path: unchanged from existing implementation
  local change_id = (item.change_id or ""):sub(1, 8)
  local commit_id = (item.commit_id or ""):sub(1, 8)

  -- Split change_id into shortest unique prefix and rest
  local prefix_len = item.shortest_prefix and #item.shortest_prefix or #change_id
  local change_prefix = change_id:sub(1, prefix_len)
  local change_rest = change_id:sub(prefix_len + 1)

  local status_parts = {}
  if item.immutable then
    table.insert(status_parts, "immutable")
  end
  if item.empty then
    table.insert(status_parts, "empty")
  end
  if item.conflict then
    table.insert(status_parts, "conflict")
  end

  local status_highlight = "NeojjSubtleText"
  if item.conflict then
    status_highlight = "NeojjConflict"
  elseif item.immutable then
    status_highlight = "NeojjImmutable"
  end
  local status_suffix = #status_parts > 0 and " (" .. table.concat(status_parts, ", ") .. ")" or ""

  local prefix_highlight = item.current_working_copy and "NeojjWorkingCopy" or "NeojjChangeIdPrefix"
  local parts = {
    text.highlight(prefix_highlight)(change_prefix),
    text.highlight("NeojjChangeIdRest")(change_rest),
    text(" "),
    text.highlight("NeojjObjectId")(commit_id),
  }
  if with_graph then
    table.insert(parts, 1, text.highlight("NeojjSubtleText")(item.graph or ""))
    if item.change_offset ~= nil then
      table.insert(parts, 4, text.highlight("NeojjDivergent")("/" .. item.change_offset))
    end
  end
  vim.list_extend(parts, bookmark_parts(item.bookmarks, item.remote_bookmarks, item.current_working_copy))
  table.insert(parts, text(" "))
  table.insert(parts, text(item.description and vim.split(item.description, "\n")[1] or "(no description)"))
  table.insert(parts, text.highlight(status_highlight)(status_suffix))

  local ref = common.is_divergent_variant(item) and item.commit_id or item.change_id
  return row(parts, {
    kind = "change",
    yankable = ref,
    oid = ref,
    item = item,
  })
end)

local SectionItemBookmark = Component.new(function(item)
  local label = item.name
  if item.unpushed then
    label = label .. "*"
  end
  local highlight = "NeojjBookmark"
  if item.deleted then
    highlight = "NeojjSubtleText"
  elseif item.conflict then
    highlight = "NeojjConflict"
  elseif item.remote and item.remote ~= "" then
    label = item.name .. "@" .. item.remote
    highlight = "NeojjRemote"
  end

  local parts = {
    text.highlight(highlight)(label),
  }

  if not item.deleted then
    vim.list_extend(parts, pr_annotation_parts(item.name))
  end

  if item.deleted then
    table.insert(parts, text.highlight("NeojjSubtleText")(" (deleted)"))
  elseif item.conflict then
    table.insert(parts, text.highlight("NeojjConflict")(" (conflicted)"))
  else
    local change_id = (item.change_id or ""):sub(1, 8)
    local prefix_len = item.shortest_prefix and #item.shortest_prefix or #change_id
    table.insert(parts, text(" "))
    table.insert(parts, text.highlight("NeojjChangeIdPrefix")(change_id:sub(1, prefix_len)))
    table.insert(parts, text.highlight("NeojjChangeIdRest")(change_id:sub(prefix_len + 1)))
    table.insert(parts, text(" "))
    table.insert(parts, text(item.description and vim.split(item.description, "\n")[1] or "(no description)"))
  end

  return row(parts, {
    kind = "bookmark",
    yankable = item.name,
    oid = (item.change_id and item.change_id ~= "") and item.change_id or nil,
    item = item,
  })
end)

local SectionItemTag = Component.new(function(item)
  local label_highlight = item.conflict and "NeojjConflict" or "NeojjTagName"
  local parts = {
    text.highlight(label_highlight)(item.name),
  }

  if item.conflict then
    table.insert(parts, text.highlight("NeojjConflict")(" (conflicted)"))
  elseif item.deleted then
    table.insert(parts, text.highlight("NeojjSubtleText")(" (deleted)"))
  else
    local change_id = (item.change_id or ""):sub(1, 8)
    local prefix_len = item.shortest_prefix and #item.shortest_prefix or #change_id
    table.insert(parts, text(" "))
    table.insert(parts, text.highlight("NeojjChangeIdPrefix")(change_id:sub(1, prefix_len)))
    table.insert(parts, text.highlight("NeojjChangeIdRest")(change_id:sub(prefix_len + 1)))
    table.insert(parts, text(" "))
    table.insert(parts, text(item.description and vim.split(item.description, "\n")[1] or "(no description)"))
  end

  return row(parts, {
    kind = "tag",
    yankable = item.name,
    oid = (item.change_id and item.change_id ~= "") and item.change_id or nil,
    item = item,
  })
end)

local SectionItemConflict = Component.new(function(item)
  return row({
    text.highlight("NeojjGraphRed")("C "),
    text(item.name),
  }, {
    kind = "conflict",
    yankable = item.name,
    item = item,
  })
end)

function M.Status(state, config)
  -- stylua: ignore start
  local show_hint = not config.disable_hint

  local show_project_header = config.show_project_header

  local show_files = state.files and #state.files.items > 0

  local show_conflicts = state.conflicts and #state.conflicts.items > 0

  local show_recent = state.recent and #state.recent.items > 0

  local bookmarks_hidden = config.sections and config.sections.bookmarks and config.sections.bookmarks.hidden
  local show_bookmarks = not bookmarks_hidden and state.bookmarks and #state.bookmarks.items > 0

  local tags_hidden = config.sections and config.sections.tags and config.sections.tags.hidden
  local show_tags = not tags_hidden and state.tags and #state.tags.items > 0

  local HEAD_padding = config.status and config.status.HEAD_padding or 10

  return {
    List {
      items = {
        show_hint and HINT { config = config },
        show_hint and EmptyLine(),
        show_project_header and ProjectHeader { root = state.worktree_root },
        show_project_header and EmptyLine(),
        col.tag("Section")({
          JJHead {
            name = "Change",
            symbol = "@",
            change_id = state.head.change_id,
            commit_id = state.head.commit_id,
            description = state.head.description,
            bookmarks = state.head.bookmarks,
            current = true,
            empty = state.head.empty,
            conflict = state.head.conflict,
            shortest_prefix = state.head.shortest_prefix,
            HEAD_padding = HEAD_padding,
          },
          EmptyLine(),
          JJHead {
            name = "Parent",
            symbol = "@-",
            change_id = state.parent.change_id,
            commit_id = state.parent.commit_id,
            description = state.parent.description,
            bookmarks = state.parent.bookmarks,
            current = false,
            empty = false,
            conflict = false,
            shortest_prefix = state.parent.shortest_prefix,
            HEAD_padding = HEAD_padding,
          },
        }, { foldable = true, folded = config.status and config.status.HEAD_folded }),
        EmptyLine(),
        show_conflicts and Section {
          title = SectionTitle { title = "Conflicts", highlight = "NeojjSectionConflicts" },
          count = true,
          render = SectionItemConflict,
          items = state.conflicts.items,
          folded = false,
          name = "conflicts",
        },
        show_files and Section {
          title = SectionTitle { title = "Modified files", highlight = "NeojjSectionFiles" },
          count = true,
          render = SectionItemFile("files", config),
          items = state.files.items,
          folded = false,
          name = "files",
        },
        show_recent and Section {
          title = SectionTitle { title = "Recent Changes", highlight = "NeojjSectionRecent" },
          count = false,
          render = function(item)
            return SectionItemChange(item, config.status and config.status.recent_commit_mode == "graph")
          end,
          items = state.recent.items,
          folded = config.sections and config.sections.recent and config.sections.recent.folded,
          name = "recent",
        },
        show_tags and Section {
          title = SectionTitle { title = "Tags", highlight = "NeojjSectionBookmarks" },
          count = true,
          render = SectionItemTag,
          items = state.tags.items,
          folded = config.sections and config.sections.tags and config.sections.tags.folded,
          name = "tags",
        },
        show_bookmarks and Section {
          title = SectionTitle { title = "Bookmarks", highlight = "NeojjSectionBookmarks" },
          count = true,
          render = SectionItemBookmark,
          items = state.bookmarks.items,
          folded = config.sections and config.sections.bookmarks and config.sections.bookmarks.folded,
          name = "bookmarks",
        },
      },
    },
  }
end

-- stylua: ignore end

return M
