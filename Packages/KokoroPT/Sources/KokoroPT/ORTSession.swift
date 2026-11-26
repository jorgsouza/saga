import Foundation
import ONNXRuntime

/// Sessão mínima do ONNX Runtime pela API em C, só com o que o Kokoro usa:
/// entradas `input_ids` (int64 [1,N]), `style` (float [1,256]), `speed` (float [1]) e saída `waveform`.
final class ORTSession {
    private let api: OrtApi
    private var env: OpaquePointer?
    private var session: OpaquePointer?
    private var memInfo: OpaquePointer?

    init(modelPath: String, threads: Int32 = 0) throws {
        guard let base = OrtGetApiBase(), let apiPtr = base.pointee.GetApi(UInt32(ORT_API_VERSION)) else {
            throw KokoroError.onnx("versão da API incompatível")
        }
        api = apiPtr.pointee
        try check(api.CreateEnv(ORT_LOGGING_LEVEL_WARNING, "kokoro", &env))
        var opts: OpaquePointer?
        try check(api.CreateSessionOptions(&opts))
        defer { api.ReleaseSessionOptions(opts) }
        if threads > 0 { try check(api.SetIntraOpNumThreads(opts, threads)) }
        try check(api.SetSessionGraphOptimizationLevel(opts, ORT_ENABLE_ALL))
        try check(api.CreateSession(env, modelPath, opts, &session))
        try check(api.CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memInfo))
    }

    deinit {
        api.ReleaseMemoryInfo(memInfo)
        api.ReleaseSession(session)
        api.ReleaseEnv(env)
    }

    private func check(_ status: OpaquePointer?) throws {
        guard let status else { return }
        let message = api.GetErrorMessage(status).map { String(cString: $0) } ?? "erro desconhecido"
        api.ReleaseStatus(status)
        throw KokoroError.onnx(message)
    }

    private func tensor(_ buf: UnsafeMutableRawBufferPointer, shape: [Int64], type: ONNXTensorElementDataType) throws -> OpaquePointer? {
        var value: OpaquePointer?
        try shape.withUnsafeBufferPointer { sh in
            try check(api.CreateTensorWithDataAsOrtValue(memInfo, buf.baseAddress, buf.count, sh.baseAddress, shape.count, type, &value))
        }
        return value
    }

    /// Roda o modelo e devolve as amostras de áudio (24 kHz, mono).
    func run(ids: [Int64], style: [Float], speed: Float) throws -> [Float] {
        var ids = ids, style = style, speedArr = [speed]
        let idsShape: [Int64] = [1, Int64(ids.count)], styleShape: [Int64] = [1, Int64(style.count)]
        // Os buffers precisam viver até o fim do Run: os tensores apontam para eles sem copiar.
        return try ids.withUnsafeMutableBytes { idsBuf in
            try style.withUnsafeMutableBytes { styleBuf in
                try speedArr.withUnsafeMutableBytes { speedBuf in
                    // um por vez, com o defer já registrado: se o 2º falhar, o 1º é liberado
                    var inputs: [OpaquePointer?] = []
                    defer { inputs.forEach { api.ReleaseValue($0) } }
                    inputs.append(try tensor(idsBuf, shape: idsShape, type: ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64))
                    inputs.append(try tensor(styleBuf, shape: styleShape, type: ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT))
                    inputs.append(try tensor(speedBuf, shape: [1], type: ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT))
                    let names: [String] = ["input_ids", "style", "speed"]
                    let inNames: [UnsafePointer<CChar>?] = names.map { UnsafePointer(strdup($0)) }
                    let outNames: [UnsafePointer<CChar>?] = [UnsafePointer(strdup("waveform"))]
                    defer { (inNames + outNames).forEach { free(UnsafeMutablePointer(mutating: $0)) } }

                    var output: OpaquePointer?
                    try inNames.withUnsafeBufferPointer { inN in
                        try inputs.withUnsafeBufferPointer { inV in
                            try outNames.withUnsafeBufferPointer { outN in
                                try check(api.Run(session, nil, inN.baseAddress, inV.baseAddress, 3, outN.baseAddress, 1, &output))
                            }
                        }
                    }
                    defer { api.ReleaseValue(output) }

                    var info: OpaquePointer?
                    try check(api.GetTensorTypeAndShape(output, &info))
                    defer { api.ReleaseTensorTypeAndShapeInfo(info) }
                    var type = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED
                    try check(api.GetTensorElementType(info, &type))
                    guard type == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT else { throw KokoroError.onnx("saída não é float32 (tipo \(type.rawValue))") }
                    var count = 0
                    try check(api.GetTensorShapeElementCount(info, &count))
                    var raw: UnsafeMutableRawPointer?
                    try check(api.GetTensorMutableData(output, &raw))
                    guard let raw else { throw KokoroError.onnx("saída vazia") }
                    return Array(UnsafeBufferPointer(start: raw.assumingMemoryBound(to: Float.self), count: count))
                }
            }
        }
    }
}
