#!/bin/bash
set -euo pipefail

LOGFILE="$HOME/.dotfiles-setup.log"

usage() {
  cat <<'EOF'
Usage: ./setup.sh [--dry-run] [DOTFILES_DIR]
       DOTFILES_DIR=/path/to/dotfiles ./setup.sh [--dry-run]

Options:
  --dry-run   状態変更を行わずに実行予定のみを表示する
  -h, --help  このヘルプを表示する
EOF
}

# DOTFILES_DIR: 環境変数 > スクリプト引数 > デフォルト
# --dry-run は位置を問わず指定でき、未知のオプションは安全のため拒否する
DRY_RUN=0
ARG_DOTFILES_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      if [ $# -gt 1 ]; then
        echo "エラー: 引数が多すぎます: $*" >&2
        usage >&2
        exit 1
      elif [ $# -eq 1 ]; then
        if [ -n "$ARG_DOTFILES_DIR" ]; then
          echo "エラー: DOTFILES_DIR が重複指定されています: $1" >&2
          usage >&2
          exit 1
        fi
        ARG_DOTFILES_DIR="$1"
      fi
      break
      ;;
    -*)
      echo "エラー: 不明なオプションです: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [ -n "$ARG_DOTFILES_DIR" ]; then
        echo "エラー: 引数が多すぎます: $1" >&2
        usage >&2
        exit 1
      fi
      ARG_DOTFILES_DIR="$1"
      ;;
  esac
  shift
done

if [ -n "${DOTFILES_DIR:-}" ]; then
  DOTFILES_DIR_RAW="$DOTFILES_DIR"
elif [ -n "$ARG_DOTFILES_DIR" ]; then
  DOTFILES_DIR_RAW="$ARG_DOTFILES_DIR"
else
  DOTFILES_DIR_RAW="$HOME/dotfiles"
fi

if [ ! -d "$DOTFILES_DIR_RAW" ]; then
  echo "エラー: DOTFILES_DIR が存在しないかディレクトリではありません: $DOTFILES_DIR_RAW" >&2
  exit 1
fi

# 相対パス指定で自己参照シンボリックリンクを作らないよう物理絶対パスへ正規化する
DOTFILES_DIR=$(cd "$DOTFILES_DIR_RAW" && pwd -P)

if [ ! -f "$DOTFILES_DIR/setup.sh" ] || [ ! -f "$DOTFILES_DIR/Brewfile" ]; then
  echo "エラー: 有効な dotfiles リポジトリではありません: $DOTFILES_DIR" >&2
  exit 1
fi

echo "セットアップを開始します..."
echo "ログ: $LOGFILE"

# =========================================================
# 破壊的コマンドのラッパー関数
# =========================================================
# eval を使わず引数配列で直接実行し、クォート崩れや意図しない展開を防ぐ。
format_cmd() {
  local out=""
  local arg
  local quoted

  for arg in "$@"; do
    printf -v quoted '%q' "$arg"
    out="${out:+$out }$quoted"
  done

  printf '%s' "$out"
}

# 副作用のあるコマンド（mkdir, ln, mv, cp など）を管理
# DRY_RUN=1 の場合、コマンドを表示するだけで実行しない
execute_cmd() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[DRY-RUN] %s\n' "$(format_cmd "$@")"
    return 0
  fi
  "$@"
}

# コマンドの出力を端末に表示しつつログファイルにも保存する
run_and_log() {
  local cmd_display
  cmd_display=$(format_cmd "$@")

  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[DRY-RUN] %s\n' "$cmd_display"
    return 0
  fi
  printf '[RUN] %s\n' "$cmd_display" | tee -a "$LOGFILE"

  local status=0
  set +e
  "$@" 2>&1 | tee -a "$LOGFILE"
  status=${PIPESTATUS[0]}
  set -e

  if [ "$status" -ne 0 ]; then
    printf 'コマンドが失敗しました: %s (exit %s)\n' "$cmd_display" "$status" | tee -a "$LOGFILE" >&2
    return "$status"
  fi
  return 0
}

