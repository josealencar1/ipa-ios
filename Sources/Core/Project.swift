import Foundation
import AVFoundation
import simd

// MARK: - Tipos básicos

struct RGBA: Codable, Equatable, Hashable {
    var r: Float
    var g: Float
    var b: Float
    var a: Float

    static let white = RGBA(r: 1, g: 1, b: 1, a: 1)
    var simd: SIMD4<Float> { SIMD4<Float>(r, g, b, a) }
}

enum SurfaceMaterial: String, Codable, CaseIterable, Identifiable {
    case matte, glossy, metal, neon
    var id: String { rawValue }

    var label: String {
        switch self {
        case .matte: return "Fosco"
        case .glossy: return "Brilho"
        case .metal: return "Metal"
        case .neon: return "Neon"
        }
    }

    /// x = metálico, y = rugosidade, z = emissivo, w = opacidade
    func shaderParams(opacity: Float) -> SIMD4<Float> {
        switch self {
        case .matte: return SIMD4<Float>(0, 0.8, 0, opacity)
        case .glossy: return SIMD4<Float>(0, 0.25, 0, opacity)
        case .metal: return SIMD4<Float>(1, 0.3, 0, opacity)
        case .neon: return SIMD4<Float>(0, 1, 1, opacity)
        }
    }
}

enum TextAlign: String, Codable, CaseIterable, Identifiable {
    case left, center, right
    var id: String { rawValue }
}

// MARK: - Camadas

struct TextStyle: Codable, Equatable {
    var string: String = "SEU TEXTO"
    var fontName: String = FontCatalog.defaultName
    /// Tamanho do "em" em unidades de cena (1 unidade ≈ 1 metro).
    var size: Float = 0.4
    /// Profundidade da extrusão em unidades de cena.
    var extrusion: Float = 0.06
    /// Espaçamento entre letras em milésimos do em (igual ao After Effects).
    var tracking: Float = 0
    var lineSpacing: Float = 1.0
    var alignment: TextAlign = .center
    var color: RGBA = .white
    var material: SurfaceMaterial = .matte
}

struct Transform3D: Codable, Equatable {
    var position = SIMD3<Float>(0, 0, -3)
    /// Graus em X, Y, Z.
    var rotation = SIMD3<Float>(0, 0, 0)
    var scale = SIMD3<Float>(1, 1, 1)

    var matrix: float4x4 {
        let s = simd_max(scale, SIMD3<Float>(repeating: 0.001))
        return float4x4.translation(position) * float4x4.rotationDegrees(rotation) * float4x4.scaling(s)
    }
}

struct Layer: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Texto"
    var visible = true
    var opacity: Float = 1
    /// Segundos. endTime nil = até o fim do vídeo.
    var startTime: Double = 0
    var endTime: Double?
    var transform = Transform3D()
    var text = TextStyle()

    func isActive(at time: Double) -> Bool {
        guard visible, opacity > 0.001 else { return false }
        if time + 0.0005 < startTime { return false }
        if let end = endTime, time > end + 0.0005 { return false }
        return true
    }
}

// MARK: - Vídeo e câmera

struct VideoInfo: Codable, Equatable {
    /// Tamanho como aparece na tela (já girado).
    var width: Int
    var height: Int
    /// Tamanho dos quadros no arquivo (antes de girar).
    var naturalWidth: Int
    var naturalHeight: Int
    /// 0, 90, 180 ou 270.
    var rotationDegrees: Int
    var frameRate: Double
    var duration: Double

    var aspect: Float { Float(width) / Float(max(height, 1)) }

    static func load(from url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ProjectError.noVideoTrack
        }
        let (size, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let duration = try await asset.load(.duration)
        let angle = atan2(Double(transform.b), Double(transform.a)) * 180 / Double.pi
        var rot = Int((angle / 90).rounded()) * 90
        rot = ((rot % 360) + 360) % 360
        let nw = Int(abs(size.width).rounded())
        let nh = Int(abs(size.height).rounded())
        let swap = rot == 90 || rot == 270
        let seconds = duration.seconds
        return VideoInfo(
            width: swap ? nh : nw,
            height: swap ? nw : nh,
            naturalWidth: nw,
            naturalHeight: nh,
            rotationDegrees: rot,
            frameRate: fps > 0 ? Double(fps) : 30,
            duration: seconds.isFinite ? seconds : 0
        )
    }
}

struct CameraSettings: Codable, Equatable {
    /// Distância focal equivalente a 35 mm. Lente principal do iPhone 15 Pro Max em vídeo ≈ 26 mm.
    var focalLength35mm: Float = 26

    /// Campo de visão vertical (radianos) para um quadro com a proporção dada.
    func fovY(aspect: Float) -> Float {
        let diagonal35: Float = 43.27
        let a = max(aspect, 0.01)
        let frameHeight = diagonal35 / sqrt(1 + a * a)
        return 2 * atan(frameHeight / (2 * max(focalLength35mm, 1)))
    }
}

// MARK: - Projeto

enum ProjectError: LocalizedError {
    case noVideoTrack
    case notFound

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "O arquivo não tem trilha de vídeo."
        case .notFound: return "Projeto não encontrado."
        }
    }
}

struct Project: Codable, Equatable, Identifiable {
    static let currentSchema = 1

    var schemaVersion: Int = Project.currentSchema
    var id = UUID()
    var name: String
    var createdAt = Date()
    var modifiedAt = Date()
    var videoFileName: String?
    var video: VideoInfo?
    var camera = CameraSettings()
    var layers: [Layer] = []
}
