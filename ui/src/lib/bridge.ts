// Bridge between the React interface and the native Minimum engine.
// Native → JS: window.__minimum.receive(event)
// JS → native: window.webkit.messageHandlers.minimum.postMessage(command)

export type LlmState = 'unloaded' | 'loading' | 'loaded' | 'unloading'

export type ThinkingLevel = 'instant' | 'balanced' | 'ultra'

export type NativeEvent =
  | { type: 'hello'; llm: LlmState; model: string; quant: string; modelBytes: number; context: number }
  | { type: 'state'; llm: LlmState }
  | { type: 'loaded'; seconds: number; context: number }
  | { type: 'delta'; id: string; text: string; tokens: number; tps: number }
  | { type: 'done'; id: string; promptTokens: number; tokens: number; promptMs: number; generateMs: number; tps: number; stopReason: number; seconds: number }
  | { type: 'error'; id?: string; message: string }
  | { type: 'micState'; recording: boolean; transcribing?: boolean }
  | { type: 'micLevel'; level: number }
  | { type: 'transcript'; text: string }
  | { type: 'micError'; message: string }
  | { type: 'chats'; data: string }

export type Command =
  | { cmd: 'hello' }
  | { cmd: 'load' }
  | { cmd: 'unload' }
  | { cmd: 'stop' }
  | { cmd: 'generate'; id: string; messages: { role: string; content: string }[]; thinking: ThinkingLevel }
  | { cmd: 'micStart' }
  | { cmd: 'micStop' }
  | { cmd: 'micCancel' }
  | { cmd: 'loadChats' }
  | { cmd: 'saveChats'; data: string }

type Listener = (e: NativeEvent) => void
const listeners = new Set<Listener>()

declare global {
  interface Window {
    __minimum?: { receive: (e: NativeEvent) => void }
    webkit?: { messageHandlers?: { minimum?: { postMessage: (m: Command) => void } } }
  }
}

window.__minimum = { receive: (e) => listeners.forEach((l) => l(e)) }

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
function emit(e: NativeEvent, ms = 0) { setTimeout(() => window.__minimum!.receive(e), ms) }
function mock(c: Command) {
  switch (c.cmd) {
    case 'hello':
      emit({ type: 'hello', llm: mockState, model: 'DeepSeek V4 Pro · Qwen3.5 4B', quant: 'Q4_K_S', modelBytes: 2631774272, context: 16384 }, 50)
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
      let n = 0
      words.forEach((w, i) => emit({ type: 'delta', id: c.id, text: w, tokens: ++n, tps: 58 + Math.sin(i) * 6 }, 120 + i * 45))
      emit({ type: 'done', id: c.id, promptTokens: 40, tokens: words.length, promptMs: 120, generateMs: words.length * 45, tps: 61.2, stopReason: 0, seconds: 2.4 }, 200 + words.length * 45)
      break
    }
    case 'micStart': emit({ type: 'micState', recording: true }); break
    case 'micStop':
      emit({ type: 'micState', recording: false, transcribing: true })
      emit({ type: 'transcript', text: 'This was dictated with the built-in speech model.' }, 700)
      break
    case 'micCancel': emit({ type: 'micState', recording: false }); break
    case 'loadChats': emit({ type: 'chats', data: localStorage.getItem('minimum.chats') ?? '[]' }); break
    case 'saveChats': localStorage.setItem('minimum.chats', c.data); break
  }
}
