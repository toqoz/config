# builder01 の GitHub Actions runner 運用

`builder01` は、非公開リポジトリのCIで使うMac。[ghalet](https://redirect.github.com/Songmu/ghalet)をVMなしで動かす。
Linuxのジョブは引き続き[forge01のVM](../ghalet/README.md)で動かす。

以下は、非公開リポジトリ `OWNER/REPO`（実際の名前に置き換える）とworkflowの
`runs-on: builder01-macos` を使う例。organization単位で使う場合は `--scope ORG` と
`--runner-group GROUP` を追加する。

| アカウント | 種類 | 役割 |
|---|---|---|
| `steward` | 管理者 | 初回セットアップと `switch` |
| `controller` | 標準 | ログインしたままにして、ghaletを動かす |
| `runner` | 標準 | ジョブを動かす。誰もログインしない |
| `deploy` | 標準 | remilisからのデプロイの起動だけ |

FileVaultは有効にする。**再起動や停電のあとは、画面でログインするまでジョブもTailscaleも動かない。**
FileVaultの画面で `controller` を選んでログインすれば、ディスクの解除とログインが一度で済み、ghaletも起動する。

macOSの「リモートログイン」は有効にしない。画面共有とTailscale SSHだけを使う。

## 守られるもの、守られないもの

- **tailnetには出られない。** Tailscaleのポリシーで、`tag:builder` からの接続を1つも許可していない。
- **rootにはなれない。** ジョブを動かす `runner` は管理者ではなく、Tailscaleの設定も変えられない。
- **ghaletのGitHub Appの鍵は読めない。** 鍵は `controller` が持つ。`controller` が `runner` に対してできるのは、ジョブの起動と停止、後片付けだけ。
- **家のLANには出られる。** 止めるなら、ルーターで別のネットワークに分ける。
- **ジョブ同士は分かれていない。** どのジョブも `runner` で動くので、ほかのジョブのキャッシュを読み書きできる。
  信頼する非公開リポジトリ以外は許可しない。怪しいジョブが動いたら、`runner` をホームごと消して作り直す。

## 1. 初回セットアップ

1. **GitHub**で対象を非公開リポジトリにする。organizationのrunner groupを使う場合だけ、先に
   Settings → Actions → Runner groups でgroupを作り、Repository access にそのリポジトリを選ぶ。
2. **builder01の画面**で、macOSの初期設定から `steward` を作る。Apple Accountにはサインインしない。
   FileVaultを有効にし、復旧キーを1Passwordに入れる。
3. `steward` のターミナルで、checkout からアカウント作成と FileVault の Secure Token 付与を実行する。
   パスワードはどれも別のものにして1Passwordに入れる。スクリプトは作成済みのアカウントを飛ばすので、失敗しても再実行できる。

   ```sh
   bash scripts/setup/builder01.sh accounts
   ```

4. Xcodeが必要なジョブを動かすなら、[ルートのREADME](../../README.md#set-up)のXcodeの手順に従う。

5. 再起動し、FileVaultの画面で `controller` を選んでログインする。**以後のデプロイは、`controller` がログインした状態で行う。**
   ログインしていないと、ghaletを起動できず途中で失敗する。
6. ファストユーザスイッチで `steward` に入り、[リポジトリのREADME](../../README.md#set-up)に従ってNixとcheckoutを用意し、適用する。Homebrewは要らない。
   以後も `switch` や管理作業をするときだけ `steward` に入ればよく、通常のデプロイは `controller` のログインだけでよい。

   ```sh
   nix run .#switch-builder01
   ```

7. Tailscaleのポリシーに `tag:builder` があることを確認してから、タグ付きで参加させる。
   **タグなしで参加させない。** 自分の端末として扱われ、ジョブからtailnet全体に届いてしまう。

   ```sh
   bash scripts/setup/builder01.sh tailscale
   ```

8. System Settings → Privacy & Security → Full Disk Access に `/Library/PrivilegedHelperTools/net.toqoz.nix-deploy` を追加する。
9. **remilis**から、ghaletにGitHub Appを登録する。表示されたURLをremilisのブラウザで開いて承認し、最後の確認に `y` で答える。

   ```sh
   ssh -t -L 8765:127.0.0.1:8765 controller@builder01 ghalet app setup --scope OWNER/REPO --scale-set builder01-macos --listen 127.0.0.1:8765 --no-browser
   ssh controller@builder01 ghalet apply
   ssh controller@builder01 ghalet status --fail-on-error
   ```

10. `runs-on: builder01-macos` のworkflowを1件動かし、完了することを確認する。**iOSシミュレータを使うジョブがあれば、それも試す。**
    `runner` は画面にログインしていないので、動かない可能性がある（[動かなかったとき](#シミュレータが動かないとき)）。
11. builder01の `steward` で次を実行し、runner から `deploy` への SSH、ras01、sudo、ghalet の認証情報のどれも届かないことを確認する。
    1つでも通ったら、ジョブからも同じことができる。

    ```sh
    bash scripts/setup/builder01.sh verify
    ```

## 2. 更新

- **設定とghalet**: ghaletの版は[packages/ghalet.nix](../../packages/ghalet.nix)で固定している。マージしたら、remilisで `nix run .#deploy-builder01` を実行する。
  ghaletの版か起動設定が変わるときは、実行中のジョブを最長10分待ってから切り替わる。それより長いジョブは打ち切られる。
- **Xcode**: ルートのREADMEのXcodeの手順をやり直す。
- **macOS**: 自動では入らない。ジョブがないときに画面の前で入れ、再起動後に `controller` でログインする。

## 3. 設定を変える

`~/.config/ghalet/config.yaml` は、初回だけ[ひな形](config.yaml)からコピーされる。`ghalet app setup` が書き足すので、
その後はNixでは管理しない。直接編集して `ghalet apply` で反映する。

- **並列数**: 既定は2。`capacity.maxRunners` と、targetの `scaling.maxRunners` を両方変える。
- **ジョブで使うコマンド**: [default.nix](default.nix)の `environment.systemPackages` に足すと、ジョブのPATHに入る。
- **キャッシュ**: `/Users/runner` の下は自動では消えない。容量が増えたら手で消す。
- **Python**: `actions/setup-python` は使えない。Apple Silicon用のPythonをsudoで入れるため。`astral-sh/setup-uv` などを使う。

ログは `/Users/controller/Library/Logs/ghalet.jsonl` にある。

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
