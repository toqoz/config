# 008. GitHub への接続を harbor01 の Claw Patrol に通す

- Status: Accepted（リポジトリ側の設定のみ。harbor01、remilis、forge01 への適用は未実施）
- Date: 2026-12-29
- 関連: [hosts/harbor01/clawpatrol](../../hosts/harbor01/clawpatrol/README.md), [nixos/clawpatrol](../../nixos/clawpatrol/default.nix), [home/github-gateway](../../home/github-gateway/default.nix), [006](006-forge01-launchd-deploy.md), [007](007-remilis-launchd-deploy.md)

## Context

やりたいことは 2 つあり、どちらも同じ重さで扱う。対象は特定のマシンではなく、gh と git を使うマシン全部とする。

- **ログインキーチェーンに頼らない。** macOS の gh はトークンをログインキーチェーンに置いている。SSH で入ると読めないことがあり、そのときは gh が使えない。
- **GitHub へのアクセス制御をコードで書く。** 何をしてよいかを、リポジトリと操作ごとのルールとして書き、テストできるようにしたい。OAuth トークンのスコープはリポジトリごとに分けられない。AI エージェントは本人と同じ GitHub アカウントを使うので、GitHub 側の設定でも分けられない。

アカウントの切り替えは、今は direnv に頼っている。

## Decision

- [Claw Patrol](https://redirect.github.com/denoland/clawpatrol) のゲートウェイを harbor01 に置き、GitHub の OAuth トークンはそこにだけ持つ。各マシンの gh と git は、どのアカウントかを示すだけの文字列（`PH_github_N`）を送り、ゲートウェイが本物のトークンに差し替える。
- 権限はトークンの範囲ではなく、ゲートウェイのルールで絞る。ルールはマシンごとではなく操作ごとに書く。
  - 本人だけが行う操作（`toqoz/config` の `main` の変更、リポジトリの設定・権限・シークレットの変更）は、ダッシュボードでの承認を待つ。`toqoz/config` の `main` は、remilis と forge01 が root で適用するため。
  - 何をするのかをルールが読み取れない形の操作は拒否する。
  - ほかの操作は止めない。
- クライアントは `home/base.nix` に入れ、remilis と forge01 で同じものを使う。アカウントはラッパーが、コマンドで指定されたリポジトリ、次にカレントディレクトリの remote から決める。番号は `~/.config/nix-contexts/N` と同じ。
- ゲートウェイへの接続には、ユーザー空間の WireGuard クライアント wireproxy を使う。ループバックの HTTP プロキシになるだけで、root もシステム拡張も要らない。
- マシンごとに `clawpatrol join` するまで、gh と git は今までどおり動く。

## Consequences

- 参加したマシンの git と gh は、公開リポジトリの clone や Homebrew の更新も含めて harbor01 を通る。harbor01 か Tailscale が止まると、これらも止まる。自動で直接の接続に切り替えることはしない。手動で外す手順は README にある。
- harbor01 は再起動のたびにディスクの PIN を待つ。入力するまでゲートウェイも止まる。
- **remilis では、ルールは事故を防ぐ柵であって境界ではない。** エージェントは本人と同じ macOS アカウントで動くので、本人のブラウザを操作できるエージェントは承認もできる。forge01 の `agent` はダッシュボードのパスワードを持たないので、承認はできない。
- 承認待ちは、始めたコマンドが終わっても時間切れまで残り、承認すると実行される。
- harbor01 で root になれる者は全アカウントのトークンを読める。ディスクは暗号化してあり、`nixos` の sudo にはパスワードが要る。そのうえで、forge01 から harbor01 への SSH は Tailscale のポリシーで拒否する。
- 参加したマシンは、ゲートウェイの CA を信頼する。CA の鍵も harbor01 にある。
- 拒否の理由は、gh には表示されるが、git には 403 としか出ない。
- `toqoz/config` に 16 MiB を超える push をすると、ルールが中身を確かめられず、ブランチでも拒否する。
- `gh auth token` の値で GitHub に直接つなぐツール（T3 Code の PR 表示など）は、参加したマシンでは使えなくなる。
- ルールは GitHub の書き込み経路をすべて塞いだ証明ではない。ブランチの GitHub Actions は自分のトークンで `main` を変えられるので、`toqoz/config` では Actions を無効にする。
- direnv も当面残す（コミットの名前とメールアドレスを設定しているため）。
- 参加できるのは macOS のマシンだけ。Linux のマシンでは launchd の部分を systemd で書き足す必要がある。

## 採用しなかった案

- **各マシンの中で動かす**: エージェントと同じマシンでは、トークンを隠しきれない。
- **ras01 に置く**: メモリが 1 GB しかなく、SD カードを暗号化していない。`nixos` もパスワードなしで sudo できる。
- **マシンごとにルールを変える**: Claw Patrol 0.5.16 のルールは、どのマシンからの要求かを条件にできない。分けるにはアカウントの接続をマシンの数だけ増やす必要がある。承認制なら、1 組のルールで本人の作業も妨げない。
- **`main` の変更をすべて拒否する**: remilis では本人の push も止まる。
- **Claw Patrol の Mac アプリ**: Network Extension がマシン全体の UDP を引き受けるので、不調のときに Tailscale まで巻き込むおそれがある。forge01 の入口は Tailscale SSH だけなので避ける。渡した引数から `--` が消える問題もある。
- **エージェントごと `clawpatrol run` で包む**: LLM との通信まで harbor01 を通る。
- **権限を絞った PAT**: 漏れたときの被害は小さくなるが、期限の更新が要る。必要になったら、ルールと組み合わせる。
