# forge01 の GitHub Actions runner 運用

`forge01` のLima上でUbuntu arm64を起動し、公式deb版のghaletをsystemdで動かす。
runnerはorganization単位で登録し、使えるリポジトリはGitHubのrunner groupで選ぶ。
以下はghalet v0.3.0、organization `ORG`（実際の名前に置き換える）、runner group `forge01`、workflowの
`runs-on: forge01-linux` を使う例。LimaのVM名とGitHubのscale set名は別に管理する。

| 作業 | 残るもの | GitHub Appの操作 |
|---|---|---|
| 初回セットアップ | 新しいVMとscale setを作る | Appの作成とインストールを承認 |
| 使えるリポジトリを変える | VMと設定はそのまま | 不要（runner groupの設定だけ） |
| 既存VMでghaletを更新 | VMディスク、認証情報、依存キャッシュ | 不要 |
| VMを作り直す | GitHub側のApp、installation、同じscale set | 既存Appに新しい秘密鍵を発行 |

## 1. 初回セットアップ

**forge01のmacOS上**で、設定をマージした `main` から適用する。Limaは通常の
`agent` ユーザーで操作する。

```sh
git pull --ff-only
nix run .#switch-forge01
```

**GitHub**でorganizationの Settings → Actions → Runner groups を開き、runner group `forge01` を作る。
Repository access は **Selected repositories** にして、runnerを使うリポジトリを選ぶ。
ghaletはrunner groupを作らないため、先に用意しておく。

**Appを承認するブラウザがあるMac**（remilisなど）から、コールバック用のポートを転送して
`ghalet-vm-setup` を実行する。forge01の画面で操作する場合は `ssh` なしで実行する。

```sh
ssh -t -L 8765:127.0.0.1:8765 agent@forge01 ghalet-vm-setup --scope ORG --scale-set forge01-linux --runner-group forge01 --autostart
```

スクリプトは次を順に行い、済んでいる手順は飛ばす。途中で止まったら同じコマンドを再実行する。

1. `/etc/ghalet/lima.yaml` を検証し、VM `ghalet` を作成または起動する。
2. ゲストに `/etc/ghalet/config.yaml` がなければ、渡した `--scope`、`--scale-set`、
   `--runner-group` で `ghalet systemd app setup --listen 127.0.0.1:8765` を実行する。
   表示されたURLをブラウザで開き、Appの作成とorganizationへのインストールを承認する。
   organization単位のrunnerは、インストール時に選ぶリポジトリではなくrunner groupで利用範囲が決まる。
   ウィザードが秘密鍵をVM内で暗号化し、設定を作成する。最後の確認には `y` で答える。
3. `runner.user` が `ghalet-runner` であることを確かめ、`config validate`、
   `systemctl enable --now ghalet`、`status --fail-on-error` を実行する。
4. `--autostart` を付けた場合は、macOSログイン時にVMを起動するよう `limactl autostart enable` を実行する。

`--scope` と `--scale-set` は設定ができるまで必須で、設定ができた後は設定ファイルが対象を決める。
VM名は `--name` で変えられる。

runner groupで選んだリポジトリで `runs-on: forge01-linux` の信頼済みworkflowを1件実行し、
ジョブが引き受けられ、期待どおり完了することを確認する。

### 使えるリポジトリを変える

GitHubでorganizationの Settings → Actions → Runner groups → `forge01` を開き、
Repository access の選択を変えて保存する。VMやghaletの設定は変えない。
既定では公開リポジトリは使えない。この構成は信頼するworkflow向けなので、公開リポジトリは許可しない。

## 2. 既存VMで更新する

**ghaletパッケージの更新**では、リポジトリの `darwin/ghalet/lima.yaml` にある
debのバージョン判定、ファイル名、リリースURL、SHA-256を同じリリースに揃える。
変更をマージし、forge01で `git pull --ff-only` と `nix run .#switch-forge01` を実行する。
これで `/etc/ghalet/lima.yaml` は更新される。作成済みVMには作成時の定義がコピーされているため、以下の反映も必要になる。

1. GitHubで実行中の長いジョブが終わったことを確認し、ゲスト内で下記の「正常停止」を実施する。
2. forge01で `limactl stop ghalet`、続けて `limactl edit --start=false ghalet` を実行する。エディタでインスタンスの `provision:` ブロックを、更新済みの `/etc/ghalet/lima.yaml` の同じブロックに置き換えて保存する。
3. forge01で `limactl start ghalet` を実行する。起動時に新しいdebのハッシュを検証してインストールする。
4. ゲスト内で `dpkg-query -W ghalet` のバージョンを確認し、初回と同じ `config validate`、`systemctl enable --now ghalet`、`status`、テストジョブを実行する。

**Ubuntuイメージを更新する場合**は次節の手順で新しいVMを作る。既存VMのディスクはテンプレートのイメージ変更だけでは更新されない。

