import { motion } from 'motion/react'
import SignalOrb from '@/components/SignalOrb'
import type { Minimum } from './useMinimum'

const PROMPTS = [
  'Explain how a transformer predicts the next word, simply.',
  'Draft a polite note declining a meeting.',
  'Give me three names for a quiet coffee shop.',
  'What should I check before buying a used car?',
]
const ease = [0.22, 1, 0.36, 1] as const

export function EmptyState({ m, onPick }: { m: Minimum; onPick: (p: string) => void }) {
  const ready = m.llm === 'loaded'
  const orb = m.mic.recording ? 'listening' : m.llm === 'loading' || m.mic.transcribing ? 'thinking' : ready ? 'speaking' : 'idle'
  return (
    <div className="flex h-full flex-col items-center justify-center px-8 pb-8 text-center">
      <SignalOrb state={orb} level={m.mic.recording ? m.mic.level : undefined} size={104}
        color="#303032" highlight="#D2D2D6" speed={0.6} intensity={0.8} followPointer={false} ariaLabel="Model status" />
      <motion.h1 initial={{ opacity: 0, y: 8, filter: 'blur(8px)' }} animate={{ opacity: 1, y: 0, filter: 'blur(0px)' }}
        transition={{ duration: 0.7, ease }}
        className="mt-8 font-display text-[40px] leading-[44px] tracking-[-0.03em] text-text">
        Ask anything. <span className="text-faint">Keep everything.</span>
      </motion.h1>
      <p className="mt-3 text-[14px] leading-5 text-dim">
        {ready ? 'Private, on-device, and quick. Nothing leaves this Mac.' : 'Load the model to begin. Everything runs on this Mac.'}
      </p>
      {ready && (
        <div className="mt-10 grid w-full max-w-[600px] grid-cols-2 gap-2">
          {PROMPTS.map((p, i) => (
            <motion.button key={p} onClick={() => onPick(p)}
              initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.08 * i, duration: 0.45, ease }}
              whileTap={{ scale: 0.98 }}
              className="rounded-2xl bg-white/70 px-4 py-3.5 text-left text-[13.5px] leading-snug text-dim shadow-[0_0_0_1px_rgba(28,28,30,0.07)] transition-colors hover:bg-white hover:text-text">
              {p}
            </motion.button>
          ))}
        </div>
      )}
    </div>
  )
}
