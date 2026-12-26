# my-lazyvim

A fast, minimal **Neovim (LazyVim + pure-Lua UI)** setup tightly integrated with **Tmux** and **Ghostty**, packaged for [GNU Stow](https://www.gnu.org/software/stow/).

## Highlights

- **Neovim (~28 ms startup)**
  - Heavy UI plugins (`noice.nvim`, `nui.nvim`, `lualine.nvim`, `bufferline.nvim`) replaced with lightweight pure-Lua modules (`statusline`, `notify`, `opacity`, `intro`, `markdown_render`, `markdown_list`).
  - **Custom Markdown Renderer**: auto-wrapped rounded box-drawing tables (`╭─┬─╮`), inline formatting & links, per-row anti-conceal, and automatic theme switching (**Sakura** in tmux dark mode, **Oasis Starlight** in tmux light mode).
  - **Smart Markdown Lists** (scoped to `~/ryan/**/*.md`): Obsidian-style continuation, automatic ordered-list renumbering with atomic undo, and 2-space colon-indent continuation.
  - **Unified Overseer Task Runner (`tmux` strategy)**: single compact template covering C/C++ (CMake / Make / standalone), Python (`uv` / venv), JS/TS (`bun` / `pnpm` / `yarn` / `npm`), C#/.NET, and Java (Gradle / Maven / standalone), with optional CLI args.
  - **Native-feel Tools**: `mini.files` with delete-only confirmation (`permanent_delete = false`), `snacks.image` top-right float preview for Mermaid/Math/images, debounced `SmartAutoSave`, and live Ghostty opacity popup.
- **Tmux**
  - Dynamic light/dark theme synced via `#{client_theme}` (`Oasis Starlight` / `Black Metal`).
  - `allow-passthrough all` for Kitty Graphics Protocol in Ghostty.
  - Interactive `fzf` popups for sessions, projects, URLs, themes, opacity, keybindings, ports/processes, SSH, TeX/PDF, and more.
- **Ghostty**
  - Matching `Oasis` & `Sequoia Monochrome` themes, GLSL cursor shaders, and live `nvim-opacity.conf` integration.

## Structure

```text
.
├── nvim/.config/nvim/      # LazyVim + pure-Lua native UI & Overseer tasks
├── tmux/.config/tmux/      # tmux.conf, themes.conf & popup scripts
└── ghostty/.config/ghostty/# config, themes, shaders & opacity override
```

## Prerequisites

- **Neovim** >= 0.11 (tested on 0.13)
- **Tmux** >= 3.4 & [TPM](https://github.com/tmux-plugins/tpm)
- **Ghostty** (with a Nerd Font)
- **GNU Stow**, `git`, `ripgrep`, `fd`, `fzf`, `wl-clipboard` (Wayland)
- Optional: `stylua`, `mmdc` (Mermaid), `magick` (ImageMagick), `zathura` (PDF), `dotnet` (C#), `java`/`jdk` (Java), `uv` (Python), `bun` (JS/TS)

## Installation

```bash
git clone https://github.com/rcryan-hniht/my-lazyvim.git
cd my-lazyvim

# Back up any existing configs first, then symlink with GNU Stow:
stow nvim tmux ghostty

# Install Tmux plugins inside tmux:
# Press Ctrl+Space then I
```

Open `nvim` and let `lazy.nvim` install plugins automatically.

## Keybindings

### Neovim
| Key | Action |
| :--- | :--- |
| `<leader>e` / `<leader>E` | Toggle `mini.files` (current file / cwd) |
| `<leader>or` / `<leader>oR` | Overseer run template (no args / with args) |
| `<leader>oo` / `<leader>ot` | Toggle Overseer task list |
| `<leader>uo` / `<leader>uT` | Ghostty opacity popup / toggle transparency |
| `<leader>um` | Toggle native Markdown renderer |
| `<leader>re` | Restart Neovim |
| `<C-S-h/j/k/l>` | Navigate Neovim splits & Tmux panes |
| `G` | Jump to EOF with 20 blank scroll lines below |

### Tmux (`prefix = Ctrl+Space`)
| Key | Action |
| :--- | :--- |
| `prefix + O` | Ghostty opacity popup |
| `prefix + C` | Colorscheme switcher (Ghostty / Tmux / Nvim) |
| `prefix + P` | Project sessionizer |
| `prefix + g` | LazyGit popup |
| `prefix + F` | Keybind finder |
| `prefix + \` / `-` | Split horizontal / vertical (current path) |
| `prefix + r` | Reload `tmux.conf` |

## License

See [LICENSE](LICENSE).
