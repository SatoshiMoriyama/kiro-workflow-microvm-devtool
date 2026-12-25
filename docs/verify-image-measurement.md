# 検証用イメージ(Chromium + Playwright)実測記録

Issue #24。検証用イメージに Chromium と Playwright を入れる手順を、MicroVM 内(AL2023 aarch64、root)で実行して確かめた結果。

## 実測環境

- 日時: 2026-12-25 20:31〜20:40 UTC
- OS: Amazon Linux 2023、aarch64、root
- Node: v22.23.4(AL2023 の `nodejs22`)、npm 10.9.9
- パッケージマネージャ: microdnf(`dnf` コマンドの実体。`list`/`search` は無く `repoquery` を使う)
- 実測開始時点で `find`/`xargs`/`zip` が無かった(`findutils` と `zip` を別途導入)。これは Playwright 用の導入量には含めない。
- Playwright: 1.66.1(固定)。取得されたブラウザは Chrome Headless Shell 161.0.8219.4(chromium-headless-shell v1260)。

## 導入手順(Dockerfile.append と同じ)

```sh
dnf install -y nss nspr atk at-spi2-atk cups-libs libdrm libxkbcommon \
  libXcomposite libXdamage libXfixes libXrandr mesa-libgbm alsa-lib \
  pango cairo libX11 libxcb fontconfig \
  google-noto-sans-cjk-jp-fonts dejavu-sans-fonts
npm install -g playwright@1.66.1
PLAYWRIGHT_BROWSERS_PATH=/opt/playwright npx playwright install --only-shell chromium
```

`--with-deps` は apt 前提で AL2023 では使えないため使っていない。

## 導入サイズと時間

| 項目 | 値 |
| --- | --- |
| dnf 追加パッケージ(依存込み 70 個)の展開後サイズ合計 | 約 373 MB(うち Noto Sans CJK JP フォント 111 MB) |
| `npm install -g playwright`(導入先 `/usr/lib/nodejs22/lib/node_modules/playwright`) | 19 MB(node_modules 全体は pnpm 等を含み 61 MB) |
| `/opt/playwright`(`install chromium`。フル Chromium + headless shell + ffmpeg) | 709 MB(chromium 417 MB / headless shell 288 MB / ffmpeg 3.9 MB) |
| `/opt/playwright`(`install --only-shell chromium`。採用) | 292 MB |
| dnf 導入時間(メタデータはキャッシュ済み、ネットワーク込み) | 約 7 秒 + フォント約 3 秒 |
| `npm install -g playwright` | 約 2 秒 |
| `playwright install chromium`(フル) | 約 18 秒 |
| `playwright install --only-shell chromium` | 約 8 秒 |

追加の合計は、dnf 約 373 MB + npm 19 MB + ブラウザ 292 MB で約 684 MB。

headless 実行では headless shell が使われるため、採用は `--only-shell` とした(417 MB 削減)。フル Chromium を使う `channel: 'chromium'` も動作は確認した(下記)が、イメージには入れない。

## 動作確認

`python3 -m http.server 8765 --bind 127.0.0.1` で静的ページ 3 種を配り、Playwright(headless)で開いて操作し、スクリーンショットを撮った(`data:` URL は不使用)。

- トップ: 日本語見出し、入力欄、ボタン。入力して押下すると `こんにちは、世界` が出ることを確認。
- 長い表: 300 行の表(fullPage で縦に長い)。
- カラフル: 2000 個の色付き div。
- 日本語は Noto Sans CJK JP で正しく描画された(豆腐にならない)。

| 確認 | 結果 |
| --- | --- |
| root で `args` なし起動 | 成功 |
| root で `--no-sandbox` 付き起動 | 成功(結果は同じ) |
| `HOME` を別ディレクトリに差し替え(`PLAYWRIGHT_BROWSERS_PATH` 固定) | 成功。差し替え先 HOME に何も書かれなかった |
| `channel: 'chromium'`(フル Chromium) | 成功 |
| 別 cwd から `NODE_PATH` 経由で `require('playwright')` | 成功 |
| `chrome-headless-shell` / `chrome` の `ldd` | 不足ライブラリ 0 |

時間(headless shell、ビューポート 1280x720):

- `chromium.launch` の所要: 約 65〜130 ms
- 起動後、ページ 3 種を開いて計 6 枚撮影(入力操作 1 回を含む): 約 0.95 秒
- スクリプト全体(Node 起動と終了を含む): 約 1.7 秒(初回)
- フル Chromium は起動 約 200 ms、同処理 約 1.1 秒

### スクリーンショットのサイズ(PNG)

