# GitHub ゲートウェイ（Claw Patrol）

remilis と forge01 の gh と git は、harbor01 のゲートウェイを通って GitHub につながる。背景は [ADR 008](../../../docs/decisions/008-github-gateway.md)、ルールは [gateway.hcl](gateway.hcl) にある。

ルールはマシンごとではなく操作ごとに決まる。

- **承認待ち**: `toqoz/config` の `main` への push とマージ、リポジトリの設定・権限・シークレットの変更。ダッシュボードで承認すると、待っていたコマンドがそのまま続く。5 分で時間切れになり、403 で終わる。
- **拒否**: 何をするのかをルールが読み取れない形の操作。
- **そのまま通す**: ほかのすべて。

## ゲートウェイの導入

1. **harbor01 に適用する。** harbor01 で実行する。

   ```sh
	cd ~/src/github.com/toqoz/config && git switch main && git pull
	sudo nixos-rebuild switch --flake .#harbor01
   ```

2. **Tailscale のポリシーを確かめる。** remilis と forge01 から harbor01 の TCP 8080 と UDP 51820 に届くようにする。forge01 から harbor01 への SSH は拒否する。

3. **remilis のブラウザで GitHub アカウントを接続する。** <http://harbor01.tail99f21.ts.net:8080> を開き、次のパスワードで入る。

   ```sh
	ssh -t nixos@harbor01 sudo cat /var/lib/clawpatrol/dashboard-password
   ```

   `github-0` から `github-3` を順に接続する。N 番のアカウントは次で分かる。ブラウザが別のアカウントでログインしていると、そのアカウントのトークンが入る。

   ```sh
	cat ~/.config/nix-contexts/N/user
   ```

## マシンの参加

forge01、remilis の順に、1 台ずつ行う。適用しただけでは何も変わらず、2 で join した時点で切り替わる。

1. **適用する。** remilis で `nix run .#deploy-forge01`、または `nix run .#deploy-remilis` を実行する。

2. **そのマシンの画面で join する（画面共有でよい）。** CA をシステムキーチェーンに入れるため、パスワードを求められる。

   ```sh
	clawpatrol join --hostname "$(scutil --get LocalHostName)" http://harbor01.tail99f21.ts.net:8080
   ```

   表示されたコードと CA のフィンガープリントをダッシュボードと見比べて承認する。`Clawpatrol.app` がないという警告は無視してよい。数秒でトンネルがつながる。

3. **新しいターミナルで確かめる。**

   ```sh
	cd ~/src/github.com/ToQoz/config
	gh auth status                                        # PH_github_N でログイン済み
	git fetch
	gh api -X DELETE repos/toqoz/config/git/refs/heads/no-such-branch
   ```

   最後のコマンドは、ダッシュボードに承認待ちが出れば正しい。拒否すると `denied by approver` で終わる。

4. **残った認証情報を消す。** 残っていると、ゲートウェイを通らずに書き込める。

   ```sh
	for context in ~/.config/nix-contexts/[0-9]*; do
	  GH_CONFIG_DIR=$context/gh gh auth logout --hostname github.com
	done
	security delete-internet-password -s github.com       # 見つからなくなるまで繰り返す
	ssh -T git@github.com                                 # Permission denied になること
   ```

   GitHub の設定画面で「GitHub CLI」の認可を取り消さない。ゲートウェイも同じアプリとして認可されるので、一緒に使えなくなる。

最後に、**`toqoz/config` の GitHub Actions を無効にする**（Settings → Actions → General）。ブランチのワークフローは、ゲートウェイを通らずに `main` を変えられる。

## 運用

- **承認する前に、自分が始めた操作かを見る。** push ならブランチ名とコミットのハッシュが表示される。マージは PR の番号ではなく内部の ID しか出ない。コマンドを途中でやめても承認待ちは残り、承認すると実行される。
- 通信の記録と拒否の理由は、ダッシュボードで見る。72 時間で消える。
- ルールを変えたら `checks/harbor01-clawpatrol.nix` に例を足し、`nix flake check` で確かめてから harbor01 に適用する。
- リポジトリの外で gh を使うときは、`-R OWNER/REPO` か `GITHUB_GATEWAY_IDENTITY=<organization>` でアカウントを指定する。
- ダッシュボードのパスワードを変えるには、`/var/lib/clawpatrol/dashboard-password` を書き換えて `clawpatrol` を再起動する。
- ゲートウェイを更新するときは、[packages/clawpatrol.nix](../../../packages/clawpatrol.nix) のバージョンとハッシュを一緒に変える。

## harbor01 が止まっているとき

harbor01 は再起動のたびにディスクの PIN を待つ。その間、参加しているマシンの gh と git は GitHub につながらない。すぐに直せないときは、そのマシンだけ一時的にゲートウェイを外す。

```sh
	mv ~/.config/clawpatrol/wg.conf ~/.config/clawpatrol/wg.conf.off
	rm ~/.local/state/github-gateway/gitconfig
	gh auth login                                         # リポジトリの中で実行する
```

戻すときは次のとおり。

```sh
	gh auth logout
	mv ~/.config/clawpatrol/wg.conf.off ~/.config/clawpatrol/wg.conf
	launchctl kickstart -k gui/$(id -u)/org.nix-community.home.github-gateway
```

## マシンをゲートウェイから外す

上の「一時的に外す」と同じ手順のあと、`wg.conf.off` と CA を消し、ダッシュボードでそのマシンを削除する。

```sh
	rm ~/.config/clawpatrol/wg.conf.off
	sudo security delete-certificate -c "clawpatrol gateway CA" /Library/Keychains/System.keychain
```

## harbor01 を失ったとき

1. 各 GitHub アカウントの設定で「GitHub CLI」の認可を取り消す。ディスクは暗号化されているが、省かない。
2. すべてのマシンを、上の手順でゲートウェイから外す。
