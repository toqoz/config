# 008. git と gh のアカウントをリポジトリの remote で選ぶ

- Status: Accepted（リポジトリ側の設定のみ。remilis、forge01、ras01 への適用は未実施）
- Date: 2026-12-29
- 関連: [home/git-identities](../../home/git-identities/default.nix), [scripts/install-git-identity.sh](../../scripts/install-git-identity.sh)

## Context

organization ごとに、commit の名前とメールアドレス、gh のアカウントを使い分ける。これまでは `~/src/github.com/<organization>` に `.envrc` を置き、direnv で環境変数を切り替えていた。

- direnv はシェルの機能なので、シェルを通らないプログラムには効かない。コーディングエージェントやエディタごとに、direnv を読み込ませる工夫が要る。
- リポジトリが自分の `.envrc` を持つと、上の階層の `.envrc` は読まれない。
- `git -C` で別のリポジトリを操作すると、今いる場所のアカウントが使われる。これを避けるため、git を包んで `direnv exec` していた。

organization の名前は公開しない。sops で復号した値は、適用のときに各マシンにだけある。

## Decision

- **git**: 設定ファイルの `includeIf "hasconfig:remote.*.url:…"` で、remote の organization から選ぶ。remote がまだないリポジトリだけ、`gitdir/i` で `~/src/github.com/<organization>` の場所から選ぶ。git 自身の機能なので、どの git から使っても効く。
- **gh**: 同じ役割の機能がないので、`gh` コマンドそのものを Nix で包んだものに置き換える。コマンドで指定されたリポジトリ、remote、ディレクトリの順に organization を調べ、そのアカウントの `GH_CONFIG_DIR` で本物の gh を動かす。
- **git の認証**: gh を credential helper として使い、`useHttpPath` でリポジトリのパスを渡す。操作するリポジトリのアカウントが使われる。
- includeIf の条件には organization の名前が要るので、Nix ではなく適用時のスクリプトが、復号した値から書き出す。GitHub は大文字と小文字を区別しないが git のパターンは区別するので、`[Aa][Bb]` の形にする。
- direnv は、開発環境を読み込むためだけに残す。

## Consequences

- シェルの設定や環境変数に頼らないので、エージェントやエディタの側で用意するものはない。
- 登録した organization の remote が 1 つのリポジトリに 2 つあると、git は番号の大きいほうを使い、gh は `origin` を使う。違うときは、リポジトリの `user.name` と `user.email` で決める。
- どれにも当たらないリポジトリでは、commit は「Author identity unknown」で失敗し、gh はログインしていない状態で動く。`GITHUB_IDENTITY=<organization>` で gh と git の認証のアカウントを指定できる。
- `git -C` で動かした hook は、そのリポジトリの direnv の環境を引き継がなくなる。
- リポジトリの `.envrc` で `source_up` を使って上の階層の `.envrc` を読んでいた場合は、読む相手がなくなる。

## 採用しなかった案

- **ディレクトリだけで選ぶ**: 決まった場所に clone していないリポジトリや worktree で外れる。
- **git も包んで選ぶ**: 包んだ git を通らないプログラム（エディタの組み込みなど）に効かない。
