# 010. Xcode は nix-darwin で管理せず手動でインストールする

- Status: Accepted
- Date: 2027-01-02
- 関連: README の Set up 手順 4

## Context

iOS アプリをビルドするには Command Line Tools だけでは足りず、フル Xcode が要る。当初は nix-darwin の `homebrew.masApps` で App Store 経由のインストールを宣言していた（commit 55289ef）。

しかし実際には、宣言的な管理のメリットがほとんど得られなかった。

- mas は App Store のサインインセッションを使うので、Apple ID ログインは手動インストールと同じく必須。自動化で省けるのは App Store アプリを開く一手間だけだった。
- Xcode のライセンス同意（`sudo xcodebuild -license accept`）と iOS プラットフォームのダウンロードは Apple が対話を要求し、どのみち手動。
- 初回の activation は Xcode インストール後のライセンスプロンプトで止まり、後続の brew コマンドが全滅して、部分適用の中途半端な状態で転けた。復旧にはライセンスを手動で受けてから switch をやり直す必要があった。

## Decision

Xcode はこのリポジトリで管理しない。Set up の前提条件として、App Store から手動でインストールし、ライセンス同意と iOS プラットフォームのダウンロードまで済ませる。フル Xcode には Command Line Tools が含まれるので、`xcode-select --install` の手順も不要になる。

あわせて `mas` の brew 宣言も外した（他に masApps の管理対象がないため）。

## Consequences

- activation が Xcode 起因で止まることはなくなり、セットアップが「Xcode → Homebrew → Nix → clone → switch」と一直線になった。
- Xcode のアップデートは App Store から手動で行う。activation 中にパスワードを要求されることはなくなった。
- 既存マシンに入っている Xcode は App Store からインストールされたものなので、そのまま残り、影響はない。次回 switch で `mas` CLI だけが Homebrew cleanup でアンインストールされる。
- Xcode が未インストール・ライセンス未同意のマシンでは、iOS 向けのビルドが失敗する。検知はビルド時のエラーに委ねる。

## 採用しなかった案

- **activation スクリプトに `xcodebuild -license check` のガードを入れる**: 初回 1 回きりの手順のために nix 側に分岐と失敗パスを持ち込む複雑さに見合わない。
- **CLT は `xcode-select --install`、Xcode は別途手動**: 当初は 2 つの手順を並べるよりフル Xcode 1 本に絞るほうがシンプルと考えて却下した。しかし Homebrew のインストーラはフル Xcode があっても CLT の git がなければ CLT を追加インストールし、その際に `xcode-select` の指し先を CLT に書き換えることが分かった。指し先の切り替えを 1 回にするため、2027-01-02 に「CLT → Homebrew → Xcode」の順へ並べ替えた（Xcode を手動管理にする決定自体は変わらない）。