### 正常停止の確認

ゲスト内で実行する。ghaletは新規ジョブの受付を止め、割当済みジョブの終了を待つ。
既定の待機時間は10分。長時間ジョブは停止前に完了させる。

```sh
sudo systemctl stop ghalet
sudo systemctl show ghalet -p Result -p ExecMainStatus
sudo journalctl -u ghalet -n 50 --no-pager
```

`Result=success`、`ExecMainStatus=0` と停止ログを確認する。強制停止や後処理失敗があれば、旧VMを保持し、ログに残ったジョブを確認してから続ける。

## 3. 既存のGitHub Appを使ってVMを作り直す

旧VMが動く場合は、ゲストの `/etc/ghalet/config.yaml` から対象scope、scale set名、使用中のrunner groupや並列数を控える。旧VMを残して、新VMでテストが通ってから切り替えを確定する。

1. **forge01**で最新のテンプレートを適用し、`limactl start --tty=false --name=ghalet-next /etc/ghalet/lima.yaml` を実行する。新VMのghaletサービスは初期状態では停止している。
2. **GitHub**で既存Appの設定から新しい秘密鍵を発行する。Appの **Client ID** と対象インストールの **Installation ID** を確認する。旧鍵は切り替えが終わるまで保持する。
3. **新ゲスト**に `limactl shell --workdir=/ ghalet-next` で入り、`sudoedit /etc/ghalet/config.yaml` で静的設定を作成する。次は初回例の最小構成。運用中のscope、scale set名、runner group、並列数に合わせる。

```yaml
runner:
  user: ghalet-runner
targets:
  - scope: ORG
    runnerGroup: forge01
    scaleSet: forge01-linux
logs:
  root: /var/log/ghalet/runners
```

4. **新ゲストに新しい鍵を登録する。** 次はPEMをダウンロードした手元のMacで実行する例。2つのIDとファイルパスを実値に置き換える。PEMはSSHの標準入力で渡す。ゲストやforge01に転送用の平文ファイルを作る必要はない。

```sh
ssh -T agent@forge01 '/opt/homebrew/bin/limactl shell --workdir=/ ghalet-next sudo ghalet systemd credential set runner-app --type github-app --client-id CLIENT_ID --installation-id INSTALLATION_ID --stdin' < ~/Downloads/new-app-key.pem
```

5. **旧ゲスト**で前節の正常停止を確認し、`sudo systemctl disable ghalet` を実行する。旧VMが失われた場合は、旧インスタンスが再起動して同じscale setを使わないことを確認する。
6. **新ゲスト**で初回と同じ設定検証、サービス起動、status確認、テストジョブを実行する。設定があるためウィザードを飛ばす `ghalet-vm-setup --name ghalet-next` でもよい。同じscale set名を引き継ぐため、既存workflowの `runs-on` はそのまま使える。
7. **切り替え確認後**、新VMで自動起動が必要ならforge01で `limactl autostart enable ghalet-next` を実行する。旧VMに設定していた自動起動は解除する。GitHubで旧鍵がほかのホストでも使われていないことを確認して失効させ、手元の転送用PEMを片づける。以後の運用コマンドでは稼働中のVM名を使う。

新VMで失敗した場合は、旧鍵の失効前なら、新サービスを停止してから旧ゲストで
`sudo systemctl enable --now ghalet` を実行し、元に戻せる。

### 作り直すと消えるもの

| データ | 扱い |
|---|---|
| GitHub Appの秘密鍵 | サービス専用の暗号化credentialとして保存。復号鍵もゲスト内にある。新VMには新しいApp鍵を登録するため、旧VMの復号鍵は不要。 |
| checkout・ビルド作業ディレクトリ | 正常終了したジョブごとにghaletが削除する。必要な成果物はworkflowからアップロードする。 |
| runnerユーザーの依存キャッシュ | `/var/lib/ghalet-runner` 配下は同じVMのジョブ間で共有される。新VMは空から始まる。この構成には定期削除や容量上限の設定はない。 |
| runner本体のキャッシュ | `/var/cache/ghalet/runners` に保存。新VMで再取得される。 |
| `actions/cache` | GitHub側に保存され、同じリポジトリ・対象ブランチ・キーなどの復元条件が合えば新VMでも使える。 |

この構成は信頼するworkflow向け。管理サービスの `ghalet` とジョブ用の `ghalet-runner` は別ユーザーだが、
同じVM上のジョブはrunnerユーザーのホームを共有する。Mac側のホーム共有とSSH agent転送は無効にしている。

## 参考資料

- [ghalet v0.3.0 初回登録](https://github.com/Songmu/ghalet/blob/v0.3.0/docs/app-setup.md)
- [鍵管理](https://github.com/Songmu/ghalet/blob/v0.3.0/docs/credentials.md)
- [停止と後処理](https://github.com/Songmu/ghalet/blob/v0.3.0/docs/operations.md)
