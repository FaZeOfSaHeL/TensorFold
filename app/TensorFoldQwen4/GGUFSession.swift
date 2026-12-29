import Foundation
import llama

struct GGUFError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

final class GGUFStop: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    func check() throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw CancellationError() }
    }
}

/// All native calls run on the engine's serial worker, never on a SwiftUI thread.
final class GGUFSession {
    struct ResultText {
        let text: String
        let input: Int
        let output: Int
        let limited: Bool
        let dropped: Int
    }
    private static let backend: Void = { llama_backend_init() }()
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    let capacity: Int

    init(file: URL, requested: Int, metal: Bool) throws {
        _ = Self.backend
        var options = llama_model_default_params()
        options.n_gpu_layers = metal ? -1 : 0
        options.load_mode = LLAMA_LOAD_MODE_MMAP
        guard let loaded = file.path.withCString({ llama_model_load_from_file($0, options) }) else {
            throw GGUFError("GGUF konnte nicht geöffnet werden. Prüfe Modellformat und freien Speicher.")
        }
        guard llama_model_has_decoder(loaded), !llama_model_has_encoder(loaded),
              let vocabulary = llama_model_get_vocab(loaded) else {
            llama_model_free(loaded)
            throw GGUFError("Wähle ein GGUF-Sprachmodell für die Textgenerierung.")
        }
        var params = llama_context_default_params()
        let train = max(128, Int(llama_model_n_ctx_train(loaded)))
        params.n_ctx = UInt32(min(train, min(8192, max(128, requested))))
        params.n_batch = min(256, params.n_ctx)
        params.n_ubatch = min(128, params.n_batch)
        let threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 1)))
        params.n_threads = threads
        params.n_threads_batch = threads
        guard let ctx = llama_init_from_model(loaded, params) else {
            llama_model_free(loaded)
            throw GGUFError("Für dieses Modell reicht der Speicher möglicherweise nicht. Reduziere den Kontext oder wähle ein kleineres Modell.")
        }
        model = loaded
        vocab = vocabulary
        context = ctx
        capacity = Int(llama_n_ctx(ctx))
    }

    deinit {
        llama_free(context)
        llama_model_free(model)
    }

    private func render(_ messages: [(String, String)]) -> String {
        if let template = llama_model_chat_template(model, nil) {
            var buffers = [UnsafeMutablePointer<CChar>]()
            defer { for ptr in buffers { free(ptr) } }
            var entries = [llama_chat_message]()
            for (role, content) in messages {
                guard let r = strdup(role) else { break }
                buffers.append(r)
                guard let c = strdup(content.replacingOccurrences(of: "\u{0}", with: " ")) else { break }
                buffers.append(c)
                entries.append(llama_chat_message(role: UnsafePointer(r), content: UnsafePointer(c)))
            }
            if entries.count == messages.count {
                var out = [CChar](repeating: 0, count: 8192)
                for _ in 0..<2 {
                    let cap = Int32(out.count)
                    let size = llama_chat_apply_template(template, entries, entries.count, true, &out, cap)
                    if size <= 0 || size >= 2_000_000 { break }
                    if size < cap { return String(decoding: out.prefix(Int(size)).map { UInt8(bitPattern: $0) }, as: UTF8.self) }
                    out = [CChar](repeating: 0, count: Int(size) + 1)
                }
            }
        }
        return messages.map { "\($0.0): \($0.1)" }.joined(separator: "\n") + "\nassistant:"
    }

    private func tokens(_ text: String) throws -> [llama_token] {
        let n = text.utf8.count
        guard n < 2_000_000 else { throw GGUFError("Eingabe zu lang. Kürze den Dokumentauszug.") }
        var buffer = [llama_token](repeating: 0, count: n + 128)
        let maxTokens = Int32(buffer.count)
        let count = text.withCString { llama_tokenize(vocab, $0, Int32(n), &buffer, maxTokens, true, true) }
        guard count > 0 else { throw GGUFError("Das Modell konnte den Text nicht einlesen.") }
        return Array(buffer.prefix(Int(count)))
    }

    func generate(system: String, history: [(String, String)], question: String, maxTokens: Int, temperature: Float,
                  stop: GGUFStop, onText: (String) -> Void) throws -> ResultText {
        try stop.check()
        var history = Array(history.suffix(24))
        var prompt = [llama_token]()
        var dropped = 0
        let reserve = max(8, min(256, maxTokens, capacity / 5))
        while true {
            try stop.check()
            let turns = [("system", system)] + history + [("user", question)]
            prompt = try tokens(render(turns))
            if prompt.count + reserve < capacity { break }
            guard !history.isEmpty else { throw GGUFError("Die Frage mit Anhang ist für den Kontext zu lang. Kürze den Auszug oder erhöhe die Kontextlänge.") }
            let remove = min(history.count, 2)
            history.removeFirst(remove)
            dropped += remove
        }
        guard let mem = llama_get_memory(context) else { throw GGUFError("Das Modell hat keinen verwendbaren Kontext.") }
        llama_memory_clear(mem, true)
        guard let batch = llama_batch_ext_init(context) else { throw GGUFError("Kein Speicher für die Eingabe.") }
        defer { llama_batch_ext_free(batch) }
        var position: Int32 = 0
        func evaluate(_ part: ArraySlice<llama_token>, output: Bool) throws {
            try stop.check()
            llama_batch_ext_clear(batch)
            for i in part.indices {
                let idx = llama_batch_ext_add_token(batch, 0, part[i])
                guard idx >= 0, llama_batch_ext_set_pos(batch, idx, &position),
                      llama_batch_ext_set_output_logits(batch, idx, output && i == part.endIndex - 1) else {
                    throw GGUFError("Die Eingabe konnte nicht vorbereitet werden.")
                }
                position += 1
            }
            guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else {
                throw GGUFError("GGUF-Auswertung fehlgeschlagen. Wähle einen kleineren Kontext.")
            }
        }
        let step = max(1, min(128, Int(llama_n_batch(context))))
        for i in stride(from: 0, to: prompt.count, by: step) {
            let end = min(i + step, prompt.count)
            try evaluate(prompt[i..<end], output: end == prompt.count)
        }
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw GGUFError("Die Textauswahl konnte nicht gestartet werden.")
        }
        defer { llama_sampler_free(sampler) }
        if temperature > 0.001 {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.92, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 1..<UInt32.max)))
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        }
        var bytes = [UInt8]()
        var fragment = [CChar](repeating: 0, count: 512)
        var generated = 0
        var lastUpdate = Date.distantPast
        let limit = min(capacity - prompt.count - 1, maxTokens)
        for i in 0..<limit {
            try stop.check()
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            var size = Int32(fragment.count)
            var length = llama_token_to_piece(vocab, token, &fragment, size, 0, false)
            if length < 0 && length > -65536 {
                size = -length
                fragment = [CChar](repeating: 0, count: Int(size))
                length = llama_token_to_piece(vocab, token, &fragment, size, 0, false)
            }
            guard length >= 0 else { throw GGUFError("Ein Ausgabetoken konnte nicht gelesen werden.") }
            bytes.append(contentsOf: fragment.prefix(Int(length)).map { UInt8(bitPattern: $0) })
            generated += 1
            if Date().timeIntervalSince(lastUpdate) >= 0.06, let partial = String(bytes: bytes, encoding: .utf8) {
                lastUpdate = Date()
                onText(partial)
            }
            if i + 1 < limit { try evaluate([token][...], output: true) }
        }
        try stop.check()
        let text = String(decoding: bytes, as: UTF8.self)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GGUFError("Das Modell hat keine Textantwort erzeugt.")
        }
        return ResultText(text: text, input: prompt.count, output: generated, limited: generated == limit, dropped: dropped)
    }
}
