import ActivityRibbon, { type ActivityPoint } from '@/components/ActivityRibbon'
import CallChip, { type CallChipStatus } from '@/components/CallChip'
import ContextMeter from '@/components/ContextMeter'
import SquishSwitch from '@/components/SquishSwitch'
import WarmTooltip, { WarmTooltipGroup } from '@/components/WarmTooltip'
import type { Minimum } from './useMinimum'

const INK = '#1C1C1E'
const SURFACE = '#F1F1F3'

/** Model identity, load / unload, context use and live tokens per second. */
export function Header({ m }: { m: Minimum }) {
  const busy = m.llm === 'loading' || m.llm === 'unloading'
  const on = m.llm === 'loaded' || m.llm === 'loading'

  const chip: { status: CallChipStatus; name: string; arg: string } =
    m.llm === 'loading' ? { status: 'running', name: 'Loading', arg: `${m.model.quant} · ${(m.model.bytes / 1e9).toFixed(1)} GB` }
    : m.llm === 'unloading' ? { status: 'running', name: 'Unloading', arg: 'freeing memory' }
    : m.llm === 'loaded' ? { status: 'done', name: 'Ready', arg: m.loadSeconds != null ? `loaded in ${m.loadSeconds.toFixed(1)}s` : 'in memory' }
    : { status: 'idle', name: 'Not loaded', arg: `${m.model.quant} · ${(m.model.bytes / 1e9).toFixed(1)} GB` }

  const data: ActivityPoint[] = m.tpsHistory.length > 1
    ? m.tpsHistory.map((v, i) => ({ label: `${(i * 0.033 * 6).toFixed(1)}s`, value: Math.round(v * 10) / 10 }))
    : [{ label: 'idle', value: m.lastTps || 0 }, { label: 'idle', value: m.lastTps || 0 }]

  const system = 40
  const ctxItems = [
    { label: 'Instructions', tokens: m.usedTokens ? system : 0, color: '#8A8A8E' },
    { label: 'Conversation', tokens: Math.max(0, m.lastRun.prompt - system), color: '#303032' },
    { label: 'Last reply', tokens: m.lastRun.reply, color: INK },
  ]

  return (
    <WarmTooltipGroup>
      <div className="flex items-center gap-8 pt-3 pb-6">
        <div className="min-w-0 flex-1">
          <div className="truncate font-display text-[17px] leading-6 text-text">{m.model.name}</div>
          <div className="mt-1.5 flex items-center gap-2">
            <CallChip key={chip.status === 'running' ? chip.name : 'static'} status={chip.status} name={chip.name} argument={chip.arg}
              expectedMs={m.llm === 'loading' ? 1800 : 600} size={13} radius={10}
              color={INK} surfaceColor={SURFACE} progressColor={INK} progressOpacity={0.08}
              doneColor="#1C1C1E" errorColor="#1C1C1E" showTimer={busy} icon="file" />
            <span className="font-mono text-[11.5px] text-faint">{(m.model.context / 1024).toFixed(0)}K context</span>
          </div>
        </div>

        <WarmTooltip content="Where the context window goes" side="bottom" surfaceColor={INK} inkColor={SURFACE} size="sm">
          <span className="inline-flex">
            <ContextMeter items={ctxItems} limit={m.model.context} title="Context" width={200} radius={16}
              color={INK} surfaceColor={SURFACE} segments={28} />
          </span>
        </WarmTooltip>

        <div className="w-[208px] shrink-0 [&_*]:!tracking-[-0.02em]">
          <ActivityRibbon data={data} label="Tokens per second" unit="tok/s" color={INK}
            width={208} height={30} strokeWidth={1.5} showGrid={false} showDelta={false} rounded showRange={false}
            index={data.length - 1} formatValue={(v) => v.toFixed(1)} />
        </div>

        <WarmTooltip content={on ? 'Unload and free its memory' : 'Load the model into memory'} side="bottom"
          surfaceColor={INK} inkColor={SURFACE} size="sm">
          <span className="flex items-center gap-2.5">
            <span className="w-[92px] text-right text-[13px] font-medium text-dim">{on ? 'Unload model' : 'Load model'}</span>
            <SquishSwitch checked={on} disabled={busy} ariaLabel={on ? 'Unload model' : 'Load model'}
              onChange={(v) => (v ? m.load() : m.unload())}
              trackColor="rgba(28,28,30,0.12)" trackOnColor={INK} thumbColor="#ffffff" thumbOnColor="#ffffff"
              width={46} height={28} />
          </span>
        </WarmTooltip>
      </div>
    </WarmTooltipGroup>
  )
}
