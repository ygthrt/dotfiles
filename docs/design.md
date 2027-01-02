# 設計方針

このリポジトリは、macOS の開発環境を再セットアップしやすい形で管理することを目的にしています。

一度だけ動く設定ではなく、別マシンへの移行、CI、ドライランでの確認を前提にします。

確定した設計方針はこのファイルにまとめます。未確定の改善候補や将来の検討事項は [Roadmap](roadmap.md) に分けて管理します。

## 基本方針

1. べき等性

   セットアップは何度実行しても安全で、同じ状態に収束することを重視します。

2. 安全なドライラン

   `./setup.sh --dry-run` で実行予定を確認できるようにします。ファイル作成、削除、リンク作成、インストールなどの状態変更は、ドライランでは実行しません。

3. 管理責務の分離

   Homebrew、mise、opam などの役割を分け、同じツールを複数の仕組みで管理しないようにします。

4. 秘密情報を含めない

   API キー、トークン、パスワード、個人用の環境変数は Git 管理対象に含めません。

5. 後から読める構成にする

   その場しのぎの設定ではなく、後から見ても意図が分かる構成にします。コメントは「何をしているか」より「なぜそうしているか」を説明するために使います。

## setup.sh の考え方

`setup.sh` はこのリポジトリの中心的なセットアップ入口です。

システム状態を変更するコマンドは、原則として `execute_cmd`、`run_and_log`、`append_line_if_missing` などのドライラン対応ラッパーを経由します。`execute_cmd` と `run_and_log` は `eval` を使わず引数配列で直接実行し、クォート崩れや意図しないコマンド置換展開を防ぎます。

`run_and_log` は実行中の進捗をターミナルに表示しながら、同じ出力をログファイルにも保存します。

引数解析では `--dry-run` の位置を問わず受け付け、未知のオプションや存在しない `DOTFILES_DIR` は状態変更の前にエラー終了します。`DOTFILES_DIR` は物理絶対パスへ正規化し、相対パス指定による自己参照リンクを防ぎます。

sudo 認証は必要に応じてセットアップ中だけ keep-alive します。`sudoers` や `NOPASSWD` などの恒久的な権限変更は行いません。

対象例:

- `mkdir`
- `ln`
- `mv`
- `rm`
- `curl`
- ファイルへの追記
- 設定ファイルの生成
- パッケージインストール
- 権限変更

シンボリックリンクは、`link_dotfile`（内部でリンク元実在確認・既存リンクスキップ・バックアップ・`ln -snf` を実施）を使います。初回だけ配置する seed ファイルは `seed_dotfile` を使います。

ファイルへ追記する場合は、同じ内容が重複しないように `append_line_if_missing`（固定文字列の行完全一致 `grep -Fqx`）を使います。

```bash
append_line_if_missing 'some setting' "$file"
```

`set -euo pipefail` が有効な環境では、未定義変数の参照や、`grep` などが仕様上非ゼロを返す場合に注意します。

## 設定ファイルの配置

設定ファイルの実体は基本的にリポジトリ内に置き、macOS が読み込む場所には `setup.sh` でシンボリックリンクを作成します。

例:

- `~/.zshrc`
- `~/.config/ghostty/config`
- `~/.config/mise/config.toml`
- `~/Library/Application Support/Code/User/settings.json`

`DOTFILES_DIR` は、次の優先順で決まります。

1. 環境変数 `DOTFILES_DIR`
2. `setup.sh` の第一引数
3. `$HOME/dotfiles`

Homebrew のインストール先は、実行時にアーキテクチャから判定します。

- Apple Silicon: `/opt/homebrew`
- Intel Mac: `/usr/local`

## Codex / Antigravity / AI エージェント設定

AI エージェント設定は、実行時状態が混ざらない汎用指示はシンボリックリンクにし、ローカル状態や許可ルールが追記される設定ファイルは初回だけ seed をコピーする方針で統一しています。

### Codex

Codex の最小初期設定は `.config/codex/config.toml` に置いています。

`~/.codex/config.toml` はローカル状態が混ざりやすいため、シンボリックリンクではなく初回セットアップ時にだけコピーします。既存の `~/.codex/config.toml` がある場合は上書きしません。

Codex の rules は `.config/codex/rules/default.rules` に最小 seed を置き、`~/.codex/rules/default.rules` が存在しない場合にだけコピーします。rules の `decision = "allow"` は対象コマンドを sandbox 外で承認なし実行する例外なので、原則として広い allow rule は置きません。

sandbox 内コマンドのネットワークは、rules ではなく `sandbox_workspace_write.network_access` と `features.network_proxy` で制御します。初期 seed では OpenAI / Codex 公式サイトに必要なドメインだけを allow します。

汎用の AI エージェント向け指示は `.config/codex/AGENTS.md` に置き、`setup.sh` で `~/.codex/AGENTS.md` へシンボリックリンクします。

### Antigravity

Antigravity 本体アプリ（`antigravity`）と CLI（`antigravity-cli` / `agy`）は Homebrew Cask で管理します。

Antigravity 向けの汎用 AI エージェント指示は `.config/antigravity/AGENTS.md` に置き、`setup.sh` で `~/.gemini/config/AGENTS.md` へシンボリックリンクします。

