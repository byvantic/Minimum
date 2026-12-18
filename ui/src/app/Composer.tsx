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
  a.llm === b.llm && a.generating === b.generating && a.model.thinking === b.model.thinking &&
  a.mic.recording === b.mic.recording && a.mic.transcribing === b.mic.transcribing &&
  a.transcript === b.transcript && a.liveTranscript === b.liveTranscript && a.micStopSignal === b.micStopSignal &&
  a.ask === b.ask && a.stop === b.stop && a.notify === b.notify &&
  a.newChat === b.newChat && a.unload === b.unload &&
  a.micStart === b.micStart && a.micStop === b.micStop && a.micCancel === b.micCancel &&
  a.getMicLevel === b.getMicLevel
)

/** The React Bits PromptBar, with a VoicePill driven by the native microphone and whisper. */
function ComposerView({ m }: { m: Minimum }) {
  const { llm, generating, mic, transcript, liveTranscript, micStopSignal, getMicLevel, ask, stop, notify, newChat, unload, micStart, micStop, micCancel } = m
  // A model that doesn't think answers every level the same way, so its level is shown as fixed instead of offered.
  const thinks = m.model.thinking
  const effort = useRef('Balanced')
  const [dictating, setDictating] = useState(false)
  const [cancelTick, setCancelTick] = useState(0)
  // Web access, on unless switched off; remembered between launches and sent with every message.
  const [web, setWeb] = useState(() => localStorage.getItem('minimum.web') !== 'off')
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

  // Sending works whatever the model's state: if it isn't loaded, the question loads it and waits.
  const onSend = useCallback((text: string) => {
    if (llm === 'unloading') {
      // Refusing keeps the draft in the box instead of erasing it behind a toast.
      notify('The model is unloading. Send again in a moment.')
      return false
    }
    return ask(text, LEVELS[effort.current] ?? 'balanced', webRef.current)
  }, [llm, notify, ask])
  const onEffortChange = useCallback((e: string) => { effort.current = e }, [])
  const onCommand = useCallback((k: string) => (k === 'new' ? newChat() : k === 'unload' ? unload() : undefined), [newChat, unload])

  const transcribing = mic.transcribing
  const stopSignal = micStopSignal + cancelTick
  const pill = useMemo(() => (
    // Keeps the caret in the prompt when the pill is pressed; pointer and click events are unaffected.
    <span className="flex flex-none items-center gap-2" onMouseDown={(e) => e.preventDefault()}>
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
      <WarmTooltip content={web ? 'Web access on' : 'Web access off'} side="top" surfaceColor={INK} inkColor="#F1F1F3" size="sm">
        <button type="button" onClick={toggleWeb} role="switch" aria-checked={web} aria-label="Web access"
          className="relative grid size-9 place-items-center rounded-[10px] bg-[rgba(28,28,30,0.06)] text-[#48484C] shadow-[inset_0_0_0_1px_rgba(72,72,76,0.08),0_1px_2px_rgb(0_0_0/8%),0_6px_16px_-6px_rgb(0_0_0/16%)] transition-[background-color,transform] duration-200 hover:bg-[rgba(28,28,30,0.1)] active:scale-95">
          <HugeiconsIcon icon={Globe02Icon} size={17} strokeWidth={1.7} />
          {/* Off: a slash drawn across the globe, with a hairline of the button's grey cutting it out. */}
          <span aria-hidden
            className={`pointer-events-none absolute left-1/2 top-1/2 h-[1.7px] w-[22px] -translate-x-1/2 -translate-y-1/2 rotate-45 rounded-full bg-current shadow-[0_0_0_1.5px_#F0F0F1] transition-transform duration-200 ease-[cubic-bezier(0.23,1,0.32,1)] ${web ? 'scale-x-0' : 'scale-x-100'}`} />
        </button>
      </WarmTooltip>
    </span>
  ), [transcribing, stopSignal, getMicLevel, micStart, micStop, micCancel, web, toggleWeb])

  const placeholder = transcribing ? 'Transcribing…'
    : dictating || mic.recording ? 'Listening…'
    : llm === 'loading' ? 'Loading the model…'
    : 'Ask anything'

  return (
    <PromptBar
      width={672} radius={24}
      background="#ffffff" color={INK} menuBackground="#ffffff" sparkColor={MID_GRAY} sparkBoost={0}
      placeholder={placeholder}
      models={NONE}
      efforts={EFFORTS} defaultEffort="Balanced"
      lockedEffort={thinks ? undefined : 'Set at default'}
      lockedEffortHint="This model answers directly, without thinking first, so its response style can't be changed."
      onEffortChange={onEffortChange}
      sources={NONE}
      commands={COMMANDS}
      onCommand={onCommand}
      hidePlus
      busy={generating}
      onSend={onSend}
      onStop={stop}
      insert={transcript}
      live={liveTranscript}
      dictationSlot={pill}
    />
  )
}

export const Composer = memo(ComposerView, sameInputs)
