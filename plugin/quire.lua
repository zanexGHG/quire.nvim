-- Quire: only registers the command, <Plug> mappings and the Markdown autocommand here;
-- the plugin itself loads on first use.
if vim.g.loaded_quire then
  return
end
vim.g.loaded_quire = true

---@type table<string, { run: fun(args: string[]), complete?: fun(arglead: string): string[] }>
local subcommands = {
  toggle = { run = function() require("quire").toggle() end },
  open = { run = function() require("quire").open() end },
  close = { run = function() require("quire").close() end },
  refresh = { run = function() require("quire").refresh() end },
  browser = { run = function() require("quire").browser() end },
  install = { run = function() require("quire").install() end },
  theme = {
    run = function(args) require("quire").set_theme(args[1]) end,
    complete = function(arglead)
      return vim.tbl_filter(function(name)
        return name:find(arglead, 1, true) == 1
      end, require("quire").theme_names())
    end,
  },
}

vim.api.nvim_create_user_command("Quire", function(opts)
  local name = opts.fargs[1] or "toggle"
  local sub = subcommands[name]
  if not sub then
    return vim.notify("Quire: unknown subcommand " .. name, vim.log.levels.ERROR)
  end
  sub.run(vim.list_slice(opts.fargs, 2))
end, {
  nargs = "*",
  desc = "Quire Markdown preview: toggle|open|close|refresh|browser|theme|install",
  complete = function(arglead, cmdline)
    local sub = cmdline:match("^%S+%s+(%S+)%s+")
    if sub then
      return subcommands[sub] and subcommands[sub].complete and subcommands[sub].complete(arglead) or {}
    end
    return vim.tbl_filter(function(name)
      return name:find(arglead, 1, true) == 1
    end, vim.tbl_keys(subcommands))
  end,
})

vim.keymap.set("n", "<Plug>(QuireToggle)", function() require("quire").toggle() end, { desc = "Quire: toggle preview" })
vim.keymap.set("n", "<Plug>(QuireBrowser)", function() require("quire").browser() end, { desc = "Quire: open in browser" })

-- auto-open for Markdown files (`auto_open = false` turns it off)
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("quire_load", { clear = true }),
  pattern = "markdown",
  once = true,
  callback = function()
    require("quire").init()
  end,
})
