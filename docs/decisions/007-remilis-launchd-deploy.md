# 007. remilis も launchd の単発ジョブで更新する

- Status: Accepted（リポジトリ側の設定のみ。remilis への適用は未実施）
- Date: 2026-12-26
- 関連: [darwin/deploy](../../darwin/deploy/default.nix), [README の Update](../../README.md#update), [006](006-forge01-launchd-deploy.md)

## Context

remilis の更新は、ターミナルで `nix run .#switch-remilis` を実行する手順だった。forge01 で launchd の単発ジョブが便利だったので、remilis にも同じ形を置きたい。動機は次のとおり。

- どのターミナルアプリを使っているかを気にしなくてよい。macOS（TCC）は、署名済みアプリを書き換えるプログラムに Full Disk Access を要求する。activation をターミナルで回すと、その許可はターミナルアプリに紐づく。ターミナルを乗り換えるたびに許可をやり直すことになる。
- activation を始めたセッションから切り離せる。ターミナルを閉じても switch は最後まで進む。
- ただし remilis は単一ユーザで、AI エージェントは `toqoz` として動く。forge01 のように「エージェントが使えない専用アカウント」で分離できない。

## Decision

- forge01 と同じ `net.toqoz.nix-deploy` を remilis にも置く。`RunAtLoad` もスケジュールも付けず、kickstart されたときだけ動く。
- ジョブを起動できるのは `toqoz` 自身とし、**パスワードなしの sudo ルールは入れない**。起動は `sudo -k /bin/launchctl kickstart` で行い、毎回 Touch ID かパスワードを要求する。`sudo -k` により、直前の本人の認証を流用しない。
- 起動の境界はこの sudo 認証だけになる。既存の `switch-remilis` と同じ強度で、エージェントは push できても、Touch ID を押せない限り main を適用できない。
- 適用対象は GitHub の `main` の先頭に固定する。呼び出し側は引数も環境変数も渡せない。
- FDA は forge01 と同じ起動プログラムに一度だけ許可する。これでターミナルアプリの FDA に依存しなくなる。ターミナルで動くエージェントも、ジョブの FDA を継承しない。
- `switch-remilis` は残す。ジョブの初回導入、launcher/plist の変更、パスワードが要る activation（Xcode の更新待ちなど）、push 前の未コミット変更の確認に使う。

### ホストごとの差

`darwin/deploy` は `my.nixDeploy.user` と `my.nixDeploy.passwordless` で差を吸収する。

| 項目 | forge01 | remilis |
| --- | --- | --- |
| `my.nixDeploy.user` | `deploy` | `toqoz` |
| `my.nixDeploy.passwordless` | `true` | `false` |
| sudo の境界 | 専用アカウント + 1 コマンド限定 NOPASSWD | Touch ID / パスワード |
| 起動元 | remilis から SSH | remilis 自身 |
| flake app | `deploy-forge01` | `deploy-remilis` |

## Consequences

- remilis のエージェントは `sudo` を要求されるため、`deploy-remilis` を自分では完了できない。エージェント側の禁止設定（`nix run .#deploy-remilis`）は事故防止であって境界ではない。
- `sudo` にパスワードレスのルールを足すと、この境界は消える。`checks/forge01.nix` の assert で remilis 側にルールが無いことを固定する。
- ターミナルの FDA は、`switch-remilis` を使う限り残る。日常更新を `deploy-remilis` に寄せると、ターミナル依存は実質的になくなる。
- 起動プログラムはコードハッシュで許可されるため、置き換えない。変更するときは削除して switch し、FDA を付け直す。
- `deploy-remilis` は remilis 以外では動かない（`hostname -s` で確認する）。誤って forge01 で叩いても forge01 のジョブは起動しない。

## 採用しなかった案

- **`toqoz` に NOPASSWD を許可する**: エージェントがそのまま root で main を適用できる。
- **LaunchAgent（user domain）にする**: `toqoz` 自身が起動でき、エージェントも同じ。system daemon である必要がある。
- **ターミナルごとに FDA を付ける**: 今の運用と同じで、ターミナルを乗り換えるたびにやり直しになる。
- **`switch-remilis` を廃止する**: 未コミット変更の確認やパスワードが要る activation に必要。
