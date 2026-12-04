# ✦ quire.nvim

Real Markdown rendering inside your terminal: fonts, tables and code drawn as pixels, transparent,
in your colorscheme.

![quire.nvim](.github/showcase.webp)

## Install

**1. System packages** (needs Ghostty or kitty)

```sh
sudo pacman -S python imagemagick           # Arch✦
sudo dnf install python3 ImageMagick        # Fedora
sudo emerge --ask media-gfx/imagemagick     # Gentoo
brew install python imagemagick             # macOS
```

Rendering uses your default browser if it's Firefox or Chromium-based (Chrome, Brave, Helium, …),
otherwise any of those you have installed. Safari can't render headless; on a Safari-only Mac,
install Firefox or Chrome.

**2. Plugin**

With [lazy.nvim](https://github.com/folke/lazy.nvim), save this as
`~/.config/nvim/lua/plugins/quire.lua` (any file lazy loads specs from works), then restart Neovim:

```lua
return {
  "zanexGHG/quire.nvim",
  dependencies = { { "folke/snacks.nvim", opts = { image = { enabled = true } } } },
  build = ":Quire install",
  cmd = "Quire",
  ft = "markdown",
  keys = { { "<leader>mp", "<cmd>Quire<cr>", desc = "Markdown preview" } },
  opts = {},
}
```

Without a plugin manager, clone both into Neovim's package directory:

```sh
dir=~/.local/share/nvim/site/pack/plugins/start
git clone https://github.com/zanexGHG/quire.nvim "$dir/quire.nvim"
git clone https://github.com/folke/snacks.nvim "$dir/snacks.nvim"
```

then add this to `~/.config/nvim/init.lua` and run `:Quire install` once:

```lua
require("snacks").setup({ image = { enabled = true } })
vim.keymap.set("n", "<leader>mp", "<cmd>Quire<cr>", { desc = "Markdown preview" })
```

**3. Check**: `:checkhealth quire`

## Usage

Markdown files open a preview automatically. `<leader>mp` toggles it in any buffer.

| Command | |
|---|---|
| `:Quire` | toggle preview |
| `:Quire browser` | open in your browser |
| `:Quire theme <name>` | switch theme |

Colours follow your colorscheme. Options, themes and highlight groups: `:help quire`.

## License

[GPL-2.0](LICENSE)
