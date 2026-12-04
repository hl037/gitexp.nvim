-- gitexp.panel — treeasy view of the commit graph
local treeasy = require("treeasy")
local tree_m  = treeasy.tree
local node_m  = treeasy.node

local gitexp = require("gitexp")
local git    = require("gitexp.git")
local diff   = require("gitexp.diff")

local CLASS = "gitexp"

local P = {
  tree      = nil,   -- treeasy tree
  root      = nil,   -- ghost root: { header, commits }
  header    = nil,
  commits   = nil,   -- ghost holding one node per log line
  view      = nil,
  show_help = false,
}

local DEFAULT_COLORS = {
  title   = { fg = "#282c34", bg = "#61afef", bold = true },
  label   = { link = "Comment" },
  path    = { link = "Directory" },
  btn     = { fg = "#c678dd", bold = true },
  key     = { link = "Special" },
  help    = { link = "Comment" },
  sep     = { link = "NonText" },
  err     = { link = "ErrorMsg" },
  hash    = { fg = "#61afef", ctermfg = 12, bold = true },
  date    = { fg = "#98c379", ctermfg = 10, bold = true },
  subject = { link = "Normal" },
  author  = { link = "Comment" },
  paren   = { fg = "#e5c07b", ctermfg = 11, bold = true },
  head    = { fg = "#56b6c2", ctermfg = 14, bold = true },
  branch  = { fg = "#98c379", ctermfg = 10, bold = true },
  remote  = { fg = "#e06c75", ctermfg = 9, bold = true },
  tag     = { fg = "#e5c07b", ctermfg = 11, bold = true },
  marked  = { fg = "#282c34", bg = "#e5c07b", ctermfg = 0, ctermbg = 11, bold = true },
  current = { fg = "#282c34", bg = "#c678dd", ctermfg = 0, ctermbg = 13, bold = true },
  arrow   = { link = "Comment" },
  st_A    = { fg = "#98c379", ctermfg = 10, bold = true },
  st_M    = { fg = "#e5c07b", ctermfg = 11, bold = true },
  st_D    = { fg = "#e06c75", ctermfg = 9, bold = true },
  st_R    = { fg = "#c678dd", ctermfg = 13, bold = true },
  st_C    = { fg = "#c678dd", ctermfg = 13, bold = true },
  st_T    = { fg = "#56b6c2", ctermfg = 14, bold = true },
  g1      = { fg = "#e06c75", ctermfg = 1 },
  g2      = { fg = "#98c379", ctermfg = 2 },
  g3      = { fg = "#e5c07b", ctermfg = 3 },
  g4      = { fg = "#61afef", ctermfg = 4 },
  g5      = { fg = "#c678dd", ctermfg = 5 },
  g6      = { fg = "#56b6c2", ctermfg = 6 },
}

local HELP = {
  { "activate",      "check out the commit / diff the file" },
  { "click",         "click a button, hash, arrow, branch or file" },
  { "toggle",        "show / hide the changed files" },
  { "diff",          "diff with the first parent" },
  { "diff_worktree", "diff with the original working tree" },
  { "yank",          "yank the hash / file path" },
  { "move_branch",   "move a branch to this commit" },
  { "mark_branch",   "mark a branch of this commit" },
  { "put_branch",    "move the marked branch to this commit" },
  { "back",          "return to the original working directory" },
  { "refresh",       "reload the log" },
  { "close",         "close the panel" },
  { "help",          "toggle this help" },
}

-- ─── Setup ───────────────────────────────────────────────────────────────────

---Register the treeasy keymaps of the class. Without {force}, keymaps already
---registered for the class are kept.
---@param force boolean|nil
function P.apply_keymaps(force)
  if force or treeasy.get_keymap(CLASS) == nil then
    treeasy.set_keymap(CLASS, gitexp.config.keymaps)
  end
end

local function apply_colors()
  if treeasy.get_colors(CLASS) == nil then
    treeasy.set_colors(CLASS, DEFAULT_COLORS)
  end
end

-- ─── Text helpers ────────────────────────────────────────────────────────────

---Replace the "<" of sequences that treeasy would parse as tags by "‹".
local function esc(s)
  return (s:gsub("<([ca]:)", "‹%1"):gsub("<(/[ca]>)", "‹%1"))
end

