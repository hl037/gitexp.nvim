-- gitexp.diff — commit and file diff views, each opened in a new tab
local git = require("gitexp.git")

local M = {}

local function close_tab_map(buf)
  vim.keymap.set("n", "q", "<cmd>tabclose<cr>", { buffer = buf, nowait = true, silent = true, desc = "gitexp: close tab" })
end

---Create a read-only scratch buffer.
---@param name     string
---@param lines    string[]
---@param filetype string|nil
---@return integer bufnr
local function scratch(name, lines, filetype)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(b) == name then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  pcall(vim.api.nvim_buf_set_name, buf, name)
  local bo = vim.bo[buf]
  bo.buftype    = "nofile"
  bo.bufhidden  = "wipe"
  bo.swapfile   = false
  bo.modifiable = false
  bo.readonly   = true
  if filetype and filetype ~= "" then bo.filetype = filetype end
  close_tab_map(buf)
  return buf
end

local function ft_for(path)
  return path and vim.filetype.match({ filename = path }) or nil
end

---Show `git show` of a commit.
---@param top  string
---@param hash string
function M.show_commit(top, hash)
  local buf = scratch("gitexp://show/" .. hash, git.show_commit(top, hash), "git")
  vim.cmd("tabnew")
  vim.api.nvim_win_set_buf(0, buf)
end

---Show the patch between a commit and the original working tree.
---@param top  string
---@param hash string
function M.diff_worktree(top, hash)
  local buf = scratch("gitexp://worktree/" .. hash, git.diff_worktree(top, hash), "diff")
  vim.cmd("tabnew")
  vim.api.nvim_win_set_buf(0, buf)
end

local function open_pair(left_buf, right_buf)
  vim.cmd("tabnew")
  local tmp = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_buf(0, left_buf)
  if vim.api.nvim_buf_is_valid(tmp) and tmp ~= left_buf then
    pcall(vim.api.nvim_buf_delete, tmp, { force = true })
  end
  vim.cmd("diffthis")
  vim.cmd("rightbelow vsplit")
  vim.api.nvim_win_set_buf(0, right_buf)
  vim.cmd("diffthis")
end

---Side-by-side diff of one file between the first parent and the commit.
---@param top    string
---@param commit table  commit entry (hash, parents)
---@param file   table  { status, path, old }
function M.file_diff(top, commit, file)
  local parent   = commit.parents[1]
  local old_path = file.old or file.path
  local left_lines  = file.status == "A" and {} or git.show_file(top, parent, old_path)
  local right_lines = file.status == "D" and {} or git.show_file(top, commit.full, file.path)
  local left  = scratch(
    "gitexp://" .. (parent and parent:sub(1, 7) or "empty") .. "/" .. old_path,
    left_lines, ft_for(old_path))
  local right = scratch("gitexp://" .. commit.hash .. "/" .. file.path, right_lines, ft_for(file.path))
  open_pair(left, right)
end

---Side-by-side diff of one file between the commit and the original working tree.
---@param top    string
---@param commit table
---@param file   table
function M.file_diff_worktree(top, commit, file)
  local left = scratch(
    "gitexp://" .. commit.hash .. "/" .. file.path,
    file.status == "D" and {} or git.show_file(top, commit.full, file.path),
    ft_for(file.path))
  local path = top .. "/" .. file.path
  vim.cmd("tabnew " .. vim.fn.fnameescape(path))
  vim.cmd("diffthis")
  vim.cmd("leftabove vsplit")
  vim.api.nvim_win_set_buf(0, left)
  vim.cmd("diffthis")
  vim.cmd("wincmd l")
end

return M
