import { useEffect, useRef, useState, type ReactNode } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import { HugeiconsIcon } from '@hugeicons/react'
import { Cancel01Icon, Delete02Icon } from '@hugeicons/core-free-icons'
import HoldButton from '@/components/HoldButton'
import SquishSwitch from '@/components/SquishSwitch'
import StatusMark from '@/components/StatusMark'
import WakeSlider from '@/components/WakeSlider'
import { onNative, send, type SettingsInfo, type SwitchState, type TierId } from '@/lib/bridge'
import { ModelPicker } from './ModelPicker'
import { TierList } from './TierList'
import { pickable } from './tiers'
import { quiet } from './styles'

const INK = '#1C1C1E'
const ease = [0.22, 1, 0.36, 1] as const
const gb = (b: number) => `${(b / 1e9).toFixed(2)} GB`

function ago(ms: number) {
  const s = (Date.now() - ms) / 1000
  if (s < 60) return 'just now'
  if (s < 3600) return `${Math.round(s / 60)} min ago`
  if (s < 86400) return `${Math.round(s / 3600)} hr ago`
  const d = Math.round(s / 86400)
  return d === 1 ? 'yesterday' : `${d} days ago`
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="mt-6 first:mt-0">
      <h3 className="px-1 text-[12px] font-medium leading-5 text-faint">{title}</h3>
      <div className="mt-2 divide-y divide-line rounded-2xl bg-white/70 shadow-[0_0_0_1px_rgba(28,28,30,0.07)]">{children}</div>
    </section>
  )
}

function Row({ label, detail, children }: { label: ReactNode; detail?: ReactNode; children?: ReactNode }) {
  return (
    <div className="flex min-h-[56px] items-center gap-4 px-4 py-3">
      <div className="min-w-0 flex-1">
        <div className="text-[14px] leading-5 text-text">{label}</div>
        {detail && <div className="mt-0.5 text-[12px] leading-[18px] text-faint">{detail}</div>}
      </div>
      {children}
    </div>
  )
}

const mbps = (b: number) => `${(b / 1e6).toFixed(1)} MB/s`

type Props = {
  onClose: () => void
  /** The name Settings shows until the native side has answered. */
  modelName: string
  /** A model being switched to, kept by the app so it carries on when this sheet is closed. */
  modelSwitch: SwitchState | null
  /** Why the model that is active can't run, if it can't. */
  problem: string | null
}

/** What happens to the model in use when another size is chosen. */
type Way = 'replace' | 'keep' | 'fetch'

function wayLabel(w: Way, downloaded: boolean, current: string) {
  if (w === 'fetch') return 'Download only, switch later'
  if (w === 'keep') return downloaded ? `Switch, and keep ${current}` : `Download and switch, keep ${current}`
  return downloaded ? `Switch, and delete ${current}` : `Download and switch, delete ${current}`
}

function wayDetail(w: Way, to: string, downloaded: boolean, current: string) {
  if (w === 'fetch') return `${to} downloads beside ${current}, which stays in use. Then you can switch to it any time without waiting.`
  if (w === 'keep') return downloaded
    ? `Switches straight away. ${current} stays downloaded, so you can switch back without waiting.`
    : `Downloads ${to} while ${current} keeps working, then switches. ${current} stays downloaded.`
  return downloaded
    ? `Switches straight away, then deletes ${current} to free its space.`
    : `Downloads ${to} while ${current} keeps working, then switches and deletes ${current}.`
}

