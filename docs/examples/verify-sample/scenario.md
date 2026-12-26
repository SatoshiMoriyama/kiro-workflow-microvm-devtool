# シナリオ: verify-sample

対象: `docs/examples/verify-sample/`(`python3 -m http.server 8000 --bind 127.0.0.1` で配信、URL は `http://127.0.0.1:8000/index.html`)。

S3 に置く場合のキー: `scenarios/verify-sample/scenario.md`(result バケット)。このシナリオは機密を含まない。

## 手順と期待結果

| ID | 手順 | 期待結果 |
| --- | --- | --- |
| E1 | `index.html` を開く | 見出し「検証サンプル」が表示され、カウントが `0` である |
| E2 | 「+1」ボタンを 3 回押す | カウントが `3` になる |
| E3 | 名前欄に `世界` と入力して「送信」を押す | `こんにちは、世界さん` が表示される |
| E4 | 名前欄を空にして「送信」を押す | `名前を入力してください` が表示される |

## スクリーンショット

期待結果ごとに `E<番号>.png`(例: `E1.png`)を workdir 直下に保存する。
