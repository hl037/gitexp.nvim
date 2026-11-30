-- gitexp.git — git command helpers
local M = {}

local SEP = "\31"

---Run a git command.
---@param cwd  string
---@param args string[]
---@return boolean ok, string stdout, string stderr
function M.run(cwd, args)
  local cmd = { "git", "-C", cwd, "-c", "color.ui=never", "-c", "core.quotepath=off" }
  vim.list_extend(cmd, args)
  local ok, res = pcall(function() return vim.system(cmd, { text = true }):wait() end)
  if not ok then return false, "", tostring(res) end
  return res.code == 0, res.stdout or "", vim.trim(res.stderr or "")
end

---Toplevel directory of the repository containing {dir}.
---@param dir string
---@return string|nil
function M.toplevel(dir)
  local ok, out = M.run(dir, { "rev-parse", "--show-toplevel" })
  if not ok then return nil end
  return vim.trim(out)
end

---Parse the `%D` decoration string into a list of refs.
---@param deco string
---@param local_branches table<string, boolean>
---@return { name: string, kind: string, arrow: boolean|nil }[]
local function parse_refs(deco, local_branches)
  local refs = {}
  if deco == "" then return refs end
  for item in vim.gsplit(deco, ", ", { plain = true }) do
    local target = item:match("^HEAD %-> (.+)$")
    if target then
      refs[#refs + 1] = { name = "HEAD", kind = "head", arrow = true }
      refs[#refs + 1] = { name = target, kind = "branch" }
    elseif item == "HEAD" then
      refs[#refs + 1] = { name = "HEAD", kind = "head" }
    elseif item:match("^tag: ") then
      refs[#refs + 1] = { name = item:sub(6), kind = "tag" }
    elseif local_branches[item] then
      refs[#refs + 1] = { name = item, kind = "branch" }
    else
      refs[#refs + 1] = { name = item, kind = "remote" }
    end
  end
  return refs
end

---Local branch names.
---@param top string
---@return string[]
function M.local_branches(top)
  local ok, out = M.run(top, { "for-each-ref", "--format=%(refname:short)", "refs/heads" })
  if not ok then return {} end
  local list = {}
  for line in vim.gsplit(out, "\n", { plain = true, trimempty = true }) do
    list[#list + 1] = line
  end
  return list
end

---Graph log of all refs.
---Each entry is either `{ graph = "..." }` (graph-only line) or a commit entry
---with the fields graph, hash, full, parents, date_iso, date_rel, subject,
---author, refs.
---@param top       string
---@param max_count integer
---@return table[]|nil entries, string|nil err
function M.log(top, max_count)
  local branches = {}
  for _, b in ipairs(M.local_branches(top)) do branches[b] = true end

  local fmt = table.concat({ "", "%h", "%H", "%P", "%ci", "%cr", "%s", "%an", "%D" }, "%x1f")
  local ok, out, err = M.run(top, {
    "log", "--graph", "--all", "--decorate=short",
    "--max-count=" .. max_count,
    "--format=format:" .. fmt,
  })
  if not ok then return nil, err end

  local entries = {}
  for line in vim.gsplit(out, "\n", { plain = true, trimempty = true }) do
    local fields = vim.split(line, SEP, { plain = true })
    if #fields < 9 then
      entries[#entries + 1] = { graph = line }
    else
      entries[#entries + 1] = {
        graph    = fields[1],
        hash     = fields[2],
        full     = fields[3],
        parents  = vim.split(fields[4], " ", { trimempty = true }),
        date_iso = fields[5],
        date_rel = fields[6],
        subject  = fields[7],
        author   = fields[8],
        refs     = parse_refs(fields[9], branches),
      }
    end
  end
  return entries
end

---Parse the output of `--name-status -z`.
---@param out string
---@return { status: string, path: string, old: string|nil }[]
local function parse_name_status(out)
  local tokens = vim.split(out, "\0", { plain = true, trimempty = true })
  local files  = {}
  local i      = 1
  while i <= #tokens do
    local letter = tokens[i]:sub(1, 1)
    if letter == "R" or letter == "C" then
      files[#files + 1] = { status = letter, old = tokens[i + 1], path = tokens[i + 2] }
      i = i + 3
    else
      files[#files + 1] = { status = letter, path = tokens[i + 1] }
      i = i + 2
    end
  end
  return files
end

---Files changed by {hash} relative to its first parent.
---@param top    string
---@param hash   string
---@param parent string|nil
---@return { status: string, path: string, old: string|nil }[]|nil files, string|nil err
function M.changed_files(top, hash, parent)
  local args
  if parent then
    args = { "diff", "--name-status", "-z", "-M", parent, hash }
  else
    args = { "diff-tree", "-r", "--root", "--no-commit-id", "--name-status", "-z", "-M", hash }
  end
  local ok, out, err = M.run(top, args)
  if not ok then return nil, err end
  return parse_name_status(out)
end

---Renamed and deleted paths between two versions of the repository. A nil
---version designates the working tree of {top}.
---@param top  string
---@param from string|nil
---@param to   string|nil
---@return table<string, string> renames  old path -> new path
---@return table<string, boolean> deleted
function M.path_map(top, from, to)
  local args
  if from and to then
    args = { "diff", "-M", "--name-status", "-z", from, to }
  elseif to then
    args = { "diff", "-R", "-M", "--name-status", "-z", to }
  elseif from then
    args = { "diff", "-M", "--name-status", "-z", from }
  else
    return {}, {}
  end
  local renames, deleted = {}, {}
  local ok, out = M.run(top, args)
  if not ok then return renames, deleted end
  for _, f in ipairs(parse_name_status(out)) do
    if f.status == "R" then
      renames[f.old] = f.path
    elseif f.status == "D" then
      deleted[f.path] = true
    end
  end
  return renames, deleted
end

---Content of {path} at {rev}, as a list of lines.
---@param top  string
---@param rev  string|nil
---@param path string|nil
---@return string[]
function M.show_file(top, rev, path)
  if not rev or not path then return {} end
  local ok, out = M.run(top, { "show", rev .. ":" .. path })
  if not ok then return {} end
  local lines = vim.split(out, "\n", { plain = true })
  if lines[#lines] == "" then lines[#lines] = nil end
  return lines
end

---Full patch of a commit against its first parent.
---@param top  string
---@param hash string
---@return string[]
function M.show_commit(top, hash)
  local _, out, err = M.run(top, {
    "show", "--stat", "--patch", "--format=fuller", "--diff-merges=first-parent", hash,
  })
  if out == "" then out = err end
  return vim.split(out, "\n", { plain = true })
end

---Patch between {hash} and the working tree of {top}.
---@param top  string
---@param hash string
---@return string[]
function M.diff_worktree(top, hash)
  local _, out, err = M.run(top, { "diff", "--stat", "--patch", hash })
  if out == "" then out = err ~= "" and err or "No difference." end
  return vim.split(out, "\n", { plain = true })
end

---Map of branch name -> worktree path, for every branch checked out in a worktree.
---@param top string
---@return table<string, string>
function M.checked_out_branches(top)
  local ok, out = M.run(top, { "worktree", "list", "--porcelain" })
  local map = {}
  if not ok then return map end
  local path
  for line in vim.gsplit(out, "\n", { plain = true }) do
    local p = line:match("^worktree (.+)$")
    if p then path = p end
    local b = line:match("^branch refs/heads/(.+)$")
    if b and path then map[b] = path end
  end
  return map
end

---@param top string
---@param a   string
---@param b   string
---@return boolean
function M.is_ancestor(top, a, b)
  return (M.run(top, { "merge-base", "--is-ancestor", a, b }))
end

---@param top string
---@param rev string
---@return string|nil
function M.rev_parse(top, rev)
  local ok, out = M.run(top, { "rev-parse", "--verify", "-q", rev .. "^{commit}" })
  if not ok then return nil end
  return vim.trim(out)
end

return M
