# 006. forge01 を launchd の単発ジョブで更新する

- Status: Accepted（リポジトリ側の設定のみ。forge01 への適用は未実施）
- Date: 2026-12-26
- 関連: [darwin/deploy](../../darwin/deploy/default.nix), [README の Update](../../README.md#update)

## Context

forge01 の更新は、SSH で入って `git pull` と `switch-forge01` を実行し、sudo のパスワードを打つ手順だった。これを remilis からの 1 コマンドにしたい。制約は次のとおり。

- forge01 では `agent` アカウントで AI エージェントが動く。sudo 全体をパスワードなしにすると、エージェントもそのまま root になれる。
- エージェントは本人と同じ GitHub アカウントで `main` に push できる。GitHub 側の保護では本人とエージェントを区別できない。
- 入口は Tailscale SSH だけ。tailscaled が再起動すると SSH セッションは終わるので、セッションの中で switch すると、tailscaled の更新時に途中で切れる。
- macOS（TCC）は、許可された GUI のプログラム以外が署名済みアプリを書き換えるのを止める。root でも、SSH でも、launchd でも同じ。Home Manager は `~/Applications` へのコピー前に権限を確かめ、書けなければ activation 全体を中断する。nix-darwin も `/Applications/Nix Apps` に対して同じことをする。

## Decision

- root の launchd ジョブ `net.toqoz.nix-deploy` を置く。`RunAtLoad` もスケジュールも付けず、`launchctl kickstart` されたときだけ動く。
- ジョブは GitHub の `main` の先頭を commit に解決し、その commit を switch する。呼び出し側は引数も環境変数も渡せない。
- ジョブを起動できるのは専用の `deploy` アカウントだけにする。許可するのは起動の 1 コマンドだけで、`agent` には許可しない。forge01 のエージェントは `main` に push できても、自分では適用できない。
- `deploy` へは remilis から Tailscale SSH で入る。forge01 自身からは入れないように、Tailscale のポリシーで接続元を絞る。
- `deploy` は手動で作り、推測できないパスワードを付ける。nix-darwin はパスワードを指定せずにユーザーを作るため、`agent` から `su` で入れる状態になるおそれがある。
- remilis からは `nix run .#deploy-forge01` で起動し、ログを終わりまで追う。
- アプリの扱いは remilis と同じままにする。代わりに、ジョブの本体を小さな起動プログラム `/Library/PrivilegedHelperTools/net.toqoz.nix-deploy` にして、これにフルディスクアクセスを一度だけ許可する。macOS はジョブ内のファイル操作をこの起動プログラムのものとして判断する。
- 起動プログラムは引数を取らず、`/etc/nix-deploy/run` だけを実行する。許可はファイルのコードハッシュに結び付くので、一度置いたら上書きしない。
- 許可がないときは、switch を始める前に止めて手順をログに出す。

### flake apps との分担

| app | 適用するもの | 権限 |
| --- | ----------- | ---- |
| `build-<host>` | なし（手元の checkout をビルドするだけ） | 不要 |
| `switch-<host>` | 手元の checkout | そのマシンの sudo |
| `deploy-forge01` | GitHub の `main` | `deploy` アカウントによるジョブの起動だけ |

`switch-forge01` は残す。ジョブの初回導入、plist や起動プログラムの変更、パスワードが要る activation（App Store に Xcode の更新が来ているときなど）は、forge01 の画面上のターミナルから行う。

## Consequences

- `main` に入った変更は、次のデプロイで forge01 の root とフルディスクアクセスを持って動く。`deploy-forge01` は前回からのコミットを一覧にするが、確認は求めない。
- remilis のエージェントは、push と起動の両方ができる。エージェントの設定で `deploy-forge01` を禁止しているが、事故を防ぐためのもので、境界にはならない。
- nix-darwin は plist が変わった daemon を activation 中に止める。ジョブが自分を止めないよう、plist には固定のパスだけを書き、store path は `/etc/nix-deploy/run` に置く。
- checkout へのシンボリックリンク（zsh の関数、Starship、asdf、Rex）はジョブでは更新されない。`deploy-forge01` が先に checkout を `git pull --ff-only` する。
- mas は更新時に管理者パスワードを求めるので、Xcode の更新が来ているとジョブは Homebrew の段階で失敗する。

## 採用しなかった案

- **App Management だけを許可する**: ユーザーごとに記録されるため、どのユーザーのセッションにも属さない daemon には効かなかったという報告がある（[senkenn/dotfiles#28](https://redirect.github.com/senkenn/dotfiles/pull/28)）。
- **`/bin/bash` に許可する**: bash で動く launchd ジョブすべてに広がる。
- **forge01 の activation でアプリに触らない**: 許可は要らなくなるが、Slack が `~/Applications` に出なくなり、Homebrew の更新も手動になる。
- **root で直接 SSH**: パスワードは要らなくなるが、tailscaled の再起動で switch が切れる問題が残る。
- **sudo 全体を NOPASSWD にする**: エージェントに root を渡すことになる。
- **`agent` に起動を許可する**: エージェントが push と起動を続けて行えば、root を渡すのと変わらない。
- **デプロイごとに Touch ID で署名する**: remilis のエージェントにも効くが、毎回の操作と鍵の管理が増える。必要になったら足す。
- **comin（pull 型）**: nix-darwin では、plist が変わる更新で comin 自身が activation の途中に止まる（[nlewo/comin#231](https://redirect.github.com/nlewo/comin/pull/231) が未マージ）。NixOS のホストを増やすときに改めて検討する。
