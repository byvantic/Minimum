import { useEffect, useRef, useState, type ReactNode } from 'react'
import { motion } from 'motion/react'
import { HugeiconsIcon } from '@hugeicons/react'
import { Cancel01Icon, Delete02Icon } from '@hugeicons/core-free-icons'
import HoldButton from '@/components/HoldButton'
import SquishSwitch from '@/components/SquishSwitch'
import { onNative, send, type SettingsInfo } from '@/lib/bridge'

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

const quiet = 'h-8 shrink-0 rounded-[10px] bg-[rgba(28,28,30,0.06)] px-3 text-[13px] font-medium text-dim transition-[color,background-color,transform] duration-150 hover:bg-[rgba(28,28,30,0.1)] hover:text-text active:scale-[0.97] disabled:pointer-events-none disabled:opacity-50'

type Props = { onClose: () => void }

/** A small sheet over the window: the model on disk, how it starts, updates, and who made it. */
export function SettingsPanel({ onClose }: Props) {
  const [info, setInfo] = useState<SettingsInfo | null>(null)
  const [checking, setChecking] = useState(false)
  const panel = useRef<HTMLDivElement>(null)

  useEffect(() => {
    const off = onNative((e) => {
      if (e.type === 'settings') { const { type: _t, ...rest } = e; setInfo(rest) }
    })
    send({ cmd: 'settings' })
    return off
  }, [])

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
          <Row label="Minimum 1.0"
            detail={info ? (info.modelReady ? `Q4_K_S · ${gb(info.modelBytes)} on this Mac` : 'Not downloaded') : ' '}>
            {info?.modelReady && <button type="button" className={quiet} onClick={() => send({ cmd: 'revealModel' })}>Show in Finder</button>}
          </Row>
          <Row label="Load when Minimum opens" detail="Otherwise it loads with your first question.">
            <SquishSwitch checked={info?.loadAtLaunch ?? false} disabled={!info} ariaLabel="Load when Minimum opens"
              onChange={(on) => { setInfo((i) => i && { ...i, loadAtLaunch: on }); send({ cmd: 'setLoadAtLaunch', on }) }}
              trackColor="rgba(28,28,30,0.12)" trackOnColor={INK} thumbColor="#ffffff" thumbOnColor="#ffffff" width={40} height={24} />
          </Row>
          <div className="px-4 py-3">
            <HoldButton size="sm" holdTime={1500} radius={12} disabled={!info?.modelReady}
              onHold={() => window.setTimeout(() => { send({ cmd: 'deleteModel' }); onClose() }, 500)}
              backgroundColor="rgba(28,28,30,0.045)" fillColor={INK} textColor="#48484C" fillTextColor="#ffffff"
              icon={<HugeiconsIcon icon={Delete02Icon} size={15} />} doneLabel="Model deleted" glow={false} className="w-full">
              Hold to delete model
            </HoldButton>
            <p className="mt-2 px-1 text-[12px] leading-[18px] text-faint">
              Frees {info?.modelReady ? gb(info.modelBytes) : 'its space'}. Your conversations stay, and Minimum offers to download the model again next time.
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
