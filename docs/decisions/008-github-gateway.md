# 007. forge01 の GitHub トークンを ras01 の Claw Patrol に移す

- Status: Accepted（リポジトリ側の設定のみ。ras01 と forge01 への適用は未実施）
- Date: 2026-12-26
- 関連: [hosts/ras01/clawpatrol](../../hosts/ras01/clawpatrol/README.md), [nixos/clawpatrol](../../nixos/clawpatrol/default.nix), [home/github-gateway](../../home/github-gateway/default.nix), [006](006-forge01-launchd-deploy.md)

## Context

やりたいことは 2 つあり、どちらも同じ重さで扱う。

- **ログインキーチェーンに頼らない。** forge01 の gh はトークンをログインキーチェーンに置いている。SSH で入ると読めないことがあり、そのときは gh が使えない。
- **GitHub へのアクセス制御をコードで書く。** forge01 から何をしてよいかを、リポジトリと操作ごとのルールとして書き、テストできるようにしたい。OAuth トークンのスコープはリポジトリごとに分けられない。forge01 の `agent` アカウントで動く AI エージェントは本人と同じ GitHub アカウントを使うので、GitHub 側の設定でも分けられない。

アカウントの切り替えは、今は direnv に頼っている。

## Decision

- [Claw Patrol](https://redirect.github.com/denoland/clawpatrol) のゲートウェイを ras01 に置き、GitHub の OAuth トークンはそこにだけ持つ。forge01 の gh と git は、どのアカウントかを示すだけの文字列（`PH_github_N`）を送り、ゲートウェイが本物のトークンに差し替える。
- 権限はトークンの範囲ではなく、ゲートウェイのルールで絞る。守るのは次の 2 つで、ほかの操作は止めない。
  - `toqoz/config` の `main`。forge01 が root で適用するため。
  - リポジトリの設定、アクセス権、シークレット。
- アカウントは `home/github-gateway` のラッパーが、コマンドで指定されたリポジトリ、次にカレントディレクトリの remote から決める。番号は `~/.config/nix-contexts/N` と同じ。
- forge01 からの接続には、ユーザー空間の WireGuard クライアント wireproxy を使う。ループバックの HTTP プロキシになるだけで、root もシステム拡張も要らない。
- forge01 で `clawpatrol join` するまで、gh と git は今までどおり動く。

## Consequences

- forge01 の `agent` が GitHub に対して行う git は、公開リポジトリの clone や Homebrew の更新も含めて ras01 を通る。ras01 か、その間のネットワークが止まると、これらと gh も止まる。直接の接続には切り替えない。Raspberry Pi 3 を通るぶん、大きな clone は遅くなる。
- ras01 で root になれる者は全アカウントのトークンを読める。`nixos` はパスワードなしで sudo できるので、forge01 から ras01 への SSH は Tailscale のポリシーで拒否する。
- トークンは SQLite に平文で入り、SD カードは暗号化されていない。盗難のリスクは 005 と同じで、受け入れる。
- forge01 は、ゲートウェイの CA を信頼する。CA の鍵も ras01 にある。
- 拒否の理由は、gh には表示されるが、git には 403 としか出ない。
- `toqoz/config` に 1 MiB を超える push をすると、ルールが中身を確かめられず、ブランチでも拒否する。
- `gh auth token` の値で GitHub に直接つなぐツール（T3 Code の PR 表示など）は、forge01 では使えなくなる。
- ルールは事故とエージェントの逸脱を防ぐためのもので、GitHub の書き込み経路をすべて塞いだ証明ではない。ブランチの GitHub Actions は自分のトークンで `main` を変えられるので、`toqoz/config` では Actions を無効にする。
- `remilis` は対象外。direnv も当面残す（コミットの名前とメールアドレスを設定しているため）。

## 採用しなかった案

- **forge01 で動かす**: エージェントと同じマシンでは、トークンを隠しきれない。
- **Claw Patrol の Mac アプリ**: Network Extension がマシン全体の UDP を引き受けるので、不調のときに Tailscale まで巻き込むおそれがある。forge01 の入口は Tailscale SSH だけなので避ける。渡した引数から `--` が消える問題もある。
- **エージェントごと `clawpatrol run` で包む**: LLM との通信まで Raspberry Pi 3 を通る。
- **権限を絞った PAT**: 漏れたときの被害は小さくなるが、期限の更新が要る。必要になったら、ルールと組み合わせる。
