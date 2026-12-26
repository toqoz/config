# GitHub ゲートウェイ（Claw Patrol）

forge01 の gh と git は、ras01 のゲートウェイを通って GitHub につながる。背景は [ADR 007](../../../docs/decisions/007-github-gateway.md)、許可と拒否は [gateway.hcl](gateway.hcl) にある。

## 導入

順番どおりに行う。5 で join するまで、forge01 の gh と git は今までどおり動く。

1. **remilis から ras01 に適用する。**

   ```sh
	nix run --inputs-from . nixpkgs#nixos-rebuild -- switch \
	  --no-reexec --flake .#ras01 --sudo \
	  --build-host nixos@ras01 --target-host nixos@ras01
   ```

2. **Tailscale のポリシーで、forge01 から ras01 への SSH を拒否する。** `nixos` はパスワードなしで sudo できるので、SSH できれば全アカウントのトークンを読める。forge01 からは、ras01 の TCP 8080 と UDP 51820 に届くようにしておく。forge01 で次が失敗することを確かめる。

   ```sh
	ssh nixos@ras01 true
   ```

3. **remilis のブラウザで GitHub アカウントを接続する。** <http://ras01.tail99f21.ts.net:8080> を開き、次のパスワードで入る。

   ```sh
	ssh nixos@ras01 sudo cat /var/lib/clawpatrol/dashboard-password
   ```

   `github-0` から `github-3` を順に接続する。N 番のアカウントは次で分かる。ブラウザが別のアカウントでログインしていると、そのアカウントのトークンが入る。

   ```sh
	cat ~/.config/nix-contexts/N/user
   ```

4. **forge01 に適用する。** remilis で `nix run .#deploy-forge01` を実行する。

5. **forge01 の画面で join する（画面共有でよい）。** CA をシステムキーチェーンに入れるため、パスワードを求められる。

   ```sh
	clawpatrol join --hostname forge01 http://ras01.tail99f21.ts.net:8080
   ```

   表示されたコードと CA のフィンガープリントをダッシュボードと見比べて、プロファイル `agents` で承認する。`Clawpatrol.app` がないという警告は無視してよい。数秒でトンネルがつながる。

6. **forge01 の新しいターミナルで確かめる。**

   ```sh
	cd ~/src/github.com/ToQoz/config
	gh auth status                                        # PH_github_N でログイン済み
	git fetch
	gh api -X DELETE repos/toqoz/config/git/refs/heads/no-such-branch
   ```

   最後のコマンドは、`Only pull requests, issues, and comments may be written` と拒否されれば正しい。

7. **forge01 に残った認証情報を消す。** 残っていると、ゲートウェイを通らずに書き込める。

   ```sh
	for context in ~/.config/nix-contexts/[0-9]*; do
	  GH_CONFIG_DIR=$context/gh gh auth logout --hostname github.com
	done
	security delete-internet-password -s github.com       # 見つからなくなるまで繰り返す
	ssh -T git@github.com                                 # Permission denied になること
   ```

   GitHub の設定画面で「GitHub CLI」の認可を取り消さない。ゲートウェイも同じアプリとして認可されるので、remilis の gh と一緒に使えなくなる。

8. **`toqoz/config` の GitHub Actions を無効にする**（Settings → Actions → General）。ブランチのワークフローは、ゲートウェイを通らずに `main` を変えられる。

## 運用

- 通信の記録と拒否の理由は、ダッシュボードで見る。72 時間で消える。
- ルールを変えたら `checks/ras01-clawpatrol.nix` に例を足し、`nix flake check` で確かめてから ras01 に適用する。
- リポジトリの外で gh を使うときは、`-R OWNER/REPO` か `GITHUB_GATEWAY_IDENTITY=<organization>` でアカウントを指定する。
- ダッシュボードのパスワードを変えるには、`/var/lib/clawpatrol/dashboard-password` を書き換えて `clawpatrol` を再起動する。
- ゲートウェイを更新するときは、[packages/clawpatrol.nix](../../../packages/clawpatrol.nix) のバージョンとハッシュを一緒に変える。

## forge01 をゲートウェイから外す

```sh
	rm ~/.config/clawpatrol/wg.conf ~/.local/state/github-gateway/gitconfig
	launchctl kickstart -k gui/$(id -u)/org.nix-community.home.github-gateway
```

そのあと、リポジトリの中で `gh auth login` する。

## ras01 か SD カードを失ったとき

1. 各 GitHub アカウントの設定で「GitHub CLI」の認可を取り消す。remilis の gh も入り直しになる。
2. forge01 で、上の手順でゲートウェイから外し、CA を消す。

   ```sh
	sudo security delete-certificate -c "clawpatrol gateway CA" /Library/Keychains/System.keychain
   ```
