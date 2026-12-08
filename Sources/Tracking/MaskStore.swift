import Foundation

/// Máscara de pessoas de um quadro (orientação de exibição, 0 = fundo, 255 = pessoa).
struct OcclusionMask {
    let width: Int
    let height: Int
    let bytes: Data
}

/// Cache em disco das máscaras de pessoas: Documents/Projetos/<id>/people.mask
/// Formato: "PMSK" | versão u32 | largura u32 | altura u32 | n u32 | n×f64 tempos | n×(l×a) bytes.
final class MaskStore {
    let width: Int
    let height: Int
    let times: [Double]
    private let payload: Data
    private let payloadOffset: Int

    var count: Int { times.count }

    private init(width: Int, height: Int, times: [Double], payload: Data, payloadOffset: Int) {
        self.width = width
        self.height = height
        self.times = times
        self.payload = payload
        self.payloadOffset = payloadOffset
    }

    static func url(for project: Project) -> URL {
        ProjectStore.folder(for: project.id).appendingPathComponent("people.mask")
    }

    static func load(for project: Project) -> MaskStore? {
        load(url: url(for: project))
    }

    static func load(url: URL) -> MaskStore? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count >= 20 else { return nil }
        let bytes = [UInt8](data.prefix(20))
        guard bytes[0] == 0x50, bytes[1] == 0x4D, bytes[2] == 0x53, bytes[3] == 0x4B else { return nil }
        func u32(_ o: Int) -> Int {
            Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24
        }
        let w = u32(8), h = u32(12), n = u32(16)
        let timesEnd = 20 + n * 8
        guard w > 0, h > 0, n > 0, data.count >= timesEnd + n * w * h else { return nil }
        let tb = [UInt8](data[20..<timesEnd])
        var times: [Double] = []
        times.reserveCapacity(n)
        for i in 0..<n {
            var bits: UInt64 = 0
            for k in 0..<8 { bits |= UInt64(tb[i * 8 + k]) << (8 * UInt64(k)) }
            times.append(Double(bitPattern: bits))
        }
        return MaskStore(width: w, height: h, times: times, payload: data, payloadOffset: timesEnd)
    }

    static func write(width: Int, height: Int, times: [Double], frames: [[UInt8]], to url: URL) throws {
        var d = Data()
        d.append(contentsOf: [0x50, 0x4D, 0x53, 0x4B])
        func put32(_ v: Int) {
            let u = UInt32(truncatingIfNeeded: v)
            d.append(contentsOf: [UInt8(u & 0xFF), UInt8((u >> 8) & 0xFF), UInt8((u >> 16) & 0xFF), UInt8(u >> 24)])
        }
        put32(1)
        put32(width)
        put32(height)
        put32(frames.count)
        for t in times.prefix(frames.count) {
            let bits = t.bitPattern
            for k in 0..<8 { d.append(UInt8((bits >> (8 * UInt64(k))) & 0xFF)) }
        }
        for f in frames {
            precondition(f.count == width * height, "tamanho de máscara inválido")
            d.append(contentsOf: f)
        }
        try d.write(to: url, options: .atomic)
    }

    func nearestIndex(to t: Double) -> Int {
        guard !times.isEmpty else { return 0 }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid } else { hi = mid }
        }
        return abs(times[lo] - t) <= abs(times[hi] - t) ? lo : hi
    }

    func frame(index i: Int) -> OcclusionMask {
        let size = width * height
        let start = payloadOffset + i * size
        return OcclusionMask(width: width, height: height, bytes: payload.subdata(in: start..<(start + size)))
    }

    /// Máscara do quadro mais próximo (nil se não há quadro perto o bastante).
    func frame(at t: Double) -> OcclusionMask? {
        guard !times.isEmpty else { return nil }
        let i = nearestIndex(to: t)
        guard abs(times[i] - t) < 0.12 else { return nil }
        return frame(index: i)
    }

    /// Valor em coordenadas normalizadas (0...1).
    func value(index i: Int, u: Float, v: Float) -> UInt8 {
        let x = min(max(Int(u * Float(width)), 0), width - 1)
        let y = min(max(Int(v * Float(height)), 0), height - 1)
        return payload[payloadOffset + i * width * height + y * width + x]
    }

    /// Suavização temporal 1-2-1 (reduz o tremido da borda da máscara entre quadros).
    static func smoothTemporally(_ frames: [[UInt8]]) -> [[UInt8]] {
        guard frames.count > 2 else { return frames }
        var out = frames
        for i in 0..<frames.count {
            let a = frames[max(i - 1, 0)], b = frames[i], c = frames[min(i + 1, frames.count - 1)]
            var f = [UInt8](repeating: 0, count: b.count)
            for k in 0..<b.count {
                f[k] = UInt8((Int(a[k]) + 2 * Int(b[k]) + Int(c[k]) + 2) / 4)
            }
            out[i] = f
        }
        return out
    }
}
