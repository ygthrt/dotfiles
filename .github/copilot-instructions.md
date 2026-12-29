# Copilot Instructions for dotfiles リポジトリ

## リポジトリの目的と基本方針
macOS の設定ファイルを一元管理し、シンボリックリンクと Homebrew、mise を使用して環境セットアップを完全に自動化するリポジトリです。
このリポジトリにおける最も重要な開発方針は **「べき等性（何度実行しても安全）」** と **「副作用のない完全なドライラン環境の維持」** です。

## コーディング規約・絶対ルール (CRITICAL)
AI はコードを提案・生成する際、必ず以下のルールを厳守してください。

### 1. 破壊的変更には必ずドライラン対応ラッパーを使用する
`setup.sh` 内でシステムに状態変化をもたらすコマンド（`mkdir`, `ln`, `mv`, `cp` など）を記述する場合は、直接実行せず、必ず `execute_cmd` / `run_and_log` / `link_dotfile` / `seed_dotfile` / `append_line_if_missing` を経由させてください。
- **理由**: `./setup.sh --dry-run` 実行時にシステムを一切汚さず、展開後の実行予定コマンドを安全に出力させるため。
- **正しい文法**: `execute_cmd` と `run_and_log` は `eval` を使わず引数配列をそのまま実行します。コマンド文字列を 1 つに連結せず、引数を分けて渡してください。
  - `execute_cmd mkdir -p "$HOME/.config/app"`
  - `link_dotfile "$DOTFILES_DIR/.config/app/config" "$HOME/.config/app/config"`
  - `append_line_if_missing 'some setting' "$file"`

### 2. Brewfile の更新は専用エイリアス `brew-dump` を使う
Homebrew に新しいパッケージを追加した際、絶対に標準の `brew bundle dump` コマンドを使用（または提案）しないでください。
- **理由**: `mise` や `npm` 等でインストールされた言語系のツールまで Homebrew 管理物として混入し、次回セットアップ時にエラーとなるのを防ぐため。
- **正しい手順**: 隔離された PATH を用いる `.zshrc` 内のカスタムエイリアス `brew-dump` を実行するようユーザーに案内してください。

### 3. 機密情報（Secrets）の直書き厳禁
API キー、パスワード、特定のマシン固有の環境変数は、メインの設定ファイル（`.zshrc` など）に絶対に記述しないでください。
- **対応方法**: `~/.config/zsh/hidden/` 内に `.zsh` ファイルを作成し、そこに記述するよう設計されています（`.gitignore` 済み）。

### 4. べき等性（Idempotency）の担保
スクリプトは何度実行しても同じ状態になるよう設計してください。
- **シンボリックリンク**: `link_dotfile`（内部で既存リンクのスキップ・バックアップ・`ln -snf` を実施）を使用する。
- **ファイルへの追記**: `append_line_if_missing`（固定文字列の完全行一致 `grep -Fqx`）を用いて重複追記を防ぐ。

## アーキテクチャ概要

### アプリケーションとツールの管理
- **Homebrew**: `Brewfile` に一元管理（Formula, Cask, VS Code extensions）。
- **Elan**: Lean 4 の toolchain 管理（Homebrew は `elan-init` と VS Code 拡張のみ管理し、`setup.sh` は未設定時のみ `default_toolchain` を設定）。
- **mise**: `.config/mise/config.toml` にて言語（Node.js, Python, Go, Java 等）を管理。`setup.sh` 実行時に `mise trust` と不足分の `mise install` を自動実行。
- **opam**: OCaml / MetaOCaml 環境（`default` と `metaocaml` switch に分離）。`setup.sh` 内で初期化・検証・導入を自動化。

## よく使うタスク（ユーザーへの提案用）

### 安全な実行シミュレーション（ドライラン）
```bash
./setup.sh --dry-run

```

※スクリプトの修正を提案した後は、本番実行の前にこのコマンドでパスの展開結果を確認するようユーザーに促してください。

### 新しいマシンのセットアップ（本番）

```bash
cd ~/dotfiles
chmod +x setup.sh
./setup.sh

```

### パッケージリスト (Brewfile) の更新

```bash
brew install <package-name>
cd ~/dotfiles
brew-dump

```

## CI / 自動テスト (GitHub Actions) に関するコンテキスト

このリポジトリは GitHub Actions (`.github/workflows/test.yaml`) により、クリーンな macOS 環境でのインストールテストを行っています。

* `setup.sh` はデフォルトの `~/dotfiles` ではなく、CI環境の `$PWD` を `DOTFILES_DIR` として受け取り実行されます。
* 静的構文・Lint チェック（`bash -n`, `zsh -n`, `shellcheck`, JSON/JSONC/TOML/YAML 検証）、隔離一時 `HOME` での `--dry-run` 無副作用・引数検証、および本実行の 2 回実行によるべき等性検証を行います。
* `mise` 実行時の GitHub API レート制限エラー（403 Forbidden）を回避するため、CI環境から `GITHUB_TOKEN` が注入されています。
* `set -euo pipefail` が有効なため、未定義変数の参照や、`grep` など仕様上非ゼロを返す可能性のある処理は `${VAR:-}` や `if` 分岐等で適切にハンドリングしてください。
