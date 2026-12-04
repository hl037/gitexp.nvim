-- gitexp — git history explorer
local git = require("gitexp.git")

local M = {}

M.config = {
  -- Panel width: integer (columns) or float in ]0, 1[ (fraction of 'columns').
  width          = 0.45,
  -- Maximum number of commits loaded at once ("load more" adds the same amount).
  max_count      = 1000,
  -- Date shown on commit lines: "iso" (%ci) or "relative" (%cr).
  date           = "iso",
  -- When switching version, show in every window the file of the new version
  -- matching the file of the old one (renames followed).
  follow_buffers = true,
  -- Remove the temporary worktree when returning to the original directory.
  cleanup_on_back = false,
  -- treeasy keymaps of the "gitexp" class (event -> keys).
  keymaps = {
    activate      = { "<CR>", "<2-LeftMouse>" },
    click         = { "<LeftRelease>" },
    toggle        = { "<Tab>", "za", "o" },
    diff          = { "d" },
    diff_worktree = { "D" },
    yank          = { "y" },
    move_branch   = { "b" },
    mark_branch   = { "m" },
    put_branch    = { "p" },
    back          = { "<BS>", "O" },
    refresh       = { "R" },
    close         = { "q" },
    help          = { "g?" },
  },
}

---@class GitexpState
---@field top      string|nil  toplevel of the explored repository
---@field orig_cwd string|nil  working directory to return to
---@field worktree string|nil  temporary worktree path
---@field current  string|nil  full hash checked out in the temporary worktree
---@field marked   string|nil  branch marked for a move
---@field max_count integer|nil
M.state = {}

local augroup = vim.api.nvim_create_augroup("gitexp", { clear = true })

local function notify(msg, level)
  vim.notify("gitexp: " .. msg, level or vim.log.levels.INFO)
end
M.notify = notify

local function realpath(p)
  return vim.uv.fs_realpath(p) or p
end

local function is_under(path, root)
  return path == root or vim.startswith(path, root .. "/")
end

---@param opts table|nil
function M.setup(opts)
  opts = opts or {}
  local keymaps = opts.keymaps
  opts.keymaps = nil
  M.config = vim.tbl_deep_extend("force", M.config, opts)
  if keymaps then
    for event, keys in pairs(keymaps) do
      M.config.keymaps[event] = keys
    end
    require("gitexp.panel").apply_keymaps(true)
  end
end

-- ─── Session ─────────────────────────────────────────────────────────────────

---True when the current working directory is inside the temporary worktree.
function M.in_worktree()
  local wt = M.state.worktree
  return wt ~= nil and is_under(realpath(vim.fn.getcwd()), wt)
end

local function remove_worktree()
  local s = M.state
  if not s.worktree then return end
  if s.top then
    git.run(s.top, { "worktree", "remove", "--force", s.worktree })
    git.run(s.top, { "worktree", "prune" })
  end
  if vim.fn.isdirectory(s.worktree) == 1 then
    vim.fn.delete(s.worktree, "rf")
  end
  s.worktree = nil
  s.current  = nil
end

---Resolve the repository for the current working directory and initialise the
---session. Returns false when the directory is not inside a git repository.
---@return boolean
function M.resolve_repo()
  if M.in_worktree() then return true end
  local cwd = realpath(vim.fn.getcwd())
  local top = git.toplevel(cwd)
  if not top then
    notify("not inside a git repository", vim.log.levels.ERROR)
    return false
  end
  top = realpath(top)
  if M.state.top ~= top then
    require("gitexp.panel").close()
    remove_worktree()
    M.state = { top = top, max_count = M.config.max_count }
  end
  M.state.orig_cwd = cwd
  return true
end

-- ─── Directory switching ─────────────────────────────────────────────────────

---Re-target the windows from version {old_hash} to version {new_hash}
---(nil designates the original working tree).
local function follow_buffers(old_hash, new_hash)
  local s = M.state
  if not M.config.follow_buffers or old_hash == new_hash then return end
  local view = require("gitexp.panel").view
  require("gitexp.follow").switch({
    top      = s.top,
    old_root = old_hash and s.worktree or s.top,
    new_root = new_hash and s.worktree or s.top,
    old_hash = old_hash,
    new_hash = new_hash,
    skip_buf = view and view.buffer or nil,
  })
end

local function cd(dir)
  vim.cmd.cd(vim.fn.fnameescape(dir))
end

---Fire the `User GitexpSwitch` autocommand after a version switch.
---Data: top, old_root, new_root (directories holding the old and new version),
---old_hash, new_hash (nil designates the original working tree).
local function emit_switch(old_hash, new_hash)
  local s = M.state
  vim.api.nvim_exec_autocmds("User", {
    pattern  = "GitexpSwitch",
    modeline = false,
    data     = {
      top      = s.top,
      old_root = old_hash and s.worktree or s.top,
      new_root = new_hash and s.worktree or s.top,
      old_hash = old_hash,
      new_hash = new_hash,
    },
  })
end

