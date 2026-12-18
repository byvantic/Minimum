import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react'
import { onNative, send, type Command, type LlmState, type LookupTool, type SetupState, type SwitchState, type ThinkingLevel } from '@/lib/bridge'

export type Stats = { promptTokens: number; tokens: number; tps: number; seconds: number; promptMs: number; stopReason: number }
export type Message = {
  id: string
  role: 'user' | 'assistant'
  content: string
  streaming?: boolean
  stats?: Stats
  error?: string
  startedAt?: number
  thinkEndedAt?: number
  /** The reply looked something up on the web; kept so the settled header can say so. */
  searched?: boolean
}
/** What a reply with web access is doing right now: `lookup` is the tool while one runs, null once the model is writing again. */
export type Phase = { id: string; lookup: LookupTool | null }
export type Conversation = { id: string; title: string; createdAt: number; updatedAt: number; messages: Message[] }
/** The model that is active. `custom` is true for one the person chose; `thinking` is false for a model that has no thinking levels. */
export type ModelInfo = { name: string; quant: string; bytes: number; context: number; custom: boolean; thinking: boolean }
/** One point of the live tokens-per-second series: `t` is seconds since the first token, `v` is tok/s. */
export type TpsPoint = { t: number; v: number }

const SAMPLE_MS = 250 // the live tok/s series is sampled four times a second, not at the 30 Hz of the stream
const HISTORY = 48 // points kept for the header ribbon (about 12 s of streaming)
const SAVE_DELAY = 200 // conversations are written to disk this long after the last change
const CHARS_PER_TOKEN = 3.6 // rough prompt size before the engine reports the real count

let seq = 0
const uid = () => `${Date.now().toString(36)}-${(seq++).toString(36)}`

/** Splits a raw assistant reply into its reasoning and its answer. */
export function splitThinking(raw: string): { thinking: string | null; answer: string; thinkingOpen: boolean } {
  const start = raw.indexOf('<think>')
  if (start === -1) {
    // Some templates open the think block in the prompt, so only the closing tag arrives.
    const end = raw.indexOf('</think>')
    if (end !== -1) return { thinking: raw.slice(0, end).trim(), answer: raw.slice(end + 8).trimStart(), thinkingOpen: false }
    return { thinking: null, answer: raw, thinkingOpen: false }
  }
  const end = raw.indexOf('</think>', start)
  if (end === -1) return { thinking: raw.slice(start + 7).trim(), answer: '', thinkingOpen: true }
  return { thinking: raw.slice(start + 7, end).trim(), answer: raw.slice(end + 8).trimStart(), thinkingOpen: false }
}

// ---- Microphone level -------------------------------------------------------------------------
// The input level arrives about 20 times a second. It lives outside React state so that only the
// components that draw it (the dictation pill, the orb) re-render, never the whole interface.

function createLevelStore() {
  let value = 0
  const subs = new Set<() => void>()
  return {
    get: () => value,
    set: (v: number) => { if (v !== value) { value = v; subs.forEach((l) => l()) } },
    subscribe: (l: () => void) => { subs.add(l); return () => { subs.delete(l) } },
  }
}
const micLevelStore = createLevelStore()

/** Live microphone input level, 0..1. Re-renders only the component that calls it. */
export function useMicLevel(): number {
  return useSyncExternalStore(micLevelStore.subscribe, micLevelStore.get, micLevelStore.get)
}

/** The same level as a stable getter, for components that read it once per animation frame and never re-render. */
const getMicLevel = micLevelStore.get

// ---- Helpers ---------------------------------------------------------------------------------

/** Appends streamed text to one message, touching only that message. */
function appendToMessage(ms: Message[], id: string, text: string): Message[] {
  const last = ms.length - 1
  const i = ms[last]?.id === id ? last : ms.findIndex((m) => m.id === id)
  if (i < 0) return ms
  const m = ms[i]
  // Only the new text and the tail of the old one can contain a closing tag, so no full rescan.
  const closed = !m.thinkEndedAt && (m.content.slice(-7) + text).includes('</think>')
  const next = ms.slice()
  next[i] = { ...m, content: m.content + text, thinkEndedAt: closed ? Date.now() : m.thinkEndedAt }
  return next
}

