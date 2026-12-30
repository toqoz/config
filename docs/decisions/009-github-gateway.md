# 009. GitHub への接続を harbor01 の Claw Patrol に通す

- Status: Accepted（2026-12-30 に harbor01 へ適用し、forge01 と remilis が参加した）
- Date: 2026-12-29
- 関連: [hosts/harbor01/clawpatrol](../../hosts/harbor01/clawpatrol/README.md), [nixos/clawpatrol](../../nixos/clawpatrol/default.nix), [home/github-gateway](../../home/github-gateway/default.nix), [006](006-forge01-launchd-deploy.md), [007](007-remilis-launchd-deploy.md), [008](008-github-account-by-remote.md)

## Context

やりたいことは 2 つあり、どちらも同じ重さで扱う。対象は特定のマシンではなく、gh と git を使うマシン全部とする。

- **ログインキーチェーンに頼らない。** macOS の gh はトークンをログインキーチェーンに置いている。SSH で入ると読めないことがあり、そのときは gh が使えない。
- **GitHub へのアクセス制御をコードで書く。** 何をしてよいかを、リポジトリと操作ごとのルールとして書き、テストできるようにしたい。OAuth トークンのスコープはリポジトリごとに分けられない。AI エージェントは本人と同じ GitHub アカウントを使うので、GitHub 側の設定でも分けられない。

どのアカウントを使うかは、[008](008-github-account-by-remote.md) の仕組みがリポジトリの remote から決める。

## Decision