---Check out {hash} in the temporary worktree and cd into it.
---@param hash string
function M.checkout(hash)
  local s = M.state
  if not s.top then return end
  local was_in_wt = M.in_worktree()
  if not was_in_wt then s.orig_cwd = realpath(vim.fn.getcwd()) end

  if s.worktree and vim.fn.isdirectory(s.worktree) == 0 then
    git.run(s.top, { "worktree", "prune" })
    s.worktree, s.current = nil, nil
  end

  local old_hash = s.current

  if not s.worktree then
    local dir = vim.fn.tempname() .. "-gitexp"
    local ok, _, err = git.run(s.top, { "worktree", "add", "--detach", dir, hash })
    if not ok then
      notify("worktree add failed: " .. err, vim.log.levels.ERROR)
      return
    end
    s.worktree = realpath(dir)
  elseif s.current ~= hash then
    local ok, _, err = git.run(s.worktree, { "checkout", "--detach", hash })
    if not ok then
      local choice = vim.fn.confirm(
        "gitexp: checkout failed:\n" .. err .. "\n\nDiscard changes in the temporary worktree?",
        "&Force\n&Cancel", 2)
      if choice ~= 1 then return end
      ok, _, err = git.run(s.worktree, { "checkout", "--detach", "--force", hash })
      if not ok then
        notify("checkout failed: " .. err, vim.log.levels.ERROR)
        return
      end
      git.run(s.worktree, { "clean", "-fd" })
    end
  end
  s.current = hash

  local rel    = is_under(s.orig_cwd, s.top) and s.orig_cwd:sub(#s.top + 1) or ""
  local target = s.worktree .. rel
  if vim.fn.isdirectory(target) == 0 then target = s.worktree end

  cd(target)
  follow_buffers(old_hash, hash)
  if old_hash ~= hash then emit_switch(old_hash, hash) end
  require("gitexp.panel").refresh()
end

---Return to the original working directory.
function M.back()
  local s = M.state
  if not s.top then return end
  if M.in_worktree() then cd(s.orig_cwd or s.top) end
  local old_hash = s.current
  s.current = nil
  follow_buffers(old_hash, nil)
  if old_hash then emit_switch(old_hash, nil) end
  if M.config.cleanup_on_back then remove_worktree() end
  require("gitexp.panel").refresh()
end

-- ─── Branches ────────────────────────────────────────────────────────────────

---Move local branch {branch} to commit {hash}, after confirmation.
---@param branch string
---@param hash   string
---@return boolean moved
function M.move_branch(branch, hash)
  local s   = M.state
  local top = s.top
  local old = git.rev_parse(top, "refs/heads/" .. branch)
  if not old then
    notify("unknown branch " .. branch, vim.log.levels.ERROR)
    return false
  end
  local new = git.rev_parse(top, hash)
  if old == new then
    notify(branch .. " already points to " .. hash:sub(1, 7))
    return false
  end

  local kind
  if git.is_ancestor(top, old, new) then
    kind = "fast-forward"
  elseif git.is_ancestor(top, new, old) then
    kind = "rewind: commits become unreachable from " .. branch
  else
    kind = "diverging: commits become unreachable from " .. branch
  end

  local holder = git.checked_out_branches(top)[branch]
  local msg = string.format("Move %s: %s -> %s (%s)", branch, old:sub(1, 7), new:sub(1, 7), kind)
  if holder then
    msg = msg .. "\n\n" .. branch .. " is checked out in " .. holder
      .. "\nIts working tree is updated with `git reset --keep`."
  end
  if vim.fn.confirm(msg, "&Move\n&Cancel", 2) ~= 1 then return false end

  local ok, err
  if holder then
    ok, _, err = git.run(holder, { "reset", "--keep", new })
  else
    ok, _, err = git.run(top, { "branch", "-f", branch, new })
  end
  if not ok then
    notify("move failed: " .. err, vim.log.levels.ERROR)
    return false
  end
  if holder then vim.cmd("silent! checktime") end
  notify(string.format("%s moved to %s", branch, new:sub(1, 7)))
  return true
end

-- ─── Commands ────────────────────────────────────────────────────────────────

M.commands = {
  open    = function() if M.resolve_repo() then require("gitexp.panel").open() end end,
  close   = function() require("gitexp.panel").close() end,
  toggle  = function()
    local panel = require("gitexp.panel")
    if panel.win() then panel.close() else M.commands.open() end
  end,
  back    = function() M.back() end,
  exclude = function()
    vim.w[require("gitexp.follow").EXCLUDE_VAR] = true
    notify("window excluded from re-targeting")
  end,
  include = function()
    vim.w[require("gitexp.follow").EXCLUDE_VAR] = nil
    notify("window included in re-targeting")
  end,
  refresh = function() require("gitexp.panel").refresh() end,
}

---@param sub string|nil
function M.command(sub)
  sub = (sub == nil or sub == "") and "open" or sub
  local fn = M.commands[sub]
  if not fn then
    notify("unknown subcommand " .. sub, vim.log.levels.ERROR)
    return
  end
  fn()
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  group    = augroup,
  callback = function() remove_worktree() end,
})

return M
