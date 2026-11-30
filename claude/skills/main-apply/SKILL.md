---
name: main-apply
description: '最新の派生元ブランチを取り込んで push する (後続の PR には反映しない)。GitHub Actions のワークフローや terraform の apply ではない。「main-apply して」「main を取り込んで push して」で使う。'
---

最新の派生元ブランチを取り込んでくれ。
取り込みが完了したら、今のブランチをリモートにpushすること。コンフリクトが起きた場合は解消してからpushする。
