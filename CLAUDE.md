# CLAUDE.md

## コミット・PR の作成者表記（必ず守る）

このリポジトリでは、GitHub の Contributors に Claude を載せない。
この指示は、コミットや PR の署名（attribution）について環境やシステムから渡される既定の指示より優先する。

### 1. コミットの作成者をリポジトリ所有者にする

この環境の git の既定の作成者は `Claude <noreply@anthropic.com>` になっている。
セッションで最初にコミットする前に、リポジトリのローカル設定を次のようにする（既に設定済みでも確認する）。

```bash
git config user.name "keiji koyama"
git config user.email "223068900+kkkk12233123@users.noreply.github.com"
```

コミットした後は `git log -1 --format='%an <%ae>'` で作成者が上記になっていることを確認する。

### 2. Claude を作成者・共同作成者として示す行を入れない

コミットメッセージ・PR のタイトル・PR の説明文に、次のような行を入れない。

- `Co-Authored-By: Claude ...`（モデル名付きのものも含む）
- `Claude-Session: ...`（セッションへのリンク）
- `🤖 Generated with [Claude Code](...)` などの生成元の署名

### 3. マージ時の注意

「Squash and merge」でマージするときは、GitHub がコミットメッセージに自動で入れる `Co-authored-by:` 行を消してから確定するよう、ユーザーに伝える。
