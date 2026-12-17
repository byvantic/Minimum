import { useCallback, useEffect, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import SwipeToast from '@/components/SwipeToast'
import { useMinimum } from '@/app/useMinimum'
import { Header } from '@/app/Header'
import { Sidebar } from '@/app/Sidebar'
import { MessageView } from '@/app/MessageView'
import { Composer } from '@/app/Composer'
import { EmptyState } from '@/app/EmptyState'
import { SetupScreen } from '@/app/SetupScreen'
import { SettingsPanel } from '@/app/SettingsPanel'
import { quiet } from '@/app/styles'
import { send } from '@/lib/bridge'

const focusPrompt = () => document.querySelector<HTMLTextAreaElement>('textarea')?.focus({ preventScroll: true })

export default function App() {
  const m = useMinimum()
  const scroller = useRef<HTMLDivElement>(null)
  const stick = useRef(true)
  const [content, setContent] = useState<HTMLDivElement | null>(null)
  const [toastOpen, setToastOpen] = useState(false)

  // Messages that were already in a conversation when it opened appear without an entrance,
  // so reopening a long chat does not replay every animation. Later messages animate as usual.
  const [baseline, setBaseline] = useState({ id: m.chatId, n: m.messages.length })
  if (baseline.id !== m.chatId) setBaseline({ id: m.chatId, n: m.messages.length })

  // Follow the stream unless the reader has scrolled up. A ResizeObserver on the column scrolls in the
  // same frame the text grows (no flash of clipped text), and it also lands a freshly opened chat on its
  // latest message. Following is re-armed when a chat opens and whenever a reply starts.
  useEffect(() => { stick.current = true }, [m.chatId])
  useEffect(() => { if (m.generating) stick.current = true }, [m.generating])
  useEffect(() => {
    const el = scroller.current
    if (!el || !content) return
    stick.current = true
    const ro = new ResizeObserver(() => { if (stick.current) el.scrollTop = el.scrollHeight })
    ro.observe(content)
    return () => ro.disconnect()
  }, [content])

  useEffect(() => {
    if (m.toast) setToastOpen(true)
  }, [m.toast])

  // ⌘N starts a new conversation (the File menu normally handles it; this covers a key that reaches the page).
  const { newChat, load, unload } = m
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => { if (e.metaKey && e.key.toLowerCase() === 'n') { e.preventDefault(); newChat() } }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [newChat])

  // The prompt is always one keystroke away: focused at launch, on a new or opened chat, and when the
  // model finishes loading; typing anywhere else in the window starts typing into it.
  useEffect(() => { focusPrompt() }, [m.chatId])
  useEffect(() => { if (m.llm === 'loaded') focusPrompt() }, [m.llm])
  useEffect(() => {
    const onType = (e: KeyboardEvent) => {
      if (e.metaKey || e.ctrlKey || e.altKey || e.isComposing || e.defaultPrevented) return
      if (e.key.length !== 1 || e.key === ' ') return
      if ((e.target as HTMLElement | null)?.closest('textarea, input, select, [contenteditable]')) return
      const ta = document.querySelector<HTMLTextAreaElement>('textarea')
      if (ta && !ta.disabled) ta.focus({ preventScroll: true })
    }
    window.addEventListener('keydown', onType)
    return () => window.removeEventListener('keydown', onType)
  }, [])

  // Automation hook used by `Minimum --demo` for screenshots and smoke tests.
  const ask = m.ask
  useEffect(() => {
    ;(window as unknown as { __minimumTest: unknown }).__minimumTest = { load, ask, unload, newChat }
  }, [load, ask, unload, newChat])

  const onPick = useCallback((p: string) => { ask(p) }, [ask])

  // The top chrome row stands in for a title bar: pressing an empty part of it moves the window,
  // a double click zooms it. Controls inside it keep their clicks.
  useEffect(() => {
    const onDown = (e: MouseEvent) => {
      if (e.button !== 0) return
      const t = e.target as Element | null
      if (!t?.closest('[data-drag]') || t.closest('button, a, input, textarea, select, [role="switch"], [role="button"], [data-no-drag]')) return
      e.preventDefault()
      send(e.detail === 2 ? { cmd: 'zoom' } : { cmd: 'drag' })
    }
    window.addEventListener('mousedown', onDown)
    return () => window.removeEventListener('mousedown', onDown)
  }, [])

  // First launch: the setup screen stays up until the models are downloaded and checked. Once it has
  // shown "ready" it hands over and loads the model, so the first question can follow straight away.
  const [setupOpen, setSetupOpen] = useState<boolean | null>(null)
  useEffect(() => {
    if (!m.setup) return
    if (m.setup.phase !== 'ready') setSetupOpen(true)
    else setSetupOpen((open) => open ?? false)
  }, [m.setup])
  const finishSetup = useCallback(() => { setSetupOpen(false); load() }, [load])

  // Settings: the gear in the sidebar, or ⌘, (from the app menu or a key that reaches the page).
  const [settingsOpen, setSettingsOpen] = useState(false)
  const openSettings = useCallback(() => setSettingsOpen(true), [])
  const closeSettings = useCallback(() => setSettingsOpen(false), [])
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => { if (e.metaKey && e.key === ',') { e.preventDefault(); setSettingsOpen(true) } }
    window.addEventListener('keydown', onKey)
    ;(window as unknown as { __minimumSettings: () => void }).__minimumSettings = () => setSettingsOpen(true)
    return () => window.removeEventListener('keydown', onKey)
  }, [])
  useEffect(() => { if (setupOpen) setSettingsOpen(false) }, [setupOpen])

  const empty = m.messages.length === 0

  if (setupOpen === null) return <div data-drag="" className="h-full bg-ink" />
  if (setupOpen && m.setup) {
    return (
      <motion.div key="setup" className="h-full" initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ duration: 0.3 }}>
        <SetupScreen setup={m.setup} onDone={finishSetup} />
      </motion.div>
    )
  }

  return (
    <div className="flex h-full bg-ink">
      <Sidebar m={m} onOpenSettings={openSettings} />
      <div className="@container/main relative flex min-w-0 flex-1 flex-col">
        <header data-drag="" className="relative z-20 flex h-[52px] shrink-0 items-center border-b border-line px-6">
          <Header m={m} />
        </header>

        <div className="relative min-h-0 flex-1">
          <div ref={scroller}
            role="log" aria-label="Conversation" aria-live="polite" aria-relevant="additions" aria-busy={m.generating}
            onScroll={(e) => { const el = e.currentTarget; stick.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80 }}
            className="absolute inset-0 overflow-y-auto">
            <AnimatePresence mode="wait">
              {empty ? (
                <motion.div key={'empty' + m.chatId} className="h-full" exit={{ opacity: 0, y: -8 }} transition={{ duration: 0.16, ease: [0.22, 1, 0.36, 1] }}>
                  <EmptyState llm={m.llm} recording={m.mic.recording} transcribing={m.mic.transcribing} onPick={onPick} />
                </motion.div>
              ) : (
                <motion.div key={'chat' + m.chatId} ref={setContent}
                  initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.18 }}
                  className="mx-auto flex w-full max-w-[720px] flex-col px-6 pt-8 pb-8">
                  {m.messages.map((msg, i) => <MessageView key={msg.id} msg={msg} instant={i < baseline.n} phase={m.phase?.id === msg.id ? m.phase : undefined} />)}
                </motion.div>
              )}
            </AnimatePresence>
          </div>
          {/* Soft edges. Plain overlays instead of mask-image, which would force the whole
              scrolling surface through an offscreen pass on every streamed token. */}
          <div aria-hidden className="fade-top pointer-events-none absolute inset-x-0 top-0 z-10 h-4" />
          <div aria-hidden className="fade-bottom pointer-events-none absolute inset-x-0 bottom-0 z-10 h-6" />
        </div>

        <div className="mx-auto flex w-full max-w-[720px] shrink-0 flex-col items-center px-6 pt-2 pb-3">
          {/* A model the person chose that can't run here: say why, and where to switch back. */}
          {m.modelProblem && (
            <div role="alert" className="mb-2 flex w-[672px] max-w-full items-center justify-between gap-4 rounded-2xl bg-white/70 py-2.5 pr-3 pl-4 text-[13px] leading-5 text-dim shadow-[0_0_0_1px_rgba(28,28,30,0.07)]">
              <span className="min-w-0">{m.modelProblem}</span>
              <button type="button" onClick={openSettings} className={quiet}>Switch back to Minimum 1.0</button>
            </div>
          )}
          <Composer m={m} />
          <span aria-hidden={empty} className={`mt-2 h-4 text-[12px] leading-4 text-faint transition-opacity duration-300 ${empty ? 'opacity-0' : ''}`}>
            Answers are worked out on this Mac
          </span>
        </div>
      </div>

      <AnimatePresence>{settingsOpen && <SettingsPanel key="settings" onClose={closeSettings} modelName={m.model.name} modelSwitch={m.modelSwitch} problem={m.modelProblem} />}</AnimatePresence>

      <SwipeToast key={m.toast?.n ?? 0} open={toastOpen} onClose={() => setToastOpen(false)}
        title={m.toast?.text} background="#1C1C1E" color="#F1F1F3" fuseColor="rgba(241,241,243,0.5)"
        width={320} radius={16} duration={4200} fuse="bottom" closeButton
        className="data-[inline=false]:top-[88px]! data-[inline=false]:right-6! data-[inline=false]:bottom-auto!" />
    </div>
  )
}
