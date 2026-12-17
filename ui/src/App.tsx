import { useEffect, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import SwipeToast from '@/components/SwipeToast'
import { useMinimum } from '@/app/useMinimum'
import { Header } from '@/app/Header'
import { Sidebar } from '@/app/Sidebar'
import { MessageView } from '@/app/MessageView'
import { Composer } from '@/app/Composer'
import { EmptyState } from '@/app/EmptyState'

export default function App() {
  const m = useMinimum()
  const scroller = useRef<HTMLDivElement>(null)
  const stick = useRef(true)
  const [toastOpen, setToastOpen] = useState(false)

  // Follow the stream unless the reader has scrolled up.
  useEffect(() => {
    const el = scroller.current
    if (el && stick.current) el.scrollTo({ top: el.scrollHeight })
  }, [m.messages])

  useEffect(() => {
    if (m.toast) setToastOpen(true)
  }, [m.toast])

  // ⌘N starts a new conversation.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => { if (e.metaKey && e.key.toLowerCase() === 'n') { e.preventDefault(); m.newChat() } }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [m.newChat])

  // Automation hook used by `Minimum --demo` for screenshots and smoke tests.
  useEffect(() => {
    ;(window as unknown as { __minimumTest: unknown }).__minimumTest = { load: m.load, ask: m.ask, unload: m.unload, newChat: m.newChat }
  }, [m.load, m.ask, m.unload, m.newChat])

  const empty = m.messages.length === 0

  return (
    <div className="flex h-full bg-ink">
      <Sidebar m={m} />
      <div className="relative flex min-w-0 flex-1 flex-col">
        <div className="h-7 shrink-0" />
        <div className="w-full px-8">
          <Header m={m} />
        </div>
        <div className="h-px bg-line" />

        <div ref={scroller}
          onScroll={(e) => { const el = e.currentTarget; stick.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80 }}
          className="relative min-h-0 flex-1 overflow-y-auto [mask-image:linear-gradient(to_bottom,transparent,black_24px,black_calc(100%-24px),transparent)]">
          <AnimatePresence mode="wait">
            {empty ? (
              <motion.div key={'empty' + m.chatId} className="h-full" exit={{ opacity: 0, y: -12, filter: 'blur(8px)' }} transition={{ duration: 0.3 }}>
                <EmptyState m={m} onPick={(p) => m.ask(p)} />
              </motion.div>
            ) : (
              <motion.div key={'chat' + m.chatId} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}
                className="mx-auto flex w-full max-w-[720px] flex-col gap-8 px-0 pt-10 pb-12">
                {m.messages.map((msg) => <MessageView key={msg.id} msg={msg} />)}
              </motion.div>
            )}
          </AnimatePresence>
        </div>

        <div className="mx-auto flex w-full max-w-[720px] flex-col items-center pb-4">
          <Composer m={m} />
          <span className="mt-3 text-[11px] text-faint">Runs entirely on this Mac</span>
        </div>
      </div>

      <SwipeToast key={m.toast?.n ?? 0} open={toastOpen} onClose={() => setToastOpen(false)}
        title={m.toast?.text} background="#1C1C1E" color="#F1F1F3" fuseColor="rgba(247,247,245,0.5)"
        width={340} radius={14} duration={4200} fuse="bottom" closeButton />
    </div>
  )
}
