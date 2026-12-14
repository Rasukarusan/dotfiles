import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { Prompt } from '../types'

const prompts = atom({ plugin: 'prompt-nav', key: 'prompts' } as const, [], { shape: 'prompts-2' })
// フォーカスがある一覧の行の発言 id。'' (絞り込み欄にいる) なら一致した中で一番新しいもの
const selected = atom({ plugin: 'prompt-nav', key: 'selected' } as const, '', { shape: 'selected-1' })
// 入力欄の上の一覧を広げているか
const isOpen = atom({ plugin: 'prompt-nav', key: 'isOpen' } as const, false, { shape: 'open-1' })
// 絞り込みの文字列
const query = atom({ plugin: 'prompt-nav', key: 'query' } as const, '', { shape: 'query-1' })

// 本人の発言だけ残す: ツール結果・system-reminder・タスク通知などの XML で始まる行は除く
const isOwnPrompt = (text: string) => text.trim() !== '' && !text.trimStart().startsWith('<')

// 全角・絵文字は 2 セル
const cellsOf = (ch: string) => {
  const code = ch.codePointAt(0) ?? 0
  return code >= 0x1100 && (code <= 0x115f || (code >= 0x2e80 && code <= 0xa4cf) || (code >= 0xac00 && code <= 0xd7a3) || (code >= 0xf900 && code <= 0xfaff) || (code >= 0xfe30 && code <= 0xfe4f) || (code >= 0xff00 && code <= 0xff60) || (code >= 0xffe0 && code <= 0xffe6) || code >= 0x1f300)
    ? 2
    : 1
}

const flatten = (text: string) => [...text.replace(/\s+/g, ' ').trim()]

type Run = { text: string; hit: boolean }

// 1 行にして max セルに収め、一致した文字とそれ以外の連なりに分ける
const fitRuns = (chars: string[], hits: ReadonlySet<number>, max: number): Run[] => {
  const total = chars.reduce((sum, ch) => sum + cellsOf(ch), 0)
  const runs: Run[] = []
  let used = 0
  for (const [i, ch] of chars.entries()) {
    const w = cellsOf(ch)
    if (total > max && used + w > max - 1) {
      runs.push({ text: '…', hit: false })
      break
    }
    used += w
    const hit = hits.has(i)
    const last = runs.at(-1)
    if (last && last.hit === hit) last.text += ch
    else runs.push({ text: ch, hit })
  }
  return runs
}

const fitCells = (text: string, max: number) =>
  fitRuns(flatten(text), new Set(), max)
    .map(r => r.text)
    .join('')

