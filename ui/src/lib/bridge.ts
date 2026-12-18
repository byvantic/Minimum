// Bridge between the React interface and the native Minimum engine.
// Native → JS: window.__minimum.receive(event)
// JS → native: window.webkit.messageHandlers.minimum.postMessage(command)

export type LlmState = 'unloaded' | 'loading' | 'loaded' | 'unloading'

export type ThinkingLevel = 'instant' | 'balanced' | 'ultra'

/** First-launch model download. `done` and `total` are bytes; `speed` bytes per second; `eta` seconds. */
export type SetupPhase = 'needed' | 'downloading' | 'verifying' | 'ready' | 'error'
/** Settings page: what the native side knows. Bytes for sizes; `lastCheck` in ms since 1970. `repo` is set only for a model the person chose. */
export type SettingsInfo = { version: string; build: string; modelReady: boolean; modelBytes: number; free: number
  modelName: string; quant: string; custom: boolean; repo?: string; tier: TierId | ''; tiers: TierInfo[]; memory: number; allBytes?: number
  loadAtLaunch: boolean; autoUpdates: boolean; canUpdate: boolean; lastCheck?: number }
/** `model` is the name of the model being downloaded; `custom` is true when the person chose it. A `message` can come with `needed` too. */
export type SetupState = { phase: SetupPhase; done: number; total: number; free: number; speed?: number; eta?: number; message?: string
  model?: string; custom?: boolean; tier?: TierId | ''; tiers?: TierInfo[]; memory?: number }

export type TierId = 'T' | 'S' | 'M' | 'L' | 'XL'
/** A size of Minimum 1.0. A size with no model yet (`available` false) has no `bytes`. `download` adds the speech model
 *  when the setup screen would fetch it too. `suggested` is the size that suits this Mac's memory. */
export type TierInfo = { id: TierId; name: string; blurb: string; available: boolean; suggested: boolean; active: boolean; downloaded: boolean
  bytes?: number; download?: number; fit?: 'ok' | 'tight' | 'refuse'; note?: string }

/** One file of a Hugging Face repository that can be chosen. `note` is why it is a squeeze or refused ('' when it is fine). */
export type ModelFileInfo = { path: string; name: string; bytes: number; quant: string; fit: 'ok' | 'tight' | 'refuse'; note: string; recommended: boolean }
/** Replacing the installed model with another: `idle` once cancelled. The old model keeps running until `swapping`. */
export type SwitchPhase = 'idle' | 'downloading' | 'verifying' | 'checking' | 'swapping' | 'done' | 'fetched' | 'error'
/** `mode`: `replace` deletes the model in use after the switch, `keep` keeps it downloaded, `fetch` only downloads (`fetched` when done). */
export type SwitchState = { phase: SwitchPhase; name: string; mode?: 'replace' | 'keep' | 'fetch'; done?: number; total?: number; speed?: number; eta?: number; message?: string }

/** What the model uses to look something up when web access is on: a search, or opening one page. */
export type LookupTool = 'web_search' | 'fetch_page'

export type NativeEvent =
  | { type: 'hello'; llm: LlmState; model: string; quant: string; modelBytes: number; context: number; setup: SetupState; custom: boolean; thinking: boolean; tier: TierId | '' }
  | { type: 'model'; model: string; quant: string; modelBytes: number; custom: boolean; thinking: boolean; tier: TierId | '' }
  | { type: 'modelFound'; ok: true; link: string; repo: string; files: ModelFileInfo[] }
  | { type: 'modelFound'; ok: false; link: string; message: string }
  | { type: 'modelRefused'; message: string }
  | { type: 'modelProblem'; message: string }
  | ({ type: 'modelSwitch' } & SwitchState)
  | ({ type: 'setup' } & SetupState)
  | ({ type: 'settings' } & SettingsInfo)
  | { type: 'state'; llm: LlmState }
  | { type: 'loaded'; seconds: number; context: number }
  | { type: 'delta'; id: string; text: string; tokens: number; tps: number }
  | { type: 'done'; id: string; promptTokens: number; tokens: number; promptMs: number; generateMs: number; tps: number; stopReason: number; seconds: number }
  | { type: 'phase'; id: string; phase: 'thinking' }
  | { type: 'phase'; id: string; phase: 'searching'; tool: LookupTool; query: string }
  | { type: 'error'; id?: string; message: string }
  | { type: 'micState'; recording: boolean; transcribing?: boolean }
  | { type: 'micLevel'; level: number }
  | { type: 'transcript'; text: string }
  | { type: 'partial'; text: string }
  | { type: 'micError'; message: string }
  | { type: 'chats'; data: string }
  | { type: 'title'; chatId: string; title: string }
  | { type: 'saved'; id: string; ok: boolean }

