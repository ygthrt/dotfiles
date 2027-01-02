# 運用手順

このドキュメントには、dotfiles を更新・保守するときの手順をまとめます。

## Brewfile の更新

Homebrew に新しいパッケージやアプリを追加した場合は、標準の `brew bundle dump` ではなく、このリポジトリで用意している `brew-dump` を使います。

```bash
brew install <package-name>
cd ~/dotfiles
brew-dump
```

`brew-dump` は `.config/zsh/.zshrc` で定義しています。

```bash
alias brew-dump='env PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" brew bundle dump --force'
```

通常の `brew bundle dump` をそのまま実行すると、mise や npm など別の仕組みで管理しているツールが `Brewfile` に混入することがあります。`brew-dump` は Homebrew 用の PATH に絞ってから `Brewfile` を更新します。

## Homebrew の更新

`setup.sh` は `brew bundle install --no-upgrade` を使い、Brewfile に記載されたパッケージやアプリの不足分だけを導入します。既存環境の一斉更新は行わないため、自己更新する GUI アプリとの競合や、セットアップ中の意図しないアプリ終了を避けられます。

Homebrew と既存パッケージを更新する場合は、セットアップとは分けて、更新対象を確認してから明示的に実行します。

```bash
brew update
brew outdated
brew upgrade
```

`--no-upgrade` を指定していても、新しいパッケージのインストールに必要な依存関係は更新される場合があります。

## Lean 4 / Elan

Homebrew は `elan-init` と公式 VS Code 拡張を管理し、Elan は Lean 4 の toolchain を管理します。Lean 本体は Homebrew や mise で直接管理しません。

`setup.sh` は `${ELAN_HOME:-$HOME/.elan}/settings.toml` を読み取り、`default_toolchain` が未設定の場合だけ次の設定を行います。

```text
leanprover/lean4:stable
```

既存の default toolchain は自動で変更しません。nightly や特定バージョンを選んでいる環境でも、`setup.sh` の再実行によって `stable` へ戻ることはありません。設定ファイルを読み取れない場合や、Brewfile 処理後も Homebrew 配下に `elan` が見つからない場合は、既存状態を推測で上書きせずエラーにします。

導入状態を Lean toolchain の取得なしで確認する場合は、プロキシを実行せずパスと設定ファイルだけを確認します。

```bash
command -v elan
command -v lean
command -v lake
grep -E '^[[:space:]]*default_toolchain[[:space:]]*=' "${ELAN_HOME:-$HOME/.elan}/settings.toml"
```

グローバルな `stable` は、`lean-toolchain` がない場所で使うフォールバックです。各 Lean プロジェクトでは、プロジェクトルートの `lean-toolchain` に利用するリリースの具体的なバージョンを記録します。

```text
# lean-toolchain の形式。X.Y.Z は利用するリリースへ置き換える
leanprover/lean4:vX.Y.Z
```

この dotfiles 自体には `lean-toolchain` を置かず、`~/.elan` も Git 管理しません。実機導入後、最初に `lean` や `lake` を実行すると、選択された toolchain がダウンロードされる場合があります。

ローカルでの変更確認には `./setup.sh --dry-run` を使います。Elan の実インストールと default 設定は GitHub Actions の使い捨て macOS 環境で確認し、普段使いの Mac での `./setup.sh` 本実行はレビュー後の明示的なロールアウトとして扱います。

Homebrew の `lean-cli` など `elan-init` と競合するパッケージがある場合、`setup.sh` は自動削除しません。Homebrew のエラー内容を確認し、どちらで Lean を管理するかを決めてから手動で整理してください。

## OCaml / MetaOCaml

Homebrew は opam 本体と VS Code の OCaml Platform 拡張を管理し、OCaml の compiler と開発ツールは opam が管理します。

`setup.sh` は次の2つの switch を使います。

```text
default
  通常 OCaml
  dune / ocaml-lsp-server / utop / ocamlformat

metaocaml
  ocaml-variants.5.3.0+BER / utop（utop-full を提供）
```

既存の `default` switch の compiler は自動で変更しません。`default` が存在しない新規環境では、opam が選ぶ標準 compiler で作成します。

MetaOCaml は通常の shell 環境を切り替えず、専用関数から起動します。

```bash
# REPL またはスクリプト実行
metaocaml
metaocaml example.ml

# MetaOCaml 対応の utop
metautop

# bytecode / native compiler
metaocamlc -o example.byte example.ml
metaocamlopt -o example.native example.ml
```

これらは内部で `opam exec --switch=metaocaml -- ...` を使うため、終了後も親 shell の switch は `default` のままです。

通常 OCaml プロジェクトでは Dune の watch mode を使うと、LSP が参照するビルド情報を更新できます。

```bash
dune build --watch --terminal-persistence=clear-on-rebuild
```

`ocamlformat` を導入し、VS Code の `[ocaml]` 設定では `ocamllabs.ocaml-platform` を既定フォーマッタとして `editor.formatOnSave` を有効にしています。各プロジェクトルートに `.ocamlformat` を用意して運用してください。フォーマットを無効にしたいプロジェクトや、通常の OCaml LSP / `ocamlformat` でエラーになり得る MetaOCaml 固有構文を扱う場合は、workspace 設定で個別に `editor.formatOnSave` を無効化します。

現在の通常環境を確認します。

```bash
opam switch show
opam exec --switch=default -- ocamlc -version
opam exec --switch=default -- dune --version
opam exec --switch=default -- ocamllsp --version
opam exec --switch=default -- utop -version
opam exec --switch=default -- ocamlformat --version
opam exec --switch=metaocaml -- utop-full -version
```

