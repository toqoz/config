# runner01 の GitHub Actions runner 運用

`runner01` は、Xcodeが要るジョブだけを動かすMac。[ghalet](https://redirect.github.com/Songmu/ghalet)をVMなしで動かす。
Linuxのジョブは引き続き[forge01のVM](../ghalet/README.md)で動かす。

以下は、organization `ORG`（実際の名前に置き換える）、runner group `runner01`、workflowの
`runs-on: runner01-macos` を使う例。

| アカウント | 種類 | 役割 |
|---|---|---|
| `admin` | 管理者 | 初回セットアップと `switch` |
| `runner` | 標準 | 自動ログインし、ghaletとジョブを動かす |
| `deploy` | 標準 | remilisからのデプロイの起動だけ |

`runner` という名前は変えない。`actions/setup-python` が取得するPythonは、
`/Users/runner/hostedtoolcache` に置かないと動かない。

## 守られるもの、守られないもの

- **tailnetには出られない。** Tailscaleのポリシーで、`tag:runner` からの接続を1つも許可していない。
- **rootにはなれない。** `runner` は管理者ではなく、Tailscaleの設定も変えられない。
- **家のLANには出られる。** 止めるなら、ルーターで別のネットワークに分ける。
- **ジョブ同士とghaletは分かれていない。** 同じ `runner` で動くので、ジョブはほかのジョブのキャッシュやghaletのGitHub Appの鍵を読める。
  鍵があれば、偽のrunnerを登録して、許可したリポジトリのジョブを横取りできる。信頼する非公開リポジトリ以外は許可しない。
  怪しいジョブが動いたら、GitHubでAppの鍵を失効させ、Macを初期化する。

## 1. 初回セットアップ

1. **GitHub**のorganizationで Settings → Actions → Runner groups → New runner group から `runner01` を作る。
   Repository access は **Selected repositories** にして、非公開リポジトリだけを選ぶ。
2. **runner01の画面**で、macOSの初期設定から `admin` を作る。Apple Accountにはサインインしない。FileVaultは有効にしない。
   有効だと自動ログインが使えず、停電や再起動のたびに手でログインするまでジョブが動かない。
3. `admin` のターミナルで残りのアカウントを作り、`runner` の自動ログインを有効にする。パスワードはどれも別のものにして1Passwordに入れる。

   ```sh
   sudo sysadminctl -addUser runner -fullName "GitHub Actions runner" -password -
   sudo sysadminctl -addUser deploy -fullName "Nix deploy" -home /var/empty -shell /bin/sh -password -
   sudo dscl . -create /Users/deploy IsHidden 1
   sudo sysadminctl -autologin set -userName runner -password -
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

5. 再起動し、`runner` で自動ログインされたことを確認する。**以後の `switch` とデプロイは、`runner` がログインした状態で行う。**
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
   ssh -t -L 8765:127.0.0.1:8765 runner@runner01 ghalet app setup --scope ORG --scale-set runner01-macos --runner-group runner01 --listen 127.0.0.1:8765 --no-browser
   ssh runner@runner01 ghalet apply
   ssh runner@runner01 ghalet status --fail-on-error
   ```

10. `runs-on: runner01-macos` のworkflowを1件動かし、完了することを確認する。
11. runner01の `runner` で、次がどれも失敗することを確認する。1つでも通ったら、ジョブからも同じことができる。

    ```sh
    ssh -o ConnectTimeout=5 deploy@runner01 true
    curl -m 5 http://ras01:7070/health
    sudo -n true
    ```

## 2. 更新

- **設定とghalet**: ghaletの版は[packages/ghalet.nix](../../packages/ghalet.nix)で固定している。マージしたら、remilisで `nix run .#deploy-runner01` を実行する。
  ghaletの版か起動設定が変わるときは、実行中のジョブを最長10分待ってから切り替わる。それより長いジョブは打ち切られる。
- **Xcode**: 手順4をやり直す。
- **macOS**: 自動では入らない。ジョブがないときに手で入れる。

## 3. 設定を変える

`~/.config/ghalet/config.yaml` は、初回だけ[ひな形](config.yaml)からコピーされる。`ghalet app setup` が書き足すので、
その後はNixでは管理しない。直接編集して `ghalet apply` で反映する。

- **並列数**: 既定は2。`capacity.maxRunners` と、targetの `scaling.maxRunners` を両方変える。
- **ジョブで使うコマンド**: [default.nix](default.nix)の `environment.systemPackages` に足すと、ジョブのPATHに入る。
- **キャッシュ**: `/Users/runner/hostedtoolcache` と `/Users/runner` の下は自動では消えない。容量が増えたら手で消す。

ログは `/Users/runner/Library/Logs/ghalet.jsonl` にある。
