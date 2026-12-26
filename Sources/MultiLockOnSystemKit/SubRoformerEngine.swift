import Accelerate
import CoreML
import Darwin
import Foundation

// MARK: - 19p Native Swift Core ML SubRoformer Vocal Separator

/// Configuration matching `archimickey/SubRoformer` (`coreml/base-4stem-perceptual-200k-fp16-v1/config.yaml`).
public struct SubRoformerConfig: Equatable, Sendable {
    public var sampleRate: Int
    public var chunkSize: Int
    public var numOverlap: Int
    public var subbandCount: Int
    public var decimationFactor: Int
    public var analysisFilterLength: Int
    public var upsampleFilterLength: Int
    public var stftNFFT: Int
    public var stftHopLength: Int
    public var stemCount: Int

    public static let `default` = SubRoformerConfig(
        sampleRate: 48_000,
        chunkSize: 96_000,
        numOverlap: 4,
        subbandCount: 128,
        decimationFactor: 60,
        analysisFilterLength: 48_000,
        upsampleFilterLength: 12_000,
        stftNFFT: 32,
        stftHopLength: 8,
        stemCount: 4
    )

    public init(
        sampleRate: Int = 48_000,
        chunkSize: Int = 96_000,
        numOverlap: Int = 4,
        subbandCount: Int = 128,
        decimationFactor: Int = 60,
        analysisFilterLength: Int = 48_000,
        upsampleFilterLength: Int = 12_000,
        stftNFFT: Int = 32,
        stftHopLength: Int = 8,
        stemCount: Int = 4
    ) {
        self.sampleRate = sampleRate
        self.chunkSize = chunkSize
        self.numOverlap = max(1, numOverlap)
        self.subbandCount = subbandCount
        self.decimationFactor = max(1, decimationFactor)
        self.analysisFilterLength = analysisFilterLength
        self.upsampleFilterLength = upsampleFilterLength
        self.stftNFFT = stftNFFT
        self.stftHopLength = max(1, stftHopLength)
        self.stemCount = max(1, stemCount)
    }

    public var olaHopSize: Int { max(1, chunkSize / numOverlap) }
    public var subbandLength: Int { max(1, chunkSize / decimationFactor) }
    public var stftFrameCount: Int { 1 + subbandLength / stftHopLength }
    /// `2 stereo channels * stftNFFT complex bins * 2 (real, imag)` -> `128` for `n_fft = 32`.
    public var featureChannels: Int { 2 * stftNFFT * 2 }
    public var featuresShape: [Int] { [1, subbandCount, stftFrameCount, featureChannels] }
    public var maskShape: [Int] { [1, stemCount, subbandCount, stftFrameCount, featureChannels] }
}

public enum SubRoformerError: Error, LocalizedError, Equatable, Sendable {
    case modelNotInstalled(String)
    case invalidSafetensors(String)
    case invalidWaveFile(String)
    case refusedSourceOverwrite
    case invalidMaskOutput(String)
    case coreMLFailure(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotInstalled(let detail):
            "SubRoformer Core ML model is not installed: \(detail)"
        case .invalidSafetensors(let detail):
            "Invalid SubRoformer dsp.safetensors file: \(detail)"
        case .invalidWaveFile(let detail):
            "Could not read audio WAV for SubRoformer: \(detail)"
        case .refusedSourceOverwrite:
            "Refusing to overwrite the source audio file."
        case .invalidMaskOutput(let detail):
            "SubRoformer mask inference returned an unexpected tensor: \(detail)"
        case .coreMLFailure(let detail):
            "Core ML SubRoformer inference failed: \(detail)"
        }
    }
}

// MARK: - Model Bundle Locator

/// Resolved paths for `archimickey/SubRoformer`'s compiled Core ML package (`mask.mlmodelc` + `dsp.safetensors`).
public struct SubRoformerModelBundle: Equatable, Sendable {
    public static let repositoryID = "archimickey/SubRoformer"
    public static let defaultCoreMLSubpath = "coreml/base-4stem-perceptual-200k-fp16-v1"
    public static let downloadAllowPatterns = ["coreml/base-4stem-perceptual-200k-fp16-v1/**"]
    public static let cachedStemFileName = "SubRoformer.wav"

    public let packageDirectory: URL
    public let maskModelURL: URL
    public let dspSafetensorsURL: URL
    public let configYAMLURL: URL?

    public init(packageDirectory: URL, maskModelURL: URL, dspSafetensorsURL: URL, configYAMLURL: URL? = nil) {
        self.packageDirectory = packageDirectory
        self.maskModelURL = maskModelURL
        self.dspSafetensorsURL = dspSafetensorsURL
        self.configYAMLURL = configYAMLURL
    }

    /// Finds `mask.mlmodelc` and `dsp.safetensors` inside a downloaded repo root or directly linked package folder.
    public static func locate(in rootDirectory: URL) -> SubRoformerModelBundle? {
        let fm = FileManager.default
        let candidates: [URL] = [
            rootDirectory,
            rootDirectory.appending(path: defaultCoreMLSubpath, directoryHint: .isDirectory),
        ]
        for dir in candidates {
            if let found = validatePackageDirectory(dir, fileManager: fm) {
                return found
            }
        }

        let coreMLDir = rootDirectory.appending(path: "coreml", directoryHint: .isDirectory)
        if let children = try? fm.contentsOfDirectory(
            at: coreMLDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if let found = validatePackageDirectory(child, fileManager: fm) {
                    return found
                }
            }
        }
        return nil
    }

    private static func validatePackageDirectory(_ dir: URL, fileManager fm: FileManager) -> SubRoformerModelBundle? {
        let maskURL = dir.appending(path: "mask.mlmodelc", directoryHint: .isDirectory)
        let dspURL = dir.appending(path: "dsp.safetensors", directoryHint: .notDirectory)
        var maskIsDir: ObjCBool = false
        var dspIsDir: ObjCBool = false
        guard fm.fileExists(atPath: maskURL.path, isDirectory: &maskIsDir), maskIsDir.boolValue,
              fm.fileExists(atPath: dspURL.path, isDirectory: &dspIsDir), !dspIsDir.boolValue
        else { return nil }
        // Confirm compiled Core ML package actually contains weights/MIL rather than an empty folder.
        let modelMIL = maskURL.appending(path: "model.mil", directoryHint: .notDirectory)
        let coreMLData = maskURL.appending(path: "coremldata.bin", directoryHint: .notDirectory)
        guard fm.fileExists(atPath: modelMIL.path) || fm.fileExists(atPath: coreMLData.path) else {
            return nil
        }
        let cfgURL = dir.appending(path: "config.yaml", directoryHint: .notDirectory)
        return SubRoformerModelBundle(
            packageDirectory: dir,
            maskModelURL: maskURL,
            dspSafetensorsURL: dspURL,
            configYAMLURL: fm.fileExists(atPath: cfgURL.path) ? cfgURL : nil
        )
    }
}

// MARK: - Pure-Swift Safetensors Reader & Writer

/// Parsed FP32 filterbank buffers from `dsp.safetensors` (`f_center [128]`, `up [12000]`, `w [128, 48000]`).
public struct SubRoformerDSPParameters: Equatable, Sendable {
    public let fCenter: [Float]
    public let up: [Float]
    /// Row-major flattened `[subbandCount, analysisFilterLength]` analysis filters.
    public let w: [Float]
    public let subbandCount: Int
    public let analysisFilterLength: Int

    public init(
        fCenter: [Float],
        up: [Float],
        w: [Float],
        subbandCount: Int,
        analysisFilterLength: Int
    ) throws {
        guard fCenter.count == subbandCount else {
            throw SubRoformerError.invalidSafetensors("f_center length \(fCenter.count) != \(subbandCount).")
        }
        guard !up.isEmpty else {
            throw SubRoformerError.invalidSafetensors("up filter buffer is empty.")
        }
        guard w.count == subbandCount * analysisFilterLength else {
            throw SubRoformerError.invalidSafetensors("w length \(w.count) != \(subbandCount) * \(analysisFilterLength).")
        }
        self.fCenter = fCenter
        self.up = up
        self.w = w
        self.subbandCount = subbandCount
        self.analysisFilterLength = analysisFilterLength
    }

    public static func load(
        fromSafetensorsURL url: URL,
        expectedConfig: SubRoformerConfig = .default
    ) throws -> SubRoformerDSPParameters {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw SubRoformerError.invalidSafetensors("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
        }
        return try parse(safetensorsData: data, expectedConfig: expectedConfig)
    }

    public static func parse(
        safetensorsData data: Data,
        expectedConfig: SubRoformerConfig = .default
    ) throws -> SubRoformerDSPParameters {
        let parsed = try SubRoformerSafetensorsCodec.parseHeader(data)
        let fCenter = try SubRoformerSafetensorsCodec.readFloat32Tensor(
            named: "f_center",
            expectedShape: [expectedConfig.subbandCount],
            from: data,
            header: parsed
        )
        let up = try SubRoformerSafetensorsCodec.readFloat32Tensor(
            named: "up",
            expectedShape: [expectedConfig.upsampleFilterLength],
            from: data,
            header: parsed
        )
        let w = try SubRoformerSafetensorsCodec.readFloat32Tensor(
            named: "w",
            expectedShape: [expectedConfig.subbandCount, expectedConfig.analysisFilterLength],
            from: data,
            header: parsed
        )
        return try SubRoformerDSPParameters(
            fCenter: fCenter,
            up: up,
            w: w,
            subbandCount: expectedConfig.subbandCount,
            analysisFilterLength: expectedConfig.analysisFilterLength
        )
    }
}

public struct SafetensorsTensorEntry: Equatable, Sendable {
    public let name: String
    public let dtype: String
    public let shape: [Int]
    public let byteStart: Int
    public let byteEnd: Int
}

public struct SafetensorsHeader: Equatable, Sendable {
    public let payloadOffset: Int
    public let tensors: [String: SafetensorsTensorEntry]
}

/// Safe bounded pure-Swift reader/writer for Hugging Face `.safetensors` binary archives.
public enum SubRoformerSafetensorsCodec: Sendable {
    private static let maxHeaderBytes = 16 * 1024 * 1024

