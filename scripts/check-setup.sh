#!/bin/bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$ROOT"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-check.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
export HOME="$WORK/home" PATH="/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "$HOME" "$WORK/bin"

fail() {
  echo "失敗: $*" >&2
  exit 1
}

# -n の第2引数以降は検査されないため、必ずファイルごとに起動する。
check_syntax() {
  local file
  for file in setup.sh scripts/*.sh; do
    /bin/bash -n "$file" || return 1
  done
  for file in .zshrc .config/zsh/.zshrc; do
    /bin/zsh -n "$file" || return 1
  done
}

check_syntax
(
  mkdir -p "$WORK/syntax/scripts" "$WORK/syntax/.config/zsh"
  cd "$WORK/syntax"
  touch setup.sh scripts/second.sh .zshrc .config/zsh/.zshrc
  check_syntax
  for file in scripts/second.sh .config/zsh/.zshrc; do
    echo 'if then' > "$file"
    if check_syntax 2>/dev/null; then
      fail "$file の構文エラーを見逃しました"
    fi
    : > "$file"
  done
)
echo "OK: Bash / Zsh の構文検査"

# shellcheck source=scripts/setup-homebrew.sh
source "$ROOT/scripts/setup-homebrew.sh"
DRY_RUN=0
line="eval \"\$(/opt/homebrew/bin/brew shellenv)\""
for scenario in missing empty newline no-newline comment existing; do
  file="$HOME/.zprofile-$scenario"
  : > "$WORK/expected"
  case "$scenario" in
    missing) ;;
    empty) : > "$file" ;;
    newline|no-newline|comment)
      original='export EXISTING=1'
      if [ "$scenario" = comment ]; then original='# existing'; fi
      printf '%s\n' "$original" > "$WORK/expected"
      printf '%s' "$original" > "$file"
      if [ "$scenario" = newline ]; then printf '\n' >> "$file"; fi
      ;;
    existing) printf '%s\n' "$line" > "$file" ;;
  esac
  printf '%s\n' "$line" >> "$WORK/expected"
  for run in 1 2; do
    append_line_if_missing "$line" "$file" >/dev/null
    diff -u "$WORK/expected" "$file" || fail ".zprofile ($scenario, $run 回目)"
  done
done
echo "OK: .zprofile の既存行保持と重複防止"

# 部分的に届いたインストーラーが実行された場合はマーカーが残る。
ensure_sudo_session() { :; }
curl() {
  touch "$HOME/fetched"
  if [ "$scenario" != empty-failure ]; then
    cat <<'EOF'
touch "$HOME/executed"
mkdir -p "$HOME/brew/bin"
ln -s /usr/bin/true "$HOME/brew/bin/brew"
EOF
  fi
  [ "$scenario" = success ] || return 22
}
scenario=success
DRY_RUN=1
configure_homebrew "$HOME/brew" >/dev/null
[ ! -e "$HOME/fetched" ] && [ ! -e "$HOME/.zprofile" ] || fail "dry-run で取得または追記しました"
DRY_RUN=0
for scenario in empty-failure partial-failure; do
  if configure_homebrew "$HOME/brew" > "$WORK/log" 2>&1; then
    fail "取得失敗を見逃しました ($scenario)"
  fi
  grep -Fq 'インストーラーの取得に失敗' "$WORK/log" || fail "取得エラーが不明です"
  [ ! -e "$HOME/executed" ] || fail "取得失敗後に実行しました"
  [ ! -e "$HOME/.zprofile" ] || fail "取得失敗後に追記しました"
done
scenario=success
configure_homebrew "$HOME/brew" >/dev/null
[ -f "$HOME/executed" ] && [ -s "$HOME/.zprofile" ] || fail "取得成功後の初期設定"
echo "OK: Homebrew の取得成功・失敗とドライラン"

# opam の照会に失敗した後の変更も検出するため、setup.sh を最後まで通す。
cat > "$WORK/bin/brew" <<'EOF'
#!/bin/bash
case "$1" in
  --prefix) echo "$HOME" ;;
  bundle) [ "$2" = check ] ;;
  *) exit 1 ;;
esac
EOF
cat > "$WORK/bin/opam" <<'EOF'
#!/bin/bash
case "$2 $3" in
  'switch list') printf 'default\nmetaocaml\n' ;;
  'list --switch=default')
    if [ "$CASE" = default-error ]; then exit 2; fi
    if [ "$CASE" = wrong-default ]; then echo base-metaocaml-ocamlfind; fi ;;
  'list --switch=metaocaml')
    if [ "$CASE" = metaocaml-error ]; then exit 2; fi
    if [ "$CASE" != wrong-compiler ]; then echo ocaml-variants; fi ;;
  *) echo "$*" >> "$HOME/changes" ;;
esac
EOF
chmod +x "$WORK/bin/brew" "$WORK/bin/opam"
for scenario in success default-error metaocaml-error wrong-default wrong-compiler; do
  home="$WORK/$scenario"
  mkdir -p "$home/bin"
  ln -s /usr/bin/true "$home/bin/elan"
  result=0
  env -i HOME="$home" PATH="$WORK/bin:$PATH" CASE="$scenario" \
    SKIP_SUDO_KEEPALIVE=1 SKIP_MISE_INSTALL=1 DOTFILES_DIR="$ROOT" \
    ./setup.sh > "$WORK/log" 2>&1 || result=$?
  if [ "$scenario" = success ]; then
    if [ "$result" -ne 0 ] || ! grep -Fq 'switch set default' "$home/changes"; then
      cat "$WORK/log" >&2
      fail "正常な空結果で停止しました"
    fi
    [ -L "$home/.gemini/config/AGENTS.md" ] || fail "Antigravity AGENTS.md がシンボリックリンクではありません"
    if [ ! -f "$home/.gemini/config/config.json" ] || [ -L "$home/.gemini/config/config.json" ]; then
      fail "Antigravity config.json seed が通常ファイルとして配置されていません"
    fi
    if [ ! -f "$home/.gemini/antigravity-cli/settings.json" ] || [ -L "$home/.gemini/antigravity-cli/settings.json" ]; then
      fail "Antigravity CLI settings.json seed が通常ファイルとして配置されていません"
    fi
    cmp -s "$ROOT/.config/antigravity/config.json" "$home/.gemini/config/config.json" || fail "Antigravity config.json の内容が seed と一致しません"
    cmp -s "$ROOT/.config/antigravity/cli-settings.json" "$home/.gemini/antigravity-cli/settings.json" || fail "Antigravity CLI settings.json の内容が seed と一致しません"

    # 再実行時に既存の seed 配置先（ローカル変更）が上書きされず、不要なバックアップも作られないことを確認する。
    printf '{"local":true}\n' > "$home/.gemini/config/config.json"
    printf '{"local":true}\n' > "$home/.gemini/antigravity-cli/settings.json"
    env -i HOME="$home" PATH="$WORK/bin:$PATH" CASE="$scenario" \
      SKIP_SUDO_KEEPALIVE=1 SKIP_MISE_INSTALL=1 DOTFILES_DIR="$ROOT" \
      ./setup.sh > "$WORK/log-second" 2>&1 || fail "2回目の setup.sh が失敗しました"
    [ ! -e "$home/.dotfiles-backup" ] || fail "2回目の setup.sh で不要なバックアップが作成されました"
    grep -Fq '"local":true' "$home/.gemini/config/config.json" || fail "既存の Antigravity config.json が上書きされました"
    grep -Fq '"local":true' "$home/.gemini/antigravity-cli/settings.json" || fail "既存の Antigravity CLI settings.json が上書きされました"
    continue
  fi
  [ "$result" != 0 ] && [ ! -e "$home/changes" ] || fail "opam の検証失敗後に続行しました ($scenario)"
  case "$scenario" in
    *-error) expected="${scenario%-error} switch のパッケージ照会に失敗" ;;
    wrong-default) expected='default switch が MetaOCaml 環境' ;;
    wrong-compiler) expected='metaocaml switch は' ;;
  esac
  grep -Fq "$expected" "$WORK/log" || fail "予期しない失敗 ($scenario)"
done
echo "OK: opam の照会結果と異常時の停止"