function WayRow({ on, label, onPick }: { on: boolean; label: string; onPick: () => void }) {
  return (
    <button type="button" role="radio" aria-checked={on} onClick={onPick}
      className={`flex w-full items-center gap-3 rounded-[10px] px-3 py-1.5 text-left text-[13px] leading-5 transition-colors ${on ? 'bg-[rgba(28,28,30,0.07)] text-text' : 'text-dim hover:bg-[rgba(28,28,30,0.04)]'}`}>
      <span aria-hidden className={`grid size-3.5 shrink-0 place-items-center rounded-full shadow-[inset_0_0_0_1.5px_rgba(28,28,30,0.35)] ${on ? 'shadow-[inset_0_0_0_1.5px_#1C1C1E]' : ''}`}>
        {on && <span className="size-1.5 rounded-full bg-text" />}
      </span>
      {label}
    </button>
  )
}

/** Switching the model: the new one downloads while the old one keeps working; Cancel keeps what has arrived. */
function SwitchProgress({ s, current }: { s: SwitchState; current: string }) {
  const pct = s.total ? Math.min(100, ((s.done ?? 0) / s.total) * 100) : 0
  const label =
    s.phase === 'downloading' ? `Downloading ${s.name} · ${Math.floor(pct)}%`
    : s.phase === 'verifying' ? 'Checking the download'
    : s.phase === 'checking' ? `Checking ${s.name}`
    : `Switching to ${s.name}`
  return (
    <div className="px-4 py-3">
      <div className="flex h-5 items-center justify-between gap-3 text-[13px] leading-5">
        <span className="flex min-w-0 items-center gap-2 text-text" aria-live="polite">
          <StatusMark status="running" progress={s.phase === 'downloading' ? pct / 100 : undefined} size={16} strokeWidth={1.75} color={INK} strike={false} />
          <span className="truncate">{label}</span>
        </span>
        <span className="shrink-0 tabular-nums text-faint">{s.phase === 'downloading' && s.speed ? mbps(s.speed) : ''}</span>
      </div>
      <div inert role="progressbar" aria-label="Model download" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.floor(pct)} className="mt-3">
        <WakeSlider value={pct} bars={40} height={20} restHeight={12} gap={3} fillColor={INK} trackColor="rgba(28,28,30,0.09)"
          glide={0.6} sensitivity={0.6} ariaLabel="Model download" />
      </div>
      <div className="mt-2 flex h-5 items-center justify-between text-[12px] leading-5 tabular-nums text-faint">
        <span>{s.total ? `${gb(Math.min(s.done ?? 0, s.total))} of ${gb(s.total)}` : ''}</span>
        {(s.phase === 'downloading' || s.phase === 'verifying') && (
          <button type="button" onClick={() => send({ cmd: 'cancelSwitch' })} className="rounded-md px-1.5 text-faint transition-colors hover:text-text">Cancel</button>
        )}
      </div>
      <p className="mt-1 text-[12px] leading-[18px] text-faint">
        {s.mode === 'fetch' ? `${current} stays in use. ${s.name} will be ready to switch to.`
          : s.mode === 'keep' ? `${current} keeps working until ${s.name} is ready, and stays downloaded.`
          : `${current} keeps working until ${s.name} is ready. Then ${current} is replaced and deleted.`}
      </p>
    </div>
  )
}

