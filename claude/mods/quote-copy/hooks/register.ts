import type { Register } from 'claude-code'

// 画面で選んだ範囲を、入力欄が空のときに Shift+Y で Markdown の引用にしてコピーする。
// 入力欄に文字があるとき、範囲を選んでいないときは、ふつうに Y を入力する。

// 行頭の ⏺ と共通の字下げを取り、各行に "> " を付ける。空行は ">" にして引用を途切れさせない
const toQuote = (text: string): string => {
  const lines = text
    .split('\n')
    .map(line => line.replace(/\s+$/, '').replace(/^(\s*)⏺ /, '$1  '))
  while (lines.length > 0 && lines[0] === '') lines.shift()
  while (lines.length > 0 && lines[lines.length - 1] === '') lines.pop()
  const filled = lines.filter(line => line !== '')
  const indent = Math.min(...filled.map(line => line.match(/^ */)![0].length))
  return lines
    .map(line => (line === '' ? '>' : `> ${line.slice(indent)}`))
    .join('\n')
}

export const register: Register = on => {
  on('ui.key', { component: 'Prompt' }, async ($, e, next) => {
    // Shift+y が "Y" と "y"+shift のどちらで届いても拾う
    const isShiftY = e.key === 'Y' || (e.key === 'y' && e.shift === true)
    if (!isShiftY || e.ctrl || e.meta) return next(e)

    const [selection, box] = await Promise.all([$.ui.selection(), $.prompt.read()])
    if (selection === undefined || selection.text.trim() === '' || box.text !== '') return next(e)

    const copied = await $.ui.copy({ text: toQuote(selection.text) })
    $.ui.toast(copied.isCopied ? '引用にしてコピーしました' : `コピーできませんでした (${copied.reason})`)
    return {}
  })
}
