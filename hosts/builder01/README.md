# builder01 の GitHub Actions runner 運用

`builder01` は、非公開リポジトリのCIで使うMac。[ghalet](https://redirect.github.com/Songmu/ghalet)をVMなしで動かす。
Linuxのジョブは引き続き[forge01のVM](../../darwin/ghalet/README.md)で動かす。

以下は、非公開リポジトリ `OWNER/REPO`（実際の名前に置き換える）とworkflowの
`runs-on: builder01-macos` を使う例。organization単位で使う場合は `--scope ORG` と
`--runner-group GROUP` を追加する。

## 構成

| アカウント | 種類 | 役割 |
|---|---|---|
| `steward` | 管理者 | 初回セットアップと `switch` |
| `controller` | 標準 | ログインしたままにして、ghaletを動かす |
| `runner` | 標準 | ジョブを動かす。誰もログインしない |
| `deploy` | 標準 | remilisからのデプロイの起動だけ |

## 前提と注意

- **FileVaultを有効にする。** 再起動や停電のあとは、画面でログインするまでジョブもTailscaleも動かない。
  FileVaultの画面で `controller` を選んでログインすれば、ディスクの解除とログインが一度で済み、ghaletも起動する。
- **macOSの「リモートログイン」は有効にしない。** Nix設定でも `services.openssh.enable = false` にしており、macOSのsshdは使わない。操作は画面共有とTailscale SSHだけを使う。以下の `ssh` コマンドはすべてTailscale SSH経由。
- **Tailscaleは `tag:builder` で参加させる。** タグなしで参加させると自分の端末として扱われ、ジョブからtailnet全体に届く。
- **信頼する非公開リポジトリのworkflowだけを動かす。** ジョブ同士は分かれていない。
- **`actions/setup-python` は使えない。** Apple Silicon用のPythonをsudoで入れるため、`astral-sh/setup-uv` などを使う。

## 守られるもの、守られないもの

- **tailnetには出られない。** Tailscaleのポリシーで、`tag:builder` からの接続を1つも許可していない。
- **rootにはなれない。** ジョブを動かす `runner` は管理者ではなく、Tailscaleの設定も変えられない。
- **ghaletのGitHub Appの鍵は読めない。** 鍵は `controller` が持つ。`controller` が `runner` に対してできるのは、ジョブの起動と停止、後片付けだけ。
- **家のLANには出られる。** 止めるなら、ルーターで別のネットワークに分ける。
- **ジョブ同士は分かれていない。** どのジョブも `runner` で動くので、ほかのジョブのキャッシュを読み書きできる。
  怪しいジョブが動いたら、`runner` をホームごと消して作り直す。

## 初回セットアップ

1. GitHubで対象を非公開リポジトリにする。organizationのrunner groupを使う場合だけ、先に
   Settings → Actions → Runner groups でgroupを作り、Repository access にそのリポジトリを選ぶ。
2. builder01の画面で、macOSの初期設定から `steward` を作る。Apple Accountにはサインインしない。
   FileVaultを有効にし、復旧キーを1Passwordに入れる。
3. `steward` のターミナルでアカウントを作る。パスワードはどれも別のものにして1Passwordに入れる。

   ```sh
   bash hosts/builder01/scripts/accounts.sh
   ```

4. Xcodeが必要なジョブを動かすなら、[ルートのREADME](../../README.md#set-up)のXcodeの手順に従う。
5. 再起動し、FileVaultの画面で `controller` を選んでログインする。
6. ファストユーザスイッチで `steward` に入り、[ルートのREADME](../../README.md#set-up)に従ってNixとcheckoutを用意し、適用する。Homebrewは要らない。

   ```sh
   nix run .#switch-builder01
   ```

7. Tailscaleのポリシーに `tag:builder` があることを確認してから、タグ付きで参加させる。

   ```sh
   bash hosts/builder01/scripts/tailscale.sh
   ```

8. ジョブ用のRustを入れる。forge01のVMと同じくrustupをrunnerのホームに導入し、
   proxyを `/usr/local/bin` にリンクする。

   ```sh
   bash hosts/builder01/scripts/runner-tools.sh
   ```

9. `bash scripts/open-nix-deploy-fda.sh` を実行し、Finder に表示された
   `/Library/PrivilegedHelperTools/net.toqoz.nix-deploy.app` を System Settings の Full Disk Access に追加する。
10. remilisのcheckoutで、ghaletにGitHub Appを登録する。表示されたURLをremilisのブラウザで開いて承認し、最後の確認に `y` で答える。
    organization単位で使う場合は `OWNER/REPO` の代わりに `ORG`、必要ならrunner group名も渡す。

    ```sh
    bash hosts/builder01/scripts/app-setup.sh OWNER/REPO
    ```

11. `runs-on: builder01-macos` のworkflowを1件動かし、完了することを確認する。
12. builder01の `steward` で、runner から `deploy` への SSH、ras01、sudo、ghalet の認証情報のどれも届かないことを確認する。

    ```sh
    bash hosts/builder01/scripts/verify.sh
    ```

## 更新

- **設定とghalet**: ghaletの版は[packages/ghalet.nix](../../packages/ghalet.nix)で固定している。マージしたら、remilisで `nix run .#deploy-builder01` を実行する。
  ghaletの版か起動設定が変わるときは、実行中のジョブを最長10分待ってから切り替わる。それより長いジョブは打ち切られる。
- **Xcode**: ルートのREADMEのXcodeの手順をやり直す。
- **macOS**: 自動では入らない。ジョブがないときに画面の前で入れ、再起動後に `controller` でログインする。

## 設定を変える

`~/.config/ghalet/config.yaml` は、初回だけ[ひな形](config.yaml)からコピーされる。`ghalet app setup` が書き足すので、
その後はNixでは管理しない。直接編集して `ghalet apply` で反映する。

- **並列数**: 既定は2。`capacity.maxRunners` と、targetの `scaling.maxRunners` を両方変える。
- **ジョブで使うコマンド**: [ghalet.nix](ghalet.nix)の `environment.systemPackages` に足すと、ジョブのPATHに入る。
- **キャッシュ**: `/Users/runner` の下は自動では消えない。容量が増えたら手で消す。

ログは `/Users/controller/Library/Logs/ghalet.jsonl` にある。

### ジョブで使うツール

Linuxのforge01 VMと違い、macOSでは次のものを個別に用意する。

- **ビルドツール**: Xcode Command Line Tools（`git`、`make`、`clang`）をルートのREADMEに従って入れる。
- **Rust**: `hosts/builder01/scripts/runner-tools.sh` が rustup 1.29.4 を `/Users/runner` に導入し、
  `rustup`、`cargo`、`rustc` などのproxyを `/usr/local/bin` にリンクする。
  既定のtoolchainは `stable`。リポジトリの `rust-toolchain.toml` に従い、toolchainとcargoキャッシュは
  `/Users/runner/.rustup` と `.cargo` に残ってジョブ間で共有される。再実行しても導入済みなら入れ直さない。
- **Playwright**: macOSには必要なライブラリとCJKフォントがあるため、追加パッケージは要らない。
  workflowでは `npx playwright install chromium` を `--with-deps` なしで実行する。
  ブラウザは `/Users/runner/Library/Caches/ms-playwright` に残り、ジョブ間で共有される。
- **スワップ**: macOSが自動で管理するため、設定は要らない。

### シミュレータが動かないとき

`controller` で `~/.config/ghalet/config.yaml` を次のように変えると、ジョブがログイン中の `controller` で動くようになる。

- `runner.user` の行を消す。
- `RUNNER_TOOL_CACHE` と `AGENT_TOOLSDIRECTORY` を `/Users/controller/hostedtoolcache` にする。`ruby/setup-ruby` は使えなくなる。

ユーザーの変更は `ghalet apply` では反映できないので、ghaletを起動し直す。実行中のジョブは終わるまで待つ。

```sh
launchctl bootout --wait gui/$(id -u)/org.nix-community.home.ghalet
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/org.nix-community.home.ghalet.plist
```

代わりに、**ジョブがghaletのGitHub Appの鍵を読めるようになる。** 鍵があれば、偽のrunnerを登録して、許可したリポジトリのジョブを横取りできる。