export type Command =
  | { cmd: 'hello' }
  | { cmd: 'drag' }
  | { cmd: 'zoom' }
  | { cmd: 'load' }
  | { cmd: 'setupStart'; tier?: TierId }
  | { cmd: 'setupPause' }
  | { cmd: 'findModel'; link: string }
  | { cmd: 'useModel'; path: string }
  | { cmd: 'useTier'; tier: TierId; mode?: 'replace' | 'keep' }
  | { cmd: 'fetchTier'; tier: TierId }
  | { cmd: 'deleteTier'; tier: TierId }
  | { cmd: 'cancelSwitch' }
  | { cmd: 'settings' }
  | { cmd: 'setLoadAtLaunch'; on: boolean }
  | { cmd: 'setAutoUpdates'; on: boolean }
  | { cmd: 'checkUpdates' }
  | { cmd: 'revealModel' }
  | { cmd: 'deleteModel' }
  | { cmd: 'unload' }
  | { cmd: 'stop' }
  | { cmd: 'generate'; id: string; messages: { role: string; content: string }[]; thinking: ThinkingLevel; web: boolean }
  | { cmd: 'micStart' }
  | { cmd: 'micStop' }
  | { cmd: 'micCancel' }
  | { cmd: 'loadChats' }
  | { cmd: 'saveChats'; data: string }
  | { cmd: 'title'; chatId: string; text: string }
  | { cmd: 'saveFile'; id: string; name: string; content: string }

type Listener = (e: NativeEvent) => void
const listeners = new Set<Listener>()

declare global {
  interface Window {
    __minimum?: { receive: (e: NativeEvent) => void }
    webkit?: { messageHandlers?: { minimum?: { postMessage: (m: Command) => void } } }
  }
}

// One misbehaving listener must never stop the others from hearing the engine.
window.__minimum = {
  receive: (e) => listeners.forEach((l) => {
    try { l(e) } catch (err) { console.error('[minimum] event handler failed', e.type, err) }
  }),
}

export function onNative(l: Listener) {
  listeners.add(l)
  return () => { listeners.delete(l) }
}


export function send(c: Command) {
  const h = window.webkit?.messageHandlers?.minimum
  if (h) h.postMessage(c)
  else mock(c)
}

// ---- Design-time stand-in so the interface can be previewed outside the app ----
let mockState: LlmState = 'unloaded'
// Preview the setup screen in a browser with ?setup in the address.
const VOICE = 59721011
// Preview sizes, the real ones (?soon shows every size but S as not available yet).
const MOCK_TIERS: { id: TierId; bytes: number; blurb: string }[] = [
  { id: 'T', bytes: 1207730624, blurb: 'The smallest and quickest. Suits 8 GB Macs.' },
  { id: 'S', bytes: 2631774272, blurb: 'Quick and light. Suits 16 GB Macs.' },
  { id: 'M', bytes: 5488555872, blurb: 'Sharper answers. Suits 24 GB Macs.' },
  { id: 'L', bytes: 7381381760, blurb: 'More capable still. Suits 32 GB Macs and up.' },
  { id: 'XL', bytes: 35430220256, blurb: 'The most capable. Suits 128 GB Macs and up.' },
]
const mockSoon = new URLSearchParams(location.search).has('soon')
const MOCK_MEMORY = 24 * 2 ** 30
let mockTier: TierId = 'S'
const tierBytes = (t: TierId) => MOCK_TIERS.find((x) => x.id === t)!.bytes
const MINIMUM_TOTAL = tierBytes('S') + VOICE
let MOCK_TOTAL = MINIMUM_TOTAL
let mockDone = new URLSearchParams(location.search).has('setup') ? 0 : MOCK_TOTAL
let mockTimer = 0
// The model the preview pretends is installed; "own" is what a link such as huggingface.co/owner/model turns it into.
let mockOwn = false
let mockFound: ModelFileInfo[] = []
// Sizes the preview pretends are kept beside the one in use (?kept=T,L to start with some).
let mockKept = new Set<TierId>((new URLSearchParams(location.search).get('kept') ?? '').split(',').filter(Boolean) as TierId[])
const mockName = () => (mockOwn ? 'Qwen3 0.6B' : `Minimum 1.0 ${mockTier}`)
const mockTiers = (): TierInfo[] => MOCK_TIERS.map((t) => {
  const available = !mockSoon || t.id === 'S'
  // As on a 24 GB Mac: M is suggested, so T to L can be chosen and XL can't.
  const fit: 'ok' | 'refuse' = t.id === 'XL' ? 'refuse' : 'ok'
  return { id: t.id, name: `Minimum 1.0 ${t.id}`, blurb: t.blurb, available, suggested: mockSoon ? t.id === 'S' : t.id === 'M',
    active: !mockOwn && mockTier === t.id, downloaded: (!mockOwn && mockTier === t.id && mockDone >= MOCK_TOTAL) || mockKept.has(t.id), ...(available ? { bytes: t.bytes, download: t.bytes + (mockDone >= MOCK_TOTAL ? 0 : VOICE), fit,
      note: fit === 'refuse' ? "Too large for this Mac's 24 GB of memory." : '' } : {}) }
})
const mockSetup = (phase: SetupPhase, extra: Partial<SetupState> = {}): SetupState =>
  ({ phase, done: mockDone, total: MOCK_TOTAL, free: 412e9, model: mockName(), custom: mockOwn, tier: mockOwn ? '' : mockTier,
    tiers: mockTiers(), memory: MOCK_MEMORY, ...extra })
