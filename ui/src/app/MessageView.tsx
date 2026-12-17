import { useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import ReactMarkdown from 'react-markdown'
import remarkGfm from 'remark-gfm'
import { HugeiconsIcon } from '@hugeicons/react'
import { Copy01Icon, Tick02Icon } from '@hugeicons/core-free-icons'
import LatticeLoader from '@/components/LatticeLoader'
import ThoughtLine from '@/components/ThoughtLine'
import StatusMark from '@/components/StatusMark'
import { splitThinking, type Message } from './useMinimum'

const ease = [0.22, 1, 0.36, 1] as const
const INK = '#1C1C1E'

export function MessageView({ msg }: { msg: Message }) {
  if (msg.role === 'user') {
    return (
      <motion.div layout="position" className="flex justify-end"
        initial={{ opacity: 0, y: 12, filter: 'blur(6px)' }} animate={{ opacity: 1, y: 0, filter: 'blur(0px)' }}
        transition={{ duration: 0.45, ease }}>
        <div className="selectable max-w-[78%] whitespace-pre-wrap rounded-[20px] bg-text px-4 py-2.5 text-[15px] leading-relaxed text-[#f4f4f2] shadow-[0_10px_30px_-14px_rgba(0,0,0,0.45)]">
          {msg.content}
        </div>
      </motion.div>
    )
  }
  return <AssistantView msg={msg} />
}

function AssistantView({ msg }: { msg: Message }) {
  const { thinking, answer, thinkingOpen } = splitThinking(msg.content)
  const [copied, setCopied] = useState(false)
  const thoughtFor = msg.thinkEndedAt && msg.startedAt ? (msg.thinkEndedAt - msg.startedAt) / 1000 : undefined
  const waiting = msg.streaming && !msg.content
  const steps = thinking ? thinking.split(/\n{2,}/).map((s) => s.trim()).filter(Boolean).map((s) => s.replace(/[#*`_>]/g, '').slice(0, 220)) : []
  const status = msg.error ? 'failed' : msg.stats?.stopReason === 1 ? 'cancelled' : msg.stats ? 'done' : 'running'

  return (
    <motion.div layout="position" className="group relative"
      initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.4, ease }}>
      {waiting && (
        <LatticeLoader label="Reading the conversation" status="working" pattern="ripple" grid={3} shape="round"
          color={INK} cellSize={4} gap={2} fontSize={13.5} glow={false} showTimer />
      )}

      {thinking !== null && (
        <div className="mb-3">
          {thinkingOpen ? (
            <LatticeLoader label="Thinking" status="working" pattern="ripple" grid={3} shape="round"
              color={INK} cellSize={4} gap={2} fontSize={13.5} glow={false} showTimer />
          ) : (
            <ThoughtLine working={false} elapsed={thoughtFor} steps={steps} glyph="dot" color="#48484C" glyphColor={INK}
              fontSize={13.5} collapsible collapseOnSettle />
          )}
          {thinkingOpen && (
            <div className="md md-thinking selectable mt-2 max-h-40 overflow-hidden border-l border-line-2 pl-4 [mask-image:linear-gradient(to_bottom,transparent,black_40%)]">
              <ReactMarkdown remarkPlugins={[remarkGfm]}>{thinking.slice(-900)}</ReactMarkdown>
            </div>
          )}
        </div>
      )}

      {answer && (
        <div className="md selectable">
          <ReactMarkdown remarkPlugins={[remarkGfm]} components={{ a: (p) => <a {...p} target="_blank" rel="noreferrer" /> }}>
            {answer}
          </ReactMarkdown>
          {msg.streaming && <span className="caret" />}
        </div>
      )}

      {msg.error && (
        <div className="mt-2 rounded-xl border border-red-900/15 bg-red-900/[0.04] px-3 py-2 text-[13.5px] text-red-900/80">{msg.error}</div>
      )}

      <AnimatePresence>
        {(msg.stats || msg.error) && (
          <motion.div initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.05, duration: 0.35 }}
            className="mt-3 flex items-center gap-3 font-mono text-[11px] text-faint">
            <StatusMark status={status} strike={false} size={14} strokeWidth={1.6} color={INK} doneColor="#1C1C1E" errorColor="#1C1C1E" fontSize={11}
              label={msg.stats ? <span className="text-dim">{msg.stats.tps.toFixed(1)} tok/s</span> : 'failed'} />
            {msg.stats && <>
              <span>{msg.stats.tokens} tokens</span>
              <span>{msg.stats.seconds.toFixed(1)}s</span>
              {msg.stats.stopReason === 1 && <span>stopped</span>}
            </>}
            {answer && (
              <button onClick={() => { navigator.clipboard?.writeText(answer); setCopied(true); setTimeout(() => setCopied(false), 1200) }}
                className="ml-1 flex items-center gap-1 rounded-md px-1.5 py-0.5 opacity-0 transition-opacity hover:bg-black/5 hover:text-text group-hover:opacity-100">
                <HugeiconsIcon icon={copied ? Tick02Icon : Copy01Icon} size={12} className={copied ? 'text-ok' : ''} />
                {copied ? 'Copied' : 'Copy'}
              </button>
            )}
          </motion.div>
        )}
      </AnimatePresence>
    </motion.div>
  )
}
