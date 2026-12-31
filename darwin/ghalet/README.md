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

1. **GitHub**でorganizationの Settings → Actions → Runner groups → New runner group から、
   runner group `forge01` を作る。Repository access は **Selected repositories** にして、
   runnerを使うリポジトリを選ぶ。ghaletはrunner groupを作らないため、先に用意する。
2. **forge01のmacOS上**で、設定をマージした `main` から適用する。Limaは通常の `agent` ユーザーで操作する。

   ```sh
   git pull --ff-only
   nix run .#switch-forge01
   ```

3. **Appを承認するブラウザがあるMac**（remilisなど）から、コールバック用のポートを転送して
   `ghalet-vm-setup` を実行する。forge01の画面で操作する場合は `ssh` なしで実行する。

   ```sh
   ssh -t -L 8765:127.0.0.1:8765 agent@forge01 ghalet-vm-setup --scope ORG --scale-set forge01-linux --runner-group forge01 --autostart
   ```

   表示されたURLをブラウザで開き、Appの作成とorganizationへのインストールを承認して、最後の確認に `y` で答える。
   途中で止まったら同じ引数で再実行する。引数を変えると別のAppが作られる。設定ができた後の再実行では
   `--scope`、`--scale-set`、`--runner-group` は不要。`--autostart` はmacOSログイン時にVMを起動する。
