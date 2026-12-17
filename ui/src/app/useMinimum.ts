import { useCallback, useEffect, useRef, useState } from 'react'
import { onNative, send, type LlmState } from '@/lib/bridge'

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
}
export type Conversation = { id: string; title: string; createdAt: number; updatedAt: number; messages: Message[] }
export type ModelInfo = { name: string; quant: string; bytes: number; context: number }

const SYSTEM = 'You are Minimum, a private assistant running entirely on this Mac. Be clear and direct. Use Markdown when it helps.'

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

export function useMinimum() {
  const [llm, setLlm] = useState<LlmState>('unloaded')
  const [model, setModel] = useState<ModelInfo>({ name: 'DeepSeek V4 Pro · Qwen3.5 4B', quant: 'Q4_K_S', bytes: 0, context: 16384 })
  const [messages, setMessages] = useState<Message[]>([])
  const [liveTps, setLiveTps] = useState(0)
  const [lastTps, setLastTps] = useState(0)
  const [tpsHistory, setTpsHistory] = useState<number[]>([])
  const [loadSeconds, setLoadSeconds] = useState<number | null>(null)
  const [usedTokens, setUsedTokens] = useState(0)
  const [lastRun, setLastRun] = useState<{ prompt: number; reply: number }>({ prompt: 0, reply: 0 })
  const [micStopSignal, setMicStopSignal] = useState(0)
  const [mic, setMic] = useState<{ recording: boolean; transcribing: boolean; level: number }>({ recording: false, transcribing: false, level: 0 })
  const [transcript, setTranscript] = useState<{ text: string; n: number } | null>(null)
  const [toast, setToast] = useState<{ text: string; n: number } | null>(null)
  const activeId = useRef<string | null>(null)
  const [chats, setChats] = useState<Conversation[]>([])
  const [chatId, setChatId] = useState<string>(() => uid())
  const chatsLoaded = useRef(false)
  const chatsRef = useRef<Conversation[]>([])
  chatsRef.current = chats
  const chatIdRef = useRef(chatId)
  chatIdRef.current = chatId
  const messagesRef = useRef<Message[]>([])
  messagesRef.current = messages

  const generating = messages.some((m) => m.streaming)

  const notify = useCallback((text: string) => setToast({ text, n: Date.now() }), [])

  useEffect(() => {
    const off = onNative((e) => {
      switch (e.type) {
        case 'hello':
          setLlm(e.llm)
          setModel({ name: e.model, quant: e.quant, bytes: e.modelBytes, context: e.context })
          break
        case 'state':
          setLlm(e.llm)
          if (e.llm === 'unloaded') { setLiveTps(0) }
          break
        case 'loaded':
          setLoadSeconds(e.seconds)
          break
        case 'delta':
          if (e.tps > 0) {
            setLiveTps(e.tps)
            setTpsHistory((h) => [...h.slice(-59), e.tps])
          }
          setMessages((ms) => ms.map((m) => {
            if (m.id !== e.id) return m
            const content = m.content + e.text
            const thinkEndedAt = !m.thinkEndedAt && content.includes('</think>') ? Date.now() : m.thinkEndedAt
            return { ...m, content, thinkEndedAt }
          }))
          break
        case 'done':
          activeId.current = null
          setLiveTps(0)
          setLastTps(e.tps)
          setUsedTokens(e.promptTokens + e.tokens)
          setLastRun({ prompt: e.promptTokens, reply: e.tokens })
          setMessages((ms) => ms.map((m) => m.id === e.id
            ? { ...m, streaming: false, stats: { promptTokens: e.promptTokens, tokens: e.tokens, tps: e.tps, seconds: e.seconds, promptMs: e.promptMs, stopReason: e.stopReason } }
            : m))
          break
        case 'error':
          if (e.id) {
            activeId.current = null
            setLiveTps(0)
            setMessages((ms) => ms.map((m) => m.id === e.id ? { ...m, streaming: false, error: e.message } : m))
          }
          notify(e.message)
          break
        case 'micState':
          setMic((m) => ({ ...m, recording: e.recording, transcribing: !!e.transcribing, level: e.recording ? m.level : 0 }))
          break
        case 'micLevel':
          setMic((m) => ({ ...m, level: e.level }))
          break
        case 'transcript':
          setMic((m) => ({ ...m, transcribing: false }))
          if (!e.text) notify('No speech was heard.')
          if (e.text) setTranscript({ text: e.text, n: Date.now() })
          break
        case 'chats':
          try {
            const list = JSON.parse(e.data) as Conversation[]
            if (Array.isArray(list)) setChats(list.sort((a, b) => b.updatedAt - a.updatedAt))
          } catch { /* a damaged file starts fresh */ }
          chatsLoaded.current = true
          break
        case 'micError':
          setMic({ recording: false, transcribing: false, level: 0 })
          setMicStopSignal((n) => n + 1)
          notify(e.message)
          break
      }
    })
    send({ cmd: 'hello' })
    send({ cmd: 'loadChats' })
    return off
  }, [notify])

  const load = useCallback(() => send({ cmd: 'load' }), [])
  const unload = useCallback(() => send({ cmd: 'unload' }), [])
  const stop = useCallback(() => send({ cmd: 'stop' }), [])

  const ask = useCallback((text: string, temperature = 0.7) => {
    const trimmed = text.trim()
    if (!trimmed || activeId.current) return
    const user: Message = { id: uid(), role: 'user', content: trimmed }
    const reply: Message = { id: uid(), role: 'assistant', content: '', streaming: true, startedAt: Date.now() }
    activeId.current = reply.id
    setTpsHistory([])
    const history = [...messagesRef.current, user]
      .filter((m) => !m.error && (m.role === 'user' || m.content))
      .map((m) => ({ role: m.role, content: m.role === 'assistant' ? splitThinking(m.content).answer : m.content }))
    send({ cmd: 'generate', id: reply.id, temperature, messages: [{ role: 'system', content: SYSTEM }, ...history] })
    setMessages((ms) => [...ms, user, reply])
  }, [])


  // Save the open conversation whenever a turn settles.
  useEffect(() => {
    if (!chatsLoaded.current || generating || messages.length === 0) return
    const list = chatsRef.current
    const settled = messages.map(({ streaming: _s, ...m }) => m)
    const existing = list.find((c) => c.id === chatId)
    if (existing && existing.messages.length === settled.length && existing.messages.at(-1)?.content === settled.at(-1)?.content) return
    const firstUser = settled.find((m) => m.role === 'user')?.content ?? 'New conversation'
    const next: Conversation = existing
      ? { ...existing, messages: settled, updatedAt: Date.now() }
      : { id: chatId, title: firstUser.replace(/\s+/g, ' ').slice(0, 64), createdAt: Date.now(), updatedAt: Date.now(), messages: settled }
    const out = [next, ...list.filter((c) => c.id !== chatId)]
    setChats(out)
    send({ cmd: 'saveChats', data: JSON.stringify(out) })
  }, [messages, generating, chatId])

  const resetRun = () => { setUsedTokens(0); setTpsHistory([]); setLastRun({ prompt: 0, reply: 0 }) }

  const newChat = useCallback(() => {
    if (activeId.current) send({ cmd: 'stop' })
    setChatId(uid()); setMessages([]); resetRun()
  }, [])

  const openChat = useCallback((id: string) => {
    if (activeId.current) return
    const c = chatsRef.current.find((x) => x.id === id)
    if (c) { setChatId(id); setMessages(c.messages); resetRun() }
  }, [])

  const deleteChat = useCallback((id: string) => {
    const out = chatsRef.current.filter((c) => c.id !== id)
    setChats(out)
    send({ cmd: 'saveChats', data: JSON.stringify(out) })
    if (chatIdRef.current === id) {
      if (activeId.current) send({ cmd: 'stop' })
      setChatId(uid()); setMessages([]); resetRun()
    }
  }, [])

  const deleteAll = useCallback(() => {
    if (activeId.current) send({ cmd: 'stop' })
    setChats([]); send({ cmd: 'saveChats', data: '[]' })
    setChatId(uid()); setMessages([]); resetRun()
  }, [])

  const micStart = useCallback(() => send({ cmd: 'micStart' }), [])
  const micStop = useCallback(() => send({ cmd: 'micStop' }), [])
  const micCancel = useCallback(() => send({ cmd: 'micCancel' }), [])

  return {
    llm, model, messages, generating, liveTps, lastTps, tpsHistory, loadSeconds, usedTokens, lastRun, micStopSignal,
    mic, transcript, toast, notify,
    chats, chatId, newChat, openChat, deleteChat, deleteAll,
    load, unload, stop, ask, micStart, micStop, micCancel,
  }
}

export type Minimum = ReturnType<typeof useMinimum>
