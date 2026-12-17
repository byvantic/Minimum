import { memo, useMemo, useState } from 'react'
import ActivityRibbon, { type ActivityPoint } from '@/components/ActivityRibbon'
import CallChip, { type CallChipStatus } from '@/components/CallChip'
import ContextMeter from '@/components/ContextMeter'
import SquishSwitch from '@/components/SquishSwitch'
import WarmTooltip, { WarmTooltipGroup } from '@/components/WarmTooltip'
import type { LlmState } from '@/lib/bridge'
import type { Minimum, TpsPoint } from './useMinimum'

const INK = '#1C1C1E'
const MID = '#8A8A8E'
const MIST = '#D2D2D6'
const SURFACE = '#F1F1F3'

/** Tokens in the hidden instructions plus the chat template around them (estimated from SystemPrompt.swift). */
const SYSTEM_EST = 190

const fmtInt = (v: number) => Math.round(v).toString()

/** Model identity and its load state. */
const Identity = memo(function Identity({
  llm, name, quant, bytes, context, loadSeconds,
}: { llm: LlmState; name: string; quant: string; bytes: number; context: number; loadSeconds: number | null }) {
  const busy = llm === 'loading' || llm === 'unloading'

  // A new chip for each load or unload, so the chip that finishes is the one that was running
  // and its check mark and wash can play instead of being swapped in already done.
  const [run, setRun] = useState(0)
  const [seen, setSeen] = useState(llm)
  if (seen !== llm) {
    setSeen(llm)
    if (busy) setRun((r) => r + 1)
  }

  const size = `${quant} · ${(bytes / 1e9).toFixed(1)} GB`
  const chip: { status: CallChipStatus; name: string; arg: string } =
    llm === 'loading' ? { status: 'running', name: 'Loading', arg: size }
    : llm === 'unloading' ? { status: 'running', name: 'Unloading', arg: 'freeing memory' }
    : llm === 'loaded' ? { status: 'done', name: 'Ready', arg: loadSeconds != null ? `loaded in ${loadSeconds.toFixed(1)}s` : 'in memory' }
    : { status: 'idle', name: 'Not loaded', arg: size }

  return (
    <div className="flex min-w-0 flex-1 flex-col justify-center gap-1">
      <div title={name} className="truncate font-display text-[15px] leading-5 text-text">{name}</div>
      <div className="flex min-w-0 items-center gap-2">
        <CallChip key={run} status={chip.status} name={chip.name} argument={chip.arg} className="shrink-0"
          expectedMs={llm === 'loading' ? 1800 : 600} size={24} radius={12}
          color={INK} surfaceColor={SURFACE} progressColor={INK} progressOpacity={0.08}
          doneColor={INK} errorColor={INK} showTimer={busy} icon="file" />
        <span className="min-w-0 truncate text-[12px] leading-4 text-faint">{(context / 1024).toFixed(0)}K context</span>
      </div>
    </div>
  )
})

/** Live tokens per second: just the number (the sparkline is switched off). */
const TpsRibbon = memo(function TpsRibbon({
  history, lastTps, generating,
}: { history: readonly TpsPoint[]; lastTps: number; generating: boolean }) {
  const data = useMemo<ActivityPoint[]>(() => {
    if (history.length < 2) {
      const v = generating ? 0 : lastTps
      return [{ label: 'idle', value: v }, { label: 'idle', value: v }]
    }
    const last = history.length - 1
    // Once the reply is over, the number settles on the figure for the whole reply.
    return history.map((s, i) => ({
      label: i === last ? 'now' : '',
      value: i === last && !generating && lastTps > 0 ? lastTps : s.v,
    }))
  }, [history, lastTps, generating])

  return (
    <ActivityRibbon variant="inline" data={data} fit rounded label="Tokens per second" unit="tok/s" color={INK}
      width={150} height={28} strokeWidth={1.5} formatValue={fmtInt}
      plotClassName="hidden" />
  )
})

