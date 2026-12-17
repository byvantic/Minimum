import { memo, useEffect, useMemo, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import ReactMarkdown, { type Components } from 'react-markdown'
import remarkGfm from 'remark-gfm'
import { HugeiconsIcon } from '@hugeicons/react'
import { Copy01Icon, Download04Icon, Tick02Icon } from '@hugeicons/core-free-icons'
import { onNative, send } from '@/lib/bridge'
import LatticeLoader from '@/components/LatticeLoader'
import ThoughtLine from '@/components/ThoughtLine'
import StatusMark from '@/components/StatusMark'
import { splitThinking, type Message, type Phase } from './useMinimum'

const ease = [0.22, 1, 0.36, 1] as const
const INK = '#1C1C1E'

/* ------------------------------------------------------------------ */
/* Clipboard                                                           */
/* ------------------------------------------------------------------ */

// minimum:// is not a secure context in WKWebView, so navigator.clipboard may be missing.
// execCopy is synchronous so it still runs inside the click's user gesture.
function execCopy(text: string): boolean {
  const prev = document.activeElement as HTMLElement | null
  const ta = document.createElement('textarea')
  ta.value = text
  ta.setAttribute('readonly', '')
  ta.style.cssText = 'position:fixed;top:0;left:-9999px;opacity:0;pointer-events:none'
  document.body.appendChild(ta)
  try {
    ta.select()
    return document.execCommand('copy')
  } catch {
    return false
  } finally {
    document.body.removeChild(ta)
    prev?.focus?.()
  }
}

async function copyText(text: string): Promise<boolean> {
  if (navigator.clipboard?.writeText) {
    try {
      await navigator.clipboard.writeText(text)
      return true
    } catch {
      /* fall through to the legacy path */
    }
  }
  return execCopy(text)
}

/* ------------------------------------------------------------------ */
/* Markdown                                                            */
/* ------------------------------------------------------------------ */

// Hoisted so react-markdown keeps one processor and the anchor component keeps one identity
// (an inline arrow would remount every <a> in the answer on each streamed delta).
const REMARK = [remarkGfm]
const DISALLOWED = ['img']
const MD_COMPONENTS: Components = {
  a: ({ node: _node, ...props }) => <a {...props} target="_blank" rel="noreferrer" />,
  pre: ({ node }) => {
    // A fence's info string is "<language> <filename>", e.g. ```python hello.py. The language rides on
    // the code element's class; whatever follows it (react-markdown's `meta`) may name the file.
    const code = node?.children.find((c) => c.type === 'element' && c.tagName === 'code')
    if (!code || code.type !== 'element') return null
    const cls = code.properties?.className
    const lang = (Array.isArray(cls) ? cls : []).map(String).find((c) => c.startsWith('language-'))?.slice(9) ?? ''
    const meta = String((code.data as { meta?: string } | undefined)?.meta ?? '')
    const text = code.children.map((c) => (c.type === 'text' ? c.value : '')).join('').replace(/\n$/, '')
    return <CodeBlock lang={lang} file={fileName(meta)} text={text} />
  },
}

/* ------------------------------------------------------------------ */
/* Code blocks: copy, and download as a file                           */
/* ------------------------------------------------------------------ */

const EXT: Record<string, string> = {
  python: 'py', py: 'py', javascript: 'js', js: 'js', typescript: 'ts', ts: 'ts', tsx: 'tsx', jsx: 'jsx',
  json: 'json', html: 'html', css: 'css', bash: 'sh', sh: 'sh', shell: 'sh', zsh: 'sh', swift: 'swift',
  markdown: 'md', md: 'md', yaml: 'yml', yml: 'yml', sql: 'sql', csv: 'csv', xml: 'xml', rust: 'rs',
  go: 'go', java: 'java', c: 'c', cpp: 'cpp', ruby: 'rb', php: 'php', toml: 'toml', ini: 'ini', text: 'txt', txt: 'txt',
}

/** The first word of a fence's meta that looks like a file name, e.g. `notes.txt` or `title="a.py"`. */
function fileName(meta: string): string | null {
  for (const w of meta.split(/\s+/)) {
    const v = w.replace(/^(?:title|file|filename)=/, '').replace(/^["']|["']$/g, '')
    if (/^[\w][\w.\- ]*\.[A-Za-z0-9]{1,8}$/.test(v)) return v.split('/').pop() ?? v
  }
  return null
}

let saveSeq = 0

function CodeBlock({ lang, file, text }: { lang: string; file: string | null; text: string }) {
  const [copied, setCopied] = useState(false)
  const [saved, setSaved] = useState(false)
  const timers = useRef<number[]>([])
  useEffect(() => () => timers.current.forEach((t) => window.clearTimeout(t)), [])
  const flash = (set: (v: boolean) => void) => {
    set(true)
    timers.current.push(window.setTimeout(() => set(false), 1400))
  }
  const onCopy = async () => { if (await copyText(text)) flash(setCopied) }
  const onDownload = () => {
    const id = `save-${++saveSeq}`
    const off = onNative((e) => {
      if (e.type !== 'saved' || e.id !== id) return
      off()
      if (e.ok) flash(setSaved)
    })
    send({ cmd: 'saveFile', id, name: file ?? `snippet.${EXT[lang.toLowerCase()] ?? 'txt'}`, content: text.endsWith('\n') ? text : text + '\n' })
  }
  const btn = 'flex h-6 items-center gap-1 rounded-md px-2 text-[12px] text-dim transition-colors hover:bg-black/5 hover:text-text focus-visible:bg-black/5 focus-visible:outline-none'
  return (
    <div className="code-block">
      <div className="flex h-9 items-center gap-2 border-b border-line pl-4 pr-1.5">
        <span className="min-w-0 flex-1 truncate font-code text-[12px] text-faint">{file ?? (lang || 'text')}</span>
        <button type="button" onClick={onCopy} aria-label={copied ? 'Copied' : 'Copy code'} className={btn}>
          <HugeiconsIcon icon={copied ? Tick02Icon : Copy01Icon} size={12} className={copied ? 'text-ok' : ''} />
          {copied ? 'Copied' : 'Copy'}
        </button>
        <button type="button" onClick={onDownload} aria-label={saved ? 'Saved' : `Download ${file ?? 'as a file'}`} className={btn}>
          <HugeiconsIcon icon={saved ? Tick02Icon : Download04Icon} size={12} className={saved ? 'text-ok' : ''} />
          {saved ? 'Saved' : 'Download'}
        </button>
      </div>
      <pre><code className={lang ? `language-${lang}` : undefined}>{text}</code></pre>
    </div>
  )
}

const FENCE = /^ {0,3}(`{3,}|~{3,})(.*)$/
const REF_DEF = /^ {0,3}\[[^\]]+\]:\s*\S/m
const LIST_MARKER = /^(?:[-*+]|\d{1,9}[.)])(?:\s|$)/

/**
 * Splits markdown at blank lines that sit outside a code fence and are followed by an unindented,
 * non-list line, so every finished block can be memoised and only the last one re-parses per delta.
 * Anything ambiguous (reference definitions, loose lists, indented continuations) stays in one block.
 */
function splitBlocks(src: string): string[] {
  if (REF_DEF.test(src)) return [src]
  const lines = src.split('\n')
  const blocks: string[] = []
  let start = 0
  let fence: { ch: string; len: number } | null = null
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    const m = FENCE.exec(line)
    if (m && !(m[1][0] === '`' && m[2].includes('`') && !fence)) {
      if (!fence) fence = { ch: m[1][0], len: m[1].length }
      else if (m[1][0] === fence.ch && m[1].length >= fence.len && !m[2].trim()) fence = null
      continue
    }
    if (fence || line.trim() !== '') continue
    let j = i + 1
    while (j < lines.length && lines[j].trim() === '') j++
    if (j >= lines.length) break
    if (/^\s/.test(lines[j]) || LIST_MARKER.test(lines[j])) continue
    blocks.push(lines.slice(start, i).join('\n'))
    start = j
    i = j - 1
  }
  blocks.push(lines.slice(start).join('\n'))
  return blocks.map((b) => b.replace(/\n+$/, '')).filter((b) => b.trim() !== '')
}

const MdBlock = memo(function MdBlock({ text }: { text: string }) {
  return (
    <ReactMarkdown remarkPlugins={REMARK} components={MD_COMPONENTS} disallowedElements={DISALLOWED}>
      {text}
    </ReactMarkdown>
  )
})

const Markdown = memo(function Markdown({ text }: { text: string }) {
  const blocks = useMemo(() => splitBlocks(text), [text])
  return <>{blocks.map((b, i) => <MdBlock key={i} text={b} />)}</>
})

/* ------------------------------------------------------------------ */
/* Messages                                                            */
/* ------------------------------------------------------------------ */

const STOP_NOTE: Record<number, string> = {
  1: 'stopped',
  2: 'length limit reached',
  3: 'context full, start a new chat',
  [-1]: 'interrupted',
}

/** `instant` skips the entrance, used when a saved conversation is opened. `phase` is only passed to the reply being written. */
export const MessageView = memo(function MessageView({ msg, instant = false, phase }: { msg: Message; instant?: boolean; phase?: Phase }) {
  return msg.role === 'user' ? <UserView msg={msg} instant={instant} /> : <AssistantView msg={msg} instant={instant} phase={phase} />
})

function UserView({ msg, instant }: { msg: Message; instant: boolean }) {
  const ref = useRef<HTMLDivElement>(null)
  const enter = !instant
  return (
    <motion.div ref={ref} className="mt-10 flex justify-end first:mt-0"
      initial={enter ? { opacity: 0, y: 12, filter: 'blur(6px)' } : false}
      animate={enter ? { opacity: 1, y: 0, filter: 'blur(0px)' } : { opacity: 1, y: 0 }}
      transition={{ duration: 0.45, ease }}
      // Leave no permanent filter (own compositing layer) on a settled bubble.
      onAnimationComplete={() => { if (ref.current) ref.current.style.filter = 'none' }}>
      <div className="selectable max-w-[80%] whitespace-pre-wrap rounded-[20px] bg-text px-4 py-2.5 text-[15px] leading-6 text-panel shadow-[0_8px_24px_-12px_rgba(0,0,0,0.35)]">
        {msg.content}
      </div>
    </motion.div>
  )
}

/** The live status words: reading, thinking, or a lookup in progress. */
function statusLabel(waiting: boolean, phase?: Phase): string {
  if (phase?.lookup) return phase.lookup === 'fetch_page' ? 'Reading a page' : 'Searching the web'
  return waiting && !phase ? 'Reading the conversation' : 'Thinking'
}

const AssistantView = memo(function AssistantView({ msg, instant, phase }: { msg: Message; instant: boolean; phase?: Phase }) {
  const { thinking, answer, thinkingOpen: openRaw } = useMemo(() => splitThinking(msg.content), [msg.content])
  const [copied, setCopied] = useState(false)
  const copyTimer = useRef<number | undefined>(undefined)
  useEffect(() => () => window.clearTimeout(copyTimer.current), [])

  const streaming = !!msg.streaming
  const waiting = streaming && !msg.content
  // A reply that ended inside the reasoning block (stopped, error, unload) is settled, never "Thinking".
  // A lookup shows the status even when the model wrote a line before it, or does not think at all (Instant).
  const live = streaming && (waiting || openRaw || !!phase?.lookup)
  const spent = msg.thinkEndedAt && msg.startedAt
    ? (msg.thinkEndedAt - msg.startedAt) / 1000
    : openRaw && msg.stats ? msg.stats.seconds : undefined
  const status = msg.error ? 'failed' : msg.stats?.stopReason === 1 ? 'cancelled' : msg.stats ? 'done' : 'running'
  const note = msg.stats ? STOP_NOTE[msg.stats.stopReason] : undefined
  // The settled header: "Thought for 12s", or with lookups "Searched the web · Thought for 12s".
  const doneLabel = openRaw ? (spent != null ? 'Stopped thinking after' : 'Stopped thinking')
    : msg.searched ? (spent != null ? 'Searched the web · Thought for' : 'Searched the web')
    : undefined

  const onCopy = async () => {
    if (!(await copyText(answer))) return
    setCopied(true)
    window.clearTimeout(copyTimer.current)
    copyTimer.current = window.setTimeout(() => setCopied(false), 1400)
  }

  return (
    <motion.div className="group relative mt-5 first:mt-0"
      initial={instant ? false : { opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.4, ease }}>
      {(live || thinking !== null || msg.searched) && (
        <div className={answer ? 'mb-2' : undefined}>
          <AnimatePresence mode="wait" initial={false}>
            <motion.div key={live ? 'live' : 'done'}
              initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.18 }}>
              {live ? (
                <LatticeLoader label={statusLabel(waiting, phase)} status="working" pattern="ripple"
                  grid={3} shape="round" color={INK} cellSize={4} gap={2} fontSize={13.5} glow={false} showTimer />
              ) : (
                <ThoughtLine working={false} elapsed={spent} showTimer={spent != null}
                  doneLabel={doneLabel}
                  glyph="dot" color="#48484C" glyphColor={INK} fontSize={13.5} collapsible={false} />
              )}
            </motion.div>
          </AnimatePresence>
        </div>
      )}

      {answer && (
        <div className="md selectable">
          <Markdown text={answer} />
          {msg.streaming && <span className="caret" />}
        </div>
      )}

      {msg.error && (
        <div role="alert" className="mt-2 rounded-xl border border-line-2 bg-black/[0.04] px-3 py-2 text-[13px] leading-5 text-text">
          {msg.error}
        </div>
      )}

      {(msg.stats || msg.error) && (
        <motion.div initial={instant ? false : { opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.05, duration: 0.35 }}
          className="mt-3 flex min-h-6 flex-wrap items-center gap-x-4 gap-y-1 font-mono text-[12px] leading-4 text-faint">
          <StatusMark status={status} strike={false} size={16} strokeWidth={1.6} color={INK} fontSize={12}
            label={msg.stats ? <span className="text-dim">{msg.stats.tps.toFixed(1)} tok/s</span> : 'failed'} />
          {msg.stats && <>
            <span>{msg.stats.tokens} tokens</span>
            <span>{msg.stats.seconds.toFixed(1)}s</span>
            {note && <span>{note}</span>}
          </>}
          {answer && !msg.streaming && (
            <button type="button" onClick={onCopy} aria-label={copied ? 'Copied' : 'Copy reply'}
              className={`ml-auto -mr-2 flex h-6 items-center gap-1 rounded-md px-2 transition-opacity hover:bg-black/5 hover:text-text focus-visible:bg-black/5 focus-visible:opacity-100 focus-visible:outline-none group-hover:opacity-100 ${copied ? 'opacity-100' : 'opacity-0'}`}>
              <HugeiconsIcon icon={copied ? Tick02Icon : Copy01Icon} size={12} className={copied ? 'text-ok' : ''} />
              {copied ? 'Copied' : 'Copy'}
            </button>
          )}
        </motion.div>
      )}
    </motion.div>
  )
})
