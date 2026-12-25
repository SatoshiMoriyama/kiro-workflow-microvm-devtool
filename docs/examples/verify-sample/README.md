# verify-sample

検証モード(`kiro-microvm run --verify`)の実行例に使う、依存ライブラリなしの静的サンプルアプリ。

- `index.html`: カウンタ(ボタンで +1)と、名前を入力してあいさつを表示するフォーム
- `app.js`: 上記の動作
- `scenario.md`: 手順と期待結果(E1〜E4)

## 起動

```bash
cd docs/examples/verify-sample
python3 -m http.server 8000
```

ブラウザで <http://127.0.0.1:8000/index.html> を開く。

## 動作確認(手元)

```bash
curl -s http://127.0.0.1:8000/index.html | grep -c 'id="increment"'   # 1
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8000/app.js  # 200
```

シナリオは [scenario.md](scenario.md)、使い方の全体は [../../verify-artifacts.md](../../verify-artifacts.md) を参照。
