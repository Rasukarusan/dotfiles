---
name: main-apply-all
description: '最新の派生元ブランチを取り込んで push し、上に積んだ後続の PR にも順に反映する。GitHub Actions のワークフローや terraform の apply ではない。「main-apply-all して」「main を取り込んで後続の PR にも反映して」で使う。'
---

最新の派生元ブランチを取り込んでくれ。
取り込みが完了したら、今のブランチをリモートにpushすること。コンフリクトが起きた場合は解消してからpushする。
後続のPRも反映していってください。
