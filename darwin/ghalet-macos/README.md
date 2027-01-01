# runner01 の GitHub Actions runner 運用

`runner01` は、Xcodeが要るジョブだけを動かすMac。[ghalet](https://redirect.github.com/Songmu/ghalet)をVMなしで動かす。
Linuxのジョブは引き続き[forge01のVM](../ghalet/README.md)で動かす。

以下は、organization `ORG`（実際の名前に置き換える）、runner group `runner01`、workflowの
`runs-on: runner01-macos` を使う例。

| アカウント | 種類 | 役割 |
|---|---|---|
| `admin` | 管理者 | 初回セットアップと `switch` |
| `worker` | 標準 | ログインしたままにして、ghaletを動かす |
| `runner` | 標準 | ジョブを動かす。誰もログインしない |
| `deploy` | 標準 | remilisからのデプロイの起動だけ |

FileVaultは有効にする。**再起動や停電のあとは、画面でログインするまでジョブもTailscaleも動かない。**
FileVaultの画面で `worker` を選んでログインすれば、ディスクの解除とログインが一度で済み、ghaletも起動する。

## 守られるもの、守られないもの

- **tailnetには出られない。** Tailscaleのポリシーで、`tag:runner` からの接続を1つも許可していない。
- **rootにはなれない。** ジョブを動かす `runner` は管理者ではなく、Tailscaleの設定も変えられない。
- **ghaletのGitHub Appの鍵は読めない。** 鍵は `worker` が持つ。`worker` が `runner` に対してできるのは、ジョブの起動と停止、後片付けだけ。
- **家のLANには出られる。** 止めるなら、ルーターで別のネットワークに分ける。
- **ジョブ同士は分かれていない。** どのジョブも `runner` で動くので、ほかのジョブのキャッシュを読み書きできる。
  信頼する非公開リポジトリ以外は許可しない。怪しいジョブが動いたら、`runner` をホームごと消して作り直す。

## 1. 初回セットアップ

1. **GitHub**のorganizationで Settings → Actions → Runner groups → New runner group から `runner01` を作る。
   Repository access は **Selected repositories** にして、非公開リポジトリだけを選ぶ。
2. **runner01の画面**で、macOSの初期設定から `admin` を作る。Apple Accountにはサインインしない。
   FileVaultを有効にし、復旧キーを1Passwordに入れる。
3. `admin` のターミナルで残りのアカウントを作る。パスワードはどれも別のものにして1Passwordに入れる。

   ```sh
   sudo sysadminctl -addUser worker -fullName "ghalet" -password - -adminUser admin -adminPassword -
   sudo sysadminctl -addUser runner -fullName "GitHub Actions jobs" -password -
   sudo sysadminctl -addUser deploy -fullName "Nix deploy" -home /var/empty -shell /bin/sh -password -
   sudo dscl . -create /Users/runner IsHidden 1
   sudo dscl . -create /Users/deploy IsHidden 1
   sudo fdesetup list
   ```

   最後の一覧に `worker` がなければ、FileVaultの画面で選べない。`runner` と `deploy` は出なくてよい。`worker` を足すには次を実行する。

   ```sh
   sudo sysadminctl -secureTokenOn worker -password - -adminUser admin -adminPassword -
   ```

4. 手元のMacでAppleのサイトからXcodeの `.xip` をダウンロードして送り、runner01の `admin` で入れる。
   App Storeから入れないのは、CIの途中で勝手に上がるのを避けるためと、Apple Accountを置かないため。

   ```sh
   cd /Applications && sudo xip --expand /path/to/Xcode.xip
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -license accept
   sudo xcodebuild -runFirstLaunch
   xcodebuild -downloadPlatform iOS
   ```

5. 再起動し、FileVaultの画面で `worker` を選んでログインする。**以後の `switch` とデプロイは、`worker` がログインした状態で行う。**
   ログインしていないと、ghaletを起動できず途中で失敗する。
6. ファストユーザスイッチで `admin` に入り、[リポジトリのREADME](../../README.md#set-up)に従ってNixとcheckoutを用意し、適用する。Homebrewは要らない。

   ```sh
   nix run .#switch-runner01
   ```

7. Tailscaleのポリシーに `tag:runner` があることを確認してから、タグ付きで参加させる。
   **タグなしで参加させない。** 自分の端末として扱われ、ジョブからtailnet全体に届いてしまう。

   ```sh
   sudo tailscale up --ssh --operator=admin --advertise-tags=tag:runner
   ```

8. System Settings → Privacy & Security → Full Disk Access に `/Library/PrivilegedHelperTools/net.toqoz.nix-deploy` を追加する。
9. **remilis**から、ghaletにGitHub Appを登録する。表示されたURLをremilisのブラウザで開いて承認し、最後の確認に `y` で答える。

   ```sh
   ssh -t -L 8765:127.0.0.1:8765 worker@runner01 ghalet app setup --scope ORG --scale-set runner01-macos --runner-group runner01 --listen 127.0.0.1:8765 --no-browser
   ssh worker@runner01 ghalet apply
   ssh worker@runner01 ghalet status --fail-on-error
   ```

10. `runs-on: runner01-macos` のworkflowを1件動かし、完了することを確認する。**iOSシミュレータを使うジョブがあれば、それも試す。**
    `runner` は画面にログインしていないので、動かない可能性がある（[動かなかったとき](#シミュレータが動かないとき)）。
11. runner01の `admin` で `sudo -iu runner` を実行し、次がどれも失敗することを確認する。1つでも通ったら、ジョブからも同じことができる。

    ```sh
    ssh -o ConnectTimeout=5 deploy@runner01 true
    curl -m 5 http://ras01:7070/health
    sudo -n true
    ls /Users/worker/.local/state/ghalet/credentials
    ```

## 2. 更新

- **設定とghalet**: ghaletの版は[packages/ghalet.nix](../../packages/ghalet.nix)で固定している。マージしたら、remilisで `nix run .#deploy-runner01` を実行する。
  ghaletの版か起動設定が変わるときは、実行中のジョブを最長10分待ってから切り替わる。それより長いジョブは打ち切られる。
- **Xcode**: 手順4をやり直す。
- **macOS**: 自動では入らない。ジョブがないときに画面の前で入れ、再起動後に `worker` でログインする。

## 3. 設定を変える

`~/.config/ghalet/config.yaml` は、初回だけ[ひな形](config.yaml)からコピーされる。`ghalet app setup` が書き足すので、
その後はNixでは管理しない。直接編集して `ghalet apply` で反映する。

- **並列数**: 既定は2。`capacity.maxRunners` と、targetの `scaling.maxRunners` を両方変える。
- **ジョブで使うコマンド**: [default.nix](default.nix)の `environment.systemPackages` に足すと、ジョブのPATHに入る。
- **キャッシュ**: `/Users/runner` の下は自動では消えない。容量が増えたら手で消す。
- **Python**: `actions/setup-python` は使えない。Apple Silicon用のPythonをsudoで入れるため。`astral-sh/setup-uv` などを使う。

ログは `/Users/worker/Library/Logs/ghalet.jsonl` にある。

### シミュレータが動かないとき

`worker` で `~/.config/ghalet/config.yaml` を次のように変えると、ジョブがログイン中の `worker` で動くようになる。

- `runner.user` の行を消す。
- `RUNNER_TOOL_CACHE` と `AGENT_TOOLSDIRECTORY` を `/Users/worker/hostedtoolcache` にする。`ruby/setup-ruby` は使えなくなる。

ユーザーの変更は `ghalet apply` では反映できないので、ghaletを起動し直す。実行中のジョブは終わるまで待つ。

```sh
launchctl bootout --wait gui/$(id -u)/org.nix-community.home.ghalet
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/org.nix-community.home.ghalet.plist
```

代わりに、**ジョブがghaletのGitHub Appの鍵を読めるようになる。** 鍵があれば、偽のrunnerを登録して、許可したリポジトリのジョブを横取りできる。
