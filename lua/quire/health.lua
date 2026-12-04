-- :checkhealth quire
local M = {}

function M.check()
  local h = vim.health
  local config = require("quire").config

  h.start("quire: Neovim")
  if vim.fn.has("nvim-0.11") == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error("Neovim >= 0.11 is required")
  end
  if rawget(_G, "Snacks") and Snacks.image then
    h.ok("snacks.nvim image module found")
    local ok, env = pcall(Snacks.image.terminal.env)
    if ok and env.placeholders then
      h.ok("terminal supports kitty graphics placeholders")
    else
      h.warn("terminal does not report kitty graphics placeholders (use Ghostty or kitty)")
    end
  else
    h.error("snacks.nvim with `image = { enabled = true }` is required")
  end

  h.start("quire: renderer")
  if vim.fn.filereadable(config.renderer) == 1 then
    h.ok("renderer: " .. config.renderer)
  else
    h.error("renderer not found: " .. config.renderer)
  end
  if vim.fn.executable(config.python) == 1 and vim.fn.filereadable(config.renderer) == 1 then
    local cmd = { config.python, config.renderer, "--doctor" }
    if config.engine then
      vim.list_extend(cmd, { "--engine", config.engine })
    end
    local r = vim.system(cmd, { text = true }):wait(10000)
    local ok, deps = pcall(vim.json.decode, r.stdout or "")
    if r.code == 0 and ok and type(deps) == "table" then
      h.ok(("Python-Markdown %s, Pygments %s (%s)"):format(deps.markdown, deps.pygments, deps.location))
      if type(deps.engine) == "table" then
        h.ok(("renders with %s (%s)"):format(deps.engine.path, deps.engine.kind == "gecko" and "Firefox" or "Chromium"))
      else
        h.error("no browser to render with: install Firefox or a Chromium-based browser (Chrome, Brave, Helium, ...)")
      end
    elseif r.code == 3 then
      local hint = config.auto_install and "they install on first use, or run :Quire install" or "run :Quire install"
      h.warn("Python dependencies are not installed: " .. hint)
    else
      h.error("renderer check failed: " .. vim.trim((r.stderr or "") .. (r.stdout or "")))
    end
  end

  h.start("quire: theme")
  local base, overrides = require("quire.theme").resolve(config)
  h.info(("theme = %s → base %s, %d overridden colours"):format(
    type(config.theme) == "string" and config.theme or type(config.theme),
    base,
    vim.tbl_count(overrides) + (overrides.syntax and vim.tbl_count(overrides.syntax) - 1 or 0)
  ))

  h.start("quire: tools")
  for _, tool in ipairs({ { config.python, true }, { "magick", true }, { "chafa", false } }) do
    local name, required = tool[1], tool[2]
    if vim.fn.executable(name) == 1 then
      h.ok(name .. " found")
    elseif required then
      h.error(name .. " not found in PATH")
    else
      h.info(name .. " not found (only needed for the `quire` command-line viewer)")
    end
  end
end

return M
