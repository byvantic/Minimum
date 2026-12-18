import Foundation
import CEngine

enum SelfTest {
    static func run() {
        mm_backend_init()
        let e = Engine.shared
        let sem = DispatchSemaphore(value: 0)
        print("model:", Engine.resource(ModelStore.activeFile.name) ?? "MISSING")
        e.load { r in print("load:", r); sem.signal() }
        sem.wait()
        print("context:", e.contextSize)
        var out = ""
        e.generate(messages: [("user", "In one short sentence, what is a minimum?")], temperature: 0.6, maxTokens: 400,
                   onPiece: { t, _, _ in out += t }) { r in
            if case .success(let s) = r {
                print(String(format: "prompt %d tok in %.0f ms · generated %d tok · %.1f tok/s · stop %d",
                             s.promptTokens, s.promptMs, s.generatedTokens, s.tokensPerSecond, s.stopReason))
            } else { print("generate:", r) }
            sem.signal()
        }
        sem.wait()
        print("---\n\(out)\n---")
        // 2 s of silence through whisper proves the speech model loads and runs.
        e.transcribe([Float](repeating: 0, count: 32_000)) { r in print("whisper:", r); sem.signal() }
        sem.wait()
        let mem0 = residentMB()
        e.unload { sem.signal() }
        sem.wait()
        e.flushSpeech()
        print(String(format: "unloaded · resident %.0f MB → %.0f MB · loaded=%d", mem0, residentMB(), mm_is_loaded() ? 1 : 0))
        e.shutdown()
    }

    static func load(_ path: String) {
        let (info, failure) = Engine.inspect(path)
        print("inspect:", info.map { "ok, thinks \($0.thinks)" } ?? (failure ?? "failed"))
        let t0 = Date()
        let rc = mm_load(path, Int32(Engine.contextTokens))
        print(String(format: "load: %d in %.1f s · context %d", rc, Date().timeIntervalSince(t0), mm_context_size()))
    }

    static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
}