// 回答のプレビュー用に Markdown の記号を落とす
const plain = (text: string) =>
  text
    .replace(/```[a-z]*\n?/gi, '')
    .replace(/[*`#>]+/g, '')
    .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')

// fzf と同じく、空白で区切った語の文字がそれぞれ順に (飛び飛びでよい) 含まれていれば一致。一致した文字の位置を返す
const matchOf = (chars: string[], terms: string[]): Set<number> | undefined => {
  const lower = chars.map(ch => ch.toLowerCase())
  const hits = new Set<number>()
  for (const term of terms) {
    let at = 0
    for (const ch of term) {
      while (at < lower.length && lower[at] !== ch) at++
      if (at === lower.length) return undefined
      hits.add(at++)
    }
  }
  return hits
}

type Match = { prompt: Prompt; n: number; chars: string[]; hits: Set<number> }

const matchesOf = (all: Prompt[], q: string): Match[] => {
  const terms = q
    .toLowerCase()
    .split(/\s+/)
    .filter(t => t !== '')
  const out: Match[] = []
  for (const [i, prompt] of all.entries()) {
    const chars = flatten(prompt.text)
    const hits = matchOf(chars, terms)
    if (hits) out.push({ prompt, n: i + 1, chars, hits })
  }
  return out
}

// カーソルの位置。選んだ発言が絞り込みで消えたら一番新しい一致に戻す
const cursorOf = (matches: Match[], id: string) => {
  const at = matches.findIndex(m => m.prompt.id === id)
  return at === -1 ? matches.length - 1 : at
}

async function refresh($: EngineInterface) {
  const found = await $.session.messages({ last: 4096 })
  if ('deny' in found) return
  const list: Prompt[] = []
  for (const m of found) {
    if (m.role === 'user' && m.uuid !== undefined && !m.toolResults?.length && isOwnPrompt(m.text)) {
      list.push({ id: m.uuid, text: m.text, reply: '' })
    } else if (m.role === 'assistant' && m.text.trim() !== '' && list.length > 0) {
      // ターンの最後のテキストを回答とみなす (途中の「調べます」などは上書きされる)
      const last = list[list.length - 1]
      if (last) last.reply = plain(m.text)
    }
  }
  await update($, prompts, () => list)
}

// 入力欄の上の帯の requestId (描画時に覚え、$.ui.focus の宛先にする)
let bandId = ''
// 畳んだときの開くボタンと、広げたときの絞り込み欄は同じ key にする。
// 別の key だと、広げた瞬間に開くボタンが消えてフォーカスが入力欄へ戻ってしまう
const OPENER = 'open'

// 畳んだ直後に開くボタンへフォーカスが戻って、また広がるのを防ぐ
let closedAt = 0
// 帯に描いた行の発言 id (上から順)。絞り込み欄の前後の要素が、フォーカスの移る先になる
let rendered: string[] = []
// 入力欄で最後に押したキー。ctrl+l と ctrl+w w (butler-board) はどちらも abovePrompt:focus で帯に入るので、
// ctrl+l で入ったときだけ一覧を広げる。ui.key が一度も届いていなければ undefined (そのときは従来どおり広げる)
let lastPromptKey: string | undefined

async function open($: EngineInterface) {
  await refresh($)
  await update($, query, () => '')
  await update($, selected, () => '')
  await update($, isOpen, () => true)
}

async function close($: EngineInterface) {
  closedAt = await $.clock.now()
  await update($, isOpen, () => false)
  await update($, selected, () => '')
  await update($, query, () => '')
}

async function jump($: EngineInterface, id: string) {
  const moved = await $.ui.scroll({ to: { requestId: id }, block: 'start' })
  await close($)
  if ('deny' in moved) $.ui.toast(`移動できませんでした: ${moved.deny}`)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    // ctrl+l から呼ぶだけなので、スラッシュコマンドの一覧には出さない
    await $.command.register({ name: 'prompt-nav-toggle', description: '入力欄の上の発言の一覧を畳む / 広げる', isHidden: true, immediate: true })
    const ran = await next(e)
    await refresh($)
    return ran
  })

  on('prompt.submit', async ($, e, next) => {
    await close($)
    const ran = await next(e)
    await refresh($)
    return ran
  })

  // 帯の中の ctrl+l (keybindings.json の command:prompt-nav-toggle) で畳む / もう一度広げる
  on('command.run', { command: 'prompt-nav-toggle' }, async $ => {
    if (await read($, isOpen)) await close($)
    else await open($)
    return {}
  })

  // 帯から抜けて入力欄で打ち始めたら畳む
  on('prompt.edit', async ($, e, next) => {
    if (await read($, isOpen)) await close($)
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const ran = await next(e)
    if (e.agentId === undefined) await refresh($)
    return ran
  })

  on('ui.key', async ($, e, next) => {
    if (e.component === 'Prompt') lastPromptKey = `${e.ctrl ? 'ctrl+' : ''}${e.key}`
    return next(e)
  })

  // ctrl+l (abovePrompt:focus) で帯に入ると、開くボタンにフォーカスが乗るので一覧を広げる。
  // 帯から外れたら畳む
  on('ui.focus', async ($, e, next) => {
    if (e.component !== 'AbovePrompt') return next(e)
    const isMine = e.plugin === undefined || e.plugin === 'prompt-nav'
    // 絞り込み欄から一覧の行へ移ろうとしたら、フォーカスは絞り込み欄に留め、カーソルだけ動かす。
    // フォーカスが行に移ると、打った文字がチャットの入力欄へ行ってしまうため
    if (isMine && e.element !== undefined && e.element !== OPENER && e.origin.kind === 'person' && (await read($, isOpen))) {
      const shown = matchesOf(await read($, prompts), await read($, query))
        .reverse()
        .map(m => m.prompt.id)
      const sel = await read($, selected)
      const at = Math.max(0, shown.indexOf(sel))
      // 描いた先頭の行へは ↓ / ctrl+n、末尾の行へは ↑ / ctrl+p (回り込み) で来る。それ以外はクリックなのでその行。
      // 一番下から ↓ で一番上へ、一番上から ↑ で一番下へ回る
      const n = shown.length
      const target = e.element === rendered[0] ? (at + 1) % n : e.element === rendered.at(-1) ? (at - 1 + n) % n : shown.indexOf(e.element)
      await update($, selected, () => shown[target] ?? sel)
      return next({ ...e, element: OPENER })
    }
    const ran = await next(e)
    if (isMine && e.element === OPENER) {
      // 絞り込み欄に戻ったら一番新しい一致がカーソル (Enter で飛ぶ先)
      await update($, selected, () => '')
      if ((await $.clock.now()) - closedAt < 1000) return ran
      const isCtrlL = lastPromptKey === undefined || lastPromptKey === 'ctrl+l'
      if (lastPromptKey !== undefined) lastPromptKey = ''
      if (!(await read($, isOpen))) {
        if (isCtrlL) await open($)
      }
      // 広げたまま Esc で入力欄へ戻り、ctrl+l でまた絞り込み欄に入ったときは畳む。
      // 絞り込み欄の中の ctrl+l は欄が受け取ってしまい、command:prompt-nav-toggle まで届かないため
      else if (e.origin.kind === 'person') await close($)
    } else if (await read($, isOpen)) {
      await close($)
    }
    return ran
  })

  // 絞り込み欄の入力。打つたびに絞り込み、Enter でカーソル (絞り込み欄にいる間は一番新しい一致) へ飛ぶ
  on('ui.input', async ($, e, next) => {
    if (e.component !== 'AbovePrompt' || e.plugin !== 'prompt-nav' || e.element !== OPENER) return next(e)
    if (e.kind === 'change') {
      await update($, query, () => e.value)
      await update($, selected, () => '')
      return next(e)
    }
    // 帯を畳むと絞り込み欄の onSubmit が消えるので、先に next を通してから飛ぶ
    const ran = await next(e)
    const matches = matchesOf(await read($, prompts), e.value)
    const id = matches[cursorOf(matches, await read($, selected))]?.prompt.id
    if (id !== undefined) await jump($, id)
    return ran
  })

  // 入力欄の上の帯。畳んでいる間は 1 行、広げると絞り込み欄と、その下に新しい順の発言の一覧。
  // フォーカスは絞り込み欄に置いたまま、↑↓ (ctrl+p / ctrl+n) で一覧のカーソルを動かし、Enter でカーソルの発言へ飛ぶ。
  // 絞り込み欄を一番上に置くのは、手前の行が増減するとフォーカスがずれて打てなくなるため
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const all = await read($, prompts)
    if (e.props.hasSurvey || all.length === 0) return next(e)
    bandId = e.requestId

    const { Box, Button, Input, Text } = $.ui.resolve(e)

    // 畳んでいる間は文字を出さない。ボタン自体は ctrl+l (abovePrompt:focus) のフォーカス先として残す
    if (!(await read($, isOpen))) {
      return (
        <Box>
          <Button key={OPENER} plain dimColor autoFocus label="" onPress={() => open($)} />
        </Box>
      )
    }

    const q = await read($, query)
    const matches = matchesOf(all, q)
    // 新しい順に並べ、カーソルが見える範囲だけ描く
    const shown = [...matches].reverse()
    const cursor = shown.length - 1 - cursorOf(matches, await read($, selected))
    const limit = Math.max(3, e.props.maxRows - 2)
    const start = cursor < limit ? 0 : cursor - limit + 1
    const visible = shown.slice(start, start + limit)
    rendered = visible.map(m => m.prompt.id)

    const width = Math.max(20, e.props.bodyColumns - 2)
    const textCells = Math.floor((width - 7) * 0.5)
    const replyCells = width - 7 - textCells - 2

    return (
      <Box flexDirection="column">
        <Input key={OPENER} autoFocus value={q} label={`${matches.length}/${all.length} `} submitLabel="" onSubmit={() => {}} />
        {visible.map((m, i) => {
            const isCursor = start + i === cursor
            return (
              <Button key={m.prompt.id} plain onPress={() => jump($, m.prompt.id)}>
                <Text color="claude">{isCursor ? '› ' : '  '}</Text>
                <Text color={isCursor ? 'claude' : 'subtle'}>{`${String(m.n).padStart(3)}  `}</Text>
                {fitRuns(m.chars, m.hits, textCells).map((r, j) => (
                  <Text key={String(j)} color={r.hit ? 'suggestion' : 'text'}>
                    {r.text}
                  </Text>
                ))}
                {m.prompt.reply !== '' && <Text color="inactive">{`  │ ${fitCells(m.prompt.reply, replyCells - 2)}`}</Text>}
              </Button>
            )
          })}
      </Box>
    )
  })
}