- [Claw Patrol](https://redirect.github.com/denoland/clawpatrol) のゲートウェイを harbor01 に置き、GitHub の OAuth トークンはそこにだけ持つ。各マシンの gh と git は、どのアカウントかを示すだけの文字列（`PH_github_N`）を送り、ゲートウェイが本物のトークンに差し替える。
- 権限はトークンの範囲ではなく、ゲートウェイのルールで絞る。ルールはマシンごとに変えられるようにする。Claw Patrol のルールは endpoint にしか付かず、マシンの profile と endpoint をつなぐのは credential なので、endpoint、credential、profile をマシンごとに 1 組ずつ置く。
  - リポジトリの設定・権限・シークレットの変更は、どのマシンでもダッシュボードでの承認を待つ。
  - `toqoz/config` の `main` の変更は、forge01 では承認を待つ。remilis と forge01 が root で適用するため。remilis ではそのまま通す。本人が普段から push しており、エージェントも同じ macOS アカウントで動くので、承認を挟んでも境界にならない。
  - 承認の対象かどうかをルールが読み取れない形の操作は拒否する。
  - ほかの操作は止めない。
- クライアントは `home/base.nix` に入れ、remilis と forge01 で同じものを使う。アカウントは 008 の wrapper が決め、ここではその資格情報を差し替えるだけにする。番号は GitHub アカウントの番号で、`~/.config/nix-contexts` に出てくる順に数える。複数の organization が同じアカウントを使うため。
- ゲートウェイへの接続には、ユーザー空間の WireGuard クライアント wireproxy を使う。ループバックの HTTP プロキシになるだけで、root もシステム拡張も要らない。
- T3 Code は、gh にはログインを尋ねるだけで、GitHub は自分で呼ぶ。リポジトリを示さずに尋ねるので、gh の wrapper は次の 3 つを渡す。
  - 全アカウントの `PH_github_N`。どの organization をどのアカウントで読むかは、T3 Code の設定に書き込んでおく。
  - gh の設定 `http_unix_socket` に従ってつなぐソケット。GitHub 宛ての通信だけがここに来るので、Claude や Codex の通信は harbor01 を通らない。
  - エージェントに `GH_TOKEN` として渡された `PH_github_N` は使わない。今までどおりリポジトリから選ぶ。
- 入口は 2 つに分ける。
  - ダッシュボードと join は、Tailscale Service `svc:clawpatrol` の 443 番で公開する。URL にマシン名とポートが入らず、誰が使えるかを Service ごとに決められる。ゲートウェイ自身は harbor01 の loopback でだけ待つ。
  - WireGuard は UDP なので Service に載せず、harbor01 の 51820 番に直接つなぐ。
- マシンごとに `clawpatrol join` するまで、gh と git は今までどおり動く。

## Consequences

- 参加したマシンの git と gh は、公開リポジトリの clone や Homebrew の更新も含めて harbor01 を通る。harbor01 か Tailscale が止まると、これらも止まる。自動で直接の接続に切り替えることはしない。手動で外す手順は README にある。
- harbor01 は再起動のたびにディスクの PIN を待つ。入力するまでゲートウェイも止まる。
- Service にしても冗長にはならない。ゲートウェイを別のマシンに移すと WireGuard の接続先が変わるので、各マシンで join し直す。
- Service の定義と、それを使える相手は、このリポジトリではなく tailnet の設定で決める。両方を適用するまでダッシュボードは開けない。
- **remilis では、ルールは事故を防ぐ柵であって境界ではない。** エージェントは `toqoz/config` の `main` に push できる。設定の変更も、本人のブラウザを操作できるエージェントなら承認できてしまう。forge01 の `agent` はダッシュボードのパスワードを持たないので、承認はできない。
- マシンは WireGuard の鍵で見分けるので、forge01 から remilis のルールは使えない。profile は join を承認するときに本人が決める。取り違えると、そのマシンのルールが変わる。
- GitHub アカウントの接続は、マシンの数だけ要る（今は 2 アカウント × 2 台）。その代わり、1 台分だけ切れる。
- 承認待ちは、始めたコマンドが終わっても時間切れまで残り、承認すると実行される。
- harbor01 で root になれる者は全アカウントのトークンを読める。ディスクは暗号化してあり、`nixos` の sudo にはパスワードが要る。そのうえで、forge01 から harbor01 への SSH は Tailscale のポリシーで拒否する。
- 参加したマシンは、ゲートウェイの CA を信頼する。CA の鍵も harbor01 にある。
- 拒否の理由は、gh には表示されるが、git には 403 としか出ない。
- `toqoz/config` に 16 MiB を超える push をすると、ルールが中身を確かめられず、ブランチでも拒否する。
- `gh auth token` の値で GitHub に直接つなぐツールは、参加したマシンでは使えなくなる。T3 Code のように `http_unix_socket` に従うものは使える。
- T3 Code の PR に貼られた画像は、ソケットを通らない取り方をするものがあり、非公開リポジトリでは表示されないことがある。
- T3 Code は、設定にない organization のリポジトリを 0 番のアカウントで読む。
- ルールは GitHub の書き込み経路をすべて塞いだ証明ではない。ブランチの GitHub Actions は自分のトークンで `main` を変えられるので、`toqoz/config` では Actions を無効にする。
- 参加できるのは macOS のマシンだけ。Linux のマシンでは launchd の部分を systemd で書き足す必要がある。

## 採用しなかった案

- **各マシンの中で動かす**: エージェントと同じマシンでは、トークンを隠しきれない。
- **ras01 に置く**: メモリが 1 GB しかなく、SD カードを暗号化していない。`nixos` もパスワードなしで sudo できる。
- **すべてのマシンで同じルールにする**: アカウントの接続は減るが、forge01 に合わせると remilis の普段の push にも承認が要り、remilis に合わせると forge01 を止められない。
- **Claw Patrol の Mac アプリ**: Network Extension がマシン全体の UDP を引き受けるので、不調のときに Tailscale まで巻き込むおそれがある。forge01 の入口は Tailscale SSH だけなので避ける。渡した引数から `--` が消える問題もある。
- **エージェントごと `clawpatrol run` で包む**: LLM との通信まで harbor01 を通る。T3 Code に `HTTPS_PROXY` を設定するのも同じ。
- **前に Envoy を置く**: 通す先が 1 つしかないので、設定とプロセスが増えるだけになる。複数のサービスを 1 つの Envoy にまとめると、tailnet からは 1 つにしか見えず、サービスごとに相手を絞れない。Service の名前は変わらないので、必要になったら後から挟める。
- **WireGuard も Service に載せる**: Service で UDP を通すには、Linux の L3 モードで、アドレスの割り当てとファイアウォールを自分で組む必要がある。
- **権限を絞った PAT**: 漏れたときの被害は小さくなるが、期限の更新が要る。必要になったら、ルールと組み合わせる。