# 同一行の重複追記を防ぎつつファイル末尾へ 1 行追記する
append_line_if_missing() {
  local line="$1"
  local file="$2"

  if [ -e "$file" ] || [ -L "$file" ]; then
    if [ ! -f "$file" ] || [ ! -r "$file" ]; then
      echo "エラー: 追記先ファイルを読み取れません: $file" >&2
      return 1
    fi
    if grep -Fqx -- "$line" "$file"; then
      if [ "$DRY_RUN" -eq 1 ]; then
        echo "[DRY-RUN] スキップ: $file には既に追記済みです: $line"
      else
        echo "スキップ: $file には既に追記済みです: $line"
      fi
      return 0
    fi
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[DRY-RUN] %s へ追記予定: %s\n' "$file" "$line"
    return 0
  fi

  printf '%s\n' "$line" >> "$file"
}

# Homebrew 公式インストーラは dry-run 時に curl を評価させないため専用関数に分離する
install_homebrew() {
  local installer_url="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[DRY-RUN] /bin/bash -c "%s"\n' "\$(curl -fsSL $installer_url)"
    return 0
  fi
  /bin/bash -c "$(curl -fsSL "$installer_url")"
}

# backup utility
BACKUP_DIR="$HOME/.dotfiles-backup"
canonical_path() {
  local path="$1"
  local path_dir
  local path_base
  local physical_dir

  path_dir=$(dirname "$path")
  path_base=$(basename "$path")
  physical_dir=$(cd "$path_dir" 2>/dev/null && pwd -P) || return 1

  printf '%s/%s\n' "$physical_dir" "$path_base"
}

