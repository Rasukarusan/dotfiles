---
name: fix-ci
description: 'CI落ちてるよ'
disable-model-invocation: true
---

CI落ちてるよ

失敗の原因がこの PR の変更ではなく、下に積んだ前の PR の変更にあるときは、この PR で直さない。前の PR のブランチで直して push し、`main-apply-all` の手順で後続の PR (この PR を含む) に反映する。
