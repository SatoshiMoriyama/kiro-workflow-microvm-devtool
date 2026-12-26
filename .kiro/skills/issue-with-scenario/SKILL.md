---
name: issue-with-scenario
description: 要望から、受け入れ条件を書いた GitHub Issue と、同じ番号の検証シナリオ(S3 保存)を一貫して作るスキル。「Issue を作って」「要望を Issue 化してシナリオも保存」「Issue とシナリオを一緒に作って」と言われたときに使う。
---

# issue-with-scenario

要望を話すと、受け入れ条件の GitHub Issue と、同じ番号の検証シナリオ(result バケットの `scenarios/<owner>/<repo>/issue-<番号>.md`)が作られる。

## 守る規則

- Issue 本文と PR 説明にシナリオの具体値(入力値・期待値・URL・画面文言など)を書かない。Issue には受け入れ条件を抽象的な表現で書く。
- シナリオにシークレットや個人情報を含めない。画像はマスクされないため(`docs/verify-artifacts.md` の注意と同じ理由)、テスト用データは機密を含まないものにする。
- 実装用の認証情報ではシナリオを読めない(`scenarios/*` は明示 Deny)。実装側のエージェントにシナリオの内容を渡さない・貼らない。
- 保存後に S3 の内容をリポジトリへコピーしない。

## シナリオ形式

見出し、前提、手順と期待結果の表、取得すべき証跡。表の列は `docs/examples/verify-sample/scenario.md` と同じ(ID・手順・期待結果)。期待結果は具体値で書く。サンプルは [scenario-sample.md](scenario-sample.md)。

## 手順

順序どおりに進める。

### 1. 入力を聞く

- `AWS_PROFILE`: 必須。既定値を置かない。未指定なら先へ進まない。
- 対象リポジトリ(`<owner>/<repo>`): `gh repo view --json nameWithOwner -q .nameWithOwner` の結果を提示し、これでよいか確認する。
- 要望。

### 2. 受け入れ条件を整理して合意を取る

要望から受け入れ条件を整理する。大枠で、抽象的な表現にする(具体値を入れない)。人に見せ、合意を取る。

### 3. シナリオ下書きの前に質問する

次を人に聞く。

- 過去に起きた不具合
- 気になる端のケース(空入力・境界値・権限・失敗系など)

回答をシナリオの手順と期待結果に反映する。

### 4. シナリオ下書きを作る

同じ対話内で作る。置き場所はリポジトリ外の `/tmp/issue-scenario-<任意>.md`。リポジトリ配下に置かない。`git add` しない。

### 5. 1 回目の確認

人が受け入れ条件とシナリオ下書きを確認する。修正があれば直して再確認する。

### 6. Issue を作る

本文を一時ファイルに書き、`--body-file` で渡す。番号がここで確定する。

```bash
gh issue create --repo <owner>/<repo> --title "<タイトル>" --body-file /tmp/issue-body-<任意>.md
```

### 7. シナリオを S3 に保存する

result バケット名を stack output `ResultBucketName` から取得する。スタック名は `KiroMicrovmBase`(`docs/verify-artifacts.md`、README の `STACK_NAME`)。

```bash
RESULT_BUCKET=$(AWS_PROFILE=<profile> aws cloudformation describe-stacks \
  --stack-name KiroMicrovmBase --region ap-northeast-1 \
  --query "Stacks[0].Outputs[?OutputKey=='ResultBucketName'].OutputValue" --output text)
AWS_PROFILE=<profile> aws s3 cp /tmp/issue-scenario-<任意>.md \
  s3://$RESULT_BUCKET/scenarios/<owner>/<repo>/issue-<番号>.md --region ap-northeast-1
```

失敗時は Issue を削除しない。原因と、同じ番号での再実行コマンドを人に示して止まる。

### 8. 2 回目の確認

人が Issue と S3 のシナリオの両方を確認する。確認コマンドを示す。

```bash
gh issue view <番号> --repo <owner>/<repo>
AWS_PROFILE=<profile> aws s3 cp s3://$RESULT_BUCKET/scenarios/<owner>/<repo>/issue-<番号>.md - --region ap-northeast-1
```

### 9. 一時ファイルを削除する

確認後に、下書き(`/tmp/issue-scenario-<任意>.md`)と Issue 本文の一時ファイルを削除する。

## 検証結果の返却範囲(方針)

実装側へ返すのは、通過率と、落ちた項目の ID・観測事実の概要まで。期待結果の具体値は返さない。実装側が値に合わせて直すと、検証の独立性が崩れるため。この返却処理自体は本スキルの範囲外。

## 範囲外

- バケット・IAM(`packages/infra`): #30 で実装済み。変更しない。
- IaC テストと PutObject 側の穴: #29。
