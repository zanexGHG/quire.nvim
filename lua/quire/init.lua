-- Quire: real Markdown preview in Neovim via kitty graphics.
-- python/quire.py renders the buffer to transparent PNG chunks; each chunk is shown through
-- kitty unicode placeholders, one preview line per image row.
local M = {}
local themes = require("quire.theme")

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")

---@class quire.Theme
---@field base? string built-in theme to start from (see assets/themes)
---@field dark? boolean without `base`: pick the dark or light default
---@field syntax? table<string, string> code block colours by token kind
---@field [string] string|table|boolean|nil page colours (`h1`, `link`, `text`, ...)

---@class quire.Config
---@field renderer string path to python/quire.py
---@field python string Python 3 interpreter
---@field engine? string browser that renders (Firefox or Chromium-based); nil picks the default browser
---@field browser? string command for `:Quire browser`; nil opens the system default browser
---@field auto_open boolean open the preview for every Markdown file
---@field theme "auto"|string|quire.Theme|fun(): string|quire.Theme
---@field themes table<string, quire.Theme> your own named themes
---@field overrides quire.Theme colours applied on top of any theme
---@field auto_install boolean download the Python dependencies on first use
---@field max_width integer page width cap, in columns
---@field zoom number text size multiplier
---@field live boolean re-render while typing, not only on save
---@field debounce integer milliseconds
---@field sync_scroll boolean the preview follows the cursor
---@field split "right"|"left"|"below"|"above"
---@field width number preview split width, fraction of the editor

---@type quire.Config
local defaults = {
  renderer = root .. "/python/quire.py",
  python = "python3",
  engine = nil,
  browser = nil,
  auto_open = true,
  theme = "auto",
  themes = {},
  overrides = {},
  auto_install = true,
  max_width = 110,
  zoom = 1.0,
  live = true,
  debounce = 300,
  sync_scroll = true,
  split = "right",
  width = 0.5,
}

-- configure with require("quire").setup({...}) or, without calling anything, vim.g.quire = {...}
---@type quire.Config
M.config = vim.tbl_deep_extend("force", defaults, vim.g.quire or {})

local PLACEHOLDER = vim.fn.nr2char(0x10EEEE)
-- stylua: ignore
local DIACRITICS = vim.split("0305,030D,030E,0310,0312,033D,033E,033F,0346,034A,034B,034C,0350,0351,0352,0357,035B,0363,0364,0365,0366,0367,0368,0369,036A,036B,036C,036D,036E,036F,0483,0484,0485,0486,0487,0592,0593,0594,0595,0597,0598,0599,059C,059D,059E,059F,05A0,05A1,05A8,05A9,05AB,05AC,05AF,05C4,0610,0611,0612,0613,0614,0615,0616,0617,0657,0658,0659,065A,065B,065D,065E,06D6,06D7,06D8,06D9,06DA,06DB,06DC,06DF,06E0,06E1,06E2,06E4,06E7,06E8,06EB,06EC,0730,0732,0733,0735,0736,073A,073D,073F,0740,0741,0743,0745,0747,0749,074A,07EB,07EC,07ED,07EE,07EF,07F0,07F1,07F3,0816,0817,0818,0819,081B,081C,081D,081E,081F,0820,0821,0822,0823,0825,0826,0827,0829,082A,082B,082C,082D,0951,0953,0954,0F82,0F83,0F86,0F87,135D,135E,135F,17DD,193A,1A17,1A75,1A76,1A77,1A78,1A79,1A7A,1A7B,1A7C,1B6B,1B6D,1B6E,1B6F,1B70,1B71,1B72,1B73,1CD0,1CD1,1CD2,1CDA,1CDB,1CE0,1DC0,1DC1,1DC3,1DC4,1DC5,1DC6,1DC7,1DC8,1DC9,1DCB,1DCC,1DD1,1DD2,1DD3,1DD4,1DD5,1DD6,1DD7,1DD8,1DD9,1DDA,1DDB,1DDC,1DDD,1DDE,1DDF,1DE0,1DE1,1DE2,1DE3,1DE4,1DE5,1DE6,1DFE,20D0,20D1,20D4,20D5,20D6,20D7,20DB,20DC,20E1,20E7,20E9,20F0,2CEF,2CF0,2CF1,2DE0,2DE1,2DE2,2DE3,2DE4,2DE5,2DE6,2DE7,2DE8,2DE9,2DEA,2DEB,2DEC,2DED,2DEE,2DEF,2DF0,2DF1,2DF2,2DF3,2DF4,2DF5,2DF6,2DF7,2DF8,2DF9,2DFA,2DFB,2DFC,2DFD,2DFE,2DFF,A66F,A67C,A67D,A6F0,A6F1,A8E0,A8E1,A8E2,A8E3,A8E4,A8E5,A8E6,A8E7,A8E8,A8E9,A8EA,A8EB,A8EC,A8ED,A8EE,A8EF,A8F0,A8F1,AAB0,AAB2,AAB3,AAB7,AAB8,AABE,AABF,AAC1,FE20,FE21,FE22,FE23,FE24,FE25,FE26,10A0F,10A38,1D185,1D186,1D187,1D188,1D189,1D1AA,1D1AB,1D1AC,1D1AD,1D242,1D243,1D244", ",")
local diac = setmetatable({}, {
  __index = function(t, k)
    t[k] = vim.fn.nr2char(tonumber(DIACRITICS[k], 16))
    return t[k]
  end,
})

