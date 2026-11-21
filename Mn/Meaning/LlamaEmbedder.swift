#if arch(arm64)
import Accelerate
internal import CLlama
import Foundation

/// EmbeddingGemma 2's text model on llama.cpp (`scripts/build-llama.sh`), in this process: a text in, one 768-number
/// vector out, mean-pooled over its tokens and scaled to unit length. The model attends both ways and keeps nothing
/// between calls, so texts go together, each its own sequence in one batch. About 250 MB on the GPU (Metal), or the CPU
/// where the GPU won't take it; `close()` frees it. One thread at a time.
nonisolated final class LlamaEmbedder: @unchecked Sendable {
    enum Device: String, Sendable { case gpu, cpu }

    let device: Device
    private(set) var loadSeconds = 0.0

    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var batch: OpaquePointer?
    private let vocabulary: OpaquePointer?
    /// The vector's length (the output projection's).
    let outputWidth: Int
    /// The most tokens a batch holds, and so the longest text.
    private let capacity: Int
    private static let inputsPerBatch = 32

    /// `maxTokens`: the longest text (longer is cut, keeping its end token) and a batch's size.
    init(model path: URL, device: Device = .gpu, maxTokens: Int = 1024) throws {
        let started = Date()
        _ = Self.setUp
        self.device = device
        var modelOptions = llama_model_default_params()
        modelOptions.n_gpu_layers = device == .gpu ? 999 : 0
        guard let model = llama_model_load_from_file(path.path, modelOptions) else {
            throw EmbedderError("can't load \(path.lastPathComponent)")
        }
        var options = llama_context_default_params()
        options.embeddings = true
        options.pooling_type = LLAMA_POOLING_TYPE_MEAN
        options.n_ctx = UInt32(maxTokens)
        options.n_batch = UInt32(maxTokens)
        options.n_ubatch = UInt32(maxTokens)
        options.n_seq_max = UInt32(Self.inputsPerBatch)
        options.kv_unified = true
        if device == .cpu {
            // The performance cores only: the efficiency ones hold a batch back.
            let threads = Int32(Self.performanceCores)
            options.n_threads = threads
            options.n_threads_batch = threads
            options.offload_kqv = false
        }
        guard let context = llama_init_from_model(model, options) else {
            llama_model_free(model)
            throw EmbedderError("can't make a llama.cpp context")
        }
        self.model = model
        self.context = context
        batch = llama_batch_ext_init(context)
        vocabulary = llama_model_get_vocab(model)
        outputWidth = Int(llama_model_n_embd_out(model))
        capacity = maxTokens
        // The GPU's pipelines are built by the first calls: now, rather than on the first query.
        do {
            _ = try embed([MeaningPrompts.query("warm up"), MeaningPrompts.document("warm up", title: nil)])
            _ = try embed([MeaningPrompts.query("warm up")])
        } catch {
            close()
            throw error
        }
        loadSeconds = Date().timeIntervalSince(started)
    }

    deinit { close() }

    func close() {
        if let batch { llama_batch_ext_free(batch) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        batch = nil
        context = nil
        model = nil
    }

    /// One unit-length vector per text, in order. Texts share batches while they fit.
    func embed(_ texts: [String]) throws -> [[Float]] {
        guard context != nil else { throw EmbedderError("the embedder is closed") }
        var vectors: [[Float]] = []
        var group: [[llama_token]] = []
        var groupTokens = 0
        func encodeGroup() throws {
            guard !group.isEmpty else { return }
            vectors += try encode(group)
            group = []
            groupTokens = 0
        }
        for text in texts {
            let tokens = tokens(of: text)
            if group.count == Self.inputsPerBatch || groupTokens + tokens.count > capacity { try encodeGroup() }
            group.append(tokens)
            groupTokens += tokens.count
        }
        try encodeGroup()
        return vectors
    }

    /// The text's tokens with the model's start and end ones, cut to `capacity` with the end one kept.
    private func tokens(of text: String) -> [llama_token] {
        let length = Int32(text.utf8.count)
        // Asked with no room, llama.cpp says how many there are, as a negative count.
        let count = -llama_tokenize(vocabulary, text, length, nil, 0, true, true)
        guard count > 0 else { return [] }
        var tokens = [llama_token](repeating: 0, count: Int(count))
        let made = llama_tokenize(vocabulary, text, length, &tokens, count, true, true)
        tokens.removeLast(tokens.count - Int(max(made, 0)))
        if tokens.count > capacity {
            tokens = Array(tokens.prefix(capacity - 1)) + [llama_vocab_eos(vocabulary)]
        }
        return tokens
    }

    /// Each text its own sequence in one batch, each position pooled into its text's vector.
    private func encode(_ inputs: [[llama_token]]) throws -> [[Float]] {
        guard let batch, let context else { throw EmbedderError("the embedder is closed") }
        llama_batch_ext_clear(batch)
        defer { llama_batch_ext_clear(batch) }
        for (sequence, tokens) in inputs.enumerated() {
            for (position, token) in tokens.enumerated() {
                let index = llama_batch_ext_add_token(batch, Int32(sequence), token)
                guard index >= 0 else { throw EmbedderError("the input doesn't fit the batch") }
                var at: [llama_pos] = [llama_pos(position), 0, 0, 0]
                guard llama_batch_ext_set_pos(batch, index, &at), llama_batch_ext_set_output_embd(batch, index, true) else {
                    throw EmbedderError("llama.cpp didn't take position \(position)")
                }
            }
        }
        let status = llama_process(context, LLAMA_PROCESS_TYPE_ENCODE, batch)
        guard status == 0 else { throw EmbedderError("llama.cpp couldn't encode (\(status))") }
        return try inputs.indices.map { sequence in
            guard let pooled = llama_get_embeddings_seq(context, Int32(sequence)) else {
                throw EmbedderError("no vector for input \(sequence)")
            }
            return Self.unitLength(UnsafeBufferPointer(start: pooled, count: outputWidth))
        }
    }

    static func unitLength(_ values: UnsafeBufferPointer<Float>) -> [Float] {
        unitLength(Array(values))
    }

    static func unitLength(_ values: [Float]) -> [Float] {
        var vector = values
        var squares: Float = 0
        vDSP_svesq(vector, 1, &squares, vDSP_Length(vector.count))
        guard squares > 0 else { return vector }
        var scale = 1 / squares.squareRoot()
        vDSP_vsmul(vector, 1, &scale, &vector, 1, vDSP_Length(vector.count))
        return vector
    }

    /// The GPU, or the CPU when the GPU won't take the model.
    static func best(model path: URL, maxTokens: Int = 1024) throws -> LlamaEmbedder {
        if let onGPU = try? LlamaEmbedder(model: path, device: .gpu, maxTokens: maxTokens) { return onGPU }
        return try LlamaEmbedder(model: path, device: .cpu, maxTokens: maxTokens)
    }

    /// The Mac's performance cores, at least 2.
    private static let performanceCores: Int = {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0, cores > 0 { return max(2, Int(cores)) }
        return max(2, min(ProcessInfo.processInfo.activeProcessorCount, 4))
    }()

    /// llama.cpp's process-wide setup, once: its log kept to warnings and errors.
    private static let setUp: Void = {
        let warnings: ggml_log_callback = { level, text, _ in
            guard let text, level != GGML_LOG_LEVEL_CONT, level.rawValue >= GGML_LOG_LEVEL_WARN.rawValue else { return }
            FileHandle.standardError.write(Data(String(cString: text).utf8))
        }
        llama_log_set(warnings, nil)
        llama_backend_init()
    }()
}

nonisolated struct EmbedderError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
#endif

/// EmbeddingGemma 2's prompts: what a query and a document are told apart by. Changing them means every stored vector
/// is made again (`MeaningIndex.vectorVersion`).
nonisolated enum MeaningPrompts {
    static func query(_ text: String) -> String { "task: search result | query: \(text)" }
    static func document(_ text: String, title: String?) -> String {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "title: \(title.isEmpty ? "none" : title) | text: \(text)"
    }
}
