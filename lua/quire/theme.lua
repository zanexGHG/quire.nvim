-- Quire themes: built-in palettes (assets/themes/*.json) merged with Neovim highlight groups.
--
-- Every page colour has a highlight group (QuireH1, QuireLink, ...) that links by default to the
-- standard group your colorscheme already defines (@markup.heading.1.markdown, @markup.link.url, ...).
-- Code blocks use your syntax groups (@keyword, @string, ...). Override any Quire* group to restyle it.
local M = {}

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local dir = root .. "/assets/themes"

-- theme key, highlight group, default link, fallback groups...
-- stylua: ignore
M.groups = {
  { "text",      "QuireText",       "Normal" },
  { "muted",     "QuireMuted",      "Comment" },
  { "faint",     "QuireFaint",      "NonText" },
  { "border",    "QuireBorder",     "WinSeparator", "VertSplit" },
  { "quote",     "QuireQuote",      "@markup.quote", "FloatBorder" },
  { "h1",        "QuireH1",         "@markup.heading.1.markdown", "@markup.heading.1", "Title" },
  { "h2",        "QuireH2",         "@markup.heading.2.markdown", "@markup.heading.2", "Title" },
  { "h3",        "QuireH3",         "@markup.heading.3.markdown", "@markup.heading.3", "Title" },
  { "h4",        "QuireH4",         "@markup.heading.4.markdown", "@markup.heading.4", "Title" },
  { "h5",        "QuireH5",         "@markup.heading.5.markdown", "@markup.heading.5", "Title" },
  { "h6",        "QuireH6",         "@markup.heading.6.markdown", "@markup.heading.6", "Title" },
  { "strong",    "QuireStrong",     "@markup.strong" },
  { "em",        "QuireEm",         "@markup.italic" },
  { "link",      "QuireLink",       "@markup.link.url", "@markup.link", "Underlined" },
  { "code",      "QuireCode",       "@markup.raw", "String" },
  { "marker",    "QuireListMarker", "@markup.list", "Special" },
  { "note",      "QuireNote",       "DiagnosticInfo" },
  { "tip",       "QuireTip",        "DiagnosticOk", "DiagnosticHint" },
  { "important", "QuireImportant",  "Statement" },
  { "warning",   "QuireWarning",    "DiagnosticWarn" },
  { "caution",   "QuireCaution",    "DiagnosticError" },
  -- backgrounds (the page is transparent; these tint code blocks, tables and quotes)
  { "bg",        "QuireBackground", "Normal", bg = true },
  { "surface",   "QuireSurface",    "CursorLine", bg = true },
  { "shade",     "QuireShade",      "NormalFloat", bg = true },
}

-- code block token kinds -> syntax groups, first one with a colour wins
-- stylua: ignore
M.syntax = {
  comment     = { "@comment", "Comment" },
  keyword     = { "@keyword", "Keyword", "Statement" },
  type        = { "@type", "Type" },
  constant    = { "@constant", "@boolean", "Constant" },
  string      = { "@string", "String" },
  escape      = { "@string.escape", "SpecialChar" },
  number      = { "@number", "Number" },
["function"]  = { "@function", "Function" },
  builtin     = { "@function.builtin", "@variable.builtin", "Special" },
  property    = { "@property", "@variable.member", "Identifier" },
  tag         = { "@tag", "Tag" },
  attribute   = { "@attribute", "PreProc" },
  variable    = { "@variable", "Identifier" },
  operator    = { "@operator", "Operator" },
  punctuation = { "@punctuation.delimiter", "@punctuation.bracket", "Delimiter" },
}

function M.define_highlights()
  for _, g in ipairs(M.groups) do
    vim.api.nvim_set_hl(0, g[2], { link = g[3], default = true })
  end
end

local function color(name, attr)
  local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
  local v = hl[attr or "fg"]
  return v and string.format("#%06x", v) or nil
end

local function first_color(names, attr)
  for _, name in ipairs(names) do
    local c = color(name, attr)
    if c then
      return c
    end
  end
end

--- Colours of all Quire* groups (following their links into the colorscheme).
local function from_highlights()
  local pal = {}
  for _, g in ipairs(M.groups) do
    pal[g[1]] = first_color({ g[2], unpack(g, 4) }, g.bg and "bg" or "fg")
  end
  return pal
end

--- Colours of Quire* groups the user or colorscheme set explicitly (not the default link).
local function user_overrides()
  local pal = {}
  for _, g in ipairs(M.groups) do
    local hl = vim.api.nvim_get_hl(0, { name = g[2], link = true })
    if not vim.tbl_isempty(hl) and hl.link ~= g[3] then
      pal[g[1]] = color(g[2], g.bg and "bg" or "fg")
    end
  end
  return pal
end

local function from_syntax()
  local syn = {}
  for key, names in pairs(M.syntax) do
    syn[key] = first_color(names)
  end
  return syn
end

local index
--- Built-in themes: name (and alias) -> decoded JSON.
function M.builtin()
  if not index then
    index = {}
    for _, file in ipairs(vim.fn.glob(dir .. "/*.json", false, true)) do
      local name = vim.fn.fnamemodify(file, ":t:r")
      local ok, t = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"))
      if ok and type(t) == "table" then
        t.name = name
        index[name] = t
        for _, alias in ipairs(t.aliases or {}) do
          index[alias] = index[alias] or t
        end
      end
    end
  end
  return index
end

--- Names for `:Quire theme` completion.
function M.names(config)
  local names = { "auto" }
  local seen = {}
  for _, t in pairs(M.builtin()) do
    if not seen[t.name] then
      seen[t.name] = true
      names[#names + 1] = t.name
    end
  end
  for name in pairs(config.themes or {}) do
    names[#names + 1] = name
  end
  table.sort(names, function(a, b)
    return a == "auto" or (b ~= "auto" and a < b)
  end)
  return names
end

local function dark()
  return vim.o.background ~= "light"
end

local function default_base()
  return dark() and "catppuccin-mocha" or "catppuccin-latte"
end

--- The built-in theme that matches the active colorscheme, if Quire ships one.
local function matching_builtin()
  local name = vim.g.colors_name
  if not name then
    return
  end
  local themes = M.builtin()
  local t = themes[name] or themes[name .. "-" .. vim.o.background]
  -- e.g. a light colorscheme must not pick a dark palette
  if t and (t.dark ~= false) == dark() then
    return t.name
  end
end

local function merge(into, from)
  for k, v in pairs(from or {}) do
    if k == "syntax" and type(v) == "table" then
      into.syntax = vim.tbl_extend("force", into.syntax or {}, v)
    elseif k ~= "base" and k ~= "dark" and k ~= "aliases" and k ~= "name" then
      into[k] = v
    end
  end
  return into
end

--- Resolve config.theme into the renderer's `--theme <base>` and `--palette <overrides>`.
---@return string base, table overrides
function M.resolve(config)
  local theme = config.theme
  if type(theme) == "function" then
    theme = theme()
  end
  local base, pal = nil, {}

  if theme == nil or theme == "auto" then
    -- follow the colorscheme: a tuned built-in if there is one, else read its highlight groups
    base = matching_builtin()
    if not base then
      merge(pal, from_highlights())
    end
    pal.syntax = from_syntax()
  elseif type(theme) == "table" then
    base = theme.base or (theme.dark == false and "catppuccin-latte" or nil)
    merge(pal, theme)
  elseif config.themes and config.themes[theme] then
    local t = config.themes[theme]
    base = t.base or (t.dark == false and "catppuccin-latte" or nil)
    merge(pal, t)
  elseif M.builtin()[theme] then
    base = M.builtin()[theme].name
  else
    vim.notify(("unknown theme %q, using auto"):format(theme), vim.log.levels.WARN, { title = "Quire" })
    return M.resolve(vim.tbl_extend("force", config, { theme = "auto" }))
  end

  merge(pal, user_overrides())
  merge(pal, config.overrides)
  if vim.tbl_isempty(pal) then
    pal = vim.empty_dict()
  elseif pal.syntax and vim.tbl_isempty(pal.syntax) then
    pal.syntax = nil
  end
  return base or default_base(), pal
end

return M