    public static func parseHeader(_ data: Data) throws -> SafetensorsHeader {
        guard data.count >= 10 else {
            throw SubRoformerError.invalidSafetensors("File too small to contain safetensors header.")
        }
        var rawLen: UInt64 = 0
        for i in 0..<8 {
            rawLen |= UInt64(data[data.startIndex + i]) << (UInt64(i) * 8)
        }
        guard rawLen >= 2, rawLen <= UInt64(maxHeaderBytes) else {
            throw SubRoformerError.invalidSafetensors("Header length \(rawLen) out of bounds.")
        }
        let headerLen = Int(rawLen)
        let payloadOffset = 8 + headerLen
        guard payloadOffset <= data.count else {
            throw SubRoformerError.invalidSafetensors("Truncated safetensors header.")
        }

        let headerSlice = data.subdata(in: (data.startIndex + 8)..<(data.startIndex + payloadOffset))
        guard let jsonObj = try? JSONSerialization.jsonObject(with: headerSlice) as? [String: Any] else {
            throw SubRoformerError.invalidSafetensors("Header is not a valid JSON object.")
        }

        var tensors: [String: SafetensorsTensorEntry] = [:]
        for (name, value) in jsonObj where name != "__metadata__" {
            guard let dict = value as? [String: Any],
                  let dtype = dict["dtype"] as? String,
                  let shapeNums = dict["shape"] as? [NSNumber],
                  let offsets = dict["data_offsets"] as? [NSNumber],
                  offsets.count == 2
            else {
                throw SubRoformerError.invalidSafetensors("Malformed tensor descriptor for '\(name)'.")
            }
            let shape = shapeNums.map(\.intValue)
            let start = offsets[0].intValue
            let end = offsets[1].intValue
            guard shape.allSatisfy({ $0 >= 0 }), start >= 0, end >= start, payloadOffset + end <= data.count else {
                throw SubRoformerError.invalidSafetensors("Out-of-bounds tensor offsets for '\(name)'.")
            }
            tensors[name] = SafetensorsTensorEntry(
                name: name,
                dtype: dtype,
                shape: shape,
                byteStart: start,
                byteEnd: end
            )
        }
        return SafetensorsHeader(payloadOffset: payloadOffset, tensors: tensors)
    }

    public static func readFloat32Tensor(
        named name: String,
        expectedShape: [Int]?,
        from data: Data,
        header: SafetensorsHeader
    ) throws -> [Float] {
        guard let entry = header.tensors[name] else {
            throw SubRoformerError.invalidSafetensors("Missing required tensor '\(name)'.")
        }
        guard entry.dtype == "F32" else {
            throw SubRoformerError.invalidSafetensors("Expected F32 for '\(name)', found \(entry.dtype).")
        }
        if let expectedShape, entry.shape != expectedShape {
            throw SubRoformerError.invalidSafetensors("Shape mismatch for '\(name)': got \(entry.shape), expected \(expectedShape).")
        }
        let elementCount = entry.shape.reduce(1, *)
        let expectedBytes = elementCount * 4
        guard entry.byteEnd - entry.byteStart == expectedBytes else {
            throw SubRoformerError.invalidSafetensors("Byte size mismatch for '\(name)'.")
        }
        let byteBase = data.startIndex + header.payloadOffset + entry.byteStart
        var result = [Float](repeating: 0, count: elementCount)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let startPtr = base.advanced(by: header.payloadOffset + entry.byteStart)
            for i in 0..<elementCount {
                let b0 = UInt32(startPtr.load(fromByteOffset: i * 4, as: UInt8.self))
                let b1 = UInt32(startPtr.load(fromByteOffset: i * 4 + 1, as: UInt8.self)) << 8
                let b2 = UInt32(startPtr.load(fromByteOffset: i * 4 + 2, as: UInt8.self)) << 16
                let b3 = UInt32(startPtr.load(fromByteOffset: i * 4 + 3, as: UInt8.self)) << 24
                result[i] = Float(bitPattern: b0 | b1 | b2 | b3)
            }
        }
        _ = byteBase
        return result
    }

    /// Encodes named F32 tensors into a standard safetensors binary blob (used in tests and fixtures).
    public static func encodeFloat32Tensors(_ tensors: [(name: String, shape: [Int], values: [Float])]) throws -> Data {
        var headerDict: [String: Any] = [:]
        var payload = Data()
        for tensor in tensors {
            let count = tensor.shape.reduce(1, *)
            guard count == tensor.values.count else {
                throw SubRoformerError.invalidSafetensors("Tensor '\(tensor.name)' value count != shape product.")
            }
            let start = payload.count
            var bytes = Data(capacity: count * 4)
            for val in tensor.values {
                var le = val.bitPattern.littleEndian
                withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
            }
            payload.append(bytes)
            let end = payload.count
            headerDict[tensor.name] = [
                "dtype": "F32",
                "shape": tensor.shape,
                "data_offsets": [start, end],
            ]
        }
        let headerJSON = try JSONSerialization.data(withJSONObject: headerDict, options: [.sortedKeys])
        var out = Data(capacity: 8 + headerJSON.count + payload.count)
        var headerLenLE = UInt64(headerJSON.count).littleEndian
        withUnsafeBytes(of: &headerLenLE) { out.append(contentsOf: $0) }
        out.append(headerJSON)
        out.append(payload)
        return out
    }
}

// MARK: - Injectable Core ML Mask Inference Protocol

/// Protocol abstracting `mask.mlmodelc` inference (`features: Float32 [1, 128, 201, 128]` -> `mask: Float32 [1, 4, 128, 201, 128]`)
/// so deterministic tests run without the 195 MB Core ML weights on disk.
public protocol SubRoformerMaskInferencing: Sendable {
    func predictMask(features: [Float], shape: [Int]) throws -> (mask: [Float], shape: [Int])
}

/// Production Core ML runner loading compiled `mask.mlmodelc` strictly with `MLComputeUnits.cpuAndGPU`.
public final class CoreMLSubRoformerMaskModel: SubRoformerMaskInferencing, @unchecked Sendable {
    // Serializes all Core ML prediction calls so non-Sendable MLModel access is provably race-free.
    private let lock = NSLock()
    private let model: MLModel

    public init(compiledModelURL: URL) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndGPU
        do {
            self.model = try MLModel(contentsOf: compiledModelURL, configuration: configuration)
        } catch {
            throw SubRoformerError.coreMLFailure(error.localizedDescription)
        }
    }

    public func predictMask(features: [Float], shape: [Int]) throws -> (mask: [Float], shape: [Int]) {
        let nsShape = shape.map { NSNumber(value: $0) }
        let expectedCount = shape.reduce(1, *)
        guard features.count == expectedCount else {
            throw SubRoformerError.invalidMaskOutput("Input features count \(features.count) != \(expectedCount).")
        }

        let inputArray: MLMultiArray
        do {
            inputArray = try MLMultiArray(shape: nsShape, dataType: .float32)
        } catch {
            throw SubRoformerError.coreMLFailure("Failed to allocate MLMultiArray: \(error.localizedDescription)")
        }

        let inputPtr = inputArray.dataPointer.bindMemory(to: Float.self, capacity: expectedCount)
        features.withUnsafeBufferPointer { src in
            if let base = src.baseAddress {
                inputPtr.update(from: base, count: expectedCount)
            }
        }

        let provider: MLDictionaryFeatureProvider
        do {
            provider = try MLDictionaryFeatureProvider(dictionary: ["features": MLFeatureValue(multiArray: inputArray)])
        } catch {
            throw SubRoformerError.coreMLFailure("Failed to construct feature provider: \(error.localizedDescription)")
        }

        lock.lock()
        defer { lock.unlock() }
        let prediction: MLFeatureProvider
        do {
            prediction = try model.prediction(from: provider)
        } catch {
            throw SubRoformerError.coreMLFailure(error.localizedDescription)
        }

        guard let outArray = prediction.featureValue(for: "mask")?.multiArrayValue else {
            throw SubRoformerError.invalidMaskOutput("Core ML output is missing the 'mask' tensor.")
        }

        let outShape = outArray.shape.map(\.intValue)
        let outCount = outShape.reduce(1, *)
        var outValues = [Float](repeating: 0, count: outCount)

        if outArray.dataType == .float32 && Self.isRowMajorContiguous(shape: outShape, strides: outArray.strides.map(\.intValue)) {
            let ptr = outArray.dataPointer.bindMemory(to: Float.self, capacity: outCount)
            outValues.withUnsafeMutableBufferPointer { dst in
                if let base = dst.baseAddress {
                    base.update(from: ptr, count: outCount)
                }
            }
        } else {
            let strides = outArray.strides.map(\.intValue)
            Self.copyStrided(outArray, shape: outShape, strides: strides, into: &outValues)
        }
        return (outValues, outShape)
    }

    private static func isRowMajorContiguous(shape: [Int], strides: [Int]) -> Bool {
        guard shape.count == strides.count else { return false }
        var expected = 1
        for i in stride(from: shape.count - 1, through: 0, by: -1) {
            if shape[i] > 1 && strides[i] != expected { return false }
            expected *= max(1, shape[i])
        }
        return true
    }

    private static func copyStrided(_ array: MLMultiArray, shape: [Int], strides: [Int], into dst: inout [Float]) {
        let dims = shape.count
        var indices = [Int](repeating: 0, count: dims)
        let total = dst.count
        for flat in 0..<total {
            var offset = 0
            for d in 0..<dims { offset += indices[d] * strides[d] }
            dst[flat] = array[offset].floatValue
            for d in stride(from: dims - 1, through: 0, by: -1) {
                indices[d] += 1
                if indices[d] < shape[d] { break }
                indices[d] = 0
            }
        }
    }
}

// MARK: - Pure-Swift Stereo WAV I/O (48 kHz PCM16)

public struct SubRoformerStereoAudio: Equatable, Sendable {
    public var left: [Float]
    public var right: [Float]
    public var sampleRate: Int
    public var totalSourceMs: Int

