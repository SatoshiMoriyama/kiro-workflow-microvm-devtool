# 再発防止チェック: verify-artifacts

対象: 統合ブランチ `feature/verify-artifacts`(base `main`)。判定基準は `.kiro/skills/microvm-pipeline/SKILL.md` の「Recurrence-prevention check step」。

## 入力

- レビュー指摘 4 件(すべて non-blocking。ユーザー判断は「今回は直さず PR 本文に残す」)。詳細は `.agents/tasks/verify-artifacts/review.md`。
- 失敗・再試行: 認証切れによるワークフロー `wf_d82be2c70aa7bf02` の acceptance 失敗 1 件。`.agents/tasks/verify-artifacts/` の記録に、MicroVM run の `ok=false`・push 失敗は無い(記述は split.md の仕様文のみ)。
- 受け入れ確認(サンプル検証、シナリオ読み取り不可、実測)は期待どおり。

## 判定表

| # | 指摘・失敗 | チェック化 | 理由 | 追加 |
| --- | --- | --- | --- | --- |
| 1 | README の手動更新手順に `IMAGE_VARIANT=verify` が無い | 不可 | 文書の網羅性は機械判定できない。README の文字列 grep は誤検知・脆さが大きい | しない |
| 2 | 検証用イメージ memory 2048 が未実測 | 不可(解消済み) | 受け入れ確認で 2048 MiB で Chromium 4 ステップが完走。一度きりの実測確認で、継続チェックにならない | しない |
| 3 | `hook_server.py` で上限適用が秘密検査より先 | 条件付き可 | 適用順を決めれば `test_hook_server.py` で固定できる。現状は仕様未規定で、順序の決定が先 | しない(順序決定後に検討) |
| 4 | `base-stack.ts` の `*/runs/*` PutObject が `scenarios/` 配下にも一致 | 条件付き可 | CDK の assertions で IAM を検査できる。ただし infra にテスト基盤が無く、Deny を足すか規約にするかの設計判断が先 | しない(Issue 候補) |
| 5 | 認証切れによる acceptance 失敗(`wf_d82be2c70aa7bf02`) | 不可 | 外部要因(セッション期限)。リポジトリのコードで検出・防止できない | しない |

## steering 棚卸し

`.kiro/steering/` と `packages/image/steering/` が対象。

| # | 出所 | 制約 | 機械強制 | 手段 / 理由 |
| --- | --- | --- | --- | --- |
| 1 | `.kiro/steering/develop-with-microvm-pipeline.md` | 開発は microvm-pipeline で行う | 不可 | 実行経路の選択はプロセスの規律。差分から判定できない |
| 2 | 同上 | 再発防止チェック工程を省略しない | 条件付き可 | PR 本文に記録の節があるかを PR 作成前スクリプトで検査できる。pr 工程の変更が要る |
| 3 | 同上 | 軽微な変更はオーケストレーターが直接行ってよい | 不可 | 「軽微」は判断 |
| 4 | 同上 | 進められないとき独自ワークフローへ黙って切り替えない | 不可 | 行動規範 |
| 5 | `packages/image/steering/00-global.md` | 作業は指示の範囲、最小差分 | 不可 | 範囲を機械が判定できない |
| 6 | 同上 | 指示に無い既存ファイルを変更・削除しない | 条件付き可 | タスクごとの変更許可リストがあれば差分検査できる。受け渡し機構が無い |
| 7 | 同上 | 生成物に秘密情報を書かない | 可(実装済み) | `scripts/check_secrets.py` |
| 8 | 同上 | 指示されたブランチ・手順にだけ従う | 条件付き可 | push 先が `kiro/<requestId>` かの検査は可能。hook_server の変更が要る |

新規候補(1 件): 指摘 4 に紐づく「実装用ロールが `scenarios/*` を読めない」不変条件の IAM テスト。理由: 今回の新機能の中核(検証シナリオの分離)で、基準が確定仕様(GetObject Deny)として明確。steering 制約ではなく仕様の不変条件のため、棚卸し表の外から選んだ。

## 導入提案(要承認、未導入)

| ツール | 対象 | コマンド | 期待効果 |
| --- | --- | --- | --- |
| ruff | `packages/image`、`packages/runs-cli`、`scripts` | `ruff check .` | Python の未使用 import・構文系の指摘を commit 前に検出 |
| tsc | `packages/infra` | `pnpm -C packages/infra exec tsc --noEmit` | CDK の型エラーを検出 |
| CDK assertions(vitest 等) | `packages/infra` | `pnpm -C packages/infra test` | 新規候補の IAM 不変条件テストの実行基盤 |

## ユーザー回答と結果

- 新規候補は (b) Issue 化: https://github.com/SatoshiMoriyama/kiro-workflow-microvm-devtool/issues/29
- MicroVM での追加実装は行わない。導入提案(ruff、infra テスト基盤)は今回見送り。
- 指摘 1〜4 は PR 本文に残す(今回は直さない)。

## 推奨

| 追加案 | 推奨 | 理由 |
| --- | --- | --- |
| 新規候補: 実装用ロールの `scenarios/*` GetObject Deny を検査する CDK assertions テスト | (b) Issue | テスト基盤の導入と、PutObject を Deny するかの設計判断を含む |
| #3 上限適用と秘密検査の順序を固定するテスト | 追加しない | 順序が未決 |
