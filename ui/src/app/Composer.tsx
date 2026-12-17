import { memo, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import PromptBar from '@/components/PromptBar'
import VoicePill from '@/components/VoicePill'
import WarmTooltip from '@/components/WarmTooltip'
import { HugeiconsIcon } from '@hugeicons/react'
import { Globe02Icon } from '@hugeicons/core-free-icons'
import type { Minimum } from './useMinimum'
import type { ThinkingLevel } from '@/lib/bridge'

const INK = '#1C1C1E'
const MID_GRAY = '#8A8A8E'
const LEVELS: Record<string, ThinkingLevel> = { Instant: 'instant', Balanced: 'balanced', Ultra: 'ultra' }

// Module constants keep PromptBar's memoised list and effects from recomputing on every streamed token.
const EFFORTS = ['Instant', 'Balanced', 'Ultra']
const COMMANDS = [
  { key: 'new', name: '/new', description: 'Start a new conversation' },
  { key: 'unload', name: '/unload', description: 'Unload the model and free its memory' },
]
const NONE: never[] = []

/** Re-render only for what the composer actually shows, never for streamed tokens or audio levels. */
const sameInputs = ({ m: a }: { m: Minimum }, { m: b }: { m: Minimum }) => (
  a.llm === b.llm && a.generating === b.generating &&
  a.mic.recording === b.mic.recording && a.mic.transcribing === b.mic.transcribing &&
  a.transcript === b.transcript && a.micStopSignal === b.micStopSignal &&
  a.ask === b.ask && a.stop === b.stop && a.notify === b.notify &&
  a.newChat === b.newChat && a.unload === b.unload &&
  a.micStart === b.micStart && a.micStop === b.micStop && a.micCancel === b.micCancel &&
  a.getMicLevel === b.getMicLevel
)

/** The React Bits PromptBar, with a VoicePill driven by the native microphone and whisper. */
function ComposerView({ m }: { m: Minimum }) {
  const { llm, generating, mic, transcript, micStopSignal, getMicLevel, ask, stop, notify, newChat, unload, micStart, micStop, micCancel } = m
  const ready = llm === 'loaded'
  const effort = useRef('Balanced')
  const [dictating, setDictating] = useState(false)
  const [cancelTick, setCancelTick] = useState(0)
  // Internet access, remembered between launches. Sent with every message.
  const [web, setWeb] = useState(() => localStorage.getItem('minimum.web') === 'on')
  const webRef = useRef(web)
  webRef.current = web
  const toggleWeb = useCallback(() => setWeb((v) => {
    localStorage.setItem('minimum.web', v ? 'off' : 'on')
    return !v
  }), [])

  // Esc cancels a recording, or else stops a running reply; so does ⌘. for the reply.
  // WebKit does not focus a button on click, so this cannot live on the pill or the textarea.
  const live = useRef({ dictating: false, generating: false, stop, micCancel })
  live.current = { dictating: dictating || mic.recording, generating, stop, micCancel }
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const esc = e.key === 'Escape'
      const stopKey = e.metaKey && e.key === '.'
      // An open menu (or the pill itself) has already claimed this Esc.
      if ((!esc && !stopKey) || e.defaultPrevented || e.isComposing) return
      const l = live.current
      if (l.dictating) {
        e.preventDefault()
        l.micCancel()
        setDictating(false)
        setCancelTick((n) => n + 1)
      } else if (l.generating) {
        e.preventDefault()
        l.stop()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [])

  const onSend = useCallback((text: string) => {
    if (!ready) {
      // Refusing keeps the draft in the box instead of erasing it behind a toast.
      notify(llm === 'loading' ? 'The model is still loading.' : 'Load the model first.')
      return false
    }
    return ask(text, LEVELS[effort.current] ?? 'balanced', webRef.current)
  }, [ready, llm, notify, ask])
  const onEffortChange = useCallback((e: string) => { effort.current = e }, [])
  const onCommand = useCallback((k: string) => (k === 'new' ? newChat() : k === 'unload' ? unload() : undefined), [newChat, unload])

  const transcribing = mic.transcribing
  const stopSignal = micStopSignal + cancelTick
  const pill = useMemo(() => (
    // Keeps the caret in the prompt when the pill is pressed; pointer and click events are unaffected.
    <span className="flex flex-none items-center gap-1.5" onMouseDown={(e) => e.preventDefault()}>
      <WarmTooltip content={web ? 'Internet access on' : 'Internet access off'} side="top" surfaceColor={INK} inkColor="#F1F1F3" size="sm">
        <button type="button" onClick={toggleWeb} role="switch" aria-checked={web} aria-label="Internet access"
          className={`grid size-9 place-items-center rounded-[10px] transition-[background-color,color,transform] duration-200 active:scale-95 ${web ? 'bg-[#1C1C1E] text-[#F1F1F3]' : 'bg-[rgba(28,28,30,0.06)] text-[#48484C] hover:bg-[rgba(28,28,30,0.1)]'}`}>
          <HugeiconsIcon icon={Globe02Icon} size={17} strokeWidth={1.7} />
        </button>
      </WarmTooltip>
      <VoicePill
        mode="toggle" reactive="simulated" getLevel={getMicLevel} stopSignal={stopSignal}
        disabled={transcribing}
        accentColor={INK} iconColor="#48484C" background="rgba(28,28,30,0.06)"
        size={36} shape="rounded" slideToCancel={false} showTime waveform
        ariaLabel={transcribing ? 'Transcribing' : 'Dictate'}
        onStart={() => { setDictating(true); micStart() }}
        onStop={({ reason }) => {
          setDictating(false)
          if (reason === 'external') return
          if (reason === 'escape' || reason === 'cancel' || reason === 'blur' || reason === 'unmount') micCancel()
          else micStop()
        }}
      />
    </span>
  ), [transcribing, stopSignal, getMicLevel, micStart, micStop, micCancel, web, toggleWeb])

  const placeholder = transcribing ? 'Transcribing…'
    : dictating || mic.recording ? 'Listening…'
    : ready ? 'Ask anything'
    : llm === 'loading' ? 'Loading the model…'
    : 'Load the model to start'

  return (
    <PromptBar
      width={672} radius={24}
      background="#ffffff" color={INK} menuBackground="#ffffff" sparkColor={MID_GRAY} sparkBoost={0}
      placeholder={placeholder}
      models={NONE}
      efforts={EFFORTS} defaultEffort="Balanced"
      onEffortChange={onEffortChange}
      sources={NONE}
      commands={COMMANDS}
      onCommand={onCommand}
      hidePlus
      busy={generating}
      onSend={onSend}
      onStop={stop}
      insert={transcript}
      dictationSlot={pill}
    />
  )
}

export const Composer = memo(ComposerView, sameInputs)