    public var frameCount: Int { min(left.count, right.count) }
    public var durationSeconds: Double {
        sampleRate > 0 ? Double(frameCount) / Double(sampleRate) : 0
    }

    public init(left: [Float], right: [Float], sampleRate: Int, totalSourceMs: Int? = nil) {
        self.left = left
        self.right = right
        self.sampleRate = sampleRate
        self.totalSourceMs = totalSourceMs ?? (sampleRate > 0 ? Int((Double(min(left.count, right.count)) * 1000.0 / Double(sampleRate)).rounded()) : 0)
    }
}

public enum SubRoformerWaveIO: Sendable {
    public static func readStereoFloat32(
        from url: URL,
        targetSampleRate: Int = 48_000,
        startMs: Int? = nil,
        endMs: Int? = nil
    ) throws -> SubRoformerStereoAudio {
        let resolved = url.standardizedFileURL
        guard (try? resolved.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw SubRoformerError.invalidWaveFile("Refusing symlinked audio input.")
        }
        guard let data = try? Data(contentsOf: resolved, options: .mappedIfSafe), data.count >= 44 else {
            throw SubRoformerError.invalidWaveFile("Missing or truncated WAV file.")
        }
        guard data.prefix(4) == Data("RIFF".utf8), data.subdata(in: 8..<12) == Data("WAVE".utf8) else {
            throw SubRoformerError.invalidWaveFile("File is not a RIFF/WAVE container.")
        }

        var offset = 12
        var audioFormat: UInt16 = 1
        var channels: Int = 0
        var sampleRate: Int = 0
        var bitsPerSample: Int = 0
        var dataRange: Range<Int>?

        while offset + 8 <= data.count {
            let id = String(data: data.subdata(in: offset..<(offset + 4)), encoding: .ascii) ?? ""
            let size = Int(readUInt32LE(data, at: offset + 4))
            let bodyStart = offset + 8
            let bodyEnd = min(data.count, bodyStart + size)
            if id == "fmt " && bodyEnd - bodyStart >= 16 {
                audioFormat = readUInt16LE(data, at: bodyStart)
                channels = Int(readUInt16LE(data, at: bodyStart + 2))
                sampleRate = Int(readUInt32LE(data, at: bodyStart + 4))
                bitsPerSample = Int(readUInt16LE(data, at: bodyStart + 14))
            } else if id == "data" {
                dataRange = bodyStart..<bodyEnd
                break
            }
            offset = bodyStart + size + (size % 2)
        }

        guard let range = dataRange,
              (8_000...192_000).contains(sampleRate),
              (1...8).contains(channels),
              [8, 16, 24, 32].contains(bitsPerSample),
              audioFormat == 1 || audioFormat == 3
        else {
            throw SubRoformerError.invalidWaveFile("Unsupported WAV header parameters.")
        }

        let bytesPerSample = bitsPerSample / 8
        let blockAlign = channels * bytesPerSample
        let totalFrames = (range.upperBound - range.lowerBound) / blockAlign
        guard totalFrames > 0 else {
            throw SubRoformerError.invalidWaveFile("WAV has zero audio frames.")
        }

        let totalSourceMs = Int((Double(totalFrames) * 1000.0 / Double(sampleRate)).rounded())
        let firstFrame = startMs.map { min(totalFrames, max(0, Int((Double(max(0, $0)) / 1000.0) * Double(sampleRate)))) } ?? 0
        let lastFrame = endMs.map { min(totalFrames, max(firstFrame, Int((Double(max(0, $0)) / 1000.0) * Double(sampleRate)))) } ?? totalFrames
        let count = lastFrame - firstFrame
        guard count > 0 else {
            return SubRoformerStereoAudio(left: [], right: [], sampleRate: targetSampleRate, totalSourceMs: totalSourceMs)
        }

        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let pcmBase = base.advanced(by: range.lowerBound + firstFrame * blockAlign)
            for f in 0..<count {
                let frameOffset = f * blockAlign
                let lVal = decodeSample(base: pcmBase, byteOffset: frameOffset, bits: bitsPerSample, isFloat: audioFormat == 3)
                let rVal = channels >= 2
                    ? decodeSample(base: pcmBase, byteOffset: frameOffset + bytesPerSample, bits: bitsPerSample, isFloat: audioFormat == 3)
                    : lVal
                left[f] = lVal
                right[f] = rVal
            }
        }

        if sampleRate != targetSampleRate {
            left = resampleLinear(left, from: sampleRate, to: targetSampleRate)
            right = resampleLinear(right, from: sampleRate, to: targetSampleRate)
        }
        return SubRoformerStereoAudio(left: left, right: right, sampleRate: targetSampleRate, totalSourceMs: totalSourceMs)
    }

    public static func writeStereoPCM16Atomically(
        left: [Float],
        right: [Float],
        sampleRate: Int = 48_000,
        to destination: URL
    ) throws {
        let count = min(left.count, right.count)
        let pcmByteCount = count * 2 * 2
        var wav = Data(capacity: 44 + pcmByteCount)
        appendWaveHeader(pcmByteCount: pcmByteCount, sampleRate: sampleRate, to: &wav)

        var interleaved = [Int16](repeating: 0, count: count * 2)
        for i in 0..<count {
            let l = SubRoformerEngine.sanitizeAndClampSample(left[i])
            let r = SubRoformerEngine.sanitizeAndClampSample(right[i])
            interleaved[i * 2] = Int16((l * 32767.0).rounded()).littleEndian
            interleaved[i * 2 + 1] = Int16((r * 32767.0).rounded()).littleEndian
        }
        interleaved.withUnsafeBytes { wav.append(contentsOf: $0) }

        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try wav.write(to: destination, options: .atomic)
    }

    static func resampleLinear(_ samples: [Float], from srcRate: Int, to dstRate: Int) -> [Float] {
        guard !samples.isEmpty, srcRate != dstRate else { return samples }
        let outCount = max(1, Int((Double(samples.count) * Double(dstRate) / Double(srcRate)).rounded()))
        guard samples.count > 1 else { return [Float](repeating: samples[0], count: outCount) }
        var output = [Float](repeating: 0, count: outCount)
        samples.withUnsafeBufferPointer { buf in
            resampleLinearRange(
                sourceSamples: buf,
                sourceBaseIndex: 0,
                totalSourceCount: samples.count,
                outputStartIndex: 0,
                outputCount: outCount,
                sourceRate: srcRate,
                targetRate: dstRate,
                into: &output,
                outputOffset: 0
            )
        }
        return output
    }

    /// Computes linear resampling indices in `Double` per block so long audio tracks past `2^24` samples
    /// (~8.7–17.5 min at 16 kHz) never suffer `Float` index drift or sample skips, and strictly clamps
    /// `vDSP_vlint` control indices so `Int(trunc(control)) <= sliceLength - 2` (never reading past buffer end).
    static func resampleLinearRange(
        sourceSamples: UnsafeBufferPointer<Float>,
        sourceBaseIndex: Int,
        totalSourceCount: Int,
        outputStartIndex: Int,
        outputCount: Int,
        sourceRate: Int,
        targetRate: Int,
        into output: inout [Float],
        outputOffset: Int = 0
    ) {
        guard outputCount > 0, !sourceSamples.isEmpty, totalSourceCount > 0 else { return }
        if totalSourceCount == 1 || sourceSamples.count == 1 {
            let value = sourceSamples[0]
            for j in 0..<outputCount {
                output[outputOffset + j] = value
            }
            return
        }

        let ratio = Double(sourceRate) / Double(targetRate)
        let maxGlobalPos = Double(totalSourceCount - 1)
        let lastAvailableIndex = sourceBaseIndex + sourceSamples.count - 1
        let tailIndex = min(sourceSamples.count - 1, max(0, (totalSourceCount - 1) - sourceBaseIndex))
        let tailValue = sourceSamples[tailIndex]

        // Keep source span per block <= ~4,096 samples (< 2^12), preserving 12+ fractional bits in Float.
        let outBlockSize = max(256, min(16_384, Int((4_096.0 / max(ratio, 1e-6)).rounded(.down))))
        var control = [Float](repeating: 0, count: min(outBlockSize, outputCount))

        var localOut = 0
        while localOut < outputCount {
            let blockLen = min(outBlockSize, outputCount - localOut)
            let blockGlobalOutStart = outputStartIndex + localOut
            let firstGlobalPos = Double(blockGlobalOutStart) * ratio

            if firstGlobalPos >= maxGlobalPos {
                for j in 0..<blockLen {
                    output[outputOffset + localOut + j] = tailValue
                }
                localOut += blockLen
                continue
            }

            let blockBaseGlobalSrc = min(
                lastAvailableIndex - 1,
                max(sourceBaseIndex, Int(floor(firstGlobalPos)))
            )
            let lastInBlockPos = Double(blockGlobalOutStart + blockLen - 1) * ratio
            let blockMaxGlobalSrc = min(
                lastAvailableIndex - 1,
                max(blockBaseGlobalSrc, Int(floor(min(maxGlobalPos, lastInBlockPos))))
            )
            let sliceStartOffset = blockBaseGlobalSrc - sourceBaseIndex
            let sliceLen = (blockMaxGlobalSrc - blockBaseGlobalSrc) + 2
            let maxSafeControl = maxSafeVlintControl(forSliceLength: sliceLen)

            var vlintCount = 0
            for j in 0..<blockLen {
                let globalPos = Double(blockGlobalOutStart + j) * ratio
                if globalPos >= maxGlobalPos {
                    break
                }
                let relPos = globalPos - Double(blockBaseGlobalSrc)
                control[j] = min(maxSafeControl, max(0 as Float, Float(relPos)))
                vlintCount += 1
            }

            if vlintCount > 0, let srcBase = sourceSamples.baseAddress {
                let slicePtr = srcBase.advanced(by: sliceStartOffset)
                output.withUnsafeMutableBufferPointer { outBuf in
                    guard let outBase = outBuf.baseAddress else { return }
                    vDSP_vlint(
                        slicePtr,
                        control,
                        1,
                        outBase.advanced(by: outputOffset + localOut),
                        1,
                        vDSP_Length(vlintCount),
                        vDSP_Length(sliceLen)
                    )
                }
            }

            if vlintCount < blockLen {
                for j in vlintCount..<blockLen {
                    output[outputOffset + localOut + j] = tailValue
                }
            }

            localOut += blockLen
        }
    }

    /// Maximum Float control index for `vDSP_vlint` over a slice of length `sliceLength >= 2`
    /// guaranteeing `Int(trunc(control)) <= sliceLength - 2` so `slice[p + 1]` is always in bounds.
    static func maxSafeVlintControl(forSliceLength sliceLength: Int) -> Float {
        precondition(sliceLength >= 2)
        let maxValidBase = sliceLength - 2
        let candidate = Float(sliceLength - 1).nextDown
        if Int(trunc(candidate)) <= maxValidBase {
            return candidate
        }
        return Float(maxValidBase)
    }

    fileprivate static func appendWaveHeader(pcmByteCount: Int, sampleRate: Int, to wav: inout Data) {
        wav.append(contentsOf: "RIFF".utf8)
        appendUInt32LE(UInt32(36 + pcmByteCount), to: &wav)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        appendUInt32LE(16, to: &wav)
        appendUInt16LE(1, to: &wav) // PCM
        appendUInt16LE(2, to: &wav) // Stereo
        appendUInt32LE(UInt32(sampleRate), to: &wav)
        appendUInt32LE(UInt32(sampleRate * 4), to: &wav)
        appendUInt16LE(4, to: &wav)
        appendUInt16LE(16, to: &wav)
        wav.append(contentsOf: "data".utf8)
        appendUInt32LE(UInt32(pcmByteCount), to: &wav)
    }

    fileprivate static func decodeSample(base: UnsafeRawPointer, byteOffset: Int, bits: Int, isFloat: Bool) -> Float {
        switch bits {
        case 8:
            let u = base.load(fromByteOffset: byteOffset, as: UInt8.self)
            return (Float(u) - 128.0) / 128.0
        case 16:
            let b0 = UInt16(base.load(fromByteOffset: byteOffset, as: UInt8.self))
            let b1 = UInt16(base.load(fromByteOffset: byteOffset + 1, as: UInt8.self)) << 8
            return Float(Int16(bitPattern: b0 | b1)) / 32768.0
        case 24:
            let b0 = Int32(base.load(fromByteOffset: byteOffset, as: UInt8.self))
            let b1 = Int32(base.load(fromByteOffset: byteOffset + 1, as: UInt8.self)) << 8
            let b2 = Int32(base.load(fromByteOffset: byteOffset + 2, as: UInt8.self)) << 16
            var packed = b0 | b1 | b2
            if packed >= 0x800000 { packed -= 0x1000000 }
            return Float(packed) / 8388608.0
        case 32:
            let b0 = UInt32(base.load(fromByteOffset: byteOffset, as: UInt8.self))
            let b1 = UInt32(base.load(fromByteOffset: byteOffset + 1, as: UInt8.self)) << 8
            let b2 = UInt32(base.load(fromByteOffset: byteOffset + 2, as: UInt8.self)) << 16
            let b3 = UInt32(base.load(fromByteOffset: byteOffset + 3, as: UInt8.self)) << 24
            let bits32 = b0 | b1 | b2 | b3
            if isFloat {
                let value = Float(bitPattern: bits32)
                return value.isFinite ? value : 0
            }
            return Float(Int32(bitPattern: bits32)) / 2147483648.0
        default:
            return 0
        }
    }

    fileprivate static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[data.startIndex + offset]) | (UInt16(data[data.startIndex + offset + 1]) << 8)
    }

    fileprivate static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[data.startIndex + offset])
            | (UInt32(data[data.startIndex + offset + 1]) << 8)
            | (UInt32(data[data.startIndex + offset + 2]) << 16)
            | (UInt32(data[data.startIndex + offset + 3]) << 24)
    }

    private static func appendUInt16LE(_ v: UInt16, to data: inout Data) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32LE(_ v: UInt32, to data: inout Data) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - SubRoformer Separation Result & Engine

