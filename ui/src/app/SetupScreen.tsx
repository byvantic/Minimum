import { useEffect, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import lockup from '@/assets/lockup.svg'
import StatusMark from '@/components/StatusMark'
import WakeSlider from '@/components/WakeSlider'
import { onNative, send, type SetupState, type TierId } from '@/lib/bridge'
import { ModelPicker } from './ModelPicker'
import { TierList } from './TierList'
import { pickable } from './tiers'

const ease = [0.22, 1, 0.36, 1] as const

const gb = (b: number) => `${(b / 1e9).toFixed(2)} GB`
const mbps = (b: number) => `${(b / 1e6).toFixed(1)} MB/s`
function timeLeft(s: number) {
  if (!Number.isFinite(s) || s <= 0) return ''
  if (s < 60) return `${Math.max(1, Math.round(s / 5) * 5)} sec left`
  const m = Math.round(s / 60)
  return m < 60 ? `${m} min left` : `${Math.floor(m / 60)} hr ${m % 60} min left`
}

type Props = {
  setup: SetupState
  /** Called once the models are in place and the "ready" moment has been shown. */
  onDone: () => void
}

/**
 * First launch: Minimum needs its model before it can do anything. One screen asks for the download,
 * shows its progress (bytes, speed, time left), survives a pause or a dropped connection, and hands
 * over to the app once the files have passed their fingerprint check.
 */
export function SetupScreen({ setup, onDone }: Props) {
  const { phase, done, total, speed = 0, eta, message, free, model = 'Minimum 1.0 S', custom = false, tiers = [], memory = 0 } = setup
  const pct = total > 0 ? Math.min(100, (done / total) * 100) : 0
  const started = done > 0
  const [requested, setRequested] = useState(false)
  const downloading = phase === 'downloading' || phase === 'verifying'
  const busy = downloading || (requested && phase === 'needed')
  // Why a choice couldn't start (not enough space, a download already running...), in the native side's words.
  const [refusal, setRefusal] = useState<string | null>(null)
  useEffect(() => onNative((e) => { if (e.type === 'modelRefused') { setRequested(false); setRefusal(e.message) } }), [])
  useEffect(() => { if (downloading) setRefusal(null) }, [downloading])
  // "Use your own model": a link to paste, instead of the Minimum 1.0 download.
  const [choosing, setChoosing] = useState(false)
  useEffect(() => { if (phase === 'downloading' || phase === 'ready') setChoosing(false) }, [phase])
  // With the picker open it shows a refusal itself, in place; shown here too it would say the same thing twice.
  const notice = choosing ? message : (refusal ?? message)

  // The command is in flight until the first progress event; a pause or an error ends it.
  useEffect(() => { if (phase !== 'needed' || !requested) return; const t = setTimeout(() => setRequested(false), 4000); return () => clearTimeout(t) }, [phase, requested])
  useEffect(() => { if (phase === 'downloading' || phase === 'error') setRequested(false) }, [phase])

  // Hold the finished state for a beat, so the tick is seen, then move on to the app.
  const handed = useRef(false)
  useEffect(() => {
    if (phase !== 'ready' || handed.current) return
    handed.current = true
    const t = setTimeout(onDone, 1400)
    return () => clearTimeout(t)
  }, [phase, onDone])

  // Before anything has arrived, Minimum 1.0's sizes are offered, starting on the one that suits this Mac.
  const [pick, setPick] = useState<TierId | null>(null)
  const sized = !custom && !started && tiers.some((t) => t.available)
  const suggested = tiers.find((t) => t.suggested && pickable(t)) ?? tiers.find(pickable)
  const chosen = tiers.find((t) => t.id === pick && pickable(t)) ?? suggested
  const size = sized && chosen?.download ? chosen.download : total

  const start = () => { setRefusal(null); setRequested(true); send(sized && chosen ? { cmd: 'setupStart', tier: chosen.id } : { cmd: 'setupStart' }) }
  const pause = () => send({ cmd: 'setupPause' })

  const markStatus = phase === 'ready' ? 'done' : phase === 'error' ? 'failed' : phase === 'downloading' || phase === 'verifying' ? 'running' : 'pending'
  const name = sized && chosen ? chosen.name : model
  const statusText =
    phase === 'ready' ? `${model} is ready`
    : phase === 'verifying' ? 'Checking the download'
    : phase === 'downloading' ? `Downloading · ${Math.floor(pct)}%`
    : phase === 'error' ? 'Download stopped'
    : started ? `Paused · ${Math.floor(pct)}%` : null

  return (
    <div className="flex h-full flex-col bg-ink">
      {/* Stands in for the title bar: drags the window, and the traffic lights sit in it. */}
      <div data-drag="" className="h-[52px] shrink-0" />

      <div className="flex min-h-0 flex-1 flex-col items-center justify-center-safe overflow-y-auto px-6 pb-[52px] text-center">
        <motion.span role="img" aria-label="minimum"
          initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.6, ease }}
          className="inline-block h-[26px] w-[131px] bg-text"
          style={{ WebkitMaskImage: `url(${lockup})`, maskImage: `url(${lockup})`, WebkitMaskSize: 'contain', maskSize: 'contain',
            WebkitMaskRepeat: 'no-repeat', maskRepeat: 'no-repeat', WebkitMaskPosition: 'center', maskPosition: 'center' }} />

        <motion.h1 initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.7, delay: 0.05, ease }}
          className="mt-8 font-display text-[36px] leading-[40px] tracking-[-0.03em] text-text">
          {phase === 'ready' ? 'All set.' : <>One download, <span className="text-mid">then it's yours.</span></>}
        </motion.h1>

        <motion.p initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ duration: 0.7, delay: 0.12, ease }}
          className="mt-3 max-w-[460px] text-balance text-[15px] leading-6 text-dim">
          {custom
            ? <>You chose {model}, so Minimum needs it first. It's a one-time download of {gb(total)}.</>
            : sized ? <>Minimum runs on this Mac, so it needs a model first. Pick a size: it's a one-time download, and you can add more sizes later in Settings.</>
            : <>Minimum runs on this Mac, so it needs {model} first. It's a one-time download of {gb(total)}.</>}
          {' '}After that, your conversations stay on this Mac.
        </motion.p>

        <div className="mt-10 flex w-full max-w-[420px] flex-col items-center">
          {/* Progress: a row of thin bars that fills as the model arrives. */}
          <AnimatePresence initial={false}>
            {(busy || started || phase === 'ready' || phase === 'error') && (
              <motion.div key="progress" className="w-full"
                initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }}
                transition={{ duration: 0.4, ease }}>
                <div className="flex h-5 items-center justify-between text-[13px] leading-5">
                  <span className="flex items-center gap-2 text-text" aria-live="polite">
                    <StatusMark status={markStatus} progress={phase === 'downloading' ? pct / 100 : undefined}
                      size={16} strokeWidth={1.75} color="#1C1C1E" strike={false} />
                    {statusText}
                  </span>
                  <span className="tabular-nums text-faint">
                    {phase === 'downloading' && speed > 0 ? `${mbps(speed)}${eta ? ` · ${timeLeft(eta)}` : ''}` : ''}
                  </span>
                </div>
                <div inert role="progressbar" aria-label="Model download" aria-valuemin={0} aria-valuemax={100}
                  aria-valuenow={Math.floor(pct)} className="mt-3">
                  <WakeSlider value={phase === 'ready' ? 100 : pct} bars={44} height={22} restHeight={14} gap={3}
                    fillColor="#1C1C1E" trackColor="rgba(28,28,30,0.09)" glide={0.6} sensitivity={0.6} ariaLabel="Model download" />
                </div>
                <div className="mt-2 flex h-5 items-center justify-between text-[12px] leading-5 tabular-nums text-faint">
                  <span>{gb(Math.min(done, total))} of {gb(total)}</span>
                  {phase === 'downloading' && (
                    <button type="button" onClick={pause}
                      className="rounded-md px-1.5 text-faint transition-colors hover:text-text">Pause</button>
                  )}
                </div>
              </motion.div>
            )}
          </AnimatePresence>

          <AnimatePresence mode="wait" initial={false}>
            {(phase === 'error' || phase === 'needed') && notice && (
              <motion.p key={notice} initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }}
                transition={{ duration: 0.25, ease }} role="alert"
                className="mt-5 max-w-[420px] text-balance text-[13px] leading-5 text-dim">
                {notice}
              </motion.p>
            )}
          </AnimatePresence>

          {(phase === 'needed' || phase === 'error') && !busy && sized && !choosing && (
            <motion.div initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.5, delay: 0.15, ease }}
              className="mt-2 w-full">
              <TierList tiers={tiers} value={chosen?.id ?? null} onChange={(t) => { setRefusal(null); setPick(t) }} size="download" />
            </motion.div>
          )}

          {(phase === 'needed' || phase === 'error') && !busy && !choosing && (
            <motion.button type="button" onClick={start}
              initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.5, delay: 0.18, ease }}
              whileTap={{ scale: 0.97 }}
              className="mt-7 h-11 rounded-full bg-text px-6 text-[14px] font-medium text-panel shadow-[0_8px_24px_-12px_rgba(0,0,0,0.45)] transition-colors hover:bg-[#303032] focus-visible:outline-1 focus-visible:outline-offset-3 focus-visible:outline-text/40">
              {phase === 'error' && started ? 'Try again' : started ? 'Resume download' : `Download ${name} · ${gb(size)}`}
            </motion.button>
          )}

          {phase === 'needed' && !started && (
            <p className="mt-4 text-[12px] leading-5 text-faint">
              {Math.round(free / 1e9)} GB free on this Mac{sized && memory > 0 ? ` · ${Math.round(memory / 2 ** 30)} GB of memory` : ''}
            </p>
          )}

          {(phase === 'needed' || phase === 'error') && !busy && (
            <div className="mt-3 flex items-center gap-4 text-[13px] leading-5">
              <button type="button" onClick={() => { setRefusal(null); setChoosing((c) => !c) }} aria-expanded={choosing}
                className="rounded-md px-1 text-dim underline decoration-black/20 underline-offset-[3px] transition-colors hover:text-text">
                {choosing ? 'Close' : custom ? 'Use another model' : 'Use your own model'}
              </button>
              {custom && (
                <button type="button" onClick={() => { setRefusal(null); send({ cmd: 'useTier', tier: suggested?.id ?? 'S' }) }}
                  className="rounded-md px-1 text-dim underline decoration-black/20 underline-offset-[3px] transition-colors hover:text-text">
                  Use Minimum 1.0 instead
                </button>
              )}
            </div>
          )}

          <AnimatePresence initial={false}>
            {choosing && !downloading && (
              <motion.div key="picker" className="w-full overflow-hidden"
                initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }}
                transition={{ duration: 0.35, ease }}>
                <div className="pt-5"><ModelPicker mode="setup" onStart={() => { setRefusal(null); setRequested(true) }} /></div>
              </motion.div>
            )}
          </AnimatePresence>
        </div>
      </div>
    </div>
  )
}
