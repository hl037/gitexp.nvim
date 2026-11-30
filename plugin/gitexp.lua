if vim.g.loaded_gitexp then return end
vim.g.loaded_gitexp = true

vim.api.nvim_create_user_command("Gitexp", function(opts)
  require("gitexp").command(opts.fargs[1])
end, {
  nargs    = "?",
  desc     = "Git history explorer",
  complete = function(arg)
    local subs = { "open", "close", "toggle", "back", "refresh", "exclude", "include" }
    return vim.tbl_filter(function(s) return vim.startswith(s, arg) end, subs)
  end,
})
