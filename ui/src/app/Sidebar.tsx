import { AnimatePresence, motion } from 'motion/react'
import { HugeiconsIcon } from '@hugeicons/react'
import { Delete02Icon, PencilEdit02Icon } from '@hugeicons/core-free-icons'
import HoldButton from '@/components/HoldButton'
import SwipeRow from '@/components/SwipeRow'
import WarmTooltip, { WarmTooltipGroup } from '@/components/WarmTooltip'
import wordmark from '@/assets/wordmark.svg'
import type { Conversation, Minimum } from './useMinimum'

const INK = '#1C1C1E'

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

export function Sidebar({ m }: { m: Minimum }) {
  const groups = group(m.chats)
  return (
    <aside className="flex h-full w-[256px] shrink-0 flex-col border-r border-line bg-panel">
      {/* clear of the traffic lights */}
      <div className="h-[38px] shrink-0" />
      <WarmTooltipGroup>
        <div className="flex h-12 items-center justify-between pl-5 pr-3 pb-1">
          <img src={wordmark} alt="minimum" draggable={false} className="h-[19px] w-auto select-none" />
          <WarmTooltip content="New conversation" shortcut="⌘N" side="bottom" surfaceColor={INK} inkColor="#F1F1F3" size="sm">
            <button onClick={m.newChat} aria-label="New conversation"
              className="grid size-8 place-items-center rounded-[10px] text-dim transition-colors hover:bg-black/[0.05] hover:text-text active:scale-95">
              <HugeiconsIcon icon={PencilEdit02Icon} size={17} strokeWidth={1.8} />
            </button>
          </WarmTooltip>
        </div>
      </WarmTooltipGroup>

      <div className="min-h-0 flex-1 overflow-y-auto px-3 pt-2 pb-4">
        {groups.length === 0 && (
          <p className="px-2 pt-4 text-[13px] leading-relaxed text-faint">Conversations appear here. They are saved on this Mac only.</p>
        )}
        {groups.map(([name, list]) => (
          <div key={name} className="mb-4">
            <div className="px-2 pb-1 pt-2 text-[11.5px] font-medium text-faint">{name}</div>
            <div className="flex flex-col gap-0.5">
              <AnimatePresence initial={false}>
                {list.map((c) => {
                  const active = c.id === m.chatId
                  return (
                    <motion.div key={c.id} layout initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }}
                      exit={{ opacity: 0, height: 0 }} transition={{ duration: 0.25, ease: [0.22, 1, 0.36, 1] }}>
                      <SwipeRow height={34} radius={9} actionWidth={64} direction="left" fullSwipe
                        rowColor={active ? '#ffffff' : '#F1F1F3'} textColor={INK} drawerColor="#F1F1F3" actionColor="#1C1C1E"
                        actions={[{ id: 'delete', label: 'Delete', dismiss: true, icon: <HugeiconsIcon icon={Delete02Icon} size={16} />, onSelect: () => m.deleteChat(c.id) }]}
                        label={c.title} className={`[&>div:last-of-type]:!shadow-none ${active ? '[&>div:last-of-type]:!shadow-[0_0_0_1px_rgba(28,28,30,0.08),0_1px_2px_rgba(28,28,30,0.06)]' : ''}`}>
                        <button onClick={() => m.openChat(c.id)}
                          className={`min-w-0 flex-1 truncate text-left text-[13px] ${active ? 'font-medium text-text' : 'text-dim hover:text-text'}`}>
                          {c.title}
                        </button>
                      </SwipeRow>
                    </motion.div>
                  )
                })}
              </AnimatePresence>
            </div>
          </div>
        ))}
      </div>

      <div className="p-3">
        <HoldButton size="sm" holdTime={1500} radius={12} onHold={m.deleteAll} disabled={m.chats.length === 0}
          backgroundColor="rgba(28,28,30,0.045)" fillColor="#1C1C1E" textColor="#48484C" fillTextColor="#ffffff"
          icon={<HugeiconsIcon icon={Delete02Icon} size={15} />} doneLabel="All deleted" resetAfter={900} glow={false}
          className="w-full">
          Hold to delete all
        </HoldButton>
      </div>
    </aside>
  )
}
