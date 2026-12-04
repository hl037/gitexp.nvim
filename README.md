# gitexp.nvim

Git history explorer for Neovim, built on [treeasy.nvim](https://github.com/hl037/treeasy.nvim).

`:Gitexp` opens a panel on the right with the commit graph of every ref
(equivalent of `git log --graph --all --decorate`). Selecting a commit checks it
out in a temporary worktree and changes the working directory to it. The panel
also shows the files changed by each commit, opens diffs, and moves branches.

```
 gitexp  ~/projects/foo
Working directory: original
[↻ Refresh] [⌂ Original] [? Help] [✕ Close]
────────────────────────────────────────────────────────────
*   ▸ f9cbd90 - (2026-11-30 15:28:59 +0100) Merge branch 'feature' - Me (HEAD -> main)
|\
| * ▾ 0866f6f - (2026-11-30 15:28:59 +0100) rename - Me (feature)
| |     R a.txt → c.txt
| * ▸ 6c62417 - (2026-11-30 15:28:59 +0100) feature work - Me
* | ▸ 5cbfbe5 - (2026-11-30 15:28:59 +0100) commit 3 - Me (tag: v1)
|/
* ▸ d384488 - (2026-11-30 15:28:59 +0100) commit 2 - Me
```

## Installation

lazy.nvim:

```lua
{
  "hl037/gitexp.nvim",
  dependencies = { "hl037/treeasy.nvim" },
  cmd = "Gitexp",
  opts = {},
}
```

## Commands

| Command | Action |
|---|---|
| `:Gitexp` / `:Gitexp open` | open (or focus) the panel |
| `:Gitexp close` | close the panel |
| `:Gitexp toggle` | open or close the panel |
| `:Gitexp back` | return to the original working directory |
| `:Gitexp refresh` | reload the log |
| `:Gitexp exclude` | exclude the current window from re-targeting |
| `:Gitexp include` | include the current window in re-targeting again |

## Panel mappings

| Key | On a commit line | On a file line |
|---|---|---|
| `<CR>`, double click | check out the commit in the temporary worktree and `cd` into it | side-by-side diff with the first parent |
| click | on the hash: check out · on `▸`: show files · on a branch: mark it | side-by-side diff with the first parent |
| `<Tab>`, `za`, `o` | show / hide the changed files | |
| `d` | `git show` of the commit | side-by-side diff with the first parent |
| `D` | patch between the commit and the original working tree | side-by-side diff with the original file |
| `y` | yank the full hash | yank the path |
| `b` | choose a local branch and move it to this commit | |
| `m` | mark a branch of this commit (selection if several, all branches if none) | |
| `p` | move the marked branch to this commit (`b` behaviour if none is marked) | |
| `<BS>`, `O` | return to the original working directory | |
| `R` | reload the log | |
| `q` | close the panel | |
| `g?` | show / hide the help | |

The header buttons `[↻ Refresh]`, `[⌂ Original]`, `[? Help]`, `[✕ Close]` and
`[✕ Unmark]` are clickable. Diffs open in a new tab, `q` closes it.

### Checkout

The first checkout runs `git worktree add --detach <tmpdir> <commit>`, next ones
run `git checkout --detach` in the same worktree. The working directory becomes
the same subdirectory as the original one inside the worktree. The worktree is
removed when Neovim exits.

### Windows re-targeting

On every version switch (checkout of a commit, return to the original
directory), each window of every tab showing a file of the previous version
shows the same file in the new version. Renames and moves are followed (git
rename detection between both versions), and the cursor position is kept. When
the file does not exist in the new version, the window shows a placeholder
buffer named `<path> <not existing in this commit>`; it is replaced by the real
file on a later switch to a version containing it.

A window with the variable `w:gitexp_exclude` set is never re-targeted. The
variable is set automatically on a switch for each window showing something
that does not belong to the previous version (a file outside the repository, a
help buffer, a terminal…). Unnamed empty buffers are left as is without
excluding their window. `:Gitexp exclude` / `:Gitexp include` set and unset the
variable for the current window.

### Moving a branch

A confirmation shows the old and new commits and whether the move is a
fast-forward, a rewind or a divergence. A branch that is not checked out is
moved with `git branch -f`. A branch checked out in a worktree (the original
repository, typically) is moved with `git reset --keep` in that worktree, which
updates its files and refuses to overwrite local changes.

## Events

`User GitexpOpen` / `User GitexpClose` are fired when the panel starts being
displayed in a window (any tab) and when it is no longer displayed anywhere.
`ev.data` holds `top`, `worktree`, `hash` (commit checked out, nil for the
original working tree) and `root` (directory of the current version).

`User GitexpSwitch` is fired after each version switch, once the working
directory has changed and the windows have been re-targeted. `ev.data` holds
`top`, `old_root`, `new_root` (directories of the previous and new versions:
the temporary worktree or the original repository) and `old_hash`, `new_hash`
(nil for the original working tree).

```lua
vim.api.nvim_create_autocmd("User", {
  pattern  = "GitexpSwitch",
  callback = function(ev) print(ev.data.old_root, "->", ev.data.new_root) end,
})
```

## Configuration

```lua
require("gitexp").setup({
  width           = 0.45,    -- columns, or fraction of 'columns' when < 1
  max_count       = 1000,    -- commits loaded at once ("load more" adds as many)
  date            = "iso",   -- "iso" (%ci) or "relative" (%cr)
  follow_buffers  = true,    -- re-target windows on a version switch
  cleanup_on_back = false,   -- remove the worktree when returning
  keymaps = {                -- treeasy events of the "gitexp" class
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
})
```

Keymaps and colors use the treeasy class `gitexp`. Values set with
`require("treeasy").set_keymap("gitexp", ...)` or `set_colors("gitexp", ...)`
before the panel opens are kept. Color names: `title label path btn key help sep
err hash date subject author paren head branch remote tag marked current arrow
st_A st_M st_D st_R st_C st_T g1`…`g6` (graph columns).