/** Accepts only well-formed conversations from disk, so a damaged file can never blank the window. */
function sanitizeChat(c: unknown): Conversation[] {
  if (!c || typeof c !== 'object') return []
  const x = c as Partial<Conversation>
  if (typeof x.id !== 'string' || !Array.isArray(x.messages)) return []
  const messages = x.messages
    .filter((m) => !!m && typeof m.id === 'string' && (m.role === 'user' || m.role === 'assistant') && typeof m.content === 'string')
    .map(({ streaming: _s, ...m }) => m)
  if (messages.length === 0) return []
  return [{
    id: x.id,
    title: typeof x.title === 'string' && x.title ? x.title : 'Conversation',
    createdAt: Number(x.createdAt) || 0,
    updatedAt: Number(x.updatedAt) || 0,
    messages,
  }]
}

/** Removes non-speech annotations such as [BLANK_AUDIO], (keyboard clicking) and *sighs*. */
function cleanTranscript(raw: string): string {
  return raw
    .replace(/\[[^\]]*\]|\((?=[A-Za-z])[^)]*\)|\*(?=[A-Za-z])[^*]*\*|[♪♫]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
}

type Pending = { id: string; text: string; tokens: number; tps: number; at: number }
type RunClock = { t0: number; at: number; tokens: number; samples: number }

