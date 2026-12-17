// Bridge between the React interface and the native Minimum engine.
// Native → JS: window.__minimum.receive(event)
// JS → native: window.webkit.messageHandlers.minimum.postMessage(command)

export type LlmState = 'unloaded' | 'loading' | 'loaded' | 'unloading'

export type ThinkingLevel = 'instant' | 'balanced' | 'ultra'

/** First-launch model download. `done` and `total` are bytes; `speed` bytes per second; `eta` seconds. */
export type SetupPhase = 'needed' | 'downloading' | 'verifying' | 'ready' | 'error'
/** Settings page: what the native side knows. Bytes for sizes; `lastCheck` in ms since 1970. */
export type SettingsInfo = { version: string; build: string; modelReady: boolean; modelBytes: number; free: number
  loadAtLaunch: boolean; autoUpdates: boolean; canUpdate: boolean; lastCheck?: number }
export type SetupState = { phase: SetupPhase; done: number; total: number; free: number; speed?: number; eta?: number; message?: string }

export type NativeEvent =
  | { type: 'hello'; llm: LlmState; model: string; quant: string; modelBytes: number; context: number; setup: SetupState }
  | ({ type: 'setup' } & SetupState)
  | ({ type: 'settings' } & SettingsInfo)
  | { type: 'state'; llm: LlmState }
  | { type: 'loaded'; seconds: number; context: number }
  | { type: 'delta'; id: string; text: string; tokens: number; tps: number }
  | { type: 'done'; id: string; promptTokens: number; tokens: number; promptMs: number; generateMs: number; tps: number; stopReason: number; seconds: number }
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
  | { cmd: 'setupStart' }
  | { cmd: 'setupPause' }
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

export const isNative = () => !!window.webkit?.messageHandlers?.minimum

export function send(c: Command) {
  const h = window.webkit?.messageHandlers?.minimum
  if (h) h.postMessage(c)
  else mock(c)
}

// ---- Design-time stand-in so the interface can be previewed outside the app ----
let mockState: LlmState = 'unloaded'
// Preview the setup screen in a browser with ?setup in the address.
const MOCK_TOTAL = 2691495283
let mockDone = new URLSearchParams(location.search).has('setup') ? 0 : MOCK_TOTAL
let mockTimer = 0
const mockSetup = (phase: SetupPhase, extra: Partial<SetupState> = {}): SetupState =>
  ({ phase, done: mockDone, total: MOCK_TOTAL, free: 412e9, ...extra })
let mockRun: { id: string; start: number; timers: number[] } | null = null
function emit(e: NativeEvent, ms = 0): number { return window.setTimeout(() => window.__minimum!.receive(e), ms) }
function mock(c: Command) {
  switch (c.cmd) {
    case 'hello':
      emit({ type: 'hello', llm: mockState, model: 'Minimum 1.0', quant: 'Q4_K_S', modelBytes: 2631774272, context: 16384,
        setup: mockSetup(mockDone >= MOCK_TOTAL ? 'ready' : 'needed') }, 50)
      break
    case 'setupStart':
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
      const words = '<think>\nThe user wants a short answer. Keep it crisp.\n</think>\n\nHere is a **mock** reply so the interface can be designed outside the app. It streams in word by word, with `code`, lists:\n\n- one\n- two\n\nand a tidy finish.'.split(/(?<=\s)/)
      // One token every 45 ms, like a slow engine; tps is the running average, as the native side reports it.
      const run = { id: c.id, start: Date.now(), timers: [] as number[] }
      mockRun = run
      words.forEach((w, i) => run.timers.push(emit({ type: 'delta', id: c.id, text: w, tokens: i + 1, tps: 22 + Math.sin(i) * 0.6 }, 120 + i * 45)))
      run.timers.push(window.setTimeout(() => {
        if (mockRun === run) mockRun = null
        window.__minimum!.receive({ type: 'done', id: c.id, promptTokens: 40, tokens: words.length, promptMs: 120, generateMs: words.length * 45, tps: 22.1, stopReason: 0, seconds: 0.2 + words.length * 0.045 })
      }, 200 + words.length * 45))
      break
    }
    case 'stop':
      if (mockRun) {
        const run = mockRun
        mockRun = null
        run.timers.forEach((t) => clearTimeout(t))
        const tokens = Math.max(0, Math.floor((Date.now() - run.start - 120) / 45))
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