/** A small sheet over the window: the model on disk, how it starts, updates, and who made it. */
export function SettingsPanel({ onClose, modelName, modelSwitch, problem }: Props) {
  const [info, setInfo] = useState<SettingsInfo | null>(null)
  const [checking, setChecking] = useState(false)
  const [open, setOpen] = useState<'none' | 'find' | 'sizes'>('none')
  const [pick, setPick] = useState<TierId | null>(null)
  const [how, setHow] = useState<Way | null>(null)
  const [refused, setRefused] = useState<string | null>(null)
  // A switch error from before the sheet opened has already been shown as a message; it is not shown again.
  const [earlier] = useState(modelSwitch)
  const panel = useRef<HTMLDivElement>(null)

  useEffect(() => {
    const off = onNative((e) => {
      if (e.type === 'settings') { const { type: _t, ...rest } = e; setInfo(rest) }
      if (e.type === 'modelRefused') setRefused(e.message)
    })
    send({ cmd: 'settings' })
    return off
  }, [])

  const name = info?.modelName ?? modelName
  // More than one model on disk: the one in use and sizes kept beside it.
  const several = (info?.tiers.filter((t) => t.downloaded && !t.active).length ?? 0) > 0
  const switching = modelSwitch != null && ['downloading', 'verifying', 'checking', 'swapping'].includes(modelSwitch.phase)
  // The sheet shows the model that was switched to as soon as it is in place.
  useEffect(() => {
    if (modelSwitch?.phase === 'done') { setOpen('none'); setPick(null); setHow(null); send({ cmd: 'settings' }) }
    if (modelSwitch?.phase === 'fetched') send({ cmd: 'settings' })
  }, [modelSwitch?.phase])
  useEffect(() => { if (switching) setOpen('none') }, [switching])

  // Esc closes; focus moves into the sheet so the keyboard starts there.
  useEffect(() => {
    panel.current?.focus({ preventScroll: true })
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape' && !e.defaultPrevented) { e.preventDefault(); onClose() } }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onClose])

  const checkNow = () => {
    setChecking(true)
    send({ cmd: 'checkUpdates' })
    window.setTimeout(() => { setChecking(false); send({ cmd: 'settings' }) }, 2500)
  }

  return (
    <motion.div className="fixed inset-0 z-50 grid place-items-center p-6"
      initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.18 }}>
      <div aria-hidden onMouseDown={onClose} className="absolute inset-0 bg-[rgba(28,28,30,0.16)] backdrop-blur-[2px]" />
      <motion.div ref={panel} role="dialog" aria-modal="true" aria-labelledby="settings-title" tabIndex={-1}
        initial={{ opacity: 0, y: 10, scale: 0.985 }} animate={{ opacity: 1, y: 0, scale: 1 }} exit={{ opacity: 0, y: 6, scale: 0.99 }}
        transition={{ duration: 0.28, ease }}
        className="relative max-h-full w-full max-w-[460px] overflow-y-auto rounded-[22px] bg-panel p-5 shadow-[0_0_0_1px_rgba(28,28,30,0.08),0_24px_64px_-20px_rgba(0,0,0,0.35)] outline-none">
        <div className="mb-5 flex items-center justify-between">
          <h2 id="settings-title" className="px-1 font-display text-[20px] leading-7 tracking-[-0.02em] text-text">Settings</h2>
          <button type="button" onClick={onClose} aria-label="Close settings"
            className="grid size-8 place-items-center rounded-lg text-dim transition-[color,background-color,transform] hover:bg-black/[0.05] hover:text-text active:scale-95">
            <HugeiconsIcon icon={Cancel01Icon} size={15} strokeWidth={2} />
          </button>
        </div>

        <Section title="Model">
          <Row label={name || ' '}
            detail={problem ?? (info ? (info.modelReady ? `${[info.repo, info.quant].filter(Boolean).join(' · ')} · ${gb(info.modelBytes)} on this Mac` : 'Not downloaded') : ' ')}>
            {info?.modelReady && <button type="button" className={quiet} onClick={() => send({ cmd: 'revealModel' })}>Show in Finder</button>}
          </Row>
          <Row label="Load when Minimum opens" detail="Otherwise it loads with your first question.">
            <SquishSwitch checked={info?.loadAtLaunch ?? false} disabled={!info} ariaLabel="Load when Minimum opens"
              onChange={(on) => { setInfo((i) => i && { ...i, loadAtLaunch: on }); send({ cmd: 'setLoadAtLaunch', on }) }}
              trackColor="rgba(28,28,30,0.12)" trackOnColor={INK} thumbColor="#ffffff" thumbOnColor="#ffffff" width={40} height={24} />
          </Row>

          {switching && modelSwitch ? <SwitchProgress s={modelSwitch} current={name} /> : (
            <>
              {info && info.tiers.some((t) => t.available && !t.active) && (() => {
                // Another size: the one picked, else the one that suits this Mac, else the next that can be used.
                const others = info.tiers.filter((t) => !t.active && pickable(t))
                const to = others.find((t) => t.id === pick) ?? others.find((t) => t.suggested) ?? others[0]
                const suggested = info.tiers.find((t) => t.suggested && t.available)
                const gbMem = Math.round(info.memory / 2 ** 30)
                const here = info.tiers.filter((t) => t.downloaded)
                // What happens to the model in use. A model of the person's own is always replaced: Minimum keeps one of those at most.
                const ways: Way[] = !to ? [] : to.downloaded
                  ? (info.custom ? ['replace'] : ['keep', 'replace'])
                  : (info.custom ? ['fetch', 'replace'] : ['fetch', 'keep', 'replace'])
                const way: Way = how && ways.includes(how) ? how : (to?.downloaded && !info.custom ? 'keep' : 'replace')
                return (
                  <div>
                    <Row label={info.custom ? 'Use Minimum 1.0' : 'Model size'}
                      detail={[info.custom ? `Choose a size. Downloaded sizes switch straight away.`
                        : suggested?.active ? `${suggested.name} suits this Mac's ${gbMem} GB of memory.`
                        : suggested ? `${suggested.name} is recommended for this Mac's ${gbMem} GB of memory.` : '',
                        here.length > 1 ? `Downloaded: ${here.map((t) => t.id).join(', ')}.` : ''].filter(Boolean).join(' ') || undefined}>
                      <button type="button" className={quiet} aria-expanded={open === 'sizes'}
                        onClick={() => { setRefused(null); setOpen((o) => (o === 'sizes' ? 'none' : 'sizes')) }}>
                        {open === 'sizes' ? 'Close' : 'Change…'}
                      </button>
                    </Row>
                    <AnimatePresence initial={false}>
                      {open === 'sizes' && (
                        <motion.div key="sizes" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }}
                          transition={{ duration: 0.3, ease }} className="overflow-hidden px-4">
                          <div className="pb-4">
                            <TierList tiers={info.tiers} value={to?.id ?? null} size="bytes" markActive
                              onChange={(t) => { setRefused(null); setHow(null); if (!info.tiers.find((x) => x.id === t)?.active) setPick(t) }} />
                            {to && (
                              <div className="mt-4">
                                <div role="radiogroup" aria-label={`What to do with ${to.name}`} className="flex flex-col gap-0.5">
                                  {ways.map((w) => (
                                    <WayRow key={w} on={w === way} onPick={() => { setRefused(null); setHow(w) }}
                                      label={wayLabel(w, to.downloaded, name)} />
                                  ))}
                                </div>
                                <p className="px-1 pt-2 pb-2 text-[12px] leading-[18px] text-faint">{wayDetail(way, to.name, to.downloaded, name)}</p>
                                <HoldButton size="sm" holdTime={1000} radius={12}
                                  onHold={() => send(way === 'fetch' ? { cmd: 'fetchTier', tier: to.id } : { cmd: 'useTier', tier: to.id, mode: way })}
                                  backgroundColor="rgba(28,28,30,0.045)" fillColor={INK} textColor="#48484C" fillTextColor="#ffffff"
                                  doneLabel={to.downloaded ? 'Switching' : 'Starting the download'} glow={false} className="w-full">
                                  {way === 'fetch' ? `Hold to download ${to.name}` : to.downloaded ? `Hold to switch to ${to.name}` : `Hold to download and switch`}
                                </HoldButton>
                                {to.downloaded && (
                                  <div className="mt-2">
                                    <HoldButton size="sm" holdTime={1200} radius={12} onHold={() => send({ cmd: 'deleteTier', tier: to.id })}
                                      backgroundColor="transparent" fillColor={INK} textColor="#6E6E73" fillTextColor="#ffffff"
                                      icon={<HugeiconsIcon icon={Delete02Icon} size={14} />} doneLabel="Deleted" glow={false} className="w-full">
                                      Hold to delete {to.name} · frees {gb(to.bytes ?? 0)}
                                    </HoldButton>
                                  </div>
                                )}
                              </div>
                            )}
                            {refused && <p role="alert" className="mt-2 px-1 text-[13px] leading-5 text-dim">{refused}</p>}
                          </div>
                        </motion.div>
                      )}
                    </AnimatePresence>
                  </div>
                )
              })()}
              <div>
                <Row label="Use a different model" detail="Paste a Hugging Face link. It replaces the model in use.">
                  <button type="button" className={quiet} aria-expanded={open === 'find'} disabled={!info}
                    onClick={() => { setRefused(null); setOpen((o) => (o === 'find' ? 'none' : 'find')) }}>
                    {open === 'find' ? 'Close' : 'Choose…'}
                  </button>
                </Row>
                <AnimatePresence initial={false}>
                  {open === 'find' && (
                    <motion.div key="find" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }}
                      transition={{ duration: 0.3, ease }} className="overflow-hidden px-4">
                      <div className="pb-4"><ModelPicker mode="settings" replaces={name} /></div>
                    </motion.div>
                  )}
                </AnimatePresence>
              </div>
              {modelSwitch?.phase === 'error' && modelSwitch !== earlier && modelSwitch.message && (
                <p role="alert" className="px-4 py-3 text-[13px] leading-5 text-dim">{modelSwitch.message}</p>
              )}
            </>
          )}

          <div className="px-4 py-3">
            <HoldButton size="sm" holdTime={1500} radius={12} disabled={!info?.modelReady || switching}
              onHold={() => window.setTimeout(() => { send({ cmd: 'deleteModel' }); onClose() }, 500)}
              backgroundColor="rgba(28,28,30,0.045)" fillColor={INK} textColor="#48484C" fillTextColor="#ffffff"
              icon={<HugeiconsIcon icon={Delete02Icon} size={15} />} doneLabel={several ? 'Models deleted' : 'Model deleted'} glow={false} className="w-full">
              {several ? 'Hold to delete all models' : 'Hold to delete model'}
            </HoldButton>
            <p className="mt-2 px-1 text-[12px] leading-[18px] text-faint">
              Frees {info?.modelReady ? gb(info.allBytes ?? info.modelBytes) : 'its space'}. Your conversations stay, and Minimum offers to download a model again next time.
            </p>
          </div>
        </Section>

        <Section title="Updates">
          <Row label={`Version ${info?.version ?? ''}`}
            detail={info?.lastCheck ? `Last checked ${ago(info.lastCheck)}` : 'Not checked yet'}>
            <button type="button" className={quiet} disabled={!info?.canUpdate || checking} onClick={checkNow}>
              {checking ? 'Checking…' : 'Check now'}
            </button>
          </Row>
          <Row label="Check for updates automatically" detail="Once a day. Updates install only when you say so.">
            <SquishSwitch checked={info?.autoUpdates ?? false} disabled={!info?.canUpdate} ariaLabel="Check for updates automatically"
              onChange={(on) => { setInfo((i) => i && { ...i, autoUpdates: on }); send({ cmd: 'setAutoUpdates', on }) }}
              trackColor="rgba(28,28,30,0.12)" trackOnColor={INK} thumbColor="#ffffff" thumbOnColor="#ffffff" width={40} height={24} />
          </Row>
        </Section>

        <p className="mt-6 px-1 text-center text-[12px] leading-5 text-faint">
          Made by Vantic in Australia ·{' '}
          <a href="https://vantic.com.au" target="_blank" rel="noreferrer" className="text-dim underline decoration-black/20 underline-offset-[3px] hover:text-text">vantic.com.au</a>
        </p>
      </motion.div>
    </motion.div>
  )
}
