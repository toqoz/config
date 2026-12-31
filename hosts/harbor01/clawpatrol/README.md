# GitHub ゲートウェイ（Claw Patrol）

remilis と forge01 の gh と git は、harbor01 のゲートウェイを通って GitHub につながる。背景は [ADR 009](../../../docs/decisions/009-github-gateway.md)、ルールは [gateway.hcl](gateway.hcl) にある。

ルールは profile ごとに決まる。profile の名前はマシン名と同じで、join を承認するときに選ぶ。

| 操作 | forge01 | remilis |
| --- | --- | --- |
| `toqoz/config` の `main` への push とマージ、PR・issue 以外の API での書き込み | 承認待ち | 通す |
| リポジトリの設定・権限・シークレットの変更、削除 | 承認待ち | 承認待ち |
| 上の 2 つをルールが読み取れない形で行う操作 | 拒否 | 拒否 |
| ほかのすべて | 通す | 通す |

承認待ちの操作は、ダッシュボードで承認すると、待っていたコマンドがそのまま続く。5 分で時間切れになり、403 で終わる。

## ゲートウェイの導入

1. **tailnet の設定を適用する。** 設定は別のリポジトリにある。次のとおりになっていればよい。

   - Service `svc:clawpatrol`（TCP 443）があり、harbor01 が提供してよいことになっている。
   - 本人の端末と forge01 から、`svc:clawpatrol` の TCP 443 と harbor01 の UDP 51820 に届く。
   - forge01 から harbor01 への SSH は拒否する。

2. **harbor01 に適用する。** harbor01 で実行する。

   ```sh
   cd ~/src/github.com/toqoz/config && git switch main && git pull
   sudo nixos-rebuild switch --flake .#harbor01
   systemctl is-active clawpatrol tailscale-serve        # どちらも active
   ```

3. **remilis のブラウザで GitHub アカウントを接続する。** <https://clawpatrol.tail99f21.ts.net> を開き、次のパスワードで入る。最初の 1 回は証明書の発行を待つ。開けないときは、Tailscale の管理画面の Services で、harbor01 が `svc:clawpatrol` を提供しているかを見る。

   ```sh
   ssh -t nixos@harbor01 sudo cat /var/lib/clawpatrol/dashboard-password
   ```

   credential を 1 つずつ接続する。`forge01-0` と `remilis-0` は 0 番、`forge01-1` と `remilis-1` は 1 番のアカウントにする。番号は次で分かる。ブラウザが別のアカウントでログインしていると、そのアカウントのトークンが入る。

   ```sh
   awk '!seen[tolower($0)]++ { print n++ ": " $0 }' ~/.config/nix-contexts/[0-9]*/user
   ```

## マシンの参加

forge01、remilis の順に、1 台ずつ行う。適用しただけでは何も変わらず、2 で join した時点で切り替わる。

1. **適用する。** remilis で `nix run .#deploy-forge01`、または `nix run .#deploy-remilis` を実行する。

2. **そのマシンの画面で join する（画面共有でよい）。** CA をシステムキーチェーンに入れるため、パスワードを求められる。

   ```sh
   host=forge01                                          # remilis では remilis
   clawpatrol join --hostname "$host" --profile "$host" https://clawpatrol.tail99f21.ts.net
   ```

   表示されたコードと CA のフィンガープリントをダッシュボードと見比べて承認する。**profile がそのマシンのものかも必ず見る。** forge01 を `remilis` で承認すると、`main` への push が止まらなくなる。`Clawpatrol.app` がないという警告は無視してよい。数秒でトンネルがつながる。