public struct SubRoformerSeparationResult: Equatable, Sendable {
    public let outputWavURL: URL
    public let elapsedSeconds: Double
    public let peakRssBytes: Int64
    public let sampleRate: Int
    public let durationSeconds: Double
    public let chunkCount: Int
    public let metrics: VocalShootoutMetrics
}

/// Pure-Swift Core ML + Accelerate (`vDSP`) SubRoformer vocal separator (stem 0 only, zero Python deps).
public struct SubRoformerEngine: Sendable {
    public let config: SubRoformerConfig
    public let dsp: SubRoformerDSPParameters

    public init(dsp: SubRoformerDSPParameters, config: SubRoformerConfig = .default) {
        self.dsp = dsp
        self.config = config
    }

    /// Loads `dsp.safetensors` and compiled `mask.mlmodelc` from a downloaded or linked SubRoformer directory.
    public static func load(
        fromModelDirectory directory: URL,
        config: SubRoformerConfig = .default
    ) throws -> (engine: SubRoformerEngine, maskModel: CoreMLSubRoformerMaskModel, bundle: SubRoformerModelBundle) {
        guard let bundle = SubRoformerModelBundle.locate(in: directory) else {
            throw SubRoformerError.modelNotInstalled(
                "Missing mask.mlmodelc or dsp.safetensors in \(directory.lastPathComponent). Download archimickey/SubRoformer in Settings > Dependencies."
            )
        }
        let dsp = try SubRoformerDSPParameters.load(fromSafetensorsURL: bundle.dspSafetensorsURL, expectedConfig: config)
        let maskModel = try CoreMLSubRoformerMaskModel(compiledModelURL: bundle.maskModelURL)
        return (SubRoformerEngine(dsp: dsp, config: config), maskModel, bundle)
    }

    /// Sanitizes non-finite (`NaN`/`±Inf`) samples to `0` and clamps finite values to `[-1.0, 1.0]`.
    @inline(__always)
    public static func sanitizeAndClampSample(_ sample: Float) -> Float {
        sample.isFinite ? min(1.0, max(-1.0, sample)) : 0
    }

    /// Runs 48 kHz 4x OLA separation on `inputAudioURL` and streams finalized vocals (stem 0)
    /// incrementally to a sibling temp file before atomically replacing `outputWavURL`.
    public func separateToWAV(
        inputAudioURL: URL,
        outputWavURL: URL,
        maskModel: any SubRoformerMaskInferencing,
        startMs: Int? = nil,
        endMs: Int? = nil,
        onProgress: (@Sendable (Double, Int, Int) -> Void)? = nil
    ) throws -> SubRoformerSeparationResult {
        guard inputAudioURL.standardizedFileURL != outputWavURL.standardizedFileURL else {
            throw SubRoformerError.refusedSourceOverwrite
        }
        let t0 = ProcessInfo.processInfo.systemUptime
        let reader = try StreamingWaveReader(
            url: inputAudioURL,
            targetSampleRate: config.sampleRate,
            startMs: startMs,
            endMs: endMs
        )
        defer { reader.close() }

        let origLen = reader.targetFrameCount
        let writer = try StreamingPCM16WaveWriter(
            destination: outputWavURL,
            sampleRate: config.sampleRate,
            expectedFrameCount: origLen
        )
        defer { writer.cleanupIfUncommitted() }

        var metricsAccumulator = StreamingMetricsAccumulator()
        var totalChunks = 0

        if origLen > 0 {
            let chunkSize = config.chunkSize
            let hop = config.olaHopSize
            let olaWindow = Self.periodicHannWindow(length: chunkSize)
            let chunkStarts = Self.computeChunkStarts(totalSamples: origLen, chunkSize: chunkSize, hop: hop)
            totalChunks = chunkStarts.count

            let context = DSPWorkContext(config: config, dsp: dsp)
            var olaL = [Float](repeating: 0, count: chunkSize)
            var olaR = [Float](repeating: 0, count: chunkSize)
            var olaW = [Float](repeating: 0, count: chunkSize)
            var chunkL = [Float](repeating: 0, count: chunkSize)
            var chunkR = [Float](repeating: 0, count: chunkSize)
            var emitL = [Float](repeating: 0, count: chunkSize)
            var emitR = [Float](repeating: 0, count: chunkSize)
            var emittedCount = 0

            for (idx, start) in chunkStarts.enumerated() {
                try Task.checkCancellation()
                let available = min(chunkSize, max(0, origLen - start))
                try reader.readTargetFrames(start: start, count: available, intoLeft: &chunkL, intoRight: &chunkR)
                if available < chunkSize {
                    for i in available..<chunkSize {
                        chunkL[i] = 0
                        chunkR[i] = 0
                    }
                }

                let (vocL, vocR) = try autoreleasepool {
                    try processChunk(left: chunkL, right: chunkR, context: context, maskModel: maskModel)
                }

                let localOffset = start - emittedCount
                if totalChunks == 1 {
                    for i in 0..<available {
                        olaL[localOffset + i] = vocL[i]
                        olaR[localOffset + i] = vocR[i]
                        olaW[localOffset + i] = 1.0
                    }
                } else {
                    for i in 0..<available {
                        let w = olaWindow[i]
                        olaL[localOffset + i] += vocL[i] * w
                        olaR[localOffset + i] += vocR[i] * w
                        olaW[localOffset + i] += w
                    }
                }

                let finalizedEnd: Int = if idx + 1 < totalChunks {
                    min(origLen, chunkStarts[idx + 1])
                } else {
                    origLen
                }
                let emitCount = max(0, finalizedEnd - emittedCount)

                if emitCount > 0 {
                    for i in 0..<emitCount {
                        let w = olaW[i]
                        if w > 1e-8 && w.isFinite {
                            emitL[i] = Self.sanitizeAndClampSample(olaL[i] / w)
                            emitR[i] = Self.sanitizeAndClampSample(olaR[i] / w)
                        } else {
                            emitL[i] = 0
                            emitR[i] = 0
                        }
                    }

                    metricsAccumulator.accumulate(
                        rawLeft: chunkL,
                        rawRight: chunkR,
                        dryLeft: emitL,
                        dryRight: emitR,
                        count: emitCount
                    )
                    try writer.append(left: emitL, right: emitR, count: emitCount)

                    let remaining = chunkSize - emitCount
                    if remaining > 0 {
                        for i in 0..<remaining {
                            olaL[i] = olaL[emitCount + i]
                            olaR[i] = olaR[emitCount + i]
                            olaW[i] = olaW[emitCount + i]
                        }
                        for i in remaining..<chunkSize {
                            olaL[i] = 0
                            olaR[i] = 0
                            olaW[i] = 0
                        }
                    } else {
                        for i in 0..<chunkSize {
                            olaL[i] = 0
                            olaR[i] = 0
                            olaW[i] = 0
                        }
                    }
                    emittedCount += emitCount
                }

                onProgress?(Double(idx + 1) / Double(max(1, totalChunks)), idx + 1, totalChunks)
            }
        }

        try writer.finishAtomically()
        let elapsed = max(0.001, ProcessInfo.processInfo.systemUptime - t0)
        let metrics = metricsAccumulator.finalize()
        return SubRoformerSeparationResult(
            outputWavURL: outputWavURL,
            elapsedSeconds: (elapsed * 1000.0).rounded() / 1000.0,
            peakRssBytes: Self.currentPeakRSSBytes(),
            sampleRate: config.sampleRate,
            durationSeconds: reader.durationSeconds,
            chunkCount: totalChunks,
            metrics: metrics
        )
    }