local function graph_text(g)
  local parts = {}
  for i = 1, #g do
    local ch = g:sub(i, i)
    if ch == " " then
      parts[#parts + 1] = ch
    else
      parts[#parts + 1] = "<c:g" .. math.floor((i - 1) / 2) % 6 + 1 .. ">" .. esc(ch) .. "</c>"
    end
  end
  return table.concat(parts)
end

---Graph prefix for the extra lines below a commit line.
local function continuation(entry)
  local g = entry.graph:gsub("%*", #entry.parents > 0 and "|" or " ")
  g = g:gsub("[^|]", " ")
  return graph_text(g)
end

local function key_of(event)
  local keys = gitexp.config.keymaps[event]
  local km   = treeasy.get_keymap(CLASS)
  if km and km[event] then keys = km[event] end
  return keys and keys[1] or "?"
end

-- ─── Header ──────────────────────────────────────────────────────────────────

local function header_text()
  local s     = gitexp.state
  local lines = {}
  local top   = s.top and vim.fn.fnamemodify(s.top, ":~") or "?"
  lines[#lines + 1] = "<c:title> gitexp </c> <c:path>" .. esc(top) .. "</c>"

  if s.current then
    local wt = s.worktree and vim.fn.fnamemodify(s.worktree, ":~") or "?"
    lines[#lines + 1] = "<c:label>Checked out:</c> <c:current> " .. s.current:sub(1, 7)
      .. " </c> <c:label>in</c> <c:path>" .. esc(wt) .. "</c>"
  else
    lines[#lines + 1] = "<c:label>Working directory:</c> original"
  end

  if s.marked then
    lines[#lines + 1] = "<c:label>Marked branch:</c> <c:marked> " .. esc(s.marked) .. " </c> "
      .. "<c:help>(" .. esc(key_of("put_branch")) .. " on a commit to move it)</c> "
      .. "<a:unmark><c:btn>[✕ Unmark]</c></a>"
  end

  lines[#lines + 1] = "<a:refresh><c:btn>[↻ Refresh]</c></a> "
    .. "<a:back><c:btn>[⌂ Original]</c></a> "
    .. "<a:help><c:btn>[? Help]</c></a> "
    .. "<a:close><c:btn>[✕ Close]</c></a>"

  if P.show_help then
    local width = 0
    for _, h in ipairs(HELP) do width = math.max(width, vim.fn.strdisplaywidth(key_of(h[1]))) end
    for _, h in ipairs(HELP) do
      local k = key_of(h[1])
      lines[#lines + 1] = "  <c:key>" .. esc(k) .. "</c>"
        .. string.rep(" ", width - vim.fn.strdisplaywidth(k) + 1)
        .. "<c:help>" .. h[2] .. "</c>"
    end
  end
  lines[#lines + 1] = "<c:sep>" .. string.rep("─", 60) .. "</c>"
  return lines
end

-- ─── Commit lines ────────────────────────────────────────────────────────────

local function refs_text(entry)
  if #entry.refs == 0 then return "" end
  local marked = gitexp.state.marked
  local parts  = { " <c:paren>(</c>" }
  for i, ref in ipairs(entry.refs) do
    if i > 1 then
      local prev = entry.refs[i - 1]
      parts[#parts + 1] = (prev.kind == "head" and ref.kind == "branch" and prev.arrow)
        and "<c:head> -> </c>" or "<c:paren>, </c>"
    end
    local color = ref.kind
    if ref.kind == "branch" and ref.name == marked then color = "marked" end
    local label = ref.kind == "tag" and ("tag: " .. ref.name) or ref.name
    parts[#parts + 1] = "<a:ref_" .. i .. "><c:" .. color .. ">" .. esc(label) .. "</c></a>"
  end
  parts[#parts + 1] = "<c:paren>)</c>"
  return table.concat(parts)
end

local function commit_line(entry, arrow)
  local date = gitexp.config.date == "relative" and entry.date_rel or entry.date_iso
  local line = graph_text(entry.graph)
    .. "<a:toggle><c:arrow>" .. arrow .. "</c></a> "
    .. "<a:checkout><c:hash>" .. entry.hash .. "</c></a>"
    .. " - <c:date>(" .. esc(date) .. ")</c>"
    .. " <c:subject>" .. esc(entry.subject) .. "</c>"
    .. " <c:author>- " .. esc(entry.author) .. "</c>"
    .. refs_text(entry)
  if gitexp.state.current == entry.full then
    line = line .. " <c:current> ◀ checked out </c>"
  end
  return line
end

local function commit_collapsed(node)
  return { commit_line(node.entry, "▸") }
end

local function commit_open(node)
  local lines  = { commit_line(node.entry, "▾") }
  local prefix = continuation(node.entry) .. "    "
  if node.files_err then
    lines[#lines + 1] = prefix .. "<c:err>" .. esc(node.files_err) .. "</c>"
  elseif node.files and #node.files == 0 then
    lines[#lines + 1] = prefix .. "<c:help>(no changes)</c>"
  elseif node.files then
    for _, f in ipairs(node.files) do
      local name = f.old and (esc(f.old) .. " → " .. esc(f.path)) or esc(f.path)
      lines[#lines + 1] = prefix .. "<a:file><c:st_" .. f.status .. ">" .. f.status .. "</c> " .. name .. "</a>"
    end
  end
  return lines
end

local function graph_only(node)
  return { graph_text(node.entry.graph) }
end

local function more_text()
  return { "<a:more><c:btn>[… load " .. gitexp.config.max_count .. " more commits]</c></a>" }
end

-- ─── Actions ─────────────────────────────────────────────────────────────────

local function has_area(ctx, name)
  for _, a in ipairs(ctx.areas or {}) do
    if a == name then return true end
  end
  return false
end

local function ref_area(ctx)
  for _, a in ipairs(ctx.areas or {}) do
    local i = a:match("^ref_(%d+)$")
    if i then return tonumber(i) end
  end
end

---File under the cursor for a commit node, or nil on the commit line.
local function file_at(node, view, ctx)
  local li = ctx.label_pos and ctx.label_pos.line_index or 1
  if li <= 1 or not view.open[node] or not node.files then return nil end
  return node.files[li - 1]
end

local function set_marked(branch)
  gitexp.state.marked = branch
  P.rerender()
end

local function select_branch(prompt, cb)
  local branches = git.local_branches(gitexp.state.top)
  if #branches == 0 then
    gitexp.notify("no local branch", vim.log.levels.WARN)
    return
  end
  vim.ui.select(branches, { prompt = prompt }, function(choice)
    if choice then cb(choice) end
  end)
end

local function move_to(branch, entry)
  if gitexp.move_branch(branch, entry.full) then
    if gitexp.state.marked == branch then gitexp.state.marked = nil end
    P.refresh()
  end
end

local function toggle_help()
  P.show_help = not P.show_help
  tree_m.update_node(P.header)
end

local function header_areas(ctx)
  if has_area(ctx, "refresh") then P.refresh()
  elseif has_area(ctx, "back") then gitexp.back()
  elseif has_area(ctx, "help") then toggle_help()
  elseif has_area(ctx, "close") then P.close()
  elseif has_area(ctx, "unmark") then set_marked(nil)
  end
end

-- Handlers shared by every node.
local common = {
  back    = function() gitexp.back() end,
  refresh = function() P.refresh() end,
  close   = function() P.close() end,
  help    = toggle_help,
}

local function handlers(specific)
  local h = node_m.new().handler
  for k, v in pairs(common) do h[k] = v end
  for k, v in pairs(specific or {}) do h[k] = v end
  return h
end

local function commit_open_handler(node)
  if node.files or node.files_err then return end
  local files, err = git.changed_files(gitexp.state.top, node.entry.full, node.entry.parents[1])
  node.files     = files
  node.files_err = err
end

local function toggle(node, view, ctx)
  view:_handle_event("toggle_collapse", node, ctx)
end

local function mark_from_commit(node, ref_index)
  local entry = node.entry
  if ref_index then
    local ref = entry.refs[ref_index]
    if ref and ref.kind == "branch" then
      set_marked(gitexp.state.marked ~= ref.name and ref.name or nil)
    end
    return
  end
  local branches = {}
  for _, ref in ipairs(entry.refs) do
    if ref.kind == "branch" then branches[#branches + 1] = ref.name end
  end
  if #branches == 1 then
    set_marked(gitexp.state.marked ~= branches[1] and branches[1] or nil)
  elseif #branches > 1 then
    vim.ui.select(branches, { prompt = "Mark branch" }, function(choice)
      if choice then set_marked(choice) end
    end)
  else
    select_branch("Mark branch", set_marked)
  end
end

local COMMIT_HANDLERS = {
  open = commit_open_handler,
  toggle = toggle,
  activate = function(node, view, ctx)
    local file = file_at(node, view, ctx)
    if file then
      diff.file_diff(gitexp.state.top, node.entry, file)
    elseif not has_area(ctx, "toggle") and not ref_area(ctx) then
      gitexp.checkout(node.entry.full)
    end
  end,
  click = function(node, view, ctx)
    local file = file_at(node, view, ctx)
    if file then
      if has_area(ctx, "file") then diff.file_diff(gitexp.state.top, node.entry, file) end
    elseif has_area(ctx, "toggle") then
      toggle(node, view, ctx)
    elseif has_area(ctx, "checkout") then
      gitexp.checkout(node.entry.full)
    elseif ref_area(ctx) then
      mark_from_commit(node, ref_area(ctx))
    end
  end,
  diff = function(node, view, ctx)
    local file = file_at(node, view, ctx)
    if file then
      diff.file_diff(gitexp.state.top, node.entry, file)
    else
      diff.show_commit(gitexp.state.top, node.entry.full)
    end
  end,
  diff_worktree = function(node, view, ctx)
    local file = file_at(node, view, ctx)
    if file then
      diff.file_diff_worktree(gitexp.state.top, node.entry, file)
    else
      diff.diff_worktree(gitexp.state.top, node.entry.full)
    end
  end,
  yank = function(node, view, ctx)
    local file = file_at(node, view, ctx)
    local text = file and file.path or node.entry.full
    vim.fn.setreg('"', text)
    pcall(vim.fn.setreg, "+", text)
    gitexp.notify("yanked " .. text)
  end,
  move_branch = function(node)
    select_branch("Move branch to " .. node.entry.hash, function(b) move_to(b, node.entry) end)
  end,
  mark_branch = function(node, _, ctx)
    mark_from_commit(node, ref_area(ctx))
  end,
  put_branch = function(node)
    local marked = gitexp.state.marked
    if marked then
      move_to(marked, node.entry)
    else
      select_branch("Move branch to " .. node.entry.hash, function(b) move_to(b, node.entry) end)
    end
  end,
}

local HEADER_HANDLERS = {
  activate = function(_, _, ctx) header_areas(ctx) end,
  click    = function(_, _, ctx) header_areas(ctx) end,
}

local MORE_HANDLERS = {
  activate = function() P.load_more() end,
  click    = function(_, _, ctx) if has_area(ctx, "more") then P.load_more() end end,
}

-- ─── Tree construction ───────────────────────────────────────────────────────

local function new_node(parent, index, kind, open_text, collapsed_text, h)
  local n = node_m.new({ parent = parent, index = index })
  n.kind           = kind
  n.open_text      = open_text
  n.collapsed_text = collapsed_text
  n.handler        = h
  return n
end

local function build_commits(entries, err)
  local ghost = node_m.new()
  ghost.ghost    = true
  ghost.children = {}
  local graph_h  = handlers()
  local commit_h = handlers(COMMIT_HANDLERS)

  local function add(n) ghost.children[#ghost.children + 1] = n end

  if not entries then
    local n = new_node(ghost, 1, "error", nil, nil, graph_h)
    local msg = function() return { "<c:err>" .. esc(err or "git log failed") .. "</c>" } end
    n.open_text, n.collapsed_text = msg, msg
    add(n)
    return ghost
  end

  local count = 0
  for _, e in ipairs(entries) do
    local n
    if e.hash then
      count = count + 1
      n = new_node(ghost, #ghost.children + 1, "commit", commit_open, commit_collapsed, commit_h)
    else
      n = new_node(ghost, #ghost.children + 1, "graph", graph_only, graph_only, graph_h)
    end
    n.entry = e
    add(n)
  end

  if count >= (gitexp.state.max_count or gitexp.config.max_count) then
    add(new_node(ghost, #ghost.children + 1, "more", more_text, more_text, handlers(MORE_HANDLERS)))
  end
  return ghost
end

local function ensure_tree()
  if P.tree then return end
  apply_colors()
  P.apply_keymaps(false)

  P.root = node_m.new()
  P.root.ghost = true
  P.header  = new_node(P.root, 1, "header", header_text, header_text, handlers(HEADER_HANDLERS))
  P.commits = node_m.new({ parent = P.root, index = 2 })
  P.commits.ghost    = true
  P.commits.children = {}
  P.root.children = { P.header, P.commits }
  P.tree = tree_m.new({ class = CLASS, root = P.root })
end

-- ─── Window ──────────────────────────────────────────────────────────────────

---Window displaying the panel in the current tab, if any.
---@return integer|nil
function P.win()
  if not P.view or not vim.api.nvim_buf_is_valid(P.view.buffer) then return nil end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(w) == P.view.buffer then return w end
  end
  return nil
end

local function panel_width()
  local w = gitexp.config.width
  if w > 0 and w < 1 then w = math.floor(vim.o.columns * w) end
  return math.max(20, w)
end

local function setup_window(win)
  local wo = vim.wo[win]
  wo.number         = false
  wo.relativenumber = false
  wo.wrap           = false
  wo.signcolumn     = "no"
  wo.foldcolumn     = "0"
  wo.scrolloff      = 0
  wo.conceallevel   = 0
  wo.cursorline     = false
  wo.winfixwidth    = true
  wo.spell          = false
  wo.list           = false
  vim.api.nvim_win_set_width(win, panel_width())
end

local function initial_target()
  local s = gitexp.state
  local first
  for _, n in ipairs(P.commits.children) do
    if n.kind == "commit" then
      first = first or n
      if s.current and n.entry.full == s.current then return n end
      if not s.current then
        for _, r in ipairs(n.entry.refs) do
          if r.kind == "head" then return n end
        end
      end
    end
  end
  return first
end

-- Whether the panel buffer is displayed in a window of any tab, as last
-- reported through GitexpOpen / GitexpClose.
local shown = false

-- Fire `User GitexpOpen` / `User GitexpClose` when the panel buffer starts or
-- stops being displayed in any window.
local function sync_shown()
  local now = P.view ~= nil
    and vim.api.nvim_buf_is_valid(P.view.buffer)
    and #vim.fn.win_findbuf(P.view.buffer) > 0
  if now == shown then return end
  shown = now
  local s = gitexp.state
  vim.api.nvim_exec_autocmds("User", {
    pattern  = now and "GitexpOpen" or "GitexpClose",
    modeline = false,
    data     = {
      top      = s.top,
      worktree = s.worktree,
      hash     = s.current,
      root     = s.current and s.worktree or s.top,
    },
  })
end

function P.open()
  local win = P.win()
  if win then
    vim.api.nvim_set_current_win(win)
    P.refresh()
    return
  end

  ensure_tree()
  vim.cmd("botright vsplit")
  win = vim.api.nvim_get_current_win()

  if P.view and vim.api.nvim_buf_is_valid(P.view.buffer) then
    vim.api.nvim_win_set_buf(win, P.view.buffer)
    P.view.window = win
  else
    P.view = treeasy.attach_tree(win, P.tree)
    local buf = P.view.buffer
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].filetype  = "gitexp"
    pcall(vim.api.nvim_buf_set_name, buf, "gitexp://log")
    vim.api.nvim_create_autocmd("BufWinEnter", {
      buffer   = buf,
      callback = function()
        if P.view then P.view.window = vim.api.nvim_get_current_win() end
        vim.schedule(sync_shown)
      end,
    })
    vim.api.nvim_create_autocmd({ "BufWinLeave", "BufWipeout" }, {
      buffer   = buf,
      callback = function() vim.schedule(sync_shown) end,
    })
  end
  setup_window(win)

  P.refresh()
  local target = initial_target()
  if target then P.view:goto_node(target) end
  sync_shown()
end

function P.close()
  local win = P.win()
  if win then pcall(vim.api.nvim_win_close, win, false) end
end

-- ─── Refresh ─────────────────────────────────────────────────────────────────

---Invalidate every node text (state shown in the lines has changed).
function P.rerender()
  if not P.tree then return end
  tree_m.update_node(P.header)
  for _, n in ipairs(P.commits.children) do
    tree_m.update_node(n)
  end
end

---Reload the log, keeping expanded commits and the cursor position.
function P.refresh()
  if not P.view or not gitexp.state.top then return end
  local view = P.view

  local open_hashes = {}
  for _, n in ipairs(P.commits.children) do
    if n.kind == "commit" and view.open[n] then open_hashes[n.entry.full] = true end
  end

  local cursor_hash, cursor_line, cursor_col
  if vim.api.nvim_win_is_valid(view.window) and vim.api.nvim_win_get_buf(view.window) == view.buffer then
    local cur = vim.api.nvim_win_get_cursor(view.window)
    cursor_col = cur[2]
    local e = view._line_map[cur[1]]
    if e and e.node.kind == "commit" then
      cursor_hash, cursor_line = e.node.entry.full, e.local_line
    end
  end

  local entries, err = git.log(gitexp.state.top, gitexp.state.max_count or gitexp.config.max_count)
  local ghost = build_commits(entries, err)
  tree_m.replace_node(P.commits, ghost)
  P.commits = ghost
  tree_m.update_node(P.header)

  for _, n in ipairs(ghost.children) do
    if n.kind == "commit" and open_hashes[n.entry.full] then view:set_open(n, true) end
  end

  if cursor_hash then
    view:schedule_render(function(v)
      for i, e in ipairs(v._line_map) do
        if e.node.kind == "commit" and e.node.entry.full == cursor_hash and e.local_line == cursor_line then
          if vim.api.nvim_win_is_valid(v.window) then
            pcall(vim.api.nvim_win_set_cursor, v.window, { i, cursor_col })
          end
          return
        end
      end
    end)
  end
end

function P.load_more()
  local s = gitexp.state
  s.max_count = (s.max_count or gitexp.config.max_count) + gitexp.config.max_count
  P.refresh()
end

return P
