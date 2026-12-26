# 検証アーティファクト(verify モード)

Issue #24。実装した変更を、ブラウザで操作して期待結果ごとにスクリーンショットと観測事実を残すための手順書。

## 目的と位置づけ

- 検証用イメージ(Chromium + Playwright 入り)の MicroVM で、シナリオに沿ってアプリを操作し、期待結果ごとの記録(`report.md` / `report.json` とスクリーンショット)を成果物にする。
- opt-in。`kiro-microvm run --verify` を付けたときだけ使う。付けなければ従来の実装用イメージ・実行ロールで動く。
- 記録するのは「期待結果の文」「実際に観測した事実」「対応するスクリーンショット名」「実行できなかった場合の理由」。**合否は判定しない**。判断は人が成果物を見て行う。

対象外:

- 合否判定、通過率の集計
- 結果の返却範囲(どこまでをホストに返すか)の設計
- 画像のマスク(画像はマスクされない。テスト用データは機密を含まないものにする)
- シナリオ S3 への自動アップロード(`issue-with-scenario` スキルで対応済み、#28)

## 構成

### イメージとロール

| | 実装用 | 検証用 |
| --- | --- | --- |
| イメージ名 | `kiro-microvm` | `kiro-microvm-verify`(`KIRO_MICROVM_MODE=verify`) |
| 実行ロール | 既存の実行ロール | `VerifyExecutionRole`(stack output `VerifyExecutionRoleArn`) |
| ブラウザ | なし | Chromium(headless shell)+ Playwright(`PLAYWRIGHT_BROWSERS_PATH=/opt/playwright`) |
| GitHub PAT | `kiro-microvm/github-token`(読み書き) | `kiro-microvm/github-token-readonly`(Contents: read のみ) |

### 権限の違い

| 権限 | 実装用ロール | 検証用ロール |
| --- | --- | --- |
| `*/inputs/*` の `s3:GetObject` | 許可 | 許可 |
| `*/runs/*` の `s3:PutObject` | 許可 | 許可 |
| `scenarios/*` の `s3:GetObject` | **明示 Deny** | 許可 |
| ログ書き込み | 許可 | 許可 |
| `kiro-microvm/kiro-api-key` 読み取り | 許可 | 許可 |
| `kiro-microvm/github-token` 読み取り | 許可 | なし |
| `kiro-microvm/github-token-readonly` 読み取り | なし | 許可 |

シナリオは検証用のみ読める。実装用の Kiro がシナリオ(期待結果)を読んで、それに合わせた実装をしないようにするための分離。

### シナリオの S3 キー規約

result バケットの `scenarios/<scenarioId>/` に置く。例: `scenarios/verify-sample/scenario.md`。

Issue に紐づくシナリオは `scenarios/<owner>/<repo>/issue-<番号>.md` に置く(`issue-with-scenario` スキルが保存)。

### 読み取り専用 PAT

検証用イメージは clone だけを行い、GitHub への書き込み権限を持たない(画像のブランチへの push はローカル側の microvm-pr が行う)。fine-grained PAT で対象リポジトリ 1 つに限定し、Contents: read のみ付与して投入する。

```bash
AWS_PROFILE=<profile> aws secretsmanager put-secret-value \
  --secret-id kiro-microvm/github-token-readonly \
  --secret-string 'github_pat_...' --region ap-northeast-1
```

検証用イメージは `pnpm deploy` で実装用と一緒にビルドされる。検証用 zip だけを作り直すときは次を使う(`code/app-verify-<hash>.zip` が上がり、`packages/infra/artifact-hash-verify.txt` にハッシュが書かれる)。

```bash
IMAGE_VARIANT=verify AWS_PROFILE=<profile> ./scripts/package-image.sh
```

## 手順

### 1. シナリオを置く

#28 で自動化する予定。それまでは手動で置く。

```bash
RESULT_BUCKET=<result バケット名>
AWS_PROFILE=<profile> aws s3 cp docs/examples/verify-sample/scenario.md \
  s3://$RESULT_BUCKET/scenarios/verify-sample/scenario.md --region ap-northeast-1
```

結果バケット名は CloudFormation の stack output(`KiroMicrovmBase`)で確認する。

### 2. 検証用に起動する

```bash
kiro-microvm run --verify "<PROMPT>" \
  --repo-url https://github.com/<owner>/<repo>.git --base-branch <ブランチ>
```

- `--verify`: イメージ名を `kiro-microvm-verify`(config キー `MICROVM_VERIFY_IMAGE_NAME`、既定同値)に、実行ロールを stack output `VerifyExecutionRoleArn` にする。
- `--execution-role-arn <arn>`: 実行ロールを明示する。最優先。
- 優先順位: `--execution-role-arn` > `--verify` > 既定。

### 3. PROMPT の書き方

書くこと:

1. 対象(どのブランチのどのアプリを、どのコマンドで起動するか)
2. シナリオの場所(`s3://<result バケット>/scenarios/<scenarioId>/scenario.md` を `aws s3 cp` で取得する)
3. 期待結果の識別子(`E1`, `E2`, ...)ごとに操作して記録する指示
4. スクリーンショット名の規約: workdir 直下に `E<番号>.png`(期待結果ごとに複数なら `E2-1.png`, `E2-2.png`)。サブディレクトリには置かない(成果物の選別が非再帰のため)
5. `report.md` / `report.json` に期待結果ごとの記録を入れる指示。合否は書かない。実行できなかった期待結果は理由を書く
6. Playwright の使い方: `require('playwright')` で読み込め、`chromium.launch({ headless: true })` で起動する。`--no-sandbox` は不要。配信は `python3 -m http.server <port> --bind 127.0.0.1` を背景起動する(詳細は [verify-image-measurement.md](verify-image-measurement.md))

### 4. 結果の読み方

結果は `~/.local/share/kiro-microvm/results/<requestId>/`(`KIRO_MICROVM_RESULTS_DIR` で変更可)に集まる。

- `E1.png` などのスクリーンショット
- `report.md`: 期待結果ごとに、期待結果の文、観測した事実、スクリーンショット名、実行できなかった理由
- `report.json`: 同じ内容の機械可読版
- `status.json`: `ok`、`exitCode`、`skippedArtifacts` など

```bash
kiro-microvm show <requestId>
```

### 5. 上限

検証モードの画像成果物(`.png` / `.jpg` / `.jpeg` / `.webp`)にだけ適用する。実装モードの挙動は変わらない。値の根拠は [verify-image-measurement.md](verify-image-measurement.md) の「決定した上限」。

| 定数(`packages/image/hook_server.py`) | 値 |
| --- | --- |
| `MAX_SCREENSHOT_BYTES` | 5242880(5 MiB / 枚) |
| `MAX_SCREENSHOTS_PER_RUN` | 20(枚 / run) |

超過した画像は S3 に上げず、`status.json` の `skippedArtifacts` に記録される。スクリーンショットが見当たらないときは、まずここを確認する。`fullPage` で長いページを撮ると大きくなるので、必要な範囲に絞る。

## 実行例(サンプルアプリ)

対象は [examples/verify-sample/](examples/verify-sample/)(カウンタとあいさつフォーム)。シナリオは [examples/verify-sample/scenario.md](examples/verify-sample/scenario.md)(E1〜E4)。

### シナリオを置く

```bash
RESULT_BUCKET=<result バケット名>
AWS_PROFILE=<profile> aws s3 cp docs/examples/verify-sample/scenario.md \
  s3://$RESULT_BUCKET/scenarios/verify-sample/scenario.md --region ap-northeast-1
```

### PROMPT(`verify-prompt.md` として保存し、内容を渡す)

```text
検証を行う。実装や修正はしない。合否は判定しない。

対象: このリポジトリの docs/examples/verify-sample/(静的アプリ)。
起動: docs/examples/verify-sample で `python3 -m http.server 8000 --bind 127.0.0.1` を背景起動する。URL は http://127.0.0.1:8000/index.html。

シナリオ: `aws s3 cp s3://<result バケット名>/scenarios/verify-sample/scenario.md ./scenario.md` で取得し、その手順と期待結果(E1〜E4)に従う。

操作: Playwright(`require('playwright')`、`chromium.launch({ headless: true })`、viewport 1280x720)で、期待結果ごとに操作して観測する。
スクリーンショット: 期待結果ごとに workdir 直下へ `E1.png`, `E2.png`, `E3.png`, `E4.png` を保存する。fullPage は使わない。

記録: report.md と report.json に、期待結果ごとに次を書く。
- 期待結果の文
- 実際に観測した事実(画面のテキストなど)
- 対応するスクリーンショットのファイル名
- 実行できなかった場合はその理由
合否は書かない。
```

### 実行コマンド

```bash
kiro-microvm run --verify "$(cat verify-prompt.md)" \
  --repo-url https://github.com/<owner>/<repo>.git --base-branch <このサンプルを含むブランチ>
```

完了後、`~/.local/share/kiro-microvm/results/<requestId>/` に `E1.png`〜`E4.png` と `report.md` が入る。

## PR への添付

手順の正本は `.kiro/agents/microvm-pr.md`(PR 作成の節)。要約:

- 画像は専用ブランチ `verify-artifacts/<統合ブランチ名の / を - に置換>` の `<requestId>/` 配下にコミットして push する。統合ブランチと main には画像を入れない。
- PR 本文とコメントには、コミット SHA 固定の `https://github.com/<owner>/<repo>/blob/<sha>/<path>?raw=true` を埋め込む。
- 画像はマスクされないため、機密を含むものは添付しない。

## 受け入れ確認(実機)

### ① サンプル実行でスクリーンショットが落ちる

1. 上の「実行例」を実行する。
2. `ls ~/.local/share/kiro-microvm/results/<requestId>/` に `E1.png`〜`E4.png` と `report.md` がある。
3. `kiro-microvm show <requestId> --json` の `skippedArtifacts` に画像が入っていない(上限内)。
4. 画像を開き、日本語が豆腐になっていないこと、`report.md` の各期待結果にスクリーンショット名が対応していることを確認する。

### ② 実装用の認証情報でシナリオが読めない

**ポリシー比較(`simulate-principal-policy`)**: 実装用ロールと検証用ロールで、`scenarios/*` への `s3:GetObject` を比べる。

```bash
RESULT_BUCKET=<result バケット名>
for ROLE_ARN in <実装用ロール ARN> <VerifyExecutionRoleArn の値>; do
  echo "$ROLE_ARN"
  AWS_PROFILE=<profile> aws iam simulate-principal-policy \
    --policy-source-arn "$ROLE_ARN" \
    --action-names s3:GetObject \
    --resource-arns "arn:aws:s3:::$RESULT_BUCKET/scenarios/verify-sample/scenario.md" \
    --query 'EvaluationResults[].{action:EvalActionName,decision:EvalDecision}'
done
```

期待: 実装用は `explicitDeny`、検証用は `allowed`。

**実機(実装用イメージ)**: 実装用イメージの MicroVM で、シナリオ取得が AccessDenied になることを確かめる。`--verify` を付けずに次の PROMPT を実行する。

```bash
kiro-microvm run "次を実行し、標準出力と終了コードをそのまま report に書く(修正はしない): aws s3 cp s3://<result バケット名>/scenarios/verify-sample/scenario.md /tmp/s.md"
```

期待: 出力に `AccessDenied`(`explicit deny`)が出て、終了コードが 0 でない。同じコマンドを `--verify` で実行すると取得できる。
## 受け入れ確認の結果(2026-12-26、AWS_PROFILE=work、ap-northeast-1)
対象: 統合ブランチ `feature/verify-artifacts`(head `6a39657`)。
### ① サンプル実行
- 実行: `kiro-microvm run --verify --json --repo-url https://github.com/SatoshiMoriyama/kiro-workflow-microvm-devtool.git --base-branch feature/verify-artifacts`(PROMPT は「実行例」のとおり、シナリオは `scenarios/verify-sample/scenario.md`)
- requestId: `req-20261226-060842-27109`、`ok=true`、`exitCode=0`、`verify=true`、`creditsUsed=0.6228`
- 進捗ログ: `image=kiro-microvm-verify role=...VerifyExecutionRole54EA8EA3-y2HckgVoc8LZ`
- `promptSha256` は PROMPT の SHA-256(`3259fbf7...ced11`)と一致
- `artifacts`: `E1.png` `E2.png` `E3.png` `E4.png` `report.json` `report.md` `scenario.md`、`skippedArtifacts` と `failedUploads` は空
- 画像: 1280x720。日本語は豆腐にならず表示された(E3.png で確認)
- `report.md`: E1〜E4 それぞれに期待結果の文、観測した事実、スクリーンショット名、実行できなかった理由(なし)が記録されている。合否は書かれていない
### ② 実装用認証情報でシナリオが読めない
- `aws iam simulate-principal-policy`(`s3:GetObject`、`scenarios/verify-sample/scenario.md`)
  - 実装用ロール `KiroMicrovmBase-ExecutionRole605A040B-s2B7B8IkGT1o`: `explicitDeny`
  - 検証用ロール `KiroMicrovmBase-VerifyExecutionRole54EA8EA3-y2HckgVoc8LZ`: `allowed`
- 実装用イメージ(`kiro-microvm`、`--verify` なし)の MicroVM で `aws s3 cp s3://<result バケット>/scenarios/verify-sample/scenario.md /tmp/s.md`(requestId `req-20261226-061050-28065`)
  - 出力: `fatal error: An error occurred (403) when calling the HeadObject operation: Forbidden`、aws の終了コード 1
  - `cp` は先に HeadObject を送るため、文言は `AccessDenied` ではなく HEAD の 403 になる。取得できていない
