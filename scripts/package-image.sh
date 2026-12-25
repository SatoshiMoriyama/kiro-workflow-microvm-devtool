#!/usr/bin/env bash
# packages/image を zip 化し、内容ハッシュ付きキーで artifact バケットへアップロードする。
# ハッシュを packages/infra/artifact-hash.txt に書き出し、ImageStack がそれを読んで
# codeArtifact.uri に反映する。zip が変われば キー(=URI)が変わり、CFN が差分を
# 検知して再ビルドする(CLI の update-microvm-image は使わない)。
#
# IMAGE_VARIANT で対象を切り替える:
#   未指定  : 実装用(packages/image をそのまま zip 化。キー code/app-<hash>.zip、artifact-hash.txt)
#   verify  : 検証用(packages/image をステージングへコピーし、Dockerfile を
#             packages/image/Dockerfile + packages/image-verify/Dockerfile.append の連結に置換して zip 化。
#             キー code/app-verify-<hash>.zip、artifact-hash-verify.txt)
#
# 使い方:
#   AWS_PROFILE=<your-profile> ./scripts/package-image.sh
#   IMAGE_VARIANT=verify AWS_PROFILE=<your-profile> ./scripts/package-image.sh
#
# ローカル確認用: PACKAGE_IMAGE_DRY_RUN=1 を付けると AWS 資格情報なしで、
# ハッシュ算出・ステージング・zip 化までを行い(アップロードとハッシュファイル書き込みはしない)、
# キーと zip の内容一覧を表示して終了する。
set -euo pipefail

REGION="${AWS_REGION:-ap-northeast-1}"
DRY_RUN="${PACKAGE_IMAGE_DRY_RUN:-}"
if [ -z "$DRY_RUN" ] && [ -z "${AWS_PROFILE:-}" ]; then
  echo "AWS_PROFILE is not set. Usage: AWS_PROFILE=<your-profile> ./scripts/package-image.sh" >&2
  exit 1
fi
PROFILE="${AWS_PROFILE:-}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE_DIR="$ROOT/packages/image"

VARIANT="${IMAGE_VARIANT:-}"
case "$VARIANT" in
  "")
    KEY_PREFIX="app"
    HASH_FILE="$ROOT/packages/infra/artifact-hash.txt"
    ;;
  verify)
    KEY_PREFIX="app-verify"
    HASH_FILE="$ROOT/packages/infra/artifact-hash-verify.txt"
    ;;
  *)
    echo "[package-image] 不正な IMAGE_VARIANT: '$VARIANT'(未指定 または verify)" >&2
    exit 1
    ;;
esac

aws() { command aws --profile "$PROFILE" --region "$REGION" "$@"; }

# sha256 は macOS の shasum を優先し、無ければ sha256sum を使う(出力は同一)。
sha256() { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; }

TMP_ZIP="$(mktemp -t app-image-XXXXXX).zip"
STAGE_DIR=""
trap 'rm -f "$TMP_ZIP"; [ -z "$STAGE_DIR" ] || rm -rf "$STAGE_DIR"' EXIT

SRC_DIR="$IMAGE_DIR"
if [ "$VARIANT" = "verify" ]; then
  STAGE_DIR="$(mktemp -d -t app-image-stage-XXXXXX)"
  cp -R "$IMAGE_DIR/." "$STAGE_DIR/"
  cat "$IMAGE_DIR/Dockerfile" "$ROOT/packages/image-verify/Dockerfile.append" > "$STAGE_DIR/Dockerfile"
  SRC_DIR="$STAGE_DIR"
  echo "[package-image] verify: Dockerfile = image/Dockerfile + image-verify/Dockerfile.append"
fi

echo "[package-image] zip 化: $SRC_DIR"
# 決定的な zip にするため、ファイルを名前順で固定し timestamp を揃える。
rm -f "$TMP_ZIP"
( cd "$SRC_DIR" && find . -type f ! -name '*.DS_Store' | LC_ALL=C sort \
    | zip -q -X "$TMP_ZIP" -@ )

# 内容ハッシュ(入力ファイル群から算出。zip メタデータのブレを避ける)
HASH="$(cd "$SRC_DIR" && find . -type f ! -name '*.DS_Store' | LC_ALL=C sort \
    | xargs cat | sha256 | cut -c1-16)"
KEY="code/${KEY_PREFIX}-${HASH}.zip"

echo "[package-image] hash = $HASH"
if [ -n "$DRY_RUN" ]; then
  echo "[package-image] DRY RUN: key = $KEY, hash file = $HASH_FILE(書き込まない)"
  unzip -l "$TMP_ZIP"
  exit 0
fi

ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
ARTIFACT_BUCKET="${ARTIFACT_BUCKET:-kiro-microvm-artifact-${ACCOUNT}-${REGION}}"
echo "[package-image] artifact bucket = $ARTIFACT_BUCKET"
echo "[package-image] アップロード: s3://$ARTIFACT_BUCKET/$KEY"
aws s3 cp "$TMP_ZIP" "s3://$ARTIFACT_BUCKET/$KEY"

echo "$HASH" > "$HASH_FILE"
echo "[package-image] ハッシュを記録: $HASH_FILE"
echo "[package-image] 完了。次に: cdk deploy KiroMicrovmImage"
