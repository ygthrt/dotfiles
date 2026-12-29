##### Language/Editor #####
export LANG=ja_JP.UTF-8
export EDITOR="nvim"

#### starship
if command -v starship >/dev/null 2>&1; then
  eval "$(starship init zsh)"
fi

#### mise/codex
# Codex opens this dotfiles repo in fresh worktrees. In that context, mise
# discovers .config/mise/config.toml as a local project config and asks for
# trust for every new worktree path. Stop local discovery there; the installed
# global ~/.config/mise/config.toml still applies.
_mise_set_codex_dotfiles_ceiling() {
  [[ "$PWD" == "$HOME/.codex/worktrees/"* ]] || return 0

  local root
  root="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)" || return 0
  [[ "$root" == "$HOME/.codex/worktrees/"*"/dotfiles" ]] || return 0
  [[ -f "$root/.config/mise/config.toml" ]] || return 0

  case ":${MISE_CEILING_PATHS:-}:" in
    *":$PWD:"*) ;;
    *) export MISE_CEILING_PATHS="$PWD${MISE_CEILING_PATHS:+:$MISE_CEILING_PATHS}" ;;
  esac
}
autoload -Uz add-zsh-hook
_mise_set_codex_dotfiles_ceiling
add-zsh-hook chpwd _mise_set_codex_dotfiles_ceiling

#### autosuggestions
if [[ -n "${HOMEBREW_PREFIX:-}" && -r "$HOMEBREW_PREFIX/share/zsh-autosuggestions/zsh-autosuggestions.zsh" ]]; then
  source "$HOMEBREW_PREFIX/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
fi

# ==========================================
# Completion settings
# ==========================================
# Initialize completion system
autoload -Uz compinit && compinit

# Enable menu selection for completion candidates
zstyle ':completion:*' menu select

# Case-insensitive completion and partial matching
zstyle ':completion:*' matcher-list '' 'm:{[:lower:]}={[:upper:]}' '+l:|=* r:|=*'

#### History search with arrow keys #####
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey "^[[A" up-line-or-beginning-search
bindkey "^[[B" down-line-or-beginning-search

#### Make word deletion stop at path separators, etc.
WORDCHARS=''

#### Apply hidden sources (ignored by Git; e.g., secrets or machine-specific)
#### It reads all top-level .zsh files in hidden/
HIDDEN_ALIASES_DIR="$HOME/.config/zsh/hidden"
if [ -d "$HIDDEN_ALIASES_DIR" ]; then
  for f in "$HIDDEN_ALIASES_DIR"/*.zsh(N); do
    if [ -r "$f" ] && [ -f "$f" ]; then
      source "$f"
    fi
  done
fi

# ==========================================
# opam (OCaml パッケージマネージャー)
# ==========================================
[[ ! -r ~/.opam/opam-init/init.zsh ]] || source ~/.opam/opam-init/init.zsh  > /dev/null 2> /dev/null

# 通常の shell 環境を切り替えず、既存の MetaOCaml switch 内だけで実行する。
metaocaml() {
  opam exec --switch=metaocaml -- metaocaml "$@"
}

metaocamlc() {
  opam exec --switch=metaocaml -- metaocamlc "$@"
}

metaocamlopt() {
  opam exec --switch=metaocaml -- metaocamlopt "$@"
}

# MetaOCaml対応のutop
metautop() {
  opam exec --switch=metaocaml -- utop-full "$@"
}

# ==========================================
# mise (環境構築・バージョン管理)
# ==========================================
if command -v mise >/dev/null 2>&1; then
  eval "$(mise activate zsh)"
fi

# Homebrew専用のクリーンなPATHでBrewfileを出力する
alias brew-dump='env PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" brew bundle dump --force'

alias vim="nvim"
alias vi="nvim"

# cdコマンドを省略してディレクトリ名のみで移動できる（今回設定したもの）
setopt AUTO_CD

# 入力したコマンドのスペルミスを自動で訂正・提案してくれる
setopt CORRECT

# コマンド履歴に同じコマンドが連続して残らないようにする
setopt HIST_IGNORE_DUPS

# 複数のターミナル（タブ）を開いている場合、コマンド履歴を共有する
setopt SHARE_HISTORY

# cdで移動するたびに履歴を保存し、「cd -[Tab]」で過去のディレクトリにアクセスできるようにする
setopt AUTO_PUSHD

# ==========================================
# zsh-syntax-highlighting
# ==========================================
# ZLE ウィジェット（compinit や履歴検索キーバインド等）の定義後に読み込む必要があるため末尾に配置する
if [[ -n "${HOMEBREW_PREFIX:-}" && -r "$HOMEBREW_PREFIX/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ]]; then
  source "$HOMEBREW_PREFIX/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
fi