| ページ | 1280x720 | fullPage |
| --- | --- | --- |
| トップ | 12,010 B | 12,010 B |
| 長い表(300 行) | 89,552 B | 1,296,277 B |
| カラフル(2000 div) | 12,496 B | 35,278 B |

最大は長い表の fullPage で約 1.3 MB。

## 動かなかった点と回避策

- `playwright install --with-deps`: apt 前提で AL2023 では使えない。dnf で依存を別に入れる。
- `dnf list` / `dnf search`: microdnf に無い。`dnf repoquery '<パターン>'` で探す。
- 日本語フォント: 名前が `ipa-*` 等ではなく `google-noto-sans-cjk-jp-fonts` で提供されている。
- root での `--no-sandbox` は、明示しなくても動いた(Playwright の `chromiumSandbox` は既定 false で、自動で `--no-sandbox` が付く)。
- 動かず止めたものは無い。

## Playwright スクリプトの確定した使い方

- イメージ ENV: `PLAYWRIGHT_BROWSERS_PATH=/opt/playwright`、`NODE_PATH=/usr/lib/nodejs22/lib/node_modules`。
- `require('playwright')` で読み込める(cwd 不問、`npm install` 不要)。
- 起動: `chromium.launch({ headless: true })`。`--no-sandbox` は明示不要(root でも動く)。
- スクリーンショットは workdir 直下に保存する(`select_artifacts` が非再帰のため)。
- 配信は `python3 -m http.server <port> --bind 127.0.0.1` を背景起動して使う。

```js
const { chromium } = require('playwright');
(async () => {
  const browser = await chromium.launch({ headless: true });
  const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
  await page.goto('http://127.0.0.1:8765/index.html');
  await page.fill('#name', '世界');
  await page.click('#b');
  console.log(await page.textContent('#o'));
  await page.screenshot({ path: 'expected-1.png', fullPage: false });
  await browser.close();
})();
```

## 決定した上限

- `MAX_SCREENSHOT_BYTES` = 5242880(5 MiB)
- `MAX_SCREENSHOTS_PER_RUN` = 20

根拠: 実測の最大は約 1.3 MB(300 行の表の fullPage)。それの約 4 倍を 1 枚の上限とした。枚数は期待結果ごとに 1〜2 枚を想定した余裕として 20 枚とし、1 回あたりの合計は最大 100 MiB に収まる。

## 未確認

この MicroVM 内の実測では確定できないもの。

- 実イメージのビルド時間と、イメージサイズの増加による影響(MicroVM イメージのビルドは AWS 側)。
- スナップショット後の起動(run-microvm)時間への影響。
- スナップショット復元後の Chromium 起動(`/dev/shm` サイズ、ユーザー名前空間の制約など)。この実測は通常の MicroVM プロセスでの結果。
- ビルド時の dnf の版は取得時点の最新で、再現時に変わりうる(ライブラリの版は固定していない)。
## 受け入れ確認での実測(デプロイ後、2026-12-26)
上の「未確認」のうち、デプロイ後に確かめられたもの。
- メモリ: 検証用イメージ `kiro-microvm-verify` の `minimumMemoryInMiB` は 2048。サンプル検証(Chromium で E1〜E4 の操作とスクリーンショット 4 枚、`req-20261226-060842-27109`)は `ok=true` で完了し、メモリ不足の兆候はなかった。2048 で足りる(このサンプル規模)
- イメージのビルド時間: CloudFormation の `KiroMicrovmVerifyImage` が `CREATE_IN_PROGRESS` 20:46:41Z から `CREATE_COMPLETE` 20:50:26Z まで約 3 分 45 秒
- 起動時間: `requestId` 採番(06:08:42 JST)から hook 開始(`startedAt` 06:08:46 JST)まで約 4 秒。実装用イメージ(`req-20261226-061050-28065`、`startedAt` 06:10:54 JST 付近)との差は分離して測れていない
- run 全体: 検証用の run は `startedAt` から `finishedAt` まで 109 秒(Kiro の作業を含む)、CLI の所要は 116 秒
- イメージサイズ: `get-microvm-image` はサイズを返さず(state `CREATED`、version `1.0`)、取得できなかった。参考値として入力 zip は検証用 40.6 KiB、実装用 39.6 KiB(Chromium は zip ではなくビルド時に導入される)
- スナップショット復元後の Chromium 起動: 実際の run で起動・撮影できた(`--no-sandbox` なし、`headless: true`)
- 消費クレジット: 検証用 run 0.6228、実装用イメージでの AccessDenied 確認 run 0.0770