/** Where the context window goes. Opens over the conversation, so the header never changes height. */
const ContextSlot = memo(function ContextSlot({
  prompt, reply, limit,
}: { prompt: number; reply: number; limit: number }) {
  const [open, setOpen] = useState(false)
  const items = useMemo(() => {
    const system = Math.min(SYSTEM_EST, prompt)
    return [
      { label: 'Instructions', tokens: system, color: MIST },
      { label: 'Conversation', tokens: Math.max(0, prompt - system), color: INK },
      { label: 'Reply and reasoning', tokens: reply, color: MID },
    ]
  }, [prompt, reply])

  return (
    <WarmTooltip content="Where the context window goes" side="bottom" surfaceColor={INK} inkColor={SURFACE} size="sm" disabled={open}
      className="@max-[700px]/main:hidden">
      <div className="relative z-20 h-10 w-[144px]">
        <div className="absolute right-0 top-0 z-30 w-[320px]">
          <ContextMeter compact items={items} limit={limit} title="Context" width={320} radius={16}
            color={INK} surfaceColor={SURFACE} segments={28} onOpenChange={setOpen} />
        </div>
      </div>
    </WarmTooltip>
  )
})

/** Load and unload. */
const PowerSwitch = memo(function PowerSwitch({
  llm, load, unload,
}: { llm: LlmState; load: () => void; unload: () => void }) {
  const busy = llm === 'loading' || llm === 'unloading'
  const on = llm === 'loaded' || llm === 'loading'
  const text = on ? 'Unload model' : 'Load model'

  return (
    <WarmTooltip content={on ? 'Unload and free its memory' : 'Load the model into memory'} side="bottom"
      surfaceColor={INK} inkColor={SURFACE} size="sm">
      <span className="flex shrink-0 items-center gap-3">
        <span className="w-[88px] whitespace-nowrap text-right text-[13px] font-medium leading-5 text-dim @max-[600px]/main:sr-only">{text}</span>
        <SquishSwitch checked={on} disabled={busy} ariaLabel={text}
          onChange={(v) => (v ? load() : unload())}
          trackColor="rgba(28,28,30,0.12)" trackOnColor={INK} thumbColor="#ffffff" thumbOnColor="#ffffff"
          width={40} height={24} />
      </span>
    </WarmTooltip>
  )
})

/**
 * Model identity, load / unload, context use and live tokens per second, on one centreline.
 * Fills a fixed-height row whose padding belongs to the caller. In a narrow window the sparkline, the
 * context meter and the switch label drop out, in that order; the breakpoints read the `main` container
 * of the pane that holds the header.
 */
function HeaderImpl({ m }: { m: Minimum }) {
  return (
    <WarmTooltipGroup>
      <div className="flex h-full w-full min-w-0 items-center gap-6">
        <Identity llm={m.llm} name={m.model.name} quant={m.model.quant} bytes={m.model.bytes}
          context={m.model.context} loadSeconds={m.loadSeconds} />
        <div className="flex shrink-0 items-center gap-6">
          <TpsRibbon history={m.tpsHistory} lastTps={m.lastTps} generating={m.generating} />
          <ContextSlot prompt={m.lastRun.prompt} reply={m.lastRun.reply} limit={m.model.context} />
          <PowerSwitch llm={m.llm} load={m.load} unload={m.unload} />
        </div>
      </div>
    </WarmTooltipGroup>
  )
}

// The app re-renders on every streamed token; the header only needs the few things it shows.
export const Header = memo(HeaderImpl, ({ m: a }, { m: b }) =>
  a.llm === b.llm && a.model === b.model && a.loadSeconds === b.loadSeconds
  && a.lastRun === b.lastRun && a.lastTps === b.lastTps && a.generating === b.generating
  && a.tpsHistory === b.tpsHistory && a.load === b.load && a.unload === b.unload)