Antigravity アプリ・共通エージェントの最小初期設定は `.config/antigravity/config.json` に置き、`~/.gemini/config/config.json` が存在しない場合にだけコピーします。実運用ではプラグイン導入履歴やホスト名などのマシン固有状態が追記されるため、既存ファイルは上書きしません。初期 seed では `AGENT_PERMISSION_PRESET_REQUEST_REVIEW` と `CASCADE_COMMANDS_AUTO_EXECUTION_PROCEED_IN_SANDBOX`、ターミナルサンドボックス有効（`enableTerminalSandbox: true`）、ワークスペース外アクセス確認（`AGENT_SETTING_POLICY_ASK`）とし、サンドボックス内は自動進行・サンドボックス外は毎回確認する運用にします。

`agy` CLI の最小初期設定は `.config/antigravity/cli-settings.json` に置き、`~/.gemini/antigravity-cli/settings.json` が存在しない場合にだけコピーします。対話承認時にローカル許可ルールが `permissions.allow` へ追記されるためシンボリックリンクにはせず、初期 seed では `agentMode: ""`、`enableTerminalSandbox: true`、`toolPermission: "proceed-in-sandbox"` を基本とし、`permissions.allow` には公式ドキュメント参照用の `read_url(antigravity.google)` のみを置きます。

### 共通の境界

リポジトリ直下の `AGENTS.md` は、この dotfiles リポジトリ固有の指示です。`~/.codex/AGENTS.md` と `~/.gemini/config/AGENTS.md` は、それぞれ全プロジェクト共通の汎用指示として扱います。

管理しないもの:

- trusted projects や `~/.gemini/config/projects/` などのプロジェクト別信頼・権限設定
- `auth.json` や `~/.gemini/config/plugins/*/auth.json` などの認証情報
- ローカル絶対パスや秘密変数を含み得る `~/.gemini/config/mcp_config.json`
- logs、sessions、cache、worktrees、`brain/`、`conversations/` などの実行時データ
- マシン固有の絶対パスやホスト名を含む設定

## パッケージ管理

Homebrew は macOS アプリ、CLI ツール、Cask、必要に応じて VS Code 拡張を管理します。

Lean 4 では、Homebrew が `elan-init` と公式 VS Code 拡張を管理し、Elan が Lean toolchain を管理します。`setup.sh` は Elan の default toolchain が未設定の場合だけ `leanprover/lean4:stable` を設定し、既存値は変更しません。

グローバルな `stable` はプロジェクト外のフォールバックに限定します。再現可能性が必要な各 Lean プロジェクトは、プロジェクトルートの `lean-toolchain` で具体的なバージョンを管理します。この dotfiles では、リポジトリ直下の `lean-toolchain`、mise による Lean 管理、`~/.elan` の Git 管理は行いません。

mise は Node.js、Python、Go、Java などの言語ランタイムや開発ツールを管理します。

opam は OCaml の compiler、switch、開発ツールを管理します。`setup.sh` は通常開発用の `default` switch と MetaOCaml 用の `metaocaml` switch を分離し、不足している switch と開発ツールだけを追加します。

既存の `default` switch の compiler は自動で更新・置換しません。通常開発用の `default` には `dune`、`ocaml-lsp-server`、`utop`、`ocamlformat` を入れ、`metaocaml` には `ocaml-variants.5.3.0+BER` と `utop` パッケージを入れます。MetaOCaml 対応 REPL には、同パッケージが提供する `utop-full` を使います。

Homebrew で入れるべきものと Elan、mise、opam が管理するものを混在させないようにします。Lean 関連の変更では Elan と Homebrew / mise、OCaml 関連の変更では opam と Homebrew / mise の責務が重ならないようにします。

## 秘密情報とローカル設定

Git 管理対象の設定ファイルに秘密情報を書きません。

秘密情報やマシン固有の設定は、Git 管理外の hidden 用ファイルに分離します。

```text
~/.config/zsh/hidden/
```

このディレクトリ内の `.zsh` ファイルは shell 起動時に自動的に読み込まれます。信頼できる内容だけを配置します。

## CI

GitHub Actions では、ユーザーの実環境とは異なるパス、権限、初期状態で実行されます。

そのため、次を前提にします。

- `DOTFILES_DIR` を `~/dotfiles` に固定しない
- CI の `$PWD` をリポジトリルートとして扱えるようにする
- `set -euo pipefail` 環境で未定義変数や非ゼロ終了する可能性のある処理を安全に扱う
- 静的検証（`bash -n`、`zsh -n`、`shellcheck`、JSON/JSONC/TOML/YAML 構文検証）と隔離一時 `HOME` での `--dry-run` 無副作用・引数検証を行う
- 本実行の後に 2 回目の `setup.sh` を実行し、不要なバックアップが増えないべき等性を確認する
- `elan-init` とプロキシ、default 設定は実環境と同じ処理で確認し、`lean` と `lake` は実行せず Lean toolchain の取得を避ける
- OCaml compiler のビルドは省略し、空の opam switch で solver だけを実行して package の存在と依存解決を確認する
- CI 専用の特殊処理を増やしすぎず、実環境での自然な挙動を優先する