    /// Convenience entrypoint writing directly into `Cache/<jobUID>/stage15/vocal_isolated/SubRoformer.wav`
    /// so `19o`'s Python aligner immediately reuses the cached dry stem.
    public func separateToEpisodeCache(
        inputAudioURL: URL,
        jobUID: UUID,
        cacheRootDirectory: URL,
        maskModel: any SubRoformerMaskInferencing,
        onProgress: (@Sendable (Double, Int, Int) -> Void)? = nil
    ) throws -> SubRoformerSeparationResult {
        let layout = ProjectStorageLayout(baseURL: cacheRootDirectory)
        let vocalDir = try layout.vocalIsolatedCacheDirectory(for: jobUID, create: true)
        let destination = vocalDir.appending(path: SubRoformerModelBundle.cachedStemFileName, directoryHint: .notDirectory)
        return try separateToWAV(
            inputAudioURL: inputAudioURL,
            outputWavURL: destination,
            maskModel: maskModel,
            onProgress: onProgress
        )
    }

    /// Separates stereo 48 kHz audio using 2-second (`96,000`-sample) 4x Hann OLA chunks, returning vocals (stem 0) only.
    public func separateStereo(
        _ input: SubRoformerStereoAudio,
        maskModel: any SubRoformerMaskInferencing,
        onProgress: (@Sendable (Double, Int, Int) -> Void)? = nil
    ) throws -> (audio: SubRoformerStereoAudio, chunkCount: Int) {
        let origLen = input.frameCount
        guard origLen > 0 else {
            return (SubRoformerStereoAudio(left: [], right: [], sampleRate: config.sampleRate, totalSourceMs: 0), 0)
        }

        let chunkSize = config.chunkSize
        let hop = config.olaHopSize
        let olaWindow = Self.periodicHannWindow(length: chunkSize)

        let chunkStarts = Self.computeChunkStarts(totalSamples: origLen, chunkSize: chunkSize, hop: hop)
        let totalChunks = chunkStarts.count

        let context = DSPWorkContext(config: config, dsp: dsp)
        var outL = [Float](repeating: 0, count: origLen)
        var outR = [Float](repeating: 0, count: origLen)
        var weightSum = [Float](repeating: 0, count: origLen)

        var chunkL = [Float](repeating: 0, count: chunkSize)
        var chunkR = [Float](repeating: 0, count: chunkSize)

        for (idx, start) in chunkStarts.enumerated() {
            try Task.checkCancellation()
            let available = min(chunkSize, max(0, origLen - start))
            for i in 0..<available {
                chunkL[i] = input.left[start + i]
                chunkR[i] = input.right[start + i]
            }
            if available < chunkSize {
                for i in available..<chunkSize {
                    chunkL[i] = 0
                    chunkR[i] = 0
                }
            }

            let (vocL, vocR) = try autoreleasepool {
                try processChunk(left: chunkL, right: chunkR, context: context, maskModel: maskModel)
            }

            if totalChunks == 1 {
                for i in 0..<available {
                    outL[start + i] = vocL[i]
                    outR[start + i] = vocR[i]
                    weightSum[start + i] = 1.0
                }
            } else {
                for i in 0..<available {
                    let w = olaWindow[i]
                    outL[start + i] += vocL[i] * w
                    outR[start + i] += vocR[i] * w
                    weightSum[start + i] += w
                }
            }

            onProgress?(Double(idx + 1) / Double(max(1, totalChunks)), idx + 1, totalChunks)
        }

        for i in 0..<origLen {
            let w = weightSum[i]
            if w > 1e-8 && w.isFinite {
                outL[i] = Self.sanitizeAndClampSample(outL[i] / w)
                outR[i] = Self.sanitizeAndClampSample(outR[i] / w)
            } else {
                outL[i] = 0
                outR[i] = 0
            }
        }

        return (
            SubRoformerStereoAudio(left: outL, right: outR, sampleRate: config.sampleRate, totalSourceMs: input.totalSourceMs),
            totalChunks
        )
    }

    /// Extracts stem 0 (`vocals`) from a `[1, 4, subbands, frames, channels]` mask tensor.
    public static func extractVocalStemMask(
        from mask: [Float],
        shape: [Int],
        config: SubRoformerConfig = .default
    ) throws -> [Float] {
        let stemElements = config.subbandCount * config.stftFrameCount * config.featureChannels
        guard shape == config.maskShape, mask.count == config.stemCount * stemElements else {
            throw SubRoformerError.invalidMaskOutput(
                "Expected mask shape \(config.maskShape) (\(config.stemCount * stemElements) floats), got \(shape) (\(mask.count) floats)."
            )
        }
        return Array(mask[0..<stemElements])
    }

    // MARK: - Single-Chunk Analytic Subband Analysis + 32-pt STFT -> Mask -> Stem-0 iSTFT + Synthesis

    private func processChunk(
        left: [Float],
        right: [Float],
        context: DSPWorkContext,
        maskModel: any SubRoformerMaskInferencing
    ) throws -> (left: [Float], right: [Float]) {
        let subbands = config.subbandCount
        let frames = config.stftFrameCount
        let channels = config.featureChannels
        let featureCount = subbands * frames * channels
        var features = [Float](repeating: 0, count: featureCount)

        // 1. Real -> Analytic + 128-band polyphase analysis + 32-pt STFT for L (ch 0) and R (ch 1).
        for (chIndex, signal) in [left, right].enumerated() {
            let analytic = context.realToAnalytic(signal)
            for band in context.activeBands {
                let subbandSignal = context.analyzeBand(band: band, analytic: analytic)
                context.forwardSTFT32(
                    subbandRe: subbandSignal.re,
                    subbandIm: subbandSignal.im,
                    bandIndex: band,
                    channelIndex: chIndex,
                    into: &features
                )
            }
        }

        // 2. Core ML (or injected mock) mask prediction & stem-0-only selection.
        let (rawMask, maskShape) = try maskModel.predictMask(features: features, shape: config.featuresShape)
        let vocalMask = try Self.extractVocalStemMask(from: rawMask, shape: maskShape, config: config)

        // 3. Elementwise vocal masking (`features * mask[0, 0]`) via vDSP.
        var masked = [Float](repeating: 0, count: featureCount)
        vDSP_vmul(features, 1, vocalMask, 1, &masked, 1, vDSP_Length(featureCount))

        // 4. Stem-0-only 32-pt iSTFT + polyphase upsample (`up [12000]`) + frequency shift `+f_center` -> real waveform.
        var outL = [Float](repeating: 0, count: config.chunkSize)
        var outR = [Float](repeating: 0, count: config.chunkSize)

        for band in context.activeBands {
            let subL = context.inverseSTFT32(from: masked, bandIndex: band, channelIndex: 0)
            context.synthesizeBand(band: band, subbandRe: subL.re, subbandIm: subL.im, accumulateInto: &outL)

            let subR = context.inverseSTFT32(from: masked, bandIndex: band, channelIndex: 1)
            context.synthesizeBand(band: band, subbandRe: subR.re, subbandIm: subR.im, accumulateInto: &outR)
        }

        return (outL, outR)
    }

    static func computeChunkStarts(totalSamples: Int, chunkSize: Int, hop: Int) -> [Int] {
        guard totalSamples > chunkSize else { return [0] }
        var starts: [Int] = []
        var pos = 0
        while pos + chunkSize < totalSamples {
            starts.append(pos)
            pos += hop
        }
        let finalStart = max(0, totalSamples - chunkSize)
        if starts.last != finalStart {
            starts.append(finalStart)
        }
        return starts
    }

    static func periodicHannWindow(length: Int) -> [Float] {
        guard length > 0 else { return [] }
        var window = [Float](repeating: 0, count: length)
        let denom = Double(length)
        for i in 0..<length {
            window[i] = Float(0.5 - 0.5 * cos(2.0 * Double.pi * Double(i) / denom))
        }
        return window
    }

    public static func currentPeakRSSBytes() -> Int64 {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        // macOS reports ru_maxrss in bytes.
        return Int64(max(0, usage.ru_maxrss))
    }
}

// MARK: - Accelerate / vDSP Precomputed Filterbank & FFT Workspace

private final class DSPWorkContext {
    let config: SubRoformerConfig
    let dsp: SubRoformerDSPParameters
    let activeBands: [Int]
    let normalizedCenterFreqs: [Double]

    let analyticFFTSize: Int
    let analyticLog2N: vDSP_Length
    let analyticSetup: FFTSetup

    let analysisFFTSize: Int
    let analysisLog2N: vDSP_Length
    let analysisSetup: FFTSetup

