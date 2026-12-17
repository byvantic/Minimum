import { memo } from 'react'
import lockup from '@/assets/lockup.svg'
import { motion } from 'motion/react'
import SignalOrb from '@/components/SignalOrb'
import { useMicLevel, type Minimum } from './useMinimum'

const PROMPTS = [
  'Explain how a transformer predicts the next word, simply.',
  'Draft a polite note declining a meeting.',
  'Give me three names for a quiet coffee shop.',
  'What should I check before buying a used car?',
]
const ease = [0.22, 1, 0.36, 1] as const

type Props = {
  llm: Minimum['llm']
  recording: boolean
  transcribing: boolean
  /** Always called with the prompt text alone. */
  onPick: (prompt: string) => void
}

/** The orb is the only thing that follows the microphone level, so only it re-renders per audio frame. */
function Orb({ state, recording }: { state: Parameters<typeof SignalOrb>[0]['state']; recording: boolean }) {
  const level = useMicLevel()
  return (
    <SignalOrb state={state} level={recording ? level : undefined} size={96}
      color="#303032" highlight="#D2D2D6" speed={0.6} intensity={0.8} followPointer={false} ariaLabel="Model status" />
  )
}

export const EmptyState = memo(function EmptyState({ llm, recording, transcribing, onPick }: Props) {
  const ready = llm === 'loaded'
  const orb = recording ? 'listening' : llm === 'loading' || transcribing ? 'thinking' : ready ? 'speaking' : 'idle'
  return (
    <div className="flex min-h-full flex-col items-center justify-center-safe px-6 pb-6 text-center">
      <Orb state={orb} recording={recording} />
      <motion.div initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.6, ease }}
        className="mt-6 flex items-center gap-2 font-display text-[15px] leading-5 tracking-[-0.01em] text-mid">
        {/* The brand lockup, drawn as a mask so it takes the line's grey; sized to the text's x-height. */}
        <span role="img" aria-label="minimum" className="inline-block h-[15.2px] w-[76.6px] -translate-y-[1.5px] bg-current"
          style={{ WebkitMaskImage: `url(${lockup})`, maskImage: `url(${lockup})`, WebkitMaskSize: 'contain', maskSize: 'contain',
            WebkitMaskRepeat: 'no-repeat', maskRepeat: 'no-repeat', WebkitMaskPosition: 'center', maskPosition: 'center' }} />
        <span aria-hidden className="size-[3px] rounded-full bg-current opacity-70" />
        <span>Unrestricted local AI</span>
      </motion.div>
      <motion.h1 initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.7, ease }}
        className="mt-3 font-display text-[40px] leading-[44px] tracking-[-0.03em] text-text @max-[620px]/main:text-[32px] @max-[620px]/main:leading-9">
        Ask anything. <span className="text-mid">Keep everything.</span>
      </motion.h1>
      <p className="mt-3 max-w-[520px] text-balance text-[15px] leading-6 text-dim">
        {ready
          ? 'A capable mind with no account, no cloud and no filter. Your conversations never leave this Mac.'
          : 'Runs entirely on this Mac. Ask anything and the model loads itself.'}
      </p>
      {/* The suggestions are an extra; in a short window they give way to the headline and the prompt. */}
      {ready && (
        <div className="mt-8 grid w-full max-w-[672px] grid-cols-2 gap-3 [@media(max-height:680px)]:hidden">
          {PROMPTS.map((p, i) => (
            <motion.button key={p} onClick={() => onPick(p)}
              initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.08 * i, duration: 0.45, ease }}
              whileTap={{ scale: 0.98 }}
              className="rounded-2xl bg-white/70 px-4 py-3 text-left text-[13px] leading-5 text-dim shadow-[0_0_0_1px_rgba(28,28,30,0.07)] transition-colors hover:bg-white hover:text-text">
              {p}
            </motion.button>
          ))}
        </div>
      )}
    </div>
  )
})