same_symlink_target() {
  local source="$1"
  local target="$2"
  local link_value
  local link_candidate
  local source_canonical
  local candidate_canonical

  [ -L "$target" ] || return 1

  link_value=$(readlink "$target") || return 1
  if [ "$link_value" = "$source" ]; then
    return 0
  fi

  case "$link_value" in
    /*)
      link_candidate="$link_value"
      ;;
    *)
      link_candidate="$(dirname "$target")/$link_value"
      ;;
  esac

  source_canonical=$(canonical_path "$source") || return 1
  candidate_canonical=$(canonical_path "$link_candidate") || return 1

  [ "$source_canonical" = "$candidate_canonical" ]
}

backup_path_for() {
  local target="$1"
  local timestamp="$2"
  local relative_target

  case "$target" in
    "$HOME"/*)
      relative_target="${target#"$HOME"/}"
      ;;
    *)
      relative_target="${target#/}"
      ;;
  esac

  printf '%s/%s.pre-dotfiles-%s\n' "$BACKUP_DIR" "$relative_target" "$timestamp"
}

unique_backup_path() {
  local backup_path="$1"
  local candidate="$backup_path"
  local suffix=1

  while [ -e "$candidate" ] || [ -L "$candidate" ]; do
    candidate="${backup_path}.${suffix}"
    suffix=$((suffix + 1))
  done

  printf '%s\n' "$candidate"
}

backup_existing_target() {
  local target="$1"
  local timestamp
  local backup_path
  local backup_dir

  if [ "$DRY_RUN" -eq 1 ]; then
    backup_path=$(unique_backup_path "$(backup_path_for "$target" "<timestamp>")")
    echo "[DRY-RUN] 既存の設定をバックアップ予定: $target -> $backup_path"
    return 0
  fi

  timestamp=$(date +%Y%m%d%H%M%S)
  backup_path=$(unique_backup_path "$(backup_path_for "$target" "$timestamp")")
  backup_dir=$(dirname "$backup_path")

  execute_cmd mkdir -p "$backup_dir"
  execute_cmd mv "$target" "$backup_path"
  echo "バックアップ: $target -> $backup_path"
}

link_dotfile() {
  local source="$1"
  local target="$2"

  if [ ! -e "$source" ] && [ ! -L "$source" ]; then
    echo "エラー: リンク元が見つかりません: $source" >&2
    return 1
  fi

  if same_symlink_target "$source" "$target"; then
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "[DRY-RUN] スキップ: $target は既に $source へのシンボリックリンクです。"
    else
      echo "スキップ: $target は既に $source へのシンボリックリンクです。"
    fi
    return 0
  fi

  if [ -e "$target" ] || [ -L "$target" ]; then
    backup_existing_target "$target"
  fi

  execute_cmd ln -snf "$source" "$target"
}

seed_dotfile() {
  local source="$1"
  local target="$2"
  local label="$3"

  if [ ! -e "$source" ] && [ ! -L "$source" ]; then
    echo "エラー: seed ファイルが見つかりません: $source" >&2
    return 1
  fi

  if [ -e "$target" ] || [ -L "$target" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "[DRY-RUN] $label は既に存在するためスキップします: $target"
    else
      echo "$label は既に存在するためスキップします: $target"
    fi
  else
    execute_cmd cp "$source" "$target"
  fi
}

SUDO_KEEPALIVE_PID=""
SUDO_SESSION_CREATED=0
CI_BREWFILE=""

# sudoers は変更せず、セットアップ中だけ sudo timestamp を維持する
ensure_sudo_session() {
  if [ "${SKIP_SUDO_KEEPALIVE:-}" = "1" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "[DRY-RUN] SKIP_SUDO_KEEPALIVE=1 のため sudo keep-alive をスキップします。"
    else
      echo "SKIP_SUDO_KEEPALIVE=1 のため sudo keep-alive をスキップします。"
    fi
    return 0
  fi

  if [ "${CI:-}" = "true" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "[DRY-RUN] CI 環境のため sudo keep-alive をスキップします。"
    else
      echo "CI 環境のため sudo keep-alive をスキップします。"
    fi
    return 0
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] sudo 認証の事前確認と keep-alive"
    return 0
  fi

  if ! command -v sudo >/dev/null 2>&1; then
    echo "sudo が見つからないため sudo keep-alive をスキップします。"
    return 0
  fi

  if [ ! -t 0 ]; then
    echo "非対話端末のため sudo keep-alive をスキップします。"
    return 0
  fi

  if sudo -n -v 2>/dev/null; then
    echo "既存の sudo 認証を検出しました。セットアップ中だけ維持します。"
  else
    echo "Homebrew / cask のインストール中に管理者権限が必要になる場合があります。"
    echo "パスワード再入力を減らすため、ここで sudo 認証を確認します。"
    if ! sudo -v; then
      echo "sudo 認証に失敗しました。" >&2
      return 1
    fi
    SUDO_SESSION_CREATED=1
  fi

  while true; do
    sudo -n -v 2>/dev/null || exit
    sleep 60
  done &
  SUDO_KEEPALIVE_PID=$!
}

cleanup_sudo_session() {
  if [ -n "${SUDO_KEEPALIVE_PID:-}" ]; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    wait "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
  fi

  if [ "${SUDO_SESSION_CREATED:-0}" -eq 1 ]; then
    sudo -k 2>/dev/null || true
  fi
}

cleanup_on_exit() {
  cleanup_sudo_session
  if [ -n "${CI_BREWFILE:-}" ] && [ -f "$CI_BREWFILE" ]; then
    rm -f -- "$CI_BREWFILE"
  fi
}

on_error() {
  local rc=$?
  echo "エラー発生: exit $rc" >&2
  echo "最後の20行 ($LOGFILE):" >&2
  if [ -f "$LOGFILE" ]; then
    tail -n 20 "$LOGFILE" >&2
  fi
  exit "$rc"
}

trap 'on_error' ERR
trap 'cleanup_on_exit' EXIT

# =========================================================
# 1. 必要なディレクトリの作成
# =========================================================
echo "必要なディレクトリを作成しています..."
execute_cmd mkdir -p "$HOME/.config/zsh"
execute_cmd mkdir -p "$HOME/.config/ghostty"
execute_cmd mkdir -p "$HOME/Library/Application Support/Code/User"
execute_cmd mkdir -p "$HOME/.config/mise"
execute_cmd mkdir -p "$HOME/.copilot"
execute_cmd mkdir -p "$HOME/.codex"
execute_cmd mkdir -p "$HOME/.codex/rules"

# =========================================================
# 2. シンボリックリンクの作成
# =========================================================
echo "シンボリックリンクを作成しています..."
link_dotfile "$DOTFILES_DIR/.zshrc" "$HOME/.zshrc"

link_dotfile "$DOTFILES_DIR/.config/zsh/.zshrc" "$HOME/.config/zsh/.zshrc"

# hidden は機密情報用（gitignore済み）
link_dotfile "$DOTFILES_DIR/.config/zsh/hidden" "$HOME/.config/zsh/hidden"

link_dotfile "$DOTFILES_DIR/.config/starship/starship.toml" "$HOME/.config/starship.toml"

link_dotfile "$DOTFILES_DIR/.config/ghostty/config" "$HOME/.config/ghostty/config"

link_dotfile "$DOTFILES_DIR/vscode/settings.json" "$HOME/Library/Application Support/Code/User/settings.json"

link_dotfile "$DOTFILES_DIR/vscode/keybindings.json" "$HOME/Library/Application Support/Code/User/keybindings.json"

link_dotfile "$DOTFILES_DIR/.config/mise/config.toml" "$HOME/.config/mise/config.toml"
# mise trust は mise が利用可能になってから実行する（brew bundle 後）

link_dotfile "$DOTFILES_DIR/.config/nvim" "$HOME/.config/nvim"

link_dotfile "$DOTFILES_DIR/.copilot/copilot-instructions.md" "$HOME/.copilot/copilot-instructions.md"

link_dotfile "$DOTFILES_DIR/.config/codex/AGENTS.md" "$HOME/.codex/AGENTS.md"

# Codex config はローカル状態が混ざりやすいため、初回だけ seed を配置する
seed_dotfile "$DOTFILES_DIR/.config/codex/config.toml" "$HOME/.codex/config.toml" "Codex config"

# Codex rules は sandbox 外実行の例外なので、初回だけ最小 seed を配置する
seed_dotfile "$DOTFILES_DIR/.config/codex/rules/default.rules" "$HOME/.codex/rules/default.rules" "Codex rules"

# =========================================================
# 3. Homebrew のインストールとパス設定
# =========================================================
echo "Homebrew の状態を確認しています..."
# Homebrew 既定プレフィクスをアーキテクチャに応じて決定
ARCH=$(uname -m || true)
if [ "$ARCH" = "arm64" ]; then
  DEFAULT_BREW_PREFIX="/opt/homebrew"
else
  DEFAULT_BREW_PREFIX="/usr/local"
fi
BREW_PREFIX="$DEFAULT_BREW_PREFIX"

if command -v brew >/dev/null 2>&1; then
  BREW_PREFIX=$(brew --prefix)
  echo "Homebrew は既にインストールされています。スキップします。"
elif [ -x "$DEFAULT_BREW_PREFIX/bin/brew" ]; then
  echo "既存の Homebrew を検出しました（PATH 未設定）: $DEFAULT_BREW_PREFIX/bin/brew"
  BREW_SHELLENV_LINE="eval \"\$($DEFAULT_BREW_PREFIX/bin/brew shellenv)\""
  append_line_if_missing "$BREW_SHELLENV_LINE" "$HOME/.zprofile"
  if [ "$DRY_RUN" -eq 0 ]; then
    eval "$("$DEFAULT_BREW_PREFIX/bin/brew" shellenv)"
    BREW_PREFIX=$(brew --prefix)
  fi
else
  echo "Homebrew が見つからないため、インストールします..."
  ensure_sudo_session
  install_homebrew
  BREW_SHELLENV_LINE="eval \"\$($DEFAULT_BREW_PREFIX/bin/brew shellenv)\""
  append_line_if_missing "$BREW_SHELLENV_LINE" "$HOME/.zprofile"
  if [ "$DRY_RUN" -eq 0 ]; then
    eval "$("$DEFAULT_BREW_PREFIX/bin/brew" shellenv)"
    BREW_PREFIX=$(brew --prefix)
  fi
fi

# =========================================================
# 4. Brewfile からアプリとツールのインストール
# =========================================================
# Brewfile は必要なツールとアプリの存在を保証するために使う。
# セットアップ中の一斉更新で自己更新型アプリと競合しないよう、既存パッケージは更新しない。
echo "Brewfile からアプリをインストールしています..."
cd "$DOTFILES_DIR" || exit 1
if [ "$DRY_RUN" -eq 1 ]; then
  echo "[DRY-RUN] cd $DOTFILES_DIR"
  echo "[DRY-RUN] HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --no-upgrade --verbose"
  echo "[DRY-RUN] 必要な依存関係がある場合のみ sudo 認証の事前確認と keep-alive"
  echo "[DRY-RUN] 不足がある場合のみ HOMEBREW_NO_AUTO_UPDATE=1 brew bundle install --no-upgrade --verbose"
else
  if [ "${CI:-}" = "true" ]; then
    # CI環境では、GUIアプリ（cask）、Macアプリ（mas）、VS Code拡張機能（vscode）を除外する
    CI_BREWFILE=$(mktemp "${TMPDIR:-/tmp}/dotfiles-ci-brewfile.XXXXXX")
    grep -E -v '^(cask|mas|vscode)' "$DOTFILES_DIR/Brewfile" > "$CI_BREWFILE"
    if HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --no-upgrade --verbose --file="$CI_BREWFILE"; then
      echo "Brewfile (CI) の依存関係は既に満たされています。"
    else
      run_and_log env HOMEBREW_NO_AUTO_UPDATE=1 brew bundle install --no-upgrade --verbose --file="$CI_BREWFILE" || { echo "brew bundle に失敗しました" >&2; exit 1; }
    fi
  else
    # ローカルのMacでは不足している依存関係だけをインストール
    if HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --no-upgrade --verbose; then
      echo "Brewfile の依存関係は既に満たされています。"
    else
      echo "Brewfile の依存関係に不足があります。インストール前に sudo 認証を確認します。"
      ensure_sudo_session
      run_and_log env HOMEBREW_NO_AUTO_UPDATE=1 brew bundle install --no-upgrade --verbose || { echo "brew bundle に失敗しました" >&2; exit 1; }
    fi
  fi
fi

# =========================================================
# 5. Elan (Lean 4) のセットアップ
# =========================================================
echo "Lean 4 / Elan の状態を確認しています..."

ELAN_BIN="$BREW_PREFIX/bin/elan"
ELAN_HOME_DIR="${ELAN_HOME:-$HOME/.elan}"
ELAN_SETTINGS_FILE="$ELAN_HOME_DIR/settings.toml"
LEAN_DEFAULT_TOOLCHAIN="leanprover/lean4:stable"

# 実行時は Brewfile 処理後に Homebrew 管理の Elan が存在する必要がある。
# dry-run ではインストール自体を行わないため、未導入でも後続の予定を表示する。
if [ "$DRY_RUN" -eq 0 ] && [ ! -x "$ELAN_BIN" ]; then
  echo "Elan が見つかりません: $ELAN_BIN" >&2
  echo "brew bundle で elan-init がインストールされているか確認してください。" >&2
  exit 1
elif [ "$DRY_RUN" -eq 1 ] && [ ! -x "$ELAN_BIN" ]; then
  echo "[DRY-RUN] Brewfile から elan-init をインストールした後、$ELAN_BIN の存在を確認予定です。"
fi

# 既存の Elan 設定を読めない場合は、推測で上書きしない。
if [ -e "$ELAN_HOME_DIR" ] || [ -L "$ELAN_HOME_DIR" ]; then
  if [ ! -d "$ELAN_HOME_DIR" ] || [ ! -r "$ELAN_HOME_DIR" ] || [ ! -x "$ELAN_HOME_DIR" ]; then
    echo "Elan の設定ディレクトリを読み取れません: $ELAN_HOME_DIR" >&2
    exit 1
  fi
fi

ELAN_DEFAULT_CONFIGURED=0
if [ -e "$ELAN_SETTINGS_FILE" ] || [ -L "$ELAN_SETTINGS_FILE" ]; then
  if [ ! -f "$ELAN_SETTINGS_FILE" ] || [ ! -r "$ELAN_SETTINGS_FILE" ]; then
    echo "Elan の設定ファイルを読み取れません: $ELAN_SETTINGS_FILE" >&2
    exit 1
  fi

  if grep -Eq '^[[:space:]]*default_toolchain[[:space:]]*=' "$ELAN_SETTINGS_FILE"; then
    ELAN_DEFAULT_CONFIGURED=1
  else
    grep_status=$?
    if [ "$grep_status" -ne 1 ]; then
      echo "Elan の設定ファイルを確認できませんでした: $ELAN_SETTINGS_FILE" >&2
      exit 1
    fi
  fi
fi

if [ "$ELAN_DEFAULT_CONFIGURED" -eq 1 ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] Elan の default toolchain は設定済みのため、既存設定を維持します: $ELAN_SETTINGS_FILE"
  else
    echo "Elan の default toolchain は設定済みのため、既存設定を維持します: $ELAN_SETTINGS_FILE"
  fi
else
  run_and_log "$ELAN_BIN" default "$LEAN_DEFAULT_TOOLCHAIN"
fi

# =========================================================
# 6. opam (OCaml) のセットアップ
# =========================================================
echo "OCaml / opam の状態を確認しています..."

OPAM_PACKAGES_FILE="$DOTFILES_DIR/scripts/opam-packages.sh"
if [ ! -r "$OPAM_PACKAGES_FILE" ]; then
  echo "opam package 定義が見つかりません: $OPAM_PACKAGES_FILE" >&2
  exit 1
fi
# shellcheck source=scripts/opam-packages.sh
source "$OPAM_PACKAGES_FILE"

read -r -a ocaml_dev_packages <<< "$OCAML_DEV_PACKAGES"
read -r -a metaocaml_dev_packages <<< "$METAOCAML_DEV_PACKAGES"

opam_is_initialized() {
  opam --cli=2.1 switch list --short --safe >/dev/null 2>&1
}

opam_switch_exists() {
  local switch_name="$1"
  local switches

  switches=$(opam --cli=2.1 switch list --short --safe 2>/dev/null) || return 1
  grep -Fxq "$switch_name" <<< "$switches"
}

validate_default_ocaml_switch() {
  local installed

  installed=$(opam --cli=2.1 list \
      --switch="$OCAML_SWITCH" \
      --installed \
      --short \
      base-metaocaml-ocamlfind \
      --safe 2>/dev/null) || installed=""
  if grep -Fxq "base-metaocaml-ocamlfind" <<< "$installed"; then
    echo "$OCAML_SWITCH switch が MetaOCaml 環境になっています。" >&2
    echo "通常 OCaml 用の $OCAML_SWITCH switch を別途用意してから再実行してください。" >&2
    return 1
  fi
}

validate_metaocaml_switch() {
  local installed

  installed=$(opam --cli=2.1 list \
      --switch="$METAOCAML_SWITCH" \
      --installed \
      --short \
      "$METAOCAML_COMPILER" \
      --safe 2>/dev/null) || installed=""
  if ! grep -Fxq "ocaml-variants" <<< "$installed"; then
    echo "$METAOCAML_SWITCH switch は $METAOCAML_COMPILER を使用していません。" >&2
    echo "既存 switch は変更しません。名前または compiler を確認してください。" >&2
    return 1
  fi
}

if [ "${SKIP_OCAML_SETUP:-}" = "1" ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] SKIP_OCAML_SETUP=1 のため OCaml setup をスキップ予定です。"
  else
    echo "SKIP_OCAML_SETUP=1 のため OCaml setup をスキップします。"
  fi
elif ! command -v opam >/dev/null 2>&1; then
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] Brewfile から opam をインストールした後、次の OCaml setup を実行予定です。"
    echo "[DRY-RUN] 未初期化の場合のみ opam --cli=2.1 init --no-setup --yes"
    echo "[DRY-RUN] $OCAML_SWITCH switch がない場合のみ opam --cli=2.1 switch create $OCAML_SWITCH --packages=ocaml --yes"
    echo "[DRY-RUN] $METAOCAML_SWITCH switch がない場合のみ opam --cli=2.1 switch create $METAOCAML_SWITCH $METAOCAML_COMPILER --yes"
    echo "[DRY-RUN] opam --cli=2.1 install --switch=$OCAML_SWITCH --yes $OCAML_DEV_PACKAGES"
    echo "[DRY-RUN] opam --cli=2.1 install --switch=$METAOCAML_SWITCH --yes $METAOCAML_DEV_PACKAGES"
    echo "[DRY-RUN] opam --cli=2.1 switch set $OCAML_SWITCH"
  else
    echo "opam が見つかりません。brew bundle で opam がインストールされているか確認してください。" >&2
    exit 1
  fi
else
  if ! opam_is_initialized; then
    run_and_log opam --cli=2.1 init --no-setup --yes
  fi

  if opam_switch_exists "$OCAML_SWITCH"; then
    validate_default_ocaml_switch
  elif [ "$DRY_RUN" -eq 1 ] && ! opam_is_initialized; then
    echo "[DRY-RUN] opam init 後も $OCAML_SWITCH switch がない場合のみ作成予定です。"
    echo "[DRY-RUN] opam --cli=2.1 switch create $OCAML_SWITCH --packages=ocaml --yes"
  else
    run_and_log opam --cli=2.1 switch create "$OCAML_SWITCH" --packages=ocaml --yes
  fi

  if opam_switch_exists "$METAOCAML_SWITCH"; then
    validate_metaocaml_switch
  else
    run_and_log opam --cli=2.1 switch create "$METAOCAML_SWITCH" "$METAOCAML_COMPILER" --yes
  fi

  run_and_log opam --cli=2.1 install --switch="$OCAML_SWITCH" --yes "${ocaml_dev_packages[@]}"
  run_and_log opam --cli=2.1 install --switch="$METAOCAML_SWITCH" --yes "${metaocaml_dev_packages[@]}"
  run_and_log opam --cli=2.1 switch set "$OCAML_SWITCH"
fi

# =========================================================
# 7. mise のセットアップ
# =========================================================
# mise は brew bundle 後に存在するはずなのでここで trust と install を行う
if [ "${SKIP_MISE_INSTALL:-}" = "1" ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] SKIP_MISE_INSTALL=1 のため mise trust と mise install をスキップ予定です。"
  else
    echo "SKIP_MISE_INSTALL=1 のため mise trust と mise install をスキップします。"
  fi
elif [ "$DRY_RUN" -eq 0 ] && command -v mise >/dev/null 2>&1; then
  echo "mise が見つかりました。設定を信頼し、ツールの不足を確認します..."
  if [ -f "$DOTFILES_DIR/.config/mise/config.toml" ]; then
    if ! run_and_log mise trust "$DOTFILES_DIR/.config/mise/config.toml"; then
      echo "mise trust に失敗しました" >&2
      exit 1
    fi

    if MISE_TERMINAL_PROGRESS=false mise install --dry-run-code --jobs=1; then
      echo "mise のツールは既にインストールされています。"
    else
      echo "mise のツールに不足があります。インストールします..."
      if ! run_and_log env MISE_TERMINAL_PROGRESS=false mise install --jobs=1; then
        echo "mise install に失敗しました" >&2
        exit 1
      fi
    fi
  else
    echo "mise 設定ファイルが見つかりません: $DOTFILES_DIR/.config/mise/config.toml" >&2
    exit 1
  fi
elif [ "$DRY_RUN" -eq 1 ]; then
  echo "[DRY-RUN] mise の信頼設定とツール不足確認"
  echo "[DRY-RUN] mise trust $DOTFILES_DIR/.config/mise/config.toml"
  echo "[DRY-RUN] MISE_TERMINAL_PROGRESS=false mise install --dry-run-code --jobs=1"
  echo "[DRY-RUN] 不足がある場合のみ MISE_TERMINAL_PROGRESS=false mise install --jobs=1"
else
  echo "mise が見つかりません。brew bundle で mise がインストールされているか確認してください。" >&2
  exit 1
fi

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[DRY-RUN] すべての処理がスキップされました。実行時は --dry-run を外してください。"
else
  echo "すべてのセットアップが完了しました！ターミナルを再起動してください。"
  echo "現在のシェルへ通常 OCaml を反映する場合: eval \"\$(opam env --switch=default)\""
fi