    let synthFFTSize: Int
    let synthLog2N: vDSP_Length
    let synthSetup: FFTSetup

    let stftLog2N: vDSP_Length
    let stftSetup: FFTSetup
    let stftWindow: [Float]
    let stftWindowSq: [Float]

    let upSpectrumRe: [Float]
    let upSpectrumIm: [Float]
    let bandFilterSpectra: [Int: (re: [Float], im: [Float])]

    init(config: SubRoformerConfig, dsp: SubRoformerDSPParameters) {
        self.config = config
        self.dsp = dsp

        let maxAbsFreq = dsp.fCenter.map { abs($0) }.max() ?? 0
        let scaleFreq = maxAbsFreq > 1.0 ? Double(config.sampleRate) : 1.0
        self.normalizedCenterFreqs = dsp.fCenter.map { Double($0) / scaleFreq }

        // Identify bands whose analysis filter has non-zero energy (skips zero-padded dummy bands).
        var active: [Int] = []
        let wLen = dsp.analysisFilterLength
        for b in 0..<dsp.subbandCount {
            let base = b * wLen
            var maxMag: Float = 0
            dsp.w.withUnsafeBufferPointer { buf in
                if let ptr = buf.baseAddress {
                    vDSP_maxmgv(ptr.advanced(by: base), 1, &maxMag, vDSP_Length(wLen))
                }
            }
            if maxMag > 1e-12 {
                active.append(b)
            }
        }
        self.activeBands = active

        self.analyticFFTSize = Self.nextPowerOfTwo(config.chunkSize)
        self.analyticLog2N = vDSP_Length(log2(Double(analyticFFTSize)))
        self.analyticSetup = vDSP_create_fftsetup(analyticLog2N, FFTRadix(kFFTRadix2))!

        self.analysisFFTSize = Self.nextPowerOfTwo(config.chunkSize + dsp.analysisFilterLength)
        self.analysisLog2N = vDSP_Length(log2(Double(analysisFFTSize)))
        self.analysisSetup = vDSP_create_fftsetup(analysisLog2N, FFTRadix(kFFTRadix2))!

        self.synthFFTSize = Self.nextPowerOfTwo(config.chunkSize + dsp.up.count)
        self.synthLog2N = vDSP_Length(log2(Double(synthFFTSize)))
        self.synthSetup = vDSP_create_fftsetup(synthLog2N, FFTRadix(kFFTRadix2))!

        self.stftLog2N = vDSP_Length(log2(Double(config.stftNFFT)))
        self.stftSetup = vDSP_create_fftsetup(stftLog2N, FFTRadix(kFFTRadix2))!
        let win = SubRoformerEngine.periodicHannWindow(length: config.stftNFFT)
        self.stftWindow = win
        var winSq = [Float](repeating: 0, count: win.count)
        vDSP_vsq(win, 1, &winSq, 1, vDSP_Length(win.count))
        self.stftWindowSq = winSq

        // Precompute zero-phase FFT of the shared `up [12000]` upsampling lowpass filter.
        let upSpec = Self.zeroPhaseFilterFFT(
            filter: dsp.up,
            fftSize: synthFFTSize,
            log2n: synthLog2N,
            setup: synthSetup
        )
        self.upSpectrumRe = upSpec.re
        self.upSpectrumIm = upSpec.im

        // Precompute zero-phase FFTs for active band analysis filters so stereo channels & chunks reuse them.
        var spectra: [Int: (re: [Float], im: [Float])] = [:]
        spectra.reserveCapacity(active.count)
        for b in active {
            let start = b * wLen
            let bandW = Array(dsp.w[start..<(start + wLen)])
            spectra[b] = Self.zeroPhaseFilterFFT(
                filter: bandW,
                fftSize: analysisFFTSize,
                log2n: analysisLog2N,
                setup: analysisSetup
            )
        }
        self.bandFilterSpectra = spectra
    }

    deinit {
        vDSP_destroy_fftsetup(analyticSetup)
        vDSP_destroy_fftsetup(analysisSetup)
        vDSP_destroy_fftsetup(synthSetup)
        vDSP_destroy_fftsetup(stftSetup)
    }

    func realToAnalytic(_ realSignal: [Float]) -> (re: [Float], im: [Float]) {
        let n = analyticFFTSize
        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        let copyLen = min(realSignal.count, n)
        for i in 0..<copyLen { re[i] = realSignal[i] }

        Self.complexFFT(re: &re, im: &im, log2n: analyticLog2N, setup: analyticSetup, forward: true)

        // Hilbert analytic mask: keep DC (0) and Nyquist (n/2) at 1x, double positive freqs, zero negative freqs.
        let half = n / 2
        var two: Float = 2.0
        if half > 1 {
            re.withUnsafeMutableBufferPointer { rBuf in
                im.withUnsafeMutableBufferPointer { iBuf in
                    vDSP_vsmul(rBuf.baseAddress!.advanced(by: 1), 1, &two, rBuf.baseAddress!.advanced(by: 1), 1, vDSP_Length(half - 1))
                    vDSP_vsmul(iBuf.baseAddress!.advanced(by: 1), 1, &two, iBuf.baseAddress!.advanced(by: 1), 1, vDSP_Length(half - 1))
                }
            }
        }
        if half + 1 < n {
            for i in (half + 1)..<n {
                re[i] = 0
                im[i] = 0
            }
        }

        Self.complexFFT(re: &re, im: &im, log2n: analyticLog2N, setup: analyticSetup, forward: false)
        var invN = 1.0 / Float(n)
        vDSP_vsmul(re, 1, &invN, &re, 1, vDSP_Length(copyLen))
        vDSP_vsmul(im, 1, &invN, &im, 1, vDSP_Length(copyLen))

        return (Array(re.prefix(config.chunkSize)), Array(im.prefix(config.chunkSize)))
    }

    func analyzeBand(band: Int, analytic: (re: [Float], im: [Float])) -> (re: [Float], im: [Float]) {
        let chunkLen = config.chunkSize
        let n = analysisFFTSize
        let fNorm = normalizedCenterFreqs[band]

        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)

        // Demodulate analytic signal by exp(-i 2pi f_center n) into baseband.
        if abs(fNorm) < 1e-12 {
            for i in 0..<chunkLen {
                re[i] = analytic.re[i]
                im[i] = analytic.im[i]
            }
        } else {
            let omega = -2.0 * Double.pi * fNorm
            for i in 0..<chunkLen {
                let angle = omega * Double(i)
                let c = Float(cos(angle))
                let s = Float(sin(angle))
                let xr = analytic.re[i]
                let xi = analytic.im[i]
                re[i] = xr * c - xi * s
                im[i] = xr * s + xi * c
            }
        }

        if let filterSpec = bandFilterSpectra[band] {
            Self.complexFFT(re: &re, im: &im, log2n: analysisLog2N, setup: analysisSetup, forward: true)
            Self.complexMultiplyInPlace(re: &re, im: &im, byRe: filterSpec.re, byIm: filterSpec.im)
            Self.complexFFT(re: &re, im: &im, log2n: analysisLog2N, setup: analysisSetup, forward: false)
            var invN = 1.0 / Float(n)
            vDSP_vsmul(re, 1, &invN, &re, 1, vDSP_Length(chunkLen))
            vDSP_vsmul(im, 1, &invN, &im, 1, vDSP_Length(chunkLen))
        }

