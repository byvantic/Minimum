import { memo, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import { HugeiconsIcon } from '@hugeicons/react'
import { Delete02Icon, PencilEdit02Icon, Settings02Icon } from '@hugeicons/core-free-icons'
import HoldButton from '@/components/HoldButton'
import SwipeRow from '@/components/SwipeRow'
import WarmTooltip, { WarmTooltipGroup } from '@/components/WarmTooltip'
// The brand lockup (drip "m" + "inimum"), tight-cropped. Never recoloured.
import lockup from '@/assets/lockup.svg'
import type { Conversation, Minimum } from './useMinimum'

const INK = '#1C1C1E'
const EASE = [0.22, 1, 0.36, 1] as const

function group(chats: Conversation[]) {
  const day = 86_400_000
  const start = new Date(); start.setHours(0, 0, 0, 0)
  const t = start.getTime()
  const buckets: [string, Conversation[]][] = [['Today', []], ['Yesterday', []], ['This week', []], ['Earlier', []]]
  for (const c of chats) {
    const i = c.updatedAt >= t ? 0 : c.updatedAt >= t - day ? 1 : c.updatedAt >= t - 6 * day ? 2 : 3
    buckets[i][1].push(c)
  }
  return buckets.filter(([, list]) => list.length)
}

/**
 * Shared by every row. The SwipeRow's own shadows and rings are neutralised so rows stay flat on
 * the panel (they would otherwise become floating cards once light-dark() resolves); the title
 * sits on the same 8px inset as the group labels; the white active pill eases in and out.
 */
const ROW_BASE =
  '[&>div]:after:shadow-none! [&>div>div:last-of-type]:px-2! ' +
  '[&>div]:[transition:background-color_160ms_ease] [&>div>div]:[transition:background-color_160ms_ease]'
const ROW_IDLE = `${ROW_BASE} shadow-none! hover:[--sr-row:#E9E9EB]!`
const ROW_ACTIVE = `${ROW_BASE} shadow-[0_0_0_1px_rgba(28,28,30,0.08),0_1px_2px_rgba(28,28,30,0.06)]!`

type ChatRowProps = {
  id: string
  title: string
  active: boolean
  index: number
  onOpen: (id: string) => void
  onDelete: (id: string) => void
}

const ChatRow = memo(function ChatRow({ id, title, active, index, onOpen, onDelete }: ChatRowProps) {
  const actions = useMemo(
    () => [{ id: 'delete', label: 'Delete', dismiss: true, icon: <HugeiconsIcon icon={Delete02Icon} size={16} />, onSelect: () => onDelete(id) }],
    [id, onDelete],
  )
  return (
    <motion.div
      layout="position" layoutDependency={index}
      initial={{ opacity: 0, height: 0, overflow: 'hidden' }}
      animate={{ opacity: 1, height: 'auto', transitionEnd: { overflow: 'visible' } }}
      exit={{ opacity: 0, height: 0, overflow: 'hidden' }}
      transition={{ duration: 0.25, ease: EASE }}
    >
      <SwipeRow height={32} radius={8} actionWidth={64} direction="left" fullSwipe
        rowColor={active ? '#ffffff' : '#F1F1F3'} textColor={INK} drawerColor="#F1F1F3" actionColor={INK}
        actions={actions} label={title} className={active ? ROW_ACTIVE : ROW_IDLE}>
        <button onClick={() => onOpen(id)} aria-current={active ? 'true' : undefined}
          className={`min-w-0 flex-1 truncate text-left text-[13px] leading-5 ${active ? 'font-medium text-text' : 'text-dim hover:text-text'}`}>
          {title}
        </button>
      </SwipeRow>
    </motion.div>
  )
})

function SidebarImpl({ m, onOpenSettings }: { m: Minimum; onOpenSettings: () => void }) {
  const { chats, chatId, newChat, openChat, deleteChat, deleteAll } = m
  const groups = useMemo(() => group(chats), [chats])

  // deleteAll empties the list in the same tick, which would disable the button while it is still
  // showing its "All deleted" confirmation. Keep it enabled until that confirmation has played out.
  const [swept, setSwept] = useState(false)
  const sweepTimer = useRef(0)
  useEffect(() => () => window.clearTimeout(sweepTimer.current), [])
  const onHold = useCallback(() => {
    setSwept(true)
    deleteAll()
    window.clearTimeout(sweepTimer.current)
    sweepTimer.current = window.setTimeout(() => setSwept(false), 1100)
  }, [deleteAll])

  return (
    // One 52px chrome row shared with the main header (centreline y=26). The window's traffic lights
    // sit at its left (x 20–72, placed natively), so the lockup starts after them.
    <aside aria-label="Conversations" className="flex h-full w-[256px] shrink-0 flex-col border-r border-line bg-panel">
      <WarmTooltipGroup>
        <div data-drag="" className="flex h-[52px] shrink-0 items-center justify-between pl-[92px] pr-3">
          <img src={lockup} alt="minimum" draggable={false} className="h-5 w-auto -translate-y-px select-none" />
          <WarmTooltip content="New conversation" shortcut="⌘N" side="bottom" surfaceColor={INK} inkColor="#F1F1F3" size="sm">
            <button onClick={newChat} aria-label="New conversation"
              className="grid size-8 place-items-center rounded-lg text-dim transition-[color,background-color,transform] hover:bg-black/[0.05] hover:text-text active:scale-95">
              <HugeiconsIcon icon={PencilEdit02Icon} size={16} strokeWidth={1.8} />
            </button>
          </WarmTooltip>
        </div>
      </WarmTooltipGroup>

      <div className="min-h-0 flex-1 overflow-y-auto px-3 pt-0 pb-4 [mask-image:linear-gradient(to_bottom,black_calc(100%-16px),transparent)]">
        {groups.length === 0 && (
          <p className="px-2 pt-2 text-[13px] leading-5 text-faint">Conversations appear here. They are saved on this Mac only.</p>
        )}
        {groups.map(([name, list]) => (
          <div key={name} className="mb-4 last:mb-0">
            <div className="flex h-6 items-center px-2 text-[12px] font-medium text-faint">{name}</div>
            <div className="flex flex-col gap-1">
              <AnimatePresence initial={false}>
                {list.map((c, i) => (
                  <ChatRow key={c.id} id={c.id} title={c.title} active={c.id === chatId} index={i} onOpen={openChat} onDelete={deleteChat} />
                ))}
              </AnimatePresence>
            </div>
          </div>
        ))}
      </div>

      {/* Footer: Settings at the left, then hold-to-delete-all, both 36px tall on the same grey surface. */}
      <WarmTooltipGroup>
        <div className="flex shrink-0 items-center gap-2 border-t border-line p-3">
          <WarmTooltip content="Settings" shortcut="⌘," side="top" surfaceColor={INK} inkColor="#F1F1F3" size="sm">
            <button type="button" onClick={onOpenSettings} aria-label="Settings"
              className="grid size-9 shrink-0 place-items-center rounded-[12px] bg-[rgba(28,28,30,0.045)] text-dim transition-[color,background-color,transform] duration-150 hover:bg-[rgba(28,28,30,0.08)] hover:text-text active:scale-95">
              <HugeiconsIcon icon={Settings02Icon} size={16} strokeWidth={1.8} />
            </button>
          </WarmTooltip>
          <HoldButton size="sm" holdTime={1500} radius={12} onHold={onHold} disabled={chats.length === 0 && !swept}
            backgroundColor="rgba(28,28,30,0.045)" fillColor="#1C1C1E" textColor="#48484C" fillTextColor="#ffffff"
            icon={<HugeiconsIcon icon={Delete02Icon} size={15} />} doneLabel="All deleted" resetAfter={900} glow={false}
            className="min-w-0 flex-1">
            Hold to delete all
          </HoldButton>
        </div>
      </WarmTooltipGroup>
    </aside>
  )
}

// The parent passes the whole `m`, which changes on every streamed token. The sidebar only depends on
// the conversation list and its (stable) callbacks, so skip re-rendering unless one of those changed.
export const Sidebar = memo(
  SidebarImpl,
  (a, b) =>
    a.onOpenSettings === b.onOpenSettings && a.m.chats === b.m.chats && a.m.chatId === b.m.chatId && a.m.newChat === b.m.newChat &&
    a.m.openChat === b.m.openChat && a.m.deleteChat === b.m.deleteChat && a.m.deleteAll === b.m.deleteAll,
)
