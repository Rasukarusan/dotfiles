import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { Prompt } from '../types'

const prompts = atom({ plugin: 'prompt-nav', key: 'prompts' } as const, [], { shape: 'prompts-2' })
const selected = atom({ plugin: 'prompt-nav', key: 'selected' } as const, '', { shape: 'selected-1' })
// 入力欄の上の一覧を広げているか
const isOpen = atom({ plugin: 'prompt-nav', key: 'isOpen' } as const, false, { shape: 'open-1' })

// 本人の発言だけ残す: ツール結果・system-reminder・タスク通知などの XML で始まる行は除く
const isOwnPrompt = (text: string) => text.trim() !== '' && !text.trimStart().startsWith('<')

// 全角・絵文字は 2 セル
const cellsOf = (ch: string) => {
  const code = ch.codePointAt(0) ?? 0
  return code >= 0x1100 && (code <= 0x115f || (code >= 0x2e80 && code <= 0xa4cf) || (code >= 0xac00 && code <= 0xd7a3) || (code >= 0xf900 && code <= 0xfaff) || (code >= 0xfe30 && code <= 0xfe4f) || (code >= 0xff00 && code <= 0xff60) || (code >= 0xffe0 && code <= 0xffe6) || code >= 0x1f300)
    ? 2
    : 1
}

// 1 行にして max セルに収める
const fitCells = (text: string, max: number) => {
  const flat = text.replace(/\s+/g, ' ').trim()
  let used = 0
  let out = ''
  for (const ch of flat) {
    const w = cellsOf(ch)
    if (used + w > max - 1) return `${out}…`
    used += w
    out += ch
  }
  return out
}

// 回答のプレビュー用に Markdown の記号を落とす
const plain = (text: string) =>
  text
    .replace(/```[a-z]*\n?/gi, '')
    .replace(/[*`#>]+/g, '')
    .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')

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
const OPENER = 'open'

async function moveFocus($: EngineInterface, id: string) {
  await update($, selected, () => id)
  if (bandId !== '') await $.ui.focus({ requestId: bandId, key: id })
}

// 畳んだ直後に開くボタンへフォーカスが戻って、また広がるのを防ぐ
let closedAt = 0

async function close($: EngineInterface) {
  closedAt = await $.clock.now()
  await update($, isOpen, () => false)
  await update($, selected, () => '')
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
    if (await read($, isOpen)) {
      await close($)
      return {}
    }
    await refresh($)
    const target = (await read($, prompts)).at(-1)?.id ?? ''
    await update($, isOpen, () => true)
    if (target !== '') void moveFocus($, target)
    return {}
  })

  // 帯から抜けて入力欄で打ち始めたら畳む (ctrl+l の abovePrompt:leave の後など)
  on('prompt.change', async ($, e, next) => {
    if (await read($, isOpen)) await close($)
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const ran = await next(e)
    if (e.agentId === undefined) await refresh($)
    return ran
  })

  // ctrl+l (abovePrompt:focus) で帯に入ると、開くボタンにフォーカスが乗るので一覧を広げる。
  // 帯から外れたら畳む
  on('ui.focus', async ($, e, next) => {
    const ran = await next(e)
    if (e.component !== 'AbovePrompt') return ran
    const isMine = e.plugin === undefined || e.plugin === 'prompt-nav'
    if (isMine && e.element === OPENER) {
      if ((await $.clock.now()) - closedAt < 1000) return ran
      await refresh($)
      const all = await read($, prompts)
      const target = (await read($, selected)) || all.at(-1)?.id || ''
      await update($, isOpen, () => true)
      if (target !== '') void moveFocus($, target)
    } else if (isMine && e.element !== undefined) {
      await update($, selected, () => e.element ?? '')
    } else if (!isMine || e.element === undefined) {
      if (await read($, isOpen)) await close($)
    }
    return ran
  })

  // 入力欄の上の帯。畳んでいる間は 1 行、広げると発言の一覧 (j/k は keybindings.json で帯の移動に割り当て。Enter か行のクリックで飛ぶ)
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const all = await read($, prompts)
    if (e.props.hasSurvey || all.length === 0) return next(e)
    bandId = e.requestId

    const { Box, Button, Text } = $.ui.resolve(e)
    const open = await read($, isOpen)

    if (!open) {
      return (
        <Box>
          <Button key={OPENER} plain dimColor autoFocus label={`⌃L 発言 (${all.length})`} onPress={() => update($, isOpen, () => true)} />
        </Box>
      )
    }

    const focusId = (await read($, selected)) || all.at(-1)?.id || ''
    const width = Math.max(20, e.props.bodyColumns - 2)
    const textCells = Math.floor((width - 5) * 0.5)
    const replyCells = width - 5 - textCells - 2

    return (
      <Box flexDirection="column">
        {all.map((p, i) => (
          <Button
            key={p.id}
            plain
            autoFocus={p.id === focusId ? true : undefined}
            onPress={async () => {
              const moved = await $.ui.scroll({ to: { requestId: p.id }, block: 'start' })
              await close($)
              if ('deny' in moved) $.ui.toast(`移動できませんでした: ${moved.deny}`)
            }}
          >
            <Text color="subtle">{`${String(i + 1).padStart(3)}  `}</Text>
            <Text color="text">{fitCells(p.text, textCells)}</Text>
            {p.reply !== '' && <Text color="inactive">{`  │ ${fitCells(p.reply, replyCells - 2)}`}</Text>}
          </Button>
        ))}
      </Box>
    )
  })
}