        // Decimate by M = decimationFactor (60 -> 1,600 samples).
        let subLen = config.subbandLength
        let dec = config.decimationFactor
        var outRe = [Float](repeating: 0, count: subLen)
        var outIm = [Float](repeating: 0, count: subLen)
        for m in 0..<subLen {
            let idx = m * dec
            if idx < chunkLen {
                outRe[m] = re[idx]
                outIm[m] = im[idx]
            }
        }
        return (outRe, outIm)
    }

    func forwardSTFT32(
        subbandRe: [Float],
        subbandIm: [Float],
        bandIndex: Int,
        channelIndex: Int,
        into features: inout [Float]
    ) {
        let nFFT = config.stftNFFT
        let hop = config.stftHopLength
        let pad = nFFT / 2
        let frames = config.stftFrameCount
        let featureChannels = config.featureChannels

        let paddedRe = Self.reflectPad(subbandRe, pad: pad)
        let paddedIm = Self.reflectPad(subbandIm, pad: pad)

        var frameRe = [Float](repeating: 0, count: nFFT)
        var frameIm = [Float](repeating: 0, count: nFFT)

        for t in 0..<frames {
            let start = t * hop
            for k in 0..<nFFT {
                let idx = start + k
                let w = stftWindow[k]
                frameRe[k] = idx < paddedRe.count ? paddedRe[idx] * w : 0
                frameIm[k] = idx < paddedIm.count ? paddedIm[idx] * w : 0
            }
            Self.complexFFT(re: &frameRe, im: &frameIm, log2n: stftLog2N, setup: stftSetup, forward: true)

            let base = (bandIndex * frames + t) * featureChannels + channelIndex * (nFFT * 2)
            for k in 0..<nFFT {
                features[base + k * 2] = frameRe[k]
                features[base + k * 2 + 1] = frameIm[k]
            }
        }
    }

    func inverseSTFT32(
        from maskedFeatures: [Float],
        bandIndex: Int,
        channelIndex: Int
    ) -> (re: [Float], im: [Float]) {
        let nFFT = config.stftNFFT
        let hop = config.stftHopLength
        let pad = nFFT / 2
        let frames = config.stftFrameCount
        let subLen = config.subbandLength
        let featureChannels = config.featureChannels
        let paddedLen = (frames - 1) * hop + nFFT

        var accRe = [Float](repeating: 0, count: paddedLen)
        var accIm = [Float](repeating: 0, count: paddedLen)
        var winSqAcc = [Float](repeating: 0, count: paddedLen)

        var frameRe = [Float](repeating: 0, count: nFFT)
        var frameIm = [Float](repeating: 0, count: nFFT)
        let invNFFT = 1.0 / Float(nFFT)

        for t in 0..<frames {
            let base = (bandIndex * frames + t) * featureChannels + channelIndex * (nFFT * 2)
            for k in 0..<nFFT {
                frameRe[k] = maskedFeatures[base + k * 2]
                frameIm[k] = maskedFeatures[base + k * 2 + 1]
            }
            Self.complexFFT(re: &frameRe, im: &frameIm, log2n: stftLog2N, setup: stftSetup, forward: false)
            let start = t * hop
            for k in 0..<nFFT {
                let w = stftWindow[k]
                accRe[start + k] += frameRe[k] * invNFFT * w
                accIm[start + k] += frameIm[k] * invNFFT * w
                winSqAcc[start + k] += stftWindowSq[k]
            }
        }

        var outRe = [Float](repeating: 0, count: subLen)
        var outIm = [Float](repeating: 0, count: subLen)
        for i in 0..<subLen {
            let idx = pad + i
            if idx < paddedLen {
                let denom = winSqAcc[idx]
                if denom > 1e-8 {
                    outRe[i] = accRe[idx] / denom
                    outIm[i] = accIm[idx] / denom
                }
            }
        }
        return (outRe, outIm)
    }

    func synthesizeBand(
        band: Int,
        subbandRe: [Float],
        subbandIm: [Float],
        accumulateInto output: inout [Float]
    ) {
        let chunkLen = config.chunkSize
        let dec = config.decimationFactor
        let n = synthFFTSize
        let fNorm = normalizedCenterFreqs[band]

        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        for m in 0..<subbandRe.count {
            let idx = m * dec
            if idx < chunkLen {
                re[idx] = subbandRe[m]
                im[idx] = subbandIm[m]
            }
        }

        Self.complexFFT(re: &re, im: &im, log2n: synthLog2N, setup: synthSetup, forward: true)
        Self.complexMultiplyInPlace(re: &re, im: &im, byRe: upSpectrumRe, byIm: upSpectrumIm)
        Self.complexFFT(re: &re, im: &im, log2n: synthLog2N, setup: synthSetup, forward: false)

        let invN = 1.0 / Float(n)
        if abs(fNorm) < 1e-12 {
            for i in 0..<chunkLen {
                output[i] += re[i] * invN
            }
        } else {
            let omega = 2.0 * Double.pi * fNorm
            for i in 0..<chunkLen {
                let angle = omega * Double(i)
                let c = Float(cos(angle))
                let s = Float(sin(angle))
                // Re((re + i im) * (cos + i sin)) = re*cos - im*sin
                output[i] += (re[i] * c - im[i] * s) * invN
            }
        }
    }

    private static func reflectPad(_ input: [Float], pad: Int) -> [Float] {
        let count = input.count
        var out = [Float](repeating: 0, count: count + 2 * pad)
        guard count > 0 else { return out }
        if count == 1 {
            for i in 0..<out.count { out[i] = input[0] }
            return out
        }
        for i in 0..<pad {
            let src = min(count - 1, pad - i)
            out[i] = input[src]
        }
        for i in 0..<count {
            out[pad + i] = input[i]
        }
        for i in 0..<pad {
            let src = max(0, count - 2 - i)
            out[pad + count + i] = input[src]
        }
        return out
    }

    private static func zeroPhaseFilterFFT(
        filter: [Float],
        fftSize: Int,
        log2n: vDSP_Length,
        setup: FFTSetup
    ) -> (re: [Float], im: [Float]) {
        var re = [Float](repeating: 0, count: fftSize)
        var im = [Float](repeating: 0, count: fftSize)
        let center = filter.count / 2
        for k in 0..<filter.count {
            let dst = (k - center + fftSize) % fftSize
            re[dst] = filter[k]
        }
        complexFFT(re: &re, im: &im, log2n: log2n, setup: setup, forward: true)
        return (re, im)
    }

    private static func complexFFT(
        re: inout [Float],
        im: inout [Float],
        log2n: vDSP_Length,
        setup: FFTSetup,
        forward: Bool
    ) {
        let direction = FFTDirection(forward ? kFFTDirection_Forward : kFFTDirection_Inverse)
        re.withUnsafeMutableBufferPointer { rBuf in
            im.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, log2n, direction)
            }
        }
    }

    private static func complexMultiplyInPlace(
        re: inout [Float],
        im: inout [Float],
        byRe: [Float],
        byIm: [Float]
    ) {
        let count = re.count
        var outRe = [Float](repeating: 0, count: count)
        var outIm = [Float](repeating: 0, count: count)
        re.withUnsafeMutableBufferPointer { aR in
            im.withUnsafeMutableBufferPointer { aI in
                byRe.withUnsafeBufferPointer { bR in
                    byIm.withUnsafeBufferPointer { bI in
                        outRe.withUnsafeMutableBufferPointer { cR in
                            outIm.withUnsafeMutableBufferPointer { cI in
                                var a = DSPSplitComplex(realp: aR.baseAddress!, imagp: aI.baseAddress!)
                                var b = DSPSplitComplex(
                                    realp: UnsafeMutablePointer(mutating: bR.baseAddress!),
                                    imagp: UnsafeMutablePointer(mutating: bI.baseAddress!)
                                )
                                var c = DSPSplitComplex(realp: cR.baseAddress!, imagp: cI.baseAddress!)
                                vDSP_zvmul(&a, 1, &b, 1, &c, 1, vDSP_Length(count), 1)
                            }
                        }
                    }
                }
            }
        }
        re = outRe
        im = outIm
    }

    private static func nextPowerOfTwo(_ value: Int) -> Int {
        var n = 1
        while n < max(1, value) { n <<= 1 }
        return n
    }
}

// MARK: - Streaming WAV I/O & Incremental Metrics (B-14)

private final class StreamingWaveReader {
    let sampleRate: Int
    let targetSampleRate: Int
    let channels: Int
    let bitsPerSample: Int
    let audioFormat: UInt16
    let blockAlign: Int
    let dataStart: Int
    let firstFrame: Int
    let sourceFrameCount: Int
    let targetFrameCount: Int
    let totalSourceMs: Int

    private var handle: FileHandle?
    private var srcLeft: [Float] = []
    private var srcRight: [Float] = []

    var durationSeconds: Double {
        targetSampleRate > 0 ? Double(targetFrameCount) / Double(targetSampleRate) : 0
    }

