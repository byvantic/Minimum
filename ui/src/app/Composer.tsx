import { useRef } from 'react'
import PromptBar from '@/components/PromptBar'
import VoicePill from '@/components/VoicePill'
import type { Minimum } from './useMinimum'

const INK = '#1C1C1E'
const TEMPS: Record<string, number> = { Precise: 0.3, Balanced: 0.7, Creative: 1.0 }

/** The React Bits PromptBar, with a VoicePill driven by the native microphone and whisper. */
export function Composer({ m }: { m: Minimum }) {
  const ready = m.llm === 'loaded'
  const effort = useRef('Balanced')

  return (
    <PromptBar
      width={720} radius={22}
      background="#ffffff" color={INK} menuBackground="#ffffff" sparkColor="#6b6b70" sparkBoost={0}
      placeholder={ready ? 'Ask anything' : m.llm === 'loading' ? 'Loading the model…' : 'Load the model to start'}
      models={[]}
      efforts={['Precise', 'Balanced', 'Creative']} defaultEffort="Balanced"
      onEffortChange={(e) => { effort.current = e }}
      sources={[]}
      commands={[
        { key: 'new', name: '/new', description: 'Start a new conversation' },
        { key: 'unload', name: '/unload', description: 'Unload the model and free its memory' },
      ]}
      onCommand={(k) => (k === 'new' ? m.newChat() : k === 'unload' ? m.unload() : undefined)}
      hidePlus
      busy={m.generating}
      onSend={(text) => {
        if (!ready) { m.notify('Load the model first.'); return }
        m.ask(text, TEMPS[effort.current] ?? 0.7)
      }}
      onStop={m.stop}
      insert={m.transcript}
      dictationSlot={
        <VoicePill
          mode="toggle" reactive="simulated" level={m.mic.level} stopSignal={m.micStopSignal}
          disabled={m.mic.transcribing}
          accentColor={INK} iconColor="#48484C" background="rgba(28,28,30,0.06)"
          size={36} shape="rounded" slideToCancel={false} showTime waveform
          ariaLabel={m.mic.transcribing ? 'Transcribing' : 'Dictate'}
          onStart={() => m.micStart()}
          onStop={({ reason }) => {
            if (reason === 'external') return
            if (reason === 'escape' || reason === 'cancel' || reason === 'blur' || reason === 'unmount') m.micCancel()
            else m.micStop()
          }}
        />
      }
    />
  )
}