3. **新しいターミナルで確かめる。**

   ```sh
   for context in ~/.config/nix-contexts/[0-9]*; do
     echo "$(cat "$context/user") $(GITHUB_IDENTITY=${context##*/} gh api user --jq .login)"
   done
   git ls-remote https://github.com/OWNER/PRIVATE_REPO HEAD
   gh api -X DELETE repos/toqoz/config/git/refs/heads/no-such-branch
   ```

   最初のコマンドは、各行の 2 つの名前が同じなら正しい。違うときは、別のアカウントで接続した credential を接続し直す。`git ls-remote` は非公開リポジトリで試す。公開リポジトリは認証なしでも読めてしまう。

   最後のコマンドは、forge01 ではダッシュボードに承認待ちが出れば正しい。拒否すると `denied by approver` で終わる。remilis では、存在しないブランチなので GitHub のエラーになれば正しい。

4. **残った認証情報を消す。** 残っていると、ゲートウェイを通らずに書き込める。

   ```sh
   for context in ~/.config/nix-contexts/[0-9]*; do
     GH_CONFIG_DIR=$context/gh gh auth logout --hostname github.com ||
       GH_CONFIG_DIR=$context/gh gh auth logout --hostname github.com --no-revoke
   done
   security delete-internet-password -s github.com       # 見つからなくなるまで繰り返す
   ssh -T git@github.com                                 # Permission denied になること
   ```

   同じアカウントを使う context が複数あると、2 つ目からは `no token found` と出る。トークンは 1 つ目で失効しているので、そのままでよい。`gh auth logout` が失効させるのはこのマシンのトークンだけで、ゲートウェイのものは残る。終わったら 3 をもう一度確かめる。

   GitHub の設定画面で「GitHub CLI」の認可を取り消さない。ゲートウェイも同じアプリとして認可されるので、一緒に使えなくなる。

最後に、**`toqoz/config` の GitHub Actions を無効にする**（Settings → Actions → General）。ブランチのワークフローは、ゲートウェイを通らずに `main` を変えられる。

## 運用

- **承認する前に、自分が始めた操作かを見る。** push ならブランチ名とコミットのハッシュが表示される。マージは PR の番号ではなく内部の ID しか出ない。コマンドを途中でやめても承認待ちは残り、承認すると実行される。
- 通信の記録と拒否の理由は、ダッシュボードで見る。72 時間で消える。
- Service が使えないときは、remilis で `ssh -L 8080:127.0.0.1:8080 nixos@harbor01` を実行したまま、<http://127.0.0.1:8080> でダッシュボードを開く。
- ルールを変えたら `checks/harbor01-clawpatrol.nix` に例を足し、`nix flake check` で確かめてから harbor01 に適用する。
- マシンを増やすときは、`gateway.hcl` に endpoint、credential、profile を 1 組足し、使うルールの `endpoints` に加える。ダッシュボードで credential を接続する。
- 条件が重なるルールには `priority` を付ける。同じ優先順位だと、どれが効くかが実行のたびに変わる。
- アカウントの番号は、`~/.config/nix-contexts` に出てくる順で決まる。`git.sops.yaml` の順番を変えたら、credential も接続し直す。
- リポジトリの外で gh を使うときは、`-R OWNER/REPO` か `GITHUB_IDENTITY=<organization>` でアカウントを指定する。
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

## forge01 の Codex CLI と Claude Code

harbor01 に設定を適用したら、ダッシュボードで `codex` を ChatGPT アカウントに、`claude-code` を Claude Pro / Max アカウントに接続する。OAuth トークンの保管と更新は harbor01 が担当する。forge01 を適用し、上記の join とトンネルの起動を済ませてから実行する。

```sh
gateway-agent codex
gateway-agent claude
```

どちらも既存のローカル HTTP プロキシ経由でプレースホルダーを送り、ゲートウェイが上流への送信時に認証情報を差し替える。Codex は ChatGPT の Responses エンドポイントを使う。Claude Code は通常の推論用で、ローカル OAuth ログインが必要な Remote Control は対象外。

導入時は各 CLI で短い質問を送り、ダッシュボードのアクションで使われた credential がそれぞれ `codex`、`claude-code` であることと、各サービスの利用状況を確認する。通常の `codex`、`claude` や既存の常駐サービスはこのコマンドを経由しない。
