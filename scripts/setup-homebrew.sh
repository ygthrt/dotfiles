#!/bin/bash

# 同一行の重複追記を防ぎつつファイル末尾へ 1 行追記する
append_line_if_missing() {
  local line="$1"
  local file="$2"
  local last_char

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
    elif [ "$?" -ne 1 ]; then
      echo "エラー: 追記先の検索に失敗しました: $file" >&2
      return 1
    fi
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[DRY-RUN] %s へ追記予定: %s\n' "$file" "$line"
    return 0
  fi

  # 末尾に改行がない場合も、既存の設定やコメントと連結しない。
  if [ -s "$file" ]; then
    last_char=$(tail -c 1 "$file") || return 1
    if [ -n "$last_char" ]; then
      printf '\n' >> "$file" || return 1
    fi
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
  # 途中まで取得したスクリプトを実行しないよう、取得の成否を先に確認する。
  local installer
  installer=$(curl -fsSL "$installer_url") || {
    echo "Homebrew インストーラーの取得に失敗しました。" >&2
    return 1
  }
  /bin/bash -c "$installer"
}

# PATH 未設定の既存環境と新規導入で、同じ初期設定を使う。
configure_homebrew() {
  local prefix="$1"
  local shellenv

  if [ -x "$prefix/bin/brew" ]; then
    echo "既存の Homebrew を検出しました（PATH 未設定）: $prefix/bin/brew"
  else
    echo "Homebrew が見つからないため、インストールします..."
    ensure_sudo_session || return 1
    install_homebrew || return 1
  fi

  append_line_if_missing "eval \"\$($prefix/bin/brew shellenv)\"" "$HOME/.zprofile" || return 1
  if [ "$DRY_RUN" -eq 0 ]; then
    shellenv=$("$prefix/bin/brew" shellenv) || return 1
    eval "$shellenv"
  fi
}