local ns = vim.api.nvim_create_namespace("quire")
local cache = vim.fn.stdpath("cache") .. "/quire"

local states = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Quire" })
end

local function valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function term_size()
  local ok, sz = pcall(function()
    return Snacks.image.terminal.size()
  end)
  if ok and sz and sz.cell_width and sz.cell_width > 0 then
    return sz
  end
  return { cell_width = 9, cell_height = 18 }
end

local function request(opts)
  Snacks.image.terminal.request(opts)
end

local next_id = 0
local id_base = bit.lshift(0x40 + (vim.fn.getpid() % 0x3f), 16) -- 0x40xxxx–0x7Fxxxx

local function new_image_id()
  next_id = next_id % 0xfffe + 1
  return bit.bor(id_base, next_id)
end

local function delete_image(id)
  request({ a = "d", d = "I", i = id })
end

local function send_image(file, cols, rows)
  local id = new_image_id()
  request({ a = "t", t = "f", f = 100, i = id, data = Snacks.util.base64(file) })
  request({ a = "p", U = 1, i = id, C = 1, c = cols, r = rows })
  vim.api.nvim_set_hl(0, "QuireImage" .. id, { fg = string.format("#%06x", id), bg = "NONE", nocombine = true })
  return id
end

local function clear_images(st)
  for _, id in ipairs(st.images) do
    delete_image(id)
  end
  st.images = {}
end

local function sync_scroll(st)
  if not (M.config.sync_scroll and valid_win(st.win)) then
    return
  end
  local src_win = vim.fn.bufwinid(st.src)
  if src_win == -1 then
    return
  end
  local cur = vim.api.nvim_win_get_cursor(src_win)[1]
  local total = math.max(1, vim.api.nvim_buf_line_count(st.src))
  local plines = vim.api.nvim_buf_line_count(st.buf)
  local height = vim.api.nvim_win_get_height(st.win)
  local ratio = (cur - 1) / math.max(1, total - 1)
  local top = math.floor(ratio * math.max(0, plines - height)) + 1
  pcall(vim.api.nvim_win_call, st.win, function()
    vim.fn.winrestview({ topline = top, lnum = top })
  end)
end