const mockModel = (): NativeEvent => ({ type: 'model', model: mockName(), quant: mockOwn ? 'Q4_K_M' : 'Q4_K_S',
  modelBytes: mockOwn ? 396705472 : tierBytes(mockTier), custom: mockOwn, thinking: true, tier: mockOwn ? '' : mockTier })
let mockRun: { id: string; start: number; timers: number[]; marks: number[] } | null = null
function emit(e: NativeEvent, ms = 0): number { return window.setTimeout(() => window.__minimum!.receive(e), ms) }
function mock(c: Command) {
  switch (c.cmd) {
    case 'hello':
      emit({ type: 'hello', llm: mockState, model: mockName(), quant: mockOwn ? 'Q4_K_M' : 'Q4_K_S', modelBytes: mockOwn ? 396705472 : tierBytes(mockTier),
        context: 16384, custom: mockOwn, thinking: true, tier: mockOwn ? '' : mockTier, setup: mockSetup(mockDone >= MOCK_TOTAL ? 'ready' : 'needed') }, 50)
      break
    case 'findModel': {
      // Preview words: "gated", "empty" and "missing" fail the way the real lookups do; anything else finds three files.
      const l = c.link.toLowerCase()
      const fail = (message: string) => emit({ type: 'modelFound', ok: false, link: c.link, message }, 700)
      if (!l.trim()) return fail('Paste a Hugging Face link first.')
      if (l.includes('gated')) return fail('That model is gated: Hugging Face asks you to accept its terms and sign in first, and Minimum can\'t sign in. Look for a copy that isn\'t gated.')
      if (l.includes('empty')) return fail('That repository has no GGUF files. Minimum runs GGUF models, so look for a repository with GGUF in its name.')
      if (l.includes('missing')) return fail('Minimum couldn\'t find that model. Check the link. If it\'s private, Minimum can\'t open it, because it doesn\'t sign in to Hugging Face.')
      mockFound = [
        { path: 'Qwen3-0.6B-Q4_K_M.gguf', name: 'Qwen3 0.6B', bytes: 396705472, quant: 'Q4_K_M', fit: 'ok', note: '', recommended: true },
        { path: 'Qwen3-0.6B-Q8_0.gguf', name: 'Qwen3 0.6B', bytes: 639446688, quant: 'Q8_0', fit: 'ok', note: '', recommended: false },
        { path: 'Qwen3-0.6B-BF16.gguf', name: 'Qwen3 0.6B', bytes: 25.4e9, quant: 'BF16', fit: 'refuse', note: 'Too large for this Mac\'s 16 GB of memory.', recommended: false },
      ]
      emit({ type: 'modelFound', ok: true, link: c.link, repo: 'unsloth/Qwen3-0.6B-GGUF', files: mockFound }, 700)
      break
    }
    case 'useModel':
    case 'useTier': {
      const toMinimum = c.cmd === 'useTier'
      const tier = c.cmd === 'useTier' ? c.tier : mockTier
      const bytes = (toMinimum ? tierBytes(tier) : (mockFound.find((f) => f.path === (c as { path: string }).path)?.bytes ?? 396705472)) + VOICE
      const name = toMinimum ? `Minimum 1.0 ${tier}` : 'Qwen3 0.6B'
      if (mockDone < MOCK_TOTAL) {
        // The setup screen: nothing is installed, so the choice is made at once and the download starts.
        mockOwn = !toMinimum; mockTier = tier; MOCK_TOTAL = bytes; mockDone = 0
        emit(mockModel()); emit({ type: 'setup', ...mockSetup('needed') })
        if (!toMinimum) send({ cmd: 'setupStart' })
        break
      }
      // Settings: the new model downloads beside the old one, then replaces it (or, with `keep`, sits beside it).
      const mode = c.cmd === 'useTier' ? (c.mode ?? 'replace') : 'replace'
      const finish = () => {
        if (mode === 'keep' && !mockOwn) mockKept.add(mockTier)
        mockKept.delete(tier)
        mockOwn = !toMinimum; mockTier = tier; MOCK_TOTAL = bytes; mockDone = bytes
        window.__minimum!.receive(mockModel())
        window.__minimum!.receive({ type: 'modelSwitch', phase: 'done', name, mode })
      }
      if (toMinimum && mockKept.has(tier)) { emit({ type: 'modelSwitch', phase: 'swapping', name, mode }); window.setTimeout(finish, 800); break }
      let done = 0
      clearInterval(mockTimer)
      mockTimer = window.setInterval(() => {
        done = Math.min(bytes, done + 14e6 + Math.random() * 3e6)
        if (done < bytes) { window.__minimum!.receive({ type: 'modelSwitch', phase: 'downloading', name, done, total: bytes, speed: 40e6, eta: (bytes - done) / 40e6 }); return }
        clearInterval(mockTimer)
        window.__minimum!.receive({ type: 'modelSwitch', phase: 'checking', name })
        emit({ type: 'modelSwitch', phase: 'swapping', name }, 700)
        window.setTimeout(finish, 1400)
      }, 250)
      break
    }
    case 'fetchTier': {
      const name = `Minimum 1.0 ${c.tier}`, total = tierBytes(c.tier)
      let done = 0
      clearInterval(mockTimer)
      mockTimer = window.setInterval(() => {
        done = Math.min(total, done + 40e6)
        if (done < total) { window.__minimum!.receive({ type: 'modelSwitch', phase: 'downloading', name, mode: 'fetch', done, total, speed: 40e6 }); return }
        clearInterval(mockTimer)
        mockKept.add(c.tier)
        window.__minimum!.receive({ type: 'modelSwitch', phase: 'fetched', name, mode: 'fetch' })
      }, 250)
      break
    }
    case 'deleteTier':
      mockKept.delete(c.tier)
      send({ cmd: 'settings' })
      break
    case 'cancelSwitch':
      clearInterval(mockTimer)
      emit({ type: 'modelSwitch', phase: 'idle', name: mockName() })
      break
    case 'setupStart':
      if (c.tier && c.tier !== mockTier) { mockOwn = false; mockTier = c.tier; MOCK_TOTAL = tierBytes(c.tier) + VOICE; mockDone = 0; emit(mockModel()) }
      clearInterval(mockTimer)
      mockTimer = window.setInterval(() => {
        mockDone = Math.min(MOCK_TOTAL, mockDone + 9.6e6 + Math.random() * 2e6)
        if (mockDone < MOCK_TOTAL) {
          window.__minimum!.receive({ type: 'setup', ...mockSetup('downloading', { speed: 41e6, eta: (MOCK_TOTAL - mockDone) / 41e6 }) })
          return
        }
        clearInterval(mockTimer)
        window.__minimum!.receive({ type: 'setup', ...mockSetup('verifying') })
        emit({ type: 'setup', ...mockSetup('ready') }, 900)
      }, 250)
      break
    case 'settings':
      emit({ type: 'settings', version: '1.0.1', build: '3', modelReady: mockDone >= MOCK_TOTAL, modelBytes: mockDone, free: 412e9,
        modelName: mockName(), quant: mockOwn ? 'Q4_K_M' : 'Q4_K_S', custom: mockOwn, repo: mockOwn ? 'unsloth/Qwen3-0.6B-GGUF' : undefined,
        tier: mockOwn ? '' : mockTier, tiers: mockTiers(), memory: MOCK_MEMORY,
        allBytes: mockDone + [...mockKept].reduce((n, t) => n + tierBytes(t), 0),
        loadAtLaunch: localStorage.getItem('mock.loadAtLaunch') === '1', autoUpdates: true, canUpdate: true, lastCheck: Date.now() - 3.6e6 }, 30)
      break
    case 'setLoadAtLaunch': localStorage.setItem('mock.loadAtLaunch', c.on ? '1' : '0'); break
    case 'deleteModel':
      mockDone = 0; mockState = 'unloaded'
      emit({ type: 'state', llm: 'unloaded' }); emit({ type: 'setup', ...mockSetup('needed') }, 300)
      break
    case 'setupPause':
      clearInterval(mockTimer)
      emit({ type: 'setup', ...mockSetup('needed') })
      break
    case 'load':
      mockState = 'loading'; emit({ type: 'state', llm: 'loading' })
      mockState = 'loaded'; emit({ type: 'state', llm: 'loaded' }, 1400); emit({ type: 'loaded', seconds: 1.4, context: 16384 }, 1400)
      break
    case 'unload':
      emit({ type: 'state', llm: 'unloading' }); mockState = 'unloaded'; emit({ type: 'state', llm: 'unloaded' }, 500)
      break
    case 'generate': {
      // One token every 45 ms, like a slow engine; tps is the running average, as the native side reports it.
      const run = { id: c.id, start: Date.now(), timers: [] as number[], marks: [] as number[] }
      mockRun = run
      let at = 120
      let tokens = 0
      const say = (text: string) => text.split(/(?<=\s)/).forEach((w) => {
        tokens++
        run.marks.push(at)
        run.timers.push(emit({ type: 'delta', id: c.id, text: w, tokens, tps: 22 + Math.sin(tokens) * 0.6 }, at))
        at += 45
      })
      const lookup = (tool: LookupTool, query: string, ms: number) => {
        run.timers.push(emit({ type: 'phase', id: c.id, phase: 'searching', tool, query }, at))
        run.timers.push(emit({ type: 'phase', id: c.id, phase: 'thinking' }, at + ms))
        at += ms + 60
      }
      say('<think>\nThe user wants a short answer. Keep it crisp.')
      // With the globe on, the reply stops to look things up, as the native loop does: search, read a page, write again.
      if (c.web) {
        lookup('web_search', 'mock search', 1800)
        say('\n\nThe results point to one page. I should read it.')
        lookup('fetch_page', 'https://example.com/', 1400)
        say('\n\nThat covers it.')
      }
      say('\n</think>\n\nHere is a **mock** reply so the interface can be designed outside the app. It streams in word by word, with `code`, lists:\n\n- one\n- two\n\nand a tidy finish.')
      const total = tokens
      run.timers.push(window.setTimeout(() => {
        if (mockRun === run) mockRun = null
        window.__minimum!.receive({ type: 'done', id: c.id, promptTokens: 40, tokens: total, promptMs: 120, generateMs: total * 45, tps: 22.1, stopReason: 0, seconds: (Date.now() - run.start) / 1000 })
      }, at + 80))
      break
    }
    case 'stop':
      if (mockRun) {
        const run = mockRun
        mockRun = null
        run.timers.forEach((t) => clearTimeout(t))
        const elapsed = Date.now() - run.start
        const tokens = run.marks.filter((m) => m <= elapsed).length
        emit({ type: 'done', id: run.id, promptTokens: 40, tokens, promptMs: 120, generateMs: tokens * 45, tps: 22.1, stopReason: 1, seconds: (Date.now() - run.start) / 1000 }, 40)
      }
      break
    case 'micStart': emit({ type: 'micState', recording: true }); break
    case 'micStop':
      emit({ type: 'micState', recording: false, transcribing: true })
      emit({ type: 'transcript', text: 'This was dictated with the built-in speech model.' }, 700)
      break
    case 'micCancel': emit({ type: 'micState', recording: false }); break
    case 'saveFile': {
      // In a browser preview, a plain download stands in for the native save panel.
      const a = document.createElement('a')
      a.href = URL.createObjectURL(new Blob([c.content], { type: 'text/plain' }))
      a.download = c.name
      a.click()
      setTimeout(() => URL.revokeObjectURL(a.href), 1000)
      emit({ type: 'saved', id: c.id, ok: true }, 50)
      break
    }
    case 'loadChats': emit({ type: 'chats', data: localStorage.getItem('minimum.chats') ?? '[]' }); break
    case 'saveChats': localStorage.setItem('minimum.chats', c.data); break
    case 'title': emit({ type: 'title', chatId: c.chatId, title: c.text.split(/\s+/).slice(0, 5).join(' ') }, 300); break
  }
}
