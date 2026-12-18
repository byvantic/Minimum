import type { TierId, TierInfo } from '@/lib/bridge'
import { pickable } from './tiers'

const gb = (b: number) => `${(b / 1e9).toFixed(2)} GB`

type Props = {
  tiers: TierInfo[]
  value: TierId | null
  onChange: (t: TierId) => void
  /** `download`: what the setup screen would fetch (the speech model too). `bytes`: the model alone, as a switch in Settings fetches. */
  size: 'download' | 'bytes'
  /** Settings marks the size that is installed; the setup screen has none installed yet. */
  markActive?: boolean
}

/**
 * Minimum 1.0's sizes, T to XL, as one radio group in the same rows as the file list of "Use your own model".
 * The size that suits this Mac is marked Recommended; one without a model yet says so and can't be chosen.
 */
export function TierList({ tiers, value, onChange, size, markActive = false }: Props) {
  return (
    <div role="radiogroup" aria-label="Model size" className="flex w-full flex-col gap-1 text-left">
      {tiers.map((t) => {
        const on = t.id === value
        const can = pickable(t)
        const bytes = size === 'download' ? t.download : t.bytes
        return (
          <button key={t.id} type="button" role="radio" aria-checked={on} disabled={!can} onClick={() => onChange(t.id)}
            className={`flex w-full items-center gap-3 rounded-[12px] px-3 py-2.5 text-left transition-colors disabled:opacity-50 ${on ? 'bg-[rgba(28,28,30,0.09)]' : 'hover:bg-[rgba(28,28,30,0.05)]'}`}>
            <span aria-hidden className={`grid size-4 shrink-0 place-items-center rounded-full shadow-[inset_0_0_0_1.5px_rgba(28,28,30,0.35)] ${on ? 'shadow-[inset_0_0_0_1.5px_#1C1C1E]' : ''}`}>
              {on && <span className="size-2 rounded-full bg-text" />}
            </span>
            <span className="min-w-0 flex-1">
              <span className="block truncate text-[13px] leading-5 text-text">
                {t.name}
                {markActive && t.active ? <span className="ml-2 text-faint">In use</span>
                  : markActive && t.downloaded ? <span className="ml-2 text-faint">Downloaded</span>
                  : t.suggested && t.available ? <span className="ml-2 text-faint">Recommended</span> : null}
              </span>
              <span className="block text-[12px] leading-[18px] text-faint">{t.note || t.blurb}</span>
            </span>
            <span className="shrink-0 text-[12px] tabular-nums text-faint">{t.available && bytes ? gb(bytes) : 'Coming soon'}</span>
          </button>
        )
      })}
    </div>
  )
}
