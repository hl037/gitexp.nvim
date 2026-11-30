-- gitexp.follow — re-target windows when switching between repository versions
local git = require("gitexp.git")

local M = {}

M.MISSING = "<not existing in this commit>"

-- Window variable excluding a window from the re-targeting.
M.EXCLUDE_VAR = "gitexp_exclude"

local function realpath(p)
  return vim.uv.fs_realpath(p) or p
end

---Identifier of a version: the commit hash, or "original" for the working tree.
local function version_id(hash)
  return hash or "original"
end

---Relative path of the file shown by {buf} in the version rooted at {root},
---or nil when the buffer does not belong to that version.
---@param buf     integer
---@param root    string
---@param version string
---@return string|nil
local function buffer_rel(buf, root, version)
  local missing = vim.b[buf].gitexp_missing
  if missing then
    return missing.version == version and missing.path or nil
  end
  if vim.bo[buf].buftype ~= "" then return nil end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return nil end
  name = realpath(name)
  if name == root then return "" end
  if vim.startswith(name, root .. "/") then return name:sub(#root + 2) end
  return nil
end

---Unnamed normal buffer: neither followed nor excluding its window.
local function is_neutral(buf)
  return vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) == ""
end

---Placeholder buffer for a path absent from the version rooted at {root}.
---@param root    string
---@param rel     string
---@param version string
---@param label   string
---@return integer bufnr
local function missing_buffer(root, rel, version, label)
  local name = root .. "/" .. rel .. " " .. M.MISSING
  local buf
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(b) == name then buf = b break end
  end
  if not buf then
    buf = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_buf_set_name, buf, name)
    local bo = vim.bo[buf]
    bo.buftype   = "nofile"
    bo.bufhidden = "wipe"
    bo.swapfile  = false
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { rel .. " " .. M.MISSING, "", "version: " .. label })
  vim.bo[buf].modifiable = false
  vim.b[buf].gitexp_missing = { version = version, path = rel }
  return buf
end

---Display {buf} in {win}, keeping the view (cursor and scroll) when possible.
local function show(win, buf)
  if vim.api.nvim_win_get_buf(win) == buf then return end
  local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_call(win, function() pcall(vim.fn.winrestview, view) end)
end

---Re-target every window showing a file of the old version to the same file
---(following renames) in the new version. Windows showing anything else get
---the exclusion variable set; excluded windows are left untouched.
---@param ctx { top: string, old_root: string, new_root: string, old_hash: string|nil, new_hash: string|nil, skip_buf: integer|nil }
function M.switch(ctx)
  local old_version = version_id(ctx.old_hash)
  local new_version = version_id(ctx.new_hash)
  local label       = ctx.new_hash and ctx.new_hash:sub(1, 7) or "working tree"
  local renames, deleted = git.path_map(ctx.top, ctx.old_hash, ctx.new_hash)

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local floating = vim.api.nvim_win_get_config(win).relative ~= ""
    if buf ~= ctx.skip_buf and not floating and not vim.w[win][M.EXCLUDE_VAR] then
      local rel = buffer_rel(buf, ctx.old_root, old_version)
      if rel then
        local target_rel = renames[rel] or rel
        local target     = target_rel == "" and ctx.new_root or (ctx.new_root .. "/" .. target_rel)
        if deleted[rel] or not vim.uv.fs_stat(target) then
          show(win, missing_buffer(ctx.new_root, target_rel, new_version, label))
        else
          local tbuf = vim.fn.bufadd(target)
          vim.bo[tbuf].buflisted = true
          show(win, tbuf)
        end
      elseif not is_neutral(buf) then
        vim.w[win][M.EXCLUDE_VAR] = true
      end
    end
  end
  vim.cmd("silent! checktime")
end

return M