export function useMinimum() {
  const [llm, setLlm] = useState<LlmState>('unloaded')
  const [setup, setSetup] = useState<SetupState | null>(null)
  const [model, setModel] = useState<ModelInfo>({ name: 'Minimum 1.0 S', quant: 'Q4_K_S', bytes: 0, context: 16384, custom: false, thinking: true })
  const [messages, setMessages] = useState<Message[]>([])
  const [liveTps, setLiveTps] = useState(0)
  const [tpsHistory, setTpsHistory] = useState<TpsPoint[]>([])
  const [live, setLive] = useState<{ prompt: number; reply: number }>({ prompt: 0, reply: 0 })
  const [phase, setPhase] = useState<Phase | null>(null)
  /** Switching the model in Settings: kept here so it carries on when the sheet is closed. */
  const [modelSwitch, setModelSwitch] = useState<SwitchState | null>(null)
  /** Why the model the person chose can't run, until they switch or it loads. */
  const [modelProblem, setModelProblem] = useState<string | null>(null)
  const [loadSeconds, setLoadSeconds] = useState<number | null>(null)
  const [micStopSignal, setMicStopSignal] = useState(0)
  // The input level is not React state (see useMicLevel); only the two flags below re-render the app.
  const [mic, setMic] = useState<{ recording: boolean; transcribing: boolean }>({ recording: false, transcribing: false })
  const [transcript, setTranscript] = useState<{ text: string; n: number } | null>(null)
  // Live dictation: what whisper has heard so far. The final transcript replaces it.
  const [liveTranscript, setLiveTranscript] = useState<{ text: string; n: number } | null>(null)
  const [toast, setToast] = useState<{ text: string; n: number } | null>(null)
  const [chats, setChats] = useState<Conversation[]>([])
  const [chatsReady, setChatsReady] = useState(false)
  const [chatId, setChatId] = useState<string>(() => uid())

  const activeId = useRef<string | null>(null) // the reply that the engine is writing right now
  const llmRef = useRef<LlmState>('unloaded')
  /** A question sent while the model was unloaded: it goes to the engine as soon as the load finishes. */
  const queued = useRef<Extract<Command, { cmd: 'generate' }> | null>(null)
  const chatsRef = useRef<Conversation[]>([]) // always the newest list; written synchronously by commitChats
  const chatIdRef = useRef(chatId)
  const messagesRef = useRef<Message[]>([])
  // Event handlers read the newest committed values through these refs.
  useLayoutEffect(() => { chatIdRef.current = chatId; messagesRef.current = messages })

  const pending = useRef<Pending | null>(null) // streamed text waiting for the next frame
  const frame = useRef(0)
  const frameTimer = useRef(0)
  const run = useRef<RunClock | null>(null) // clock for the tok/s series of the current reply
  const tail = useRef({ tokens: 0, tps: 0 }) // last numbers reported by the engine, for a reply that is cut short
  const wantMic = useRef(false)
  const recording = useRef(false)
  const saveTimer = useRef(0)
  const dirty = useRef(false)
  const named = useRef(new Set<string>()) // conversations that already have, or have asked for, a model-written title

  const generating = messages.length > 0 && !!messages[messages.length - 1].streaming

  const notify = useCallback((text: string) => setToast({ text, n: Date.now() }), [])

  // ---- Streaming: text and tok/s are applied once per frame ----------------------------------
  const dropPending = useCallback(() => {
    pending.current = null
    if (frame.current) { cancelAnimationFrame(frame.current); frame.current = 0 }
    if (frameTimer.current) { clearTimeout(frameTimer.current); frameTimer.current = 0 }
  }, [])

  const flushPending = useCallback(() => {
    const p = pending.current
    dropPending()
    if (!p || p.id !== activeId.current) return
    setMessages((ms) => appendToMessage(ms, p.id, p.text))

    // Real instantaneous speed: tokens produced since the previous sample over the time between them.
    // (The engine's own tps is a running average since the start, which converges to a flat line.)
    const r = run.current
    if (!r) { run.current = { t0: p.at, at: p.at, tokens: p.tokens, samples: 0 }; return }
    if (p.at - r.at >= SAMPLE_MS && p.tokens > r.tokens) {
      const v = (p.tokens - r.tokens) / ((p.at - r.at) / 1000)
      r.at = p.at; r.tokens = p.tokens; r.samples++
      const point: TpsPoint = { t: (p.at - r.t0) / 1000, v }
      setTpsHistory((h) => [...h.slice(-(HISTORY - 1)), point])
      setLiveTps(v)
      setLive((l) => ({ ...l, reply: p.tokens }))
    }
  }, [dropPending])

  const schedule = useCallback(() => {
    if (frame.current || frameTimer.current) return
    frame.current = requestAnimationFrame(flushPending)
    // Frames stop while the window is hidden or covered; keep the text flowing at a slower pace.
    frameTimer.current = window.setTimeout(flushPending, 100)
  }, [flushPending])

  const resetRun = useCallback(() => {
    run.current = null
    tail.current = { tokens: 0, tps: 0 }
    dropPending()
    setTpsHistory([])
    setLiveTps(0)
    setLive({ prompt: 0, reply: 0 })
    setPhase(null)
  }, [dropPending])

  // ---- Persistence: debounced writes, flushed whenever the window could go away --------------
  const writeNow = useCallback(() => {
    if (saveTimer.current) { clearTimeout(saveTimer.current); saveTimer.current = 0 }
    if (!dirty.current) return
    dirty.current = false
    send({ cmd: 'saveChats', data: JSON.stringify(chatsRef.current) })
  }, [])

  const commitChats = useCallback((out: Conversation[], immediate = false) => {
    chatsRef.current = out
    setChats(out)
    dirty.current = true
    if (immediate) { writeNow(); return }
    if (saveTimer.current) clearTimeout(saveTimer.current)
    saveTimer.current = window.setTimeout(writeNow, SAVE_DELAY)
  }, [writeNow])

  /** Stores one conversation (a reply that is still streaming is left out). */
  const persist = useCallback((id: string, ms: Message[]) => {
    const settled = ms.filter((m) => !m.streaming).map(({ streaming: _s, ...m }) => m)
    if (settled.length === 0) return
    const list = chatsRef.current
    const existing = list.find((c) => c.id === id)
    const a = existing?.messages.at(-1)
    const b = settled.at(-1)
    if (existing && existing.messages.length === settled.length
      && a?.content === b?.content && a?.error === b?.error && a?.stats?.tokens === b?.stats?.tokens) return
    const firstUser = settled.find((m) => m.role === 'user')?.content ?? 'New conversation'
    const now = Date.now()
    const next: Conversation = existing
      ? { ...existing, messages: settled, updatedAt: now }
      : { id, title: firstUser.replace(/\s+/g, ' ').slice(0, 64), createdAt: now, updatedAt: now, messages: settled }
    commitChats([next, ...list.filter((c) => c.id !== id)])
  }, [commitChats])

  // Save the open conversation when the user turn is sent and again when the reply settles.
  const tailStats = messages[messages.length - 1]?.stats
  useEffect(() => {
    if (!chatsReady) return
    const ms = messagesRef.current
    persist(chatId, ms)
    // Once its first reply has settled, the model names a new conversation (after the reply, never during it).
    if (!generating && !named.current.has(chatId)) {
      const first = ms.find((m) => m.role === 'user')
      if (first && ms.some((m) => m.role === 'assistant' && !m.streaming && m.content)) {
        named.current.add(chatId)
        send({ cmd: 'title', chatId, text: first.content })
      }
    }
  }, [chatsReady, chatId, messages.length, generating, tailStats, persist])

  useEffect(() => {
    const hidden = () => { if (document.visibilityState === 'hidden') writeNow() }
    window.addEventListener('blur', writeNow)
    window.addEventListener('pagehide', writeNow)
    document.addEventListener('visibilitychange', hidden)
    return () => {
      window.removeEventListener('blur', writeNow)
      window.removeEventListener('pagehide', writeNow)
      document.removeEventListener('visibilitychange', hidden)
      writeNow()
    }
  }, [writeNow])

  // ---- Events from the engine ----------------------------------------------------------------
  useEffect(() => {
    const off = onNative((e) => {
      switch (e.type) {
        case 'hello':
          llmRef.current = e.llm
          setLlm(e.llm)
          setSetup(e.setup)
          setModel({ name: e.model, quant: e.quant, bytes: e.modelBytes, context: e.context, custom: e.custom, thinking: e.thinking })
          break
        case 'model':
          setModel((m) => ({ ...m, name: e.model, quant: e.quant, bytes: e.modelBytes, custom: e.custom, thinking: e.thinking }))
          setModelProblem(null)
          break
        case 'modelProblem':
          setModelProblem(e.message)
          break
        case 'modelSwitch': {
          const { type: _t, ...rest } = e
          setModelSwitch(rest)
          if (e.phase === 'done') notify(`Now using ${e.name}.`)
          if (e.phase === 'fetched') notify(`${e.name} is downloaded. Switch to it in Settings any time.`)
          // A switch that fails with Settings closed would otherwise say nothing.
          if (e.phase === 'error' && e.message) notify(e.message)
          break
        }
        case 'setup': {
          const { type: _t, ...rest } = e
          setSetup(rest)
          break
        }
        case 'state':
          llmRef.current = e.llm
          setLlm(e.llm)
          if (e.llm === 'unloaded') setLiveTps(0)
          if (e.llm === 'loaded' && queued.current) { send(queued.current); queued.current = null }
          break
        case 'loaded':
          setLoadSeconds(e.seconds)
          // A model trained on a shorter context is loaded with less than the 16K Minimum asks for.
          if (e.context > 0) setModel((m) => ({ ...m, context: e.context }))
          setModelProblem(null)
          break
        case 'delta': {
          // Anything that is not the live reply belongs to a run the user already left.
          if (e.id !== activeId.current) break
          const at = performance.now()
          tail.current = { tokens: e.tokens, tps: e.tps }
          const p = pending.current
          if (p) { p.text += e.text; p.tokens = e.tokens; p.tps = e.tps; p.at = at }
          else pending.current = { id: e.id, text: e.text, tokens: e.tokens, tps: e.tps, at }
          schedule()
          break
        }
        case 'done': {
          if (e.id !== activeId.current) break
          flushPending()
          const r = run.current
          if (r && r.samples > 0 && e.tps > 0) {
            // End the ribbon on the same number the reply footer shows.
            const point: TpsPoint = { t: (performance.now() - r.t0) / 1000, v: e.tps }
            setTpsHistory((h) => [...h.slice(-(HISTORY - 1)), point])
          }
          activeId.current = null
          run.current = null
          setLiveTps(0)
          setPhase(null)
          setMessages((ms) => ms.map((m) => m.id === e.id
            ? { ...m, streaming: false, stats: { promptTokens: e.promptTokens, tokens: e.tokens, tps: e.tps, seconds: e.seconds, promptMs: e.promptMs, stopReason: e.stopReason } }
            : m))
          break
        }
        case 'phase':
          if (e.id !== activeId.current) break
          setPhase({ id: e.id, lookup: e.phase === 'searching' ? e.tool : null })
          if (e.phase === 'searching') {
            setMessages((ms) => ms.some((m) => m.id === e.id && !m.searched) ? ms.map((m) => m.id === e.id ? { ...m, searched: true } : m) : ms)
          }
          break
        case 'error':
          // The load behind a queued question failed: that question's reply carries the error.
          if (!e.id && queued.current) {
            const id = queued.current.id
            queued.current = null
            if (id === activeId.current) {
              activeId.current = null
              setPhase(null)
              setMessages((ms) => ms.map((m) => m.id === id ? { ...m, streaming: false, error: e.message } : m))
            }
          }
          if (e.id) {
            if (e.id !== activeId.current) break // a run the user already left: no message, no toast
            flushPending()
            activeId.current = null
            run.current = null
            setLiveTps(0)
            setPhase(null)
            setMessages((ms) => ms.map((m) => m.id === e.id ? { ...m, streaming: false, error: e.message } : m))
          }
          notify(e.message)
          break
        case 'micState':
          // A recorder that starts after the user already cancelled (first-run permission sheet) is shut again.
          if (e.recording && !wantMic.current) { send({ cmd: 'micCancel' }); break }
          recording.current = e.recording
          if (!e.recording) {
            micLevelStore.set(0)
            // Native ended a recording the user never stopped (time limit, or the input device changed):
            // release the dictation pill, which would otherwise keep showing its recording state.
            if (wantMic.current) { wantMic.current = false; setMicStopSignal((n) => n + 1) }
          }
          setMic({ recording: e.recording, transcribing: !!e.transcribing })
          break
        case 'micLevel':
          // A level that was already queued when recording stopped must not revive the orb.
          if (!recording.current) break
          micLevelStore.set(e.level)
          break
        case 'partial': {
          const text = cleanTranscript(e.text)
          if (text) setLiveTranscript({ text, n: Date.now() })
          break
        }
        case 'transcript': {
          setMic((m) => ({ ...m, transcribing: false }))
          const text = cleanTranscript(e.text)
          if (!text) notify('No speech was heard.')
          // Sent even when empty: it also clears any live text that was showing.
          setTranscript({ text, n: Date.now() })
          break
        }
        case 'chats': {
          let list: Conversation[] = []
          try {
            const raw: unknown = JSON.parse(e.data)
            if (Array.isArray(raw)) list = raw.flatMap(sanitizeChat)
          } catch { /* a damaged file starts fresh */ }
          list.sort((a, b) => b.updatedAt - a.updatedAt)
          list.forEach((c) => named.current.add(c.id)) // saved conversations keep the titles they have
          chatsRef.current = list
          setChats(list)
          setChatsReady(true)
          break
        }
        case 'title': {
          // The model's five-word name for a new conversation replaces the first-question placeholder.
          if (!chatsRef.current.some((c) => c.id === e.chatId)) break
          commitChats(chatsRef.current.map((c) => c.id === e.chatId ? { ...c, title: e.title } : c))
          break
        }
        case 'micError':
          wantMic.current = false
          recording.current = false
          micLevelStore.set(0)
          setMic({ recording: false, transcribing: false })
          setMicStopSignal((n) => n + 1)
          notify(e.message)
          break
      }
    })
    send({ cmd: 'hello' })
    send({ cmd: 'loadChats' })
    return off
  }, [notify, schedule, flushPending, commitChats])

  const load = useCallback(() => send({ cmd: 'load' }), [])
  const unload = useCallback(() => send({ cmd: 'unload' }), [])
  const stop = useCallback(() => send({ cmd: 'stop' }), [])

  /** Sends a prompt. Returns false when nothing was sent (empty text, or a reply is still running). */
  const ask = useCallback((text: string, thinking: ThinkingLevel = 'balanced', web = false): boolean => {
    const trimmed = text.trim()
    if (!trimmed || activeId.current) return false
    const user: Message = { id: uid(), role: 'user', content: trimmed }
    const reply: Message = { id: uid(), role: 'assistant', content: '', streaming: true, startedAt: Date.now() }
    // Reasoning is stripped first, then empty or failed assistant turns are dropped from the prompt.
    const history = [...messagesRef.current, user]
      .map((m) => ({ role: m.role, content: m.role === 'assistant' ? (m.error ? '' : splitThinking(m.content).answer) : m.content }))
      .filter((m) => m.role === 'user' || m.content.trim().length > 0)
    const chars = history.reduce((n, m) => n + m.content.length, 0)
    activeId.current = reply.id
    resetRun()
    setLive({ prompt: Math.ceil(chars / CHARS_PER_TOKEN), reply: 0 })
    const cmd = { cmd: 'generate', id: reply.id, thinking, web, messages: history } as const
    // Sending loads the model if it isn't loaded yet; the question waits for the load, then goes.
    if (llmRef.current === 'loaded') send(cmd)
    else {
      queued.current = cmd
      if (llmRef.current === 'unloaded') send({ cmd: 'load' })
    }
    setMessages((ms) => [...ms, user, reply])
    return true
  }, [resetRun])

  /**
   * Stops the live reply and detaches from it, so the next prompt is never blocked by a run that is
   * still winding down. With `keep`, whatever was written so far is saved as a stopped reply.
   */
  const leaveChat = useCallback((keep: boolean) => {
    const running = activeId.current
    if (!running) return
    queued.current = null
    send({ cmd: 'stop' })
    activeId.current = null
    const p = pending.current
    dropPending()
    if (!keep) return
    let ms = messagesRef.current
    if (p && p.id === running) ms = appendToMessage(ms, running, p.text)
    const started = ms.find((m) => m.id === running)?.startedAt ?? Date.now()
    const stopped = ms
      .filter((m) => !(m.id === running && !m.content)) // a reply that never produced text is not kept
      .map((m) => m.id === running
        ? { ...m, streaming: false, stats: { promptTokens: 0, tokens: tail.current.tokens, tps: tail.current.tps, seconds: (Date.now() - started) / 1000, promptMs: 0, stopReason: 1 } }
        : m)
    persist(chatIdRef.current, stopped)
  }, [dropPending, persist])

  const newChat = useCallback(() => {
    if (!activeId.current && messagesRef.current.length === 0) return // already a blank page
    leaveChat(true)
    setChatId(uid()); setMessages([]); resetRun()
  }, [leaveChat, resetRun])

  const openChat = useCallback((id: string) => {
    if (id === chatIdRef.current) return
    const c = chatsRef.current.find((x) => x.id === id)
    if (!c) return
    leaveChat(true)
    setChatId(id); setMessages(c.messages); resetRun()
  }, [leaveChat, resetRun])

  const deleteChat = useCallback((id: string) => {
    const open = chatIdRef.current === id
    if (open) leaveChat(false)
    commitChats(chatsRef.current.filter((c) => c.id !== id), true)
    if (open) { setChatId(uid()); setMessages([]); resetRun() }
  }, [leaveChat, commitChats, resetRun])

  const deleteAll = useCallback(() => {
    leaveChat(false)
    commitChats([], true)
    setChatId(uid()); setMessages([]); resetRun()
  }, [leaveChat, commitChats, resetRun])

  const micStart = useCallback(() => { wantMic.current = true; send({ cmd: 'micStart' }) }, [])
  const micStop = useCallback(() => { wantMic.current = false; send({ cmd: 'micStop' }) }, [])
  const micCancel = useCallback(() => {
    wantMic.current = false
    send({ cmd: 'micCancel' })
    setTranscript({ text: '', n: Date.now() }) // takes back any live text
  }, [])

  // ---- Context use and speed, read back from the conversation itself -------------------------
  const settledStats = useMemo(() => {
    for (let i = messages.length - 1; i >= 0; i--) {
      const s = messages[i].stats
      if (s && s.promptTokens > 0) return s
    }
    return undefined
  }, [messages])
  const lastRun = useMemo(
    () => (generating ? live : { prompt: settledStats?.promptTokens ?? 0, reply: settledStats?.tokens ?? 0 }),
    [generating, live, settledStats],
  )
  const usedTokens = lastRun.prompt + lastRun.reply
  const lastTps = settledStats?.tps ?? 0

  return {
    setup, llm, model, modelSwitch, modelProblem, messages, generating, phase, liveTps, lastTps, tpsHistory, loadSeconds, usedTokens, lastRun, micStopSignal,
    mic, getMicLevel, transcript, liveTranscript, toast, notify,
    chats, chatId, newChat, openChat, deleteChat, deleteAll,
    load, unload, stop, ask, micStart, micStop, micCancel,
  }
}

export type Minimum = ReturnType<typeof useMinimum>