    init(url: URL, targetSampleRate: Int, startMs: Int?, endMs: Int?) throws {
        let resolved = url.standardizedFileURL
        guard (try? resolved.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw SubRoformerError.invalidWaveFile("Refusing symlinked audio input.")
        }
        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forReadingFrom: resolved)
        } catch {
            throw SubRoformerError.invalidWaveFile("Missing or unreadable WAV file.")
        }
        var shouldCloseOnError = true
        defer {
            if shouldCloseOnError {
                try? fileHandle.close()
            }
        }

        let fileSize = Int(try fileHandle.seekToEnd())
        guard fileSize >= 44 else {
            throw SubRoformerError.invalidWaveFile("Missing or truncated WAV file.")
        }

        try fileHandle.seek(toOffset: 0)
        guard let riffHeader = try fileHandle.read(upToCount: 12),
              riffHeader.count == 12,
              riffHeader.prefix(4) == Data("RIFF".utf8),
              riffHeader.subdata(in: 8..<12) == Data("WAVE".utf8)
        else {
            throw SubRoformerError.invalidWaveFile("File is not a RIFF/WAVE container.")
        }

        var offset = 12
        var parsedAudioFormat: UInt16 = 1
        var parsedChannels = 0
        var parsedSampleRate = 0
        var parsedBitsPerSample = 0
        var parsedDataRange: Range<Int>?

        while offset + 8 <= fileSize {
            try fileHandle.seek(toOffset: UInt64(offset))
            guard let chunkHeader = try fileHandle.read(upToCount: 8), chunkHeader.count == 8 else {
                break
            }
            let id = String(data: chunkHeader.subdata(in: 0..<4), encoding: .ascii) ?? ""
            let size = Int(SubRoformerWaveIO.readUInt32LE(chunkHeader, at: 4))
            let bodyStart = offset + 8
            let bodyEnd = min(fileSize, bodyStart + size)
            if id == "fmt " && bodyEnd - bodyStart >= 16 {
                guard let fmtBody = try fileHandle.read(upToCount: 16), fmtBody.count == 16 else {
                    break
                }
                parsedAudioFormat = SubRoformerWaveIO.readUInt16LE(fmtBody, at: 0)
                parsedChannels = Int(SubRoformerWaveIO.readUInt16LE(fmtBody, at: 2))
                parsedSampleRate = Int(SubRoformerWaveIO.readUInt32LE(fmtBody, at: 4))
                parsedBitsPerSample = Int(SubRoformerWaveIO.readUInt16LE(fmtBody, at: 14))
            } else if id == "data" {
                parsedDataRange = bodyStart..<bodyEnd
                break
            }
            offset = bodyStart + size + (size % 2)
        }

        guard let range = parsedDataRange,
              (8_000...192_000).contains(parsedSampleRate),
              (1...8).contains(parsedChannels),
              [8, 16, 24, 32].contains(parsedBitsPerSample),
              parsedAudioFormat == 1 || parsedAudioFormat == 3
        else {
            throw SubRoformerError.invalidWaveFile("Unsupported WAV header parameters.")
        }

        let bytesPerSample = parsedBitsPerSample / 8
        let computedBlockAlign = parsedChannels * bytesPerSample
        let totalFrames = (range.upperBound - range.lowerBound) / computedBlockAlign
        guard totalFrames > 0 else {
            throw SubRoformerError.invalidWaveFile("WAV has zero audio frames.")
        }

        let sourceMs = Int((Double(totalFrames) * 1000.0 / Double(parsedSampleRate)).rounded())
        let clampedFirst = startMs.map {
            min(totalFrames, max(0, Int((Double(max(0, $0)) / 1000.0) * Double(parsedSampleRate))))
        } ?? 0
        let clampedLast = endMs.map {
            min(totalFrames, max(clampedFirst, Int((Double(max(0, $0)) / 1000.0) * Double(parsedSampleRate))))
        } ?? totalFrames
        let srcCount = clampedLast - clampedFirst

        self.sampleRate = parsedSampleRate
        self.targetSampleRate = targetSampleRate
        self.channels = parsedChannels
        self.bitsPerSample = parsedBitsPerSample
        self.audioFormat = parsedAudioFormat
        self.blockAlign = computedBlockAlign
        self.dataStart = range.lowerBound
        self.firstFrame = clampedFirst
        self.sourceFrameCount = srcCount
        self.totalSourceMs = sourceMs
        if srcCount == 0 {
            self.targetFrameCount = 0
        } else if parsedSampleRate == targetSampleRate {
            self.targetFrameCount = srcCount
        } else {
            self.targetFrameCount = max(1, Int((Double(srcCount) * Double(targetSampleRate) / Double(parsedSampleRate)).rounded()))
        }
        self.handle = fileHandle
        shouldCloseOnError = false
    }

    deinit {
        close()
    }

    func close() {
        if let h = handle {
            try? h.close()
            handle = nil
        }
    }

    func readTargetFrames(start: Int, count: Int, intoLeft: inout [Float], intoRight: inout [Float]) throws {
        guard count > 0, sourceFrameCount > 0 else { return }
        if sampleRate == targetSampleRate {
            try readSourceFrames(
                relativeStart: start,
                frameCount: count,
                intoLeft: &intoLeft,
                intoRight: &intoRight
            )
            return
        }

        if sourceFrameCount == 1 {
            if srcLeft.isEmpty {
                srcLeft = [0]
                srcRight = [0]
            }
            try readSourceFrames(relativeStart: 0, frameCount: 1, intoLeft: &srcLeft, intoRight: &srcRight)
            for i in 0..<count {
                intoLeft[i] = srcLeft[0]
                intoRight[i] = srcRight[0]
            }
            return
        }

        let ratio = Double(sampleRate) / Double(targetSampleRate)
        let firstPos = Double(start) * ratio
        let lastPos = Double(start + count - 1) * ratio
        let srcStart = min(sourceFrameCount - 2, max(0, Int(floor(firstPos))))
        let srcLastNeeded = min(sourceFrameCount - 1, max(srcStart + 1, Int(floor(lastPos)) + 1))
        let srcLen = srcLastNeeded - srcStart + 1

        if srcLeft.count < srcLen {
            srcLeft = [Float](repeating: 0, count: srcLen)
            srcRight = [Float](repeating: 0, count: srcLen)
        }
        try readSourceFrames(relativeStart: srcStart, frameCount: srcLen, intoLeft: &srcLeft, intoRight: &srcRight)

        srcLeft.withUnsafeBufferPointer { lBuf in
            let sub = UnsafeBufferPointer(start: lBuf.baseAddress, count: srcLen)
            SubRoformerWaveIO.resampleLinearRange(
                sourceSamples: sub,
                sourceBaseIndex: srcStart,
                totalSourceCount: sourceFrameCount,
                outputStartIndex: start,
                outputCount: count,
                sourceRate: sampleRate,
                targetRate: targetSampleRate,
                into: &intoLeft,
                outputOffset: 0
            )
        }
        srcRight.withUnsafeBufferPointer { rBuf in
            let sub = UnsafeBufferPointer(start: rBuf.baseAddress, count: srcLen)
            SubRoformerWaveIO.resampleLinearRange(
                sourceSamples: sub,
                sourceBaseIndex: srcStart,
                totalSourceCount: sourceFrameCount,
                outputStartIndex: start,
                outputCount: count,
                sourceRate: sampleRate,
                targetRate: targetSampleRate,
                into: &intoRight,
                outputOffset: 0
            )
        }
    }

    private func readSourceFrames(
        relativeStart: Int,
        frameCount: Int,
        intoLeft: inout [Float],
        intoRight: inout [Float]
    ) throws {
        guard let handle else {
            throw SubRoformerError.invalidWaveFile("Audio reader handle already closed.")
        }
        let clampedCount = max(0, min(frameCount, sourceFrameCount - relativeStart))
        guard clampedCount > 0 else { return }

        let byteOffset = UInt64(dataStart + (firstFrame + relativeStart) * blockAlign)
        let bytesToRead = clampedCount * blockAlign
        try handle.seek(toOffset: byteOffset)
        let data = try handle.read(upToCount: bytesToRead) ?? Data()
        let decodedFrames = min(clampedCount, data.count / blockAlign)
        let bytesPerSample = bitsPerSample / 8
        let isFloat = audioFormat == 3

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for f in 0..<decodedFrames {
                let offset = f * blockAlign
                let lVal = SubRoformerWaveIO.decodeSample(base: base, byteOffset: offset, bits: bitsPerSample, isFloat: isFloat)
                let rVal = channels >= 2
                    ? SubRoformerWaveIO.decodeSample(base: base, byteOffset: offset + bytesPerSample, bits: bitsPerSample, isFloat: isFloat)
                    : lVal
                intoLeft[f] = lVal
                intoRight[f] = rVal
            }
        }
        if decodedFrames < clampedCount {
            for f in decodedFrames..<clampedCount {
                intoLeft[f] = 0
                intoRight[f] = 0
            }
        }
    }
}

private final class StreamingPCM16WaveWriter {
    private let destination: URL
    private let tempURL: URL
    private var handle: FileHandle?
    private var interleaved: [Int16] = []
    private var committed = false

    init(destination: URL, sampleRate: Int, expectedFrameCount: Int) throws {
        let pcmByteCount64 = UInt64(max(0, expectedFrameCount)) * 4
        guard pcmByteCount64 <= UInt64(UInt32.max) - 36 else {
            throw SubRoformerError.invalidWaveFile("Output WAV exceeds 4 GB RIFF container limit.")
        }
        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        let temp = parent.appending(
            path: ".\(destination.lastPathComponent).tmp-\(UUID().uuidString)",
            directoryHint: .notDirectory
        )
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        let fileHandle = try FileHandle(forWritingTo: temp)

        self.destination = destination
        self.tempURL = temp
        self.handle = fileHandle

        var header = Data(capacity: 44)
        SubRoformerWaveIO.appendWaveHeader(pcmByteCount: Int(pcmByteCount64), sampleRate: sampleRate, to: &header)
        do {
            try fileHandle.write(contentsOf: header)
        } catch {
            cleanupIfUncommitted()
            throw error
        }
    }

    deinit {
        cleanupIfUncommitted()
    }

    func append(left: [Float], right: [Float], count: Int) throws {
        guard count > 0, let handle else { return }
        let needed = count * 2
        if interleaved.count < needed {
            interleaved = [Int16](repeating: 0, count: needed)
        }
        for i in 0..<count {
            let l = SubRoformerEngine.sanitizeAndClampSample(left[i])
            let r = SubRoformerEngine.sanitizeAndClampSample(right[i])
            interleaved[i * 2] = Int16((l * 32767.0).rounded()).littleEndian
            interleaved[i * 2 + 1] = Int16((r * 32767.0).rounded()).littleEndian
        }
        let byteCount = needed * MemoryLayout<Int16>.size
        try interleaved.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            let view = Data(bytesNoCopy: base, count: byteCount, deallocator: .none)
            try handle.write(contentsOf: view)
        }
    }

    func finishAtomically() throws {
        if let h = handle {
            try h.close()
            handle = nil
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destination)
        }
        committed = true
    }

    func cleanupIfUncommitted() {
        if let h = handle {
            try? h.close()
            handle = nil
        }
        if !committed {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }
}

private struct StreamingMetricsAccumulator {
    private var frameCount = 0
    private var rawSq = 0.0
    private var drySq = 0.0
    private var resSq = 0.0
    private var clippingSampleCount = 0

    mutating func accumulate(
        rawLeft: [Float],
        rawRight: [Float],
        dryLeft: [Float],
        dryRight: [Float],
        count: Int
    ) {
        guard count > 0 else { return }
        frameCount += count
        for i in 0..<count {
            let rl = Double(rawLeft[i])
            let rr = Double(rawRight[i])
            let dl = Double(dryLeft[i])
            let dr = Double(dryRight[i])
            let resL = rl - dl
            let resR = rr - dr
            rawSq += rl * rl + rr * rr
            drySq += dl * dl + dr * dr
            resSq += resL * resL + resR * resR
            if abs(dl) >= 0.999 { clippingSampleCount += 1 }
            if abs(dr) >= 0.999 { clippingSampleCount += 1 }
        }
    }

    func finalize() -> VocalShootoutMetrics {
        guard frameCount > 0 else {
            return VocalShootoutMetrics(
                rawRms: 0, dryRms: 0, residualRms: 0,
                rawRmsDb: -120, dryRmsDb: -120, residualRmsDb: -120,
                dryToResidualSnrDb: 0, vocalRetentionRatio: 0, clippingSampleCount: 0
            )
        }
        let denom = Double(frameCount * 2)
        let rawRms = sqrt(rawSq / denom)
        let dryRms = sqrt(drySq / denom)
        let resRms = sqrt(resSq / denom)
        let eps = 1e-12

        func toDb(_ v: Double) -> Double {
            (20.0 * log10(max(v, eps)) * 1000.0).rounded() / 1000.0
        }
        let snrDb = (20.0 * log10(max(dryRms, eps) / max(resRms, eps)) * 1000.0).rounded() / 1000.0
        let retention = rawRms > eps ? ((dryRms / max(rawRms, eps)) * 10_000.0).rounded() / 10_000.0 : 0.0

        return VocalShootoutMetrics(
            rawRms: (rawRms * 1_000_000.0).rounded() / 1_000_000.0,
            dryRms: (dryRms * 1_000_000.0).rounded() / 1_000_000.0,
            residualRms: (resRms * 1_000_000.0).rounded() / 1_000_000.0,
            rawRmsDb: toDb(rawRms),
            dryRmsDb: toDb(dryRms),
            residualRmsDb: toDb(resRms),
            dryToResidualSnrDb: snrDb,
            vocalRetentionRatio: retention,
            clippingSampleCount: clippingSampleCount
        )
    }
}
