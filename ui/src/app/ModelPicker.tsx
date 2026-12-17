import { useEffect, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import HoldButton from '@/components/HoldButton'
import { onNative, send, type ModelFileInfo } from '@/lib/bridge'
import { quiet } from './styles'

const INK = '#1C1C1E'
const ease = [0.22, 1, 0.36, 1] as const
const size = (b: number) => (b >= 1e9 ? `${(b / 1e9).toFixed(2)} GB` : `${Math.round(b / 1e6)} MB`)

type Props = {
  /** `setup`: nothing is installed yet, so choosing a file starts the download. `settings`: it replaces `replaces`, and has to be held to confirm. */
  mode: 'setup' | 'settings'
  /** The model a choice would replace (Settings). */
  replaces?: string
  /** Called as soon as a file is chosen, before the native side has answered. */
  onStart?: () => void
}

/**
 * Paste a Hugging Face link, see the files that can be run, pick one and start the download. The lookup,
 * the checks and the download itself happen natively; this only shows what comes back, with errors in plain words.
 */
export function ModelPicker({ mode, replaces, onStart }: Props) {
  const [link, setLink] = useState('')
  const [finding, setFinding] = useState(false)
  const [found, setFound] = useState<{ repo: string; files: ModelFileInfo[] } | null>(null)
  const [path, setPath] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [starting, setStarting] = useState(false)
  const asked = useRef('')

  useEffect(() => onNative((e) => {
    if (e.type === 'modelRefused') { setStarting(false); setError(e.message); return }
    // An answer to an older link, after the person has typed another, is ignored.
    if (e.type !== 'modelFound' || e.link !== asked.current) return
    setFinding(false)
    if (!e.ok) { setFound(null); setError(e.message); return }
    setError(null)
    setFound({ repo: e.repo, files: e.files })
    setPath((e.files.find((f) => f.recommended && f.fit !== 'refuse') ?? e.files.find((f) => f.fit !== 'refuse'))?.path ?? null)
  }), [])

  const find = () => {
    const l = link.trim()
    if (!l) { setError('Paste a Hugging Face link first.'); return }
    asked.current = l
    setFinding(true); setError(null); setFound(null); setStarting(false)
    send({ cmd: 'findModel', link: l })
  }
  const chosen = found?.files.find((f) => f.path === path)
  const use = () => { if (!chosen) return; setStarting(true); setError(null); onStart?.(); send({ cmd: 'useModel', path: chosen.path }) }
  const several = found ? new Set(found.files.map((f) => f.name)).size > 1 : false

  return (
    <div className="w-full text-left">
      <form onSubmit={(e) => { e.preventDefault(); find() }} className="flex gap-2">
        <input value={link} onChange={(e) => { setLink(e.target.value); setFound(null); setError(null) }}
          aria-label="Hugging Face link" placeholder="Paste a Hugging Face link" spellCheck={false} autoCapitalize="off" autoCorrect="off"
          className="selectable h-10 min-w-0 flex-1 rounded-[12px] bg-[rgba(28,28,30,0.06)] px-3.5 text-[14px] text-text outline-none transition-colors placeholder:text-faint focus:bg-[rgba(28,28,30,0.09)]" />
        <button type="submit" disabled={finding} className={`${quiet} h-10 rounded-[12px]`}>{finding ? 'Finding…' : 'Find model'}</button>
      </form>

      <AnimatePresence initial={false}>
        {error && (
          <motion.p key="error" role="alert" initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }}
            transition={{ duration: 0.25, ease }} className="mt-3 px-1 text-[13px] leading-5 text-dim">
            {error}
          </motion.p>
        )}
        {found && (
          <motion.div key="found" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }}
            transition={{ duration: 0.3, ease }} className="overflow-hidden">
            <p className="mt-4 px-1 text-[12px] leading-5 text-faint">
              {found.files.length === 1 ? 'Found in' : `${found.files.length} files in`} {found.repo}
            </p>
            <div role="radiogroup" aria-label="Model file" className="mt-1.5 flex max-h-[188px] flex-col gap-1 overflow-y-auto">
              {found.files.map((f) => {
                const on = f.path === path
                return (
                  <button key={f.path} type="button" role="radio" aria-checked={on} disabled={f.fit === 'refuse'} onClick={() => setPath(f.path)}
                    className={`flex w-full items-center gap-3 rounded-[12px] px-3 py-2 text-left transition-colors disabled:opacity-50 ${on ? 'bg-[rgba(28,28,30,0.09)]' : 'hover:bg-[rgba(28,28,30,0.05)]'}`}>
                    <span aria-hidden className={`grid size-4 shrink-0 place-items-center rounded-full shadow-[inset_0_0_0_1.5px_rgba(28,28,30,0.35)] ${on ? 'shadow-[inset_0_0_0_1.5px_#1C1C1E]' : ''}`}>
                      {on && <span className="size-2 rounded-full bg-text" />}
                    </span>
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-[13px] leading-5 text-text">
                        {several ? `${f.name} · ` : ''}{f.quant || f.path}
                        {f.recommended && <span className="ml-2 text-faint">Recommended</span>}
                      </span>
                      {f.note && <span className="block text-[12px] leading-[18px] text-faint">{f.note}</span>}
                    </span>
                    <span className="shrink-0 text-[12px] tabular-nums text-faint">{size(f.bytes)}</span>
                  </button>
                )
              })}
            </div>

            {chosen && mode === 'setup' && (
              <button type="button" onClick={use} disabled={starting}
                className="mt-4 h-11 w-full rounded-full bg-text px-6 text-[14px] font-medium text-panel shadow-[0_8px_24px_-12px_rgba(0,0,0,0.45)] transition-[color,background-color,transform] hover:bg-[#303032] active:scale-[0.98] disabled:opacity-60">
                {starting ? 'Starting…' : `Download ${chosen.name}`}
              </button>
            )}
            {chosen && mode === 'settings' && (
              <div className="mt-4">
                <p className="px-1 pb-2 text-[12px] leading-[18px] text-faint">
                  This replaces {replaces}. Minimum downloads {chosen.name} first, then deletes {replaces}.
                </p>
                <HoldButton size="sm" holdTime={1000} radius={12} disabled={starting} onHold={use}
                  backgroundColor="rgba(28,28,30,0.045)" fillColor={INK} textColor="#48484C" fillTextColor="#ffffff"
                  doneLabel="Starting the download" glow={false} className="w-full">
                  Hold to use {chosen.name}
                </HoldButton>
              </div>
            )}
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  )
}