local function show(st, result)
  if not (vim.api.nvim_buf_is_valid(st.buf) and valid_win(st.win)) then
    return
  end
  local cols = result.cols
  local total = 0
  for _, c in ipairs(result.chunks) do
    total = total + c.rows
  end

  local old = st.images
  st.images = {}
  local marks = {}
  local row = 0
  for _, c in ipairs(result.chunks) do
    local id = send_image(c.file, cols, c.rows)
    st.images[#st.images + 1] = id
    local hl = "QuireImage" .. id
    for r = 1, c.rows do
      local cells = {}
      for col = 1, cols do
        cells[col] = PLACEHOLDER .. diac[r] .. diac[col]
      end
      marks[#marks + 1] = { row, table.concat(cells), hl }
      row = row + 1
    end
  end

  local lines = {}
  for i = 1, total do
    lines[i] = ""
  end
  local view = vim.api.nvim_win_call(st.win, vim.fn.winsaveview)
  vim.bo[st.buf].modifiable = true
  vim.api.nvim_buf_set_lines(st.buf, 0, -1, false, lines)
  vim.bo[st.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(st.buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(st.buf, ns, m[1], 0, {
      virt_text = { { m[2], m[3] } },
      virt_text_pos = "overlay",
      virt_text_win_col = 0,
      hl_mode = "replace",
    })
  end
  -- delete old images only after the new ones are placed, to avoid flicker
  for _, id in ipairs(old or {}) do
    delete_image(id)
  end
  pcall(vim.api.nvim_win_call, st.win, function()
    vim.fn.winrestview(view)
  end)
  if not st.shown_once then
    st.shown_once = true
    sync_scroll(st)
  end
end

local render
local MISSING_DEPS = 3 -- python/quire.py's exit code when Python packages are missing
local install_tried = false

local function finish(st, gen, obj)
  st.running = false
  if states[st.src] ~= st then
    return
  end
  if obj.code == MISSING_DEPS and M.config.auto_install and not install_tried then
    install_tried = true
    M.install(function(ok)
      if ok and states[st.src] == st then
        render(st)
      end
    end)
    return
  elseif obj.code ~= 0 then
    notify("render failed:\n" .. vim.trim((obj.stderr or "") .. "\n" .. (obj.stdout or "")), vim.log.levels.ERROR)
  elseif gen == st.gen and not st.pending then
    local ok, result = pcall(vim.json.decode, obj.stdout)
    if ok and type(result) == "table" and result.chunks then
      show(st, result)
      for name, kind in vim.fs.dir(st.dir) do
        if kind == "directory" and name ~= tostring(gen) then
          vim.fn.delete(st.dir .. "/" .. name, "rf")
        end
      end
    else
      notify("unexpected renderer output: " .. tostring(obj.stdout), vim.log.levels.ERROR)
    end
  end
  if st.pending then
    st.pending = false
    render(st)
  end
end

local function theme_args()
  local base, overrides = themes.resolve(M.config)
  local args = { "--theme", base, "--palette", vim.json.encode(overrides) }
  if M.config.engine then
    vim.list_extend(args, { "--engine", M.config.engine })
  end
  if M.config.browser then
    vim.list_extend(args, { "--open-with", M.config.browser })
  end
  return args
end

render = function(st)
  if not (vim.api.nvim_buf_is_valid(st.src) and valid_win(st.win)) then
    return
  end
  if st.running then
    st.pending = true
    return
  end
  st.running = true
  st.tick = vim.b[st.src].changedtick
  st.gen = st.gen + 1
  local gen = st.gen

  local sz = term_size()
  local cols = math.min(vim.api.nvim_win_get_width(st.win), M.config.max_width)
  st.cols = cols
  local out = st.dir .. "/" .. gen
  vim.fn.mkdir(out, "p")
  local file = vim.api.nvim_buf_get_name(st.src)
  local base = file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd()
  local text = table.concat(vim.api.nvim_buf_get_lines(st.src, 0, -1, false), "\n")

  vim.system(vim.list_extend({
    M.config.python,
    M.config.renderer,
    "-",
    "--json",
    "--base-dir",
    base,
    "--out",
    out,
    "--cols",
    tostring(cols),
    "--cell",
    string.format("%.4fx%.4f", sz.cell_width, sz.cell_height),
    "--zoom",
    tostring(M.config.zoom),
  }, theme_args()), { stdin = text, text = true }, function(obj)
    vim.schedule(function()
      finish(st, gen, obj)
    end)
  end)
end

local function schedule(st)
  st.timer = st.timer or assert(vim.uv.new_timer())
  st.timer:stop()
  st.timer:start(M.config.debounce, 0, function()
    vim.schedule(function()
      if states[st.src] == st then
        render(st)
      end
    end)
  end)
end

local function open_window(src_win, buf)
  local split = M.config.split
  local vertical = split == "right" or split == "left"
  local size = vertical and math.floor(vim.o.columns * M.config.width) or math.floor(vim.o.lines / 2)
  local win = vim.api.nvim_open_win(buf, false, {
    split = split == "below" and "below" or split == "above" and "above" or split == "left" and "left" or "right",
    win = src_win,
    width = vertical and size or nil,
    height = not vertical and size or nil,
  })
  for k, v in pairs({
    number = false,
    relativenumber = false,
    signcolumn = "no",
    foldcolumn = "0",
    cursorline = false,
    cursorcolumn = false,
    colorcolumn = "",
    wrap = false,
    list = false,
    spell = false,
    statuscolumn = "",
    sidescrolloff = 0,
    fillchars = "eob: ",
    winfixbuf = true,
  }) do
    pcall(function()
      vim.wo[win][k] = v
    end)
  end
  return win
end

local function find(buf)
  if states[buf] then
    return buf, states[buf]
  end
  for s, st in pairs(states) do
    if st.buf == buf then
      return s, st
    end
  end
end

function M.close(buf)
  local src, st = find(buf or vim.api.nvim_get_current_buf())
  if not st then
    return
  end
  states[src] = nil
  if st.timer then
    st.timer:stop()
    st.timer:close()
  end
  pcall(vim.api.nvim_del_augroup_by_id, st.group)
  clear_images(st)
  if valid_win(st.win) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
    pcall(vim.api.nvim_win_close, st.win, true)
  end
  if vim.api.nvim_buf_is_valid(st.buf) then
    pcall(vim.api.nvim_buf_delete, st.buf, { force = true })
  end
  vim.fn.delete(st.dir, "rf")
end

local function supported()
  return Snacks and Snacks.image and Snacks.image.terminal.env().placeholders == true
end

function M.open(src)
  M.init()
  src = src or vim.api.nvim_get_current_buf()
  local existing = states[src]
  if existing then
    if valid_win(existing.win) then
      return render(existing)
    end
    M.close(src)
  end
  if not supported() then
    return notify("this terminal does not support kitty graphics placeholders (use Ghostty/kitty)", vim.log.levels.ERROR)
  end
  if vim.fn.executable(M.config.python) == 0 or vim.fn.filereadable(M.config.renderer) == 0 then
    return notify("renderer not found: " .. M.config.renderer, vim.log.levels.ERROR)
  end

  local src_win = vim.fn.bufwinid(src)
  if src_win == -1 then
    src_win = vim.api.nvim_get_current_win()
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "quire"
  vim.bo[buf].modifiable = false
  pcall(vim.api.nvim_buf_set_name, buf, "quire://" .. vim.fn.fnamemodify(vim.api.nvim_buf_get_name(src), ":t"))

  local st = {
    src = src,
    buf = buf,
    win = open_window(src_win, buf),
    gen = 0,
    running = false,
    pending = false,
    images = {},
    dir = cache .. "/" .. vim.fn.getpid() .. "-" .. src,
    group = vim.api.nvim_create_augroup("quire_" .. src, { clear = true }),
  }
  states[src] = st
  vim.fn.mkdir(st.dir, "p")

  local events = M.config.live and { "BufWritePost", "TextChanged", "InsertLeave" } or { "BufWritePost" }
  vim.api.nvim_create_autocmd(events, {
    group = st.group,
    buffer = src,
    callback = function()
      if vim.b[src].changedtick ~= st.tick then
        schedule(st)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = st.group,
    buffer = src,
    callback = function()
      sync_scroll(st)
    end,
  })
  vim.api.nvim_create_autocmd({ "VimResized", "WinResized" }, {
    group = st.group,
    callback = function()
      if valid_win(st.win) and math.min(vim.api.nvim_win_get_width(st.win), M.config.max_width) ~= st.cols then
        schedule(st)
      end
    end,
  })
  -- :q on the Markdown window also closes the preview, so Neovim can exit
  vim.api.nvim_create_autocmd("QuitPre", {
    group = st.group,
    callback = function()
      if vim.api.nvim_get_current_buf() == src then
        M.close(src)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWinLeave", "BufDelete", "BufWipeout" }, {
    group = st.group,
    buffer = src,
    callback = function()
      vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(src) or vim.fn.bufwinid(src) == -1 then
          M.close(src)
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = st.group,
    pattern = tostring(st.win),
    callback = function()
      vim.schedule(function()
        M.close(src)
        vim.b[src].quire_dismissed = true
      end)
    end,
  })
  vim.keymap.set("n", "q", function()
    vim.b[src].quire_dismissed = true
    M.close(src)
  end, { buffer = buf, desc = "Close Quire preview" })
  vim.keymap.set("n", "r", function()
    render(st)
  end, { buffer = buf, desc = "Re-render" })
  vim.keymap.set("n", "o", function()
    M.browser(src)
  end, { buffer = buf, desc = "Open in browser" })

  render(st)
end

function M.toggle(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local src = find(buf)
  if src then
    vim.b[src].quire_dismissed = true
    return M.close(src)
  end
  vim.b[buf].quire_dismissed = nil
  M.open(buf)
end

function M.refresh(buf)
  local _, st = find(buf or vim.api.nvim_get_current_buf())
  if st then
    render(st)
  end
end

function M.browser(buf)
  local src = find(buf or vim.api.nvim_get_current_buf()) or buf or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(src)
  local text = table.concat(vim.api.nvim_buf_get_lines(src, 0, -1, false), "\n")
  local out = cache .. "/browser-" .. src
  vim.fn.mkdir(out, "p")
  vim.system(vim.list_extend({
    M.config.python,
    M.config.renderer,
    "-",
    "--base-dir",
    file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd(),
    "--out",
    out,
    "--browser",
    "--title",
    file ~= "" and vim.fn.fnamemodify(file, ":t") or "quire",
  }, theme_args()), { stdin = text, text = true }, function(obj)
    vim.schedule(function()
      if obj.code == MISSING_DEPS and M.config.auto_install and not install_tried then
        install_tried = true
        M.install(function(ok)
          if ok then
            M.browser(src)
          end
        end)
      elseif obj.code ~= 0 then
        notify("browser preview failed: " .. (obj.stderr or ""), vim.log.levels.ERROR)
      end
    end)
  end)
end

local installing = nil -- callbacks waiting for a running install

--- Download the renderer's Python dependencies (Python-Markdown, Pygments) into
--- ~/.local/share/quire. Runs automatically on first use unless `auto_install = false`.
---@param cb? fun(ok: boolean)
function M.install(cb)
  if installing then
    installing[#installing + 1] = cb
    return
  end
  installing = { cb }
  notify("installing Python dependencies (Python-Markdown, Pygments)…")
  vim.system({ M.config.python, M.config.renderer, "--install" }, { text = true }, function(obj)
    vim.schedule(function()
      local ok = obj.code == 0
      if ok then
        notify("dependencies installed")
      else
        notify("installing dependencies failed:\n" .. vim.trim(obj.stderr or ""), vim.log.levels.ERROR)
      end
      local waiting = installing
      installing = nil
      for _, fn in ipairs(waiting) do
        fn(ok)
      end
    end)
  end)
end

--- Re-render every open preview (after a theme or colorscheme change).
function M.refresh_all()
  for _, st in pairs(states) do
    render(st)
  end
end

--- Switch theme at runtime. No argument prints the current one.
---@param name? string
function M.set_theme(name)
  if not name or name == "" then
    local base = themes.resolve(M.config)
    local current = type(M.config.theme) == "string" and M.config.theme or "custom"
    return notify(("theme: %s (renders with %s)"):format(current, base))
  end
  if name ~= "auto" and not themes.builtin()[name] and not (M.config.themes or {})[name] then
    local names = table.concat(themes.names(M.config), ", ")
    return notify(("unknown theme %q; try one of: %s"):format(name, names), vim.log.levels.ERROR)
  end
  M.config.theme = name
  M.refresh_all()
end

function M.theme_names()
  return themes.names(M.config)
end

local function maybe_auto_open(buf, win)
  if not M.config.auto_open or states[buf] or vim.b[buf].quire_dismissed then
    return
  end
  if vim.bo[buf].buftype ~= "" or vim.bo[buf].filetype ~= "markdown" then
    return
  end
  if not valid_win(win) or vim.api.nvim_win_get_config(win).relative ~= "" or vim.fn.win_gettype(win) ~= "" then
    return
  end
  -- terminal detection can process pending events, so check states again afterwards
  if supported() and not states[buf] then
    M.open(buf)
  end
end

local initialized = false

--- Register highlights and autocommands. Idempotent; runs on setup(), the first Markdown buffer
--- or the first :Quire, so calling setup() is optional.
function M.init()
  if initialized then
    return
  end
  initialized = true
  vim.fn.mkdir(cache, "p")
  themes.define_highlights()
  local group = vim.api.nvim_create_augroup("quire", { clear = true })
  -- previews follow the colorscheme (and dark/light switches) without a manual refresh
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      themes.define_highlights()
      M.refresh_all()
    end,
  })
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "background",
    callback = function()
      M.refresh_all()
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      for src in pairs(states) do
        M.close(src)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
    group = group,
    callback = function(ev)
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(ev.buf) then
          maybe_auto_open(ev.buf, vim.fn.bufwinid(ev.buf))
        end
      end)
    end,
  })
  -- lazy-loading on ft=markdown means a Markdown buffer may already be on screen
  vim.schedule(function()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      maybe_auto_open(vim.api.nvim_win_get_buf(win), win)
    end
  end)
end

--- Optional: override the defaults (see `:h quire-config`).
---@param opts? quire.Config|{}
function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
  M.init()
end

return M