compiler やパッケージを更新する場合は、`setup.sh` に自動 upgrade を追加せず、先に opam の解決内容を確認します。

```bash
opam update
opam upgrade --switch=default --dry-run
```

CI や一時的な確認で OCaml 構築を省略する場合は、次のように実行します。

```bash
SKIP_OCAML_SETUP=1 ./setup.sh
```

opam の switch、compiler、開発 package の定義は `scripts/opam-packages.sh` で共有します。compiler をビルドせず、CI と同じ依存解決だけを確認する場合は次を実行します。

```bash
./scripts/check-opam-packages.sh
```

## hidden 設定

API キー、パスワード、特定のマシンでだけ使う設定は、Git 管理対象の設定ファイルには書きません。

ローカルの hidden ディレクトリに `.zsh` ファイルを作成します。

```bash
cd ~/.config/zsh/hidden
cp secrets.zsh.example secrets.zsh
```

`secrets.zsh` は Git 管理外です。必要な環境変数やローカル設定をこのファイルに書きます。

`~/.config/zsh/hidden/` 内の `.zsh` ファイルは shell 起動時に自動で読み込まれます。信頼できる内容だけを配置してください。

## public repository の確認

公開前や公開後の大きな変更時は、秘密情報やローカル状態が混ざっていないか確認します。

```bash
rg -n --hidden -i "(secret|token|password|api[_-]?key|credential|private[_-]?key)" .
git ls-files
git grep -n -I -E "(gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)" $(git rev-list --all)
```

実際の秘密情報が履歴に入っていた場合は、現在のファイルから消すだけでは不十分です。該当するキーを失効・再発行し、必要に応じて履歴の扱いを見直します。

[Roadmap](roadmap.md) を更新するときも、個人情報、内部 URL、未公開サービス名、具体的すぎる弱点や期限は書かないようにします。

## AI エージェント指示の更新

汎用の AI エージェント向け指示を変えたい場合は、対象ツールの指示ファイルを編集します。

- Codex: `.config/codex/AGENTS.md`（`setup.sh` が `~/.codex/AGENTS.md` へシンボリックリンク）
- Antigravity: `.config/antigravity/AGENTS.md`（`setup.sh` が `~/.gemini/config/AGENTS.md` へシンボリックリンク）

リポジトリ固有の指示は、そのリポジトリの `AGENTS.md` に書きます。ホーム配下にリンクする `AGENTS.md` には、全プロジェクト共通で使う基本方針だけを置きます。

## Codex 設定 seed の更新

Codex の初期設定を変えたい場合は、`.config/codex/config.toml` を編集します。`setup.sh` は `~/.codex/config.toml` が存在しない場合にだけコピーし、既存のローカル設定は上書きしません。

Codex の rules seed は `.config/codex/rules/default.rules` を編集します。`setup.sh` は `~/.codex/rules/default.rules` が存在しない場合にだけコピーし、シンボリックリンクにはしません。

rules の `decision = "allow"` は、対象コマンドを sandbox 外で承認なし実行する設定です。`node`、`bash`、`curl`、`python`、`npm` などの広い allow は避け、sandbox 内ネットワークは `features.network_proxy` のドメイン allowlist で管理します。

## Antigravity 設定 seed の更新

Antigravity アプリ・共通エージェントの初期設定を変えたい場合は `.config/antigravity/config.json` を、`agy` CLI の初期設定を変えたい場合は `.config/antigravity/cli-settings.json` を編集します。

`setup.sh` はそれぞれ `~/.gemini/config/config.json` と `~/.gemini/antigravity-cli/settings.json` が存在しない場合にだけコピーし、既存のローカル設定は上書きしません。既に空の `{}` などで初期化済みのローカル環境に seed を反映したい場合は、既存内容を確認したうえで手動でコピーします。

`cli-settings.json` の `permissions.allow` には、`bash`、`node`、`python`、`curl` などの広いコマンド許可ルールは置かず、`agentMode: ""`・ターミナルサンドボックス有効（`enableTerminalSandbox: true`）・`proceed-in-sandbox` を基本にし、必要な公式ドキュメント等のドメインだけを `read_url(...)` で許可します。また `~/.gemini/config/plugins/` 配下には各プラグインの `auth.json` が保存されるため、Git 管理対象には含めません。

## 新しい設定を管理対象に追加する

新しい設定ファイルを dotfiles で管理する場合は、次の順で追加します。

1. 設定ファイルをリポジトリ内の適切な場所に置く。
2. `setup.sh` にリンク作成や初回コピー処理を追加する。
3. 状態変更を伴うコマンドは、ドライラン対応ラッパーを経由させる。
4. `./setup.sh --dry-run` で実行予定を確認する。
5. 必要に応じて `./setup.sh` を実行する。

シンボリックリンクを作る場合は、`setup.sh` の `link_dotfile`（内部で `execute_cmd ln -snf`）を使います。

```bash
execute_cmd mkdir -p "$HOME/.config/example"
link_dotfile "$DOTFILES_DIR/.config/example/config" "$HOME/.config/example/config"
```

初回配置だけにしたい設定は、`seed_dotfile`（既存ファイルがない場合のみ `execute_cmd cp`）を使います。

```bash
seed_dotfile "$DOTFILES_DIR/.config/example/config.toml" "$HOME/.config/example/config.toml" "Example config"
```

## 変更後の確認

`setup.sh` や管理設定を変更した後は、まずドライランで確認します。

```bash
./setup.sh --dry-run
```

確認する内容:

- パスが正しく展開されているか
- 予期しないファイルを変更しようとしていないか
- 破壊的操作が直接実行されていないか
- 同じ処理が重複していないか

問題なければ本番実行します。

```bash
./setup.sh
```