4. **remilis**から `ssh agent@forge01 ghalet-vm-resize --max-runners 4` を実行し、並列数を設定する（[並列数とVMのリソース](#並列数とvmのリソース)）。
5. runner groupで選んだリポジトリで `runs-on: forge01-linux` の信頼済みworkflowを1件実行し、
   ジョブが引き受けられ、期待どおり完了することを確認する。

### ツールキャッシュ

`ghalet-vm-setup` は設定の `runner.env` に `RUNNER_TOOL_CACHE: /var/lib/ghalet-runner/toolcache` を加え、
`actions/setup-node` や `actions/setup-go` で入れたNodeやGoを次のジョブでも使えるようにする。
セットアップ済みのVMでも、`ghalet-vm-setup` を再実行すれば加わる。すでに値があれば変えない。

ツールキャッシュはrunner groupで許可したリポジトリのジョブ間で共有され、古いバージョンは自動では消えない。
容量が増えたらゲストで `/var/lib/ghalet-runner/toolcache` の中を消す。

### ジョブごとの一時領域

`ghalet-vm-setup` は `runner.env.ACTIONS_RUNNER_HOOK_JOB_STARTED` を
`/usr/local/libexec/ghalet/job-started.sh`、
`runner.env.ACTIONS_RUNNER_HOOK_JOB_COMPLETED` を
`/usr/local/libexec/ghalet/job-completed.sh` に設定し、管理者所有のスクリプトをゲストへ導入する。
`/etc/ghalet` はサービス専用のため、ジョブ用ユーザーが読める別の場所に置く。
開始フックはジョブごとの `RUNNER_TEMP` を使い、`GITHUB_ENV` に次の値を書く。

- `TMPDIR=/var/lib/ghalet-runner/tmp/<12文字のジョブキー>` — `$RUNNER_TEMP/tmp` への短いシンボリックリンク
- `NODE_COMPILE_CACHE=$RUNNER_TEMP/node-compile-cache`

値はジョブ開始時に展開する。静的な `.env` に `$RUNNER_TEMP` を書く方式ではない。
`TMPDIR` の実体はゲストのルートディスク上のジョブ領域に作成され、runner の後片付けと
ジョブ領域の削除の対象になる。共有の `/tmp` tmpfs にキャッシュを蓄積させない。
`/var/lib/ghalet-runner/tmp` はジョブ用ユーザー所有の `0700` で、短い `TMPDIR` の下に
`tsx-999/1234567.pipe` のような UNIX ドメインソケットを作っても 108 バイトの上限に収まる。
終了フックはそのジョブのシンボリックリンクを削除し、開始フックは異常終了で残った壊れたリンクも掃除する。
別の開始・終了フックが設定されている場合、上書きせずセットアップを止める。

既存 VM に導入する際は、設定と既存フックをバックアップし、管理元の
`job-started.sh` と `job-completed.sh` を反映して `ghalet-vm-setup` を再実行する。
環境変数の変更は `systemctl reload ghalet` で次のジョブから適用する。
ジョブ実行中にランナーや VM を再起動する必要はない。

検証ジョブでは `TMPDIR` が 40 バイト以内であること、`realpath "$TMPDIR"` が
`$RUNNER_TEMP/tmp` であること、ファイルシステムが `/tmp` と異なること、
が確認できる。ジョブ終了後にシンボリックリンクとジョブの一時領域が残らないことも確認する。

### Playwright

テンプレートの2つ目のprovisionが、PlaywrightのChromiumが使うライブラリと `fonts-noto-cjk` を入れる。
ライブラリはplaywright-coreの依存表（`ubuntu26.04` のchromium）から取った。headlessで動かす前提で、xvfbや追加フォントは入れない。
ジョブにsudoはないため、workflowでは `--with-deps` を付けずに `npx playwright install chromium` を使い、`sudo apt-get` は書かない。
ブラウザはrunnerユーザーのホーム（`~/.cache/ms-playwright`）に残り、ジョブ間で共有される。

Chromiumが共有ライブラリの不足で起動しないときは、パッケージを `lima.yaml` に足す。
作成済みVMには、テンプレートを適用した後に**remilis**から次を実行する。VMの再起動は不要で、実行中のジョブはそのまま続く。

```sh
ssh agent@forge01 'limactl template yq /etc/ghalet/lima.yaml ".provision[1].script" | limactl shell --workdir=/ ghalet sudo sh -s'
```

### Rust

テンプレートの3つ目のprovisionが、`build-essential` と rustup 1.29.4 を入れる。
rustupはゲストの `/var/lib/ghalet-runner` に `ghalet-runner` ユーザーとして導入し、
`rustup`、`cargo`、`rustc` などのproxyを `/usr/local/bin` にリンクする。
ランナーの既定PATHは `/usr/local/bin` を含み、HOMEはアカウントの
`/var/lib/ghalet-runner` になるため、`runner.env` の追加設定は要らない。

既定のtoolchainは `stable`。リポジトリに `rust-toolchain.toml` があれば、
各ジョブの `cargo` や `rustc` はファイルが指定するchannelとcomponentsに従い、
未導入のtoolchainはrustupが自動で導入する。toolchainは
`/var/lib/ghalet-runner/.rustup`、cargoのキャッシュは
`/var/lib/ghalet-runner/.cargo` に残り、同じVMのジョブ間で再利用される。
容量が増えたらゲストで不要なtoolchainを `rustup toolchain uninstall` で消すか、VMを作り直す。

作成済みVMには、テンプレートを適用した後に**remilis**から次を実行する。VMの再起動やghaletのreloadは不要で、実行中のジョブはそのまま続く。

```sh
ssh agent@forge01 'limactl template yq /etc/ghalet/lima.yaml ".provision[2].script" | limactl shell --workdir=/ ghalet sudo sh -s'
```

検証ジョブで `cargo --version`、`rustc --version`、`rustup --version` が通ることを確認する。
`rust-toolchain.toml` でバージョンを指定したリポジトリのジョブを2回実行し、
初回にそのtoolchainが導入され、2回目は再取得されずに同じものが使われることを
`rustup toolchain list` などで確認する。

### スワップ

テンプレートの4つ目のprovisionが、ルートディスクに4GiBの `/swapfile` を作り、`/etc/fstab` に登録して有効にする。
何度実行しても、ファイルやfstabの行がすでにあれば作り直さない。再起動後はfstabから有効になる。`vm.swappiness` は既定値（60）のまま変えない。

作成済みVMには、テンプレートを適用した後に**remilis**から次を実行する。VMやghaletの再起動は不要で、実行中のジョブはそのまま続く。

```sh
ssh agent@forge01 '/opt/homebrew/bin/limactl template yq /etc/ghalet/lima.yaml ".provision[3].script" | /opt/homebrew/bin/limactl shell --workdir=/ ghalet sudo sh -s'
ssh agent@forge01 '/opt/homebrew/bin/limactl shell --workdir=/ ghalet sh -c "swapon --show; free -m; grep swapfile /etc/fstab; df -h /"'
```

`swapon --show` に4Gの `/swapfile` が1行だけ出て、fstabの行も1行だけなら反映できている。

### 並列数とVMのリソース

**remilis**から `ghalet-vm-resize` で、同時に動かすジョブ数とVMのCPU・メモリ・ディスクを変える。渡した値だけを変え、
引数なしなら現在の値を表示する。新しいVMは `lima.yaml` の `cpus`、`memory`、`disk`（6 CPU、8GiB、80GiB）で作られる。

```sh
ssh agent@forge01 ghalet-vm-resize                                    # 現在の値を表示
ssh agent@forge01 ghalet-vm-resize --cpus 6 --memory 8 --max-runners 4
ssh agent@forge01 ghalet-vm-resize --disk 80
```

`--max-runners` はゲストの `capacity.maxRunners` と各targetの `scaling.maxRunners` を同じ値にする。ghaletの既定はどちらも2で、
targetは自分の上限を超えて動かない。値が変わると稼働中のサービスに `reload` で反映され、全targetのdrainを待つ。
`--cpus`、`--memory`、`--disk` が今のVMと違えば、ゲストのghaletを正常停止してからVMを止め、`limactl edit` で変えて起動し直す。
正常停止に失敗したらVMは止めない。作り直したVMでは `--name` でVM名を渡す。

ディスクは増やせるだけで縮められない。小さな値を渡すとVMに触れる前に止まる。
増やしたディスクはゲストのcloud-initが起動時にroot partitionとfilesystemへ反映するので、
再起動後にゲストの `df -h /` と `limactl list` のDISKで確認する。

CPUはジョブが動くときだけホストを使うが、メモリは一度使うとVMを止めるまでホストに返らない。
forge01（10コア、16GB）ではコーディングエージェントも動かすため、VMのメモリは8GiBまでにする。
並列数を上げるときは、混んでいる時間にゲストの `free -m` とホストの `memory_pressure` を見て決める。

### 使えるリポジトリを変える

GitHubでorganizationの Settings → Actions → Runner groups → `forge01` を開き、
Repository access の選択を変えて保存する。VMやghaletの設定は変えない。
既定では公開リポジトリは使えない。この構成は信頼するworkflow向けなので、公開リポジトリは許可しない。

## 2. 既存VMで更新する

**ghaletパッケージの更新**では、リポジトリの `darwin/ghalet/lima.yaml` にある
debのバージョン判定、ファイル名、リリースURL、SHA-256を同じリリースに揃える。
変更をマージし、remilisで `nix run .#deploy-forge01` を実行する。
これで `/etc/ghalet/lima.yaml` は更新される。作成済みVMには作成時の定義がコピーされているため、以下の反映も必要になる。

1. GitHubで実行中の長いジョブが終わったことを確認し、ゲスト内で下記の「正常停止」を実施する。
2. forge01で `limactl stop ghalet`、続けて `limactl edit --start=false ghalet` を実行する。エディタでインスタンスの `provision:` ブロックを、更新済みの `/etc/ghalet/lima.yaml` の同じブロックに置き換えて保存する。
3. forge01で `limactl start ghalet` を実行する。起動時に新しいdebのハッシュを検証してインストールする。
4. ゲスト内で `dpkg-query -W ghalet` のバージョンを確認し、初回と同じ `config validate`、`systemctl enable --now ghalet`、`status`、テストジョブを実行する。

**Ubuntuイメージを更新する場合**は次節の手順で新しいVMを作る。既存VMのディスクはテンプレートのイメージ変更だけでは更新されない。
サイズだけを変える場合は、テンプレートを適用したうえで `ghalet-vm-resize --disk` を使えばVMを作り直さずに増やせる。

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
  env:
    RUNNER_TOOL_CACHE: /var/lib/ghalet-runner/toolcache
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
6. **新ゲスト**で初回と同じ設定検証、サービス起動、status確認、テストジョブを実行する。設定があるためウィザードを飛ばす `ghalet-vm-setup --name ghalet-next` でもよい。続けて**remilis**から `ssh agent@forge01 ghalet-vm-resize --name ghalet-next --max-runners N` で旧VMと同じ並列数を設定する。同じscale set名を引き継ぐため、既存workflowの `runs-on` はそのまま使える。
7. **切り替え確認後**、新VMで自動起動が必要ならforge01で `limactl autostart enable ghalet-next` を実行する。旧VMに設定していた自動起動は解除する。GitHubで旧鍵がほかのホストでも使われていないことを確認して失効させ、手元の転送用PEMを片づける。以後の運用コマンドでは稼働中のVM名を使う。

新VMで失敗した場合は、旧鍵の失効前なら、新サービスを停止してから旧ゲストで
`sudo systemctl enable --now ghalet` を実行し、元に戻せる。

### 作り直すと消えるもの

| データ | 扱い |
|---|---|
| GitHub Appの秘密鍵 | サービス専用の暗号化credentialとして保存。復号鍵もゲスト内にある。新VMには新しいApp鍵を登録するため、旧VMの復号鍵は不要。 |
| checkout・ビルド作業ディレクトリ | 正常終了したジョブごとにghaletが削除する。必要な成果物はworkflowからアップロードする。 |
| runnerユーザーの依存キャッシュ・ツールキャッシュ | `/var/lib/ghalet-runner` 配下は同じVMのジョブ間で共有される。新VMは空から始まる。この構成には定期削除や容量上限の設定はない。 |
| Rustのtoolchainとcargoキャッシュ | `/var/lib/ghalet-runner/.rustup` と `.cargo` に残り、同じVMのジョブ間で共有される。新VMは空から始まる。 |
| runner本体のキャッシュ | `/var/cache/ghalet/runners` に保存。新VMで再取得される。 |
| `actions/cache` | GitHub側に保存され、同じリポジトリ・対象ブランチ・キーなどの復元条件が合えば新VMでも使える。 |

この構成は信頼するworkflow向け。管理サービスの `ghalet` とジョブ用の `ghalet-runner` は別ユーザーだが、
同じVM上のジョブはrunnerユーザーのホームを共有する。Mac側のホーム共有とSSH agent転送は無効にしている。

## 参考資料

- [ghalet v0.3.0 初回登録](https://github.com/Songmu/ghalet/blob/v0.3.0/docs/app-setup.md)
- [鍵管理](https://github.com/Songmu/ghalet/blob/v0.3.0/docs/credentials.md)
- [停止と後処理](https://github.com/Songmu/ghalet/blob/v0.3.0/docs/operations.md)
