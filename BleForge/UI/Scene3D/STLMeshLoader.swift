import Foundation
import CryptoKit
import SceneKit
import simd

/// Zero-dependency high-speed binary & ASCII STL loader producing smooth-shaded SCNGeometry
/// with an in-memory geometry cache. Supports both bundled official meshes and user-imported STL files.
public final class STLMeshLoader {
    public static let shared = STLMeshLoader()

    private let cache = NSCache<NSString, SCNGeometry>()

    private init() {
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 96
    }

    private func remember(_ geometry: SCNGeometry, key: String) {
        let bytes = geometry.sources.reduce(0) { $0 + $1.data.count } + geometry.elements.reduce(0) { $0 + $1.data.count }
        cache.setObject(geometry, forKey: key as NSString, cost: bytes)
    }

    public func loadBundled(
        name: String,
        normalizeToExtent: Float? = nil,
        material: SCNMaterial? = nil
    ) -> SCNNode? {
        let baseName = name.hasSuffix(".stl") ? String(name.dropLast(4)) : name
        let cacheKey = "\(baseName)::\(normalizeToExtent.map { String(format: "%.3f", $0) } ?? "raw")"

        let cached = cache.object(forKey: cacheKey as NSString)

        let geometry: SCNGeometry
        if let cached {
            geometry = cached.copy() as? SCNGeometry ?? cached
        } else {
            guard let url = Bundle.main.url(forResource: baseName, withExtension: "stl", subdirectory: "Meshes")
                ?? Bundle.main.url(forResource: baseName, withExtension: "stl") else {
                return nil
            }
            guard let data = try? Data(contentsOf: url),
                  let parsed = Self.parseSTLGeometry(from: data, normalizeToExtent: normalizeToExtent) else {
                return nil
            }
            remember(parsed, key: cacheKey)
            geometry = parsed.copy() as? SCNGeometry ?? parsed
        }

        if let material {
            geometry.materials = [material]
        }
        return SCNNode(geometry: geometry)
    }

    /// Loads an STL, OBJ or static COLLADA mesh directly from in-memory Data (hot-loaded via `.tdpkg`/`.blepkg` assets).
    public func load(
        data: Data,
        cacheKey: String,
        normalizeToExtent: Float? = nil,
        material: SCNMaterial? = nil
    ) -> SCNNode? {
        let digest = Data(SHA256.hash(data: data)).base64EncodedString()
        let fullKey = "mem::\(cacheKey)::\(digest)::\(normalizeToExtent.map { String(format: "%.3f", $0) } ?? "raw")"

        let cached = cache.object(forKey: fullKey as NSString)

        let geometry: SCNGeometry
        if let cached {
            geometry = cached.copy() as? SCNGeometry ?? cached
        } else {
            let parsed: SCNGeometry?
            if cacheKey.lowercased().hasSuffix(".dae"), ColladaMesh.hasHeader(data) {
                guard let (positions, normals) = ColladaMesh.triangles(data) else { return nil }
                parsed = Self.triangleGeometry(positions, normals, normalizeToExtent: normalizeToExtent)
            } else if cacheKey.lowercased().hasSuffix(".obj") {
                parsed = Self.parseOBJGeometry(from: data, normalizeToExtent: normalizeToExtent)
            } else {
                parsed = Self.parseSTLGeometry(from: data, normalizeToExtent: normalizeToExtent)
                    ?? Self.parseOBJGeometry(from: data, normalizeToExtent: normalizeToExtent)
            }
            guard let parsed else {
                return nil
            }
            remember(parsed, key: fullKey)
            geometry = parsed.copy() as? SCNGeometry ?? parsed
        }

        if let material {
            geometry.materials = [material]
        }
        return SCNNode(geometry: geometry)
    }

    public static func parseSTLGeometry(from data: Data, normalizeToExtent: Float? = nil) -> SCNGeometry? {
        guard let (positions, normals) = parseTriangles(from: data), !positions.isEmpty else {
            return nil
        }

        return triangleGeometry(positions, normals, normalizeToExtent: normalizeToExtent)
    }

    private static func triangleGeometry(_ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>],
                                         normalizeToExtent: Float?) -> SCNGeometry? {
        var finalPositions = positions
        if let targetExtent = normalizeToExtent, targetExtent > 0, targetExtent.isFinite {
            var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            for p in finalPositions {
                guard p.x.isFinite && p.y.isFinite && p.z.isFinite else { continue }
                lo = simd_min(lo, p)
                hi = simd_max(hi, p)
            }
            let center = (lo + hi) * 0.5
            let span = hi - lo
            let maxDim = max(span.x, max(span.y, span.z))
            if maxDim.isFinite && maxDim > 1e-6 {
                let scale = targetExtent / maxDim
                for i in 0..<finalPositions.count {
                    finalPositions[i] = (finalPositions[i] - center) * scale
                }
            }
        }

        let vertexCount = finalPositions.count
        guard vertexCount >= 3, vertexCount % 3 == 0 else { return nil }
        let posData = finalPositions.withUnsafeBytes { Data($0) }
        let normData = normals.withUnsafeBytes { Data($0) }

        let posSource = SCNGeometrySource(
            data: posData,
            semantic: .vertex,
            vectorCount: vertexCount,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let normSource = SCNGeometrySource(
            data: normData,
            semantic: .normal,
            vectorCount: vertexCount,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )

        var indices = [UInt32](repeating: 0, count: vertexCount)
        for i in 0..<vertexCount { indices[i] = UInt32(i) }
        let indexData = indices.withUnsafeBytes { Data($0) }
        let element = SCNGeometryElement(
            data: indexData,
            primitiveType: .triangles,
            primitiveCount: vertexCount / 3,
            bytesPerIndex: MemoryLayout<UInt32>.size
        )

        return SCNGeometry(sources: [posSource, normSource], elements: [element])
    }

    public static func parseTriangles(from data: Data) -> ([SIMD3<Float>], [SIMD3<Float>])? {
        // Binary STL fast path: 80-byte header + uint32 count + count * 50 bytes
        if data.count >= 84 {
            let triCount = data.withUnsafeBytes { raw -> Int in
                Int(raw.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian)
            }
            if triCount > 0 && triCount <= 2_000_000 && 84 + triCount * 50 == data.count {
                var positions: [SIMD3<Float>] = []
                var normals: [SIMD3<Float>] = []
                positions.reserveCapacity(triCount * 3)
                normals.reserveCapacity(triCount * 3)

                data.withUnsafeBytes { raw in
                    var offset = 84
                    for _ in 0..<triCount {
                        let nx = raw.loadUnaligned(fromByteOffset: offset, as: Float.self)
                        let ny = raw.loadUnaligned(fromByteOffset: offset + 4, as: Float.self)
                        let nz = raw.loadUnaligned(fromByteOffset: offset + 8, as: Float.self)

                        let v0 = SIMD3<Float>(
                            raw.loadUnaligned(fromByteOffset: offset + 12, as: Float.self),
                            raw.loadUnaligned(fromByteOffset: offset + 16, as: Float.self),
                            raw.loadUnaligned(fromByteOffset: offset + 20, as: Float.self)
                        )
                        let v1 = SIMD3<Float>(
                            raw.loadUnaligned(fromByteOffset: offset + 24, as: Float.self),
                            raw.loadUnaligned(fromByteOffset: offset + 28, as: Float.self),
                            raw.loadUnaligned(fromByteOffset: offset + 32, as: Float.self)
                        )
                        let v2 = SIMD3<Float>(
                            raw.loadUnaligned(fromByteOffset: offset + 36, as: Float.self),
                            raw.loadUnaligned(fromByteOffset: offset + 40, as: Float.self),
                            raw.loadUnaligned(fromByteOffset: offset + 44, as: Float.self)
                        )
                        offset += 50

                        guard v0.x.isFinite && v0.y.isFinite && v0.z.isFinite &&
                              v1.x.isFinite && v1.y.isFinite && v1.z.isFinite &&
                              v2.x.isFinite && v2.y.isFinite && v2.z.isFinite else {
                            continue
                        }

                        // Always compute clean geometric triangle normal to avoid dark/broken normals in CAD STLs
                        let cross = simd_cross(v1 - v0, v2 - v0)
                        let len = simd_length(cross)
                        let n: SIMD3<Float>
                        if len.isFinite && len > 1e-7 {
                            n = cross / len
                        } else {
                            let fileN = SIMD3<Float>(nx, ny, nz)
                            n = (fileN.x.isFinite && fileN.y.isFinite && fileN.z.isFinite && simd_length_squared(fileN) > 1e-6)
                                ? simd_normalize(fileN)
                                : SIMD3<Float>(0, 1, 0)
                        }

                        positions.append(v0); positions.append(v1); positions.append(v2)
                        normals.append(n); normals.append(n); normals.append(n)
                    }
                }
                return positions.isEmpty ? nil : (positions, normals)
            }
        }

        // ASCII STL fallback
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var triVerts: [SIMD3<Float>] = []

        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("vertex ") {
                let comps = trimmed.split(separator: " ")
                if comps.count >= 4,
                   let x = Float(comps[1]), let y = Float(comps[2]), let z = Float(comps[3]),
                   x.isFinite && y.isFinite && z.isFinite {
                    triVerts.append(SIMD3<Float>(x, y, z))
                    if triVerts.count == 3 {
                        let cross = simd_cross(triVerts[1] - triVerts[0], triVerts[2] - triVerts[0])
                        let len = simd_length(cross)
                        let n = (len.isFinite && len > 1e-6) ? (cross / len) : SIMD3<Float>(0, 1, 0)
                        positions.append(contentsOf: triVerts)
                        normals.append(contentsOf: [n, n, n])
                        triVerts.removeAll(keepingCapacity: true)
                    }
                }
            }
        }
        return positions.isEmpty ? nil : (positions, normals)
    }

    /// Zero-dependency Wavefront `.obj` parser supporting triangles, quads, and convex n-gons
    /// with clean geometric face normals (commonly used in HuggingFace LeRobot / MuJoCo / Unitree URDFs).
    public static func parseOBJGeometry(from data: Data, normalizeToExtent: Float? = nil) -> SCNGeometry? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return nil
        }
        var rawVerts: [SIMD3<Float>] = []
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("v ") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 4,
                   let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) {
                    guard x.isFinite, y.isFinite, z.isFinite else { return nil }
                    rawVerts.append(SIMD3<Float>(x, y, z))
                }
            } else if line.hasPrefix("f ") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard parts.count >= 4 else { continue }
                var faceIdx: [Int] = []
                faceIdx.reserveCapacity(parts.count - 1)
                for token in parts.dropFirst() {
                    let vToken = token.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                    guard let rawIndex = Int(vToken) else { continue }
                    let idx = rawIndex > 0 ? (rawIndex - 1) : (rawVerts.count + rawIndex)
                    if idx >= 0 && idx < rawVerts.count {
                        faceIdx.append(idx)
                    }
                }
                guard faceIdx.count >= 3 else { continue }
                guard positions.count / 3 + faceIdx.count - 2 <= 1_000_000 else { return nil }
                let v0 = rawVerts[faceIdx[0]]
                for i in 1..<(faceIdx.count - 1) {
                    let v1 = rawVerts[faceIdx[i]]
                    let v2 = rawVerts[faceIdx[i + 1]]
                    let cross = simd_cross(v1 - v0, v2 - v0)
                    let len = simd_length(cross)
                    let n = len.isFinite && len > 1e-7 ? (cross / len) : SIMD3<Float>(0, 1, 0)
                    positions.append(v0); positions.append(v1); positions.append(v2)
                    normals.append(n); normals.append(n); normals.append(n)
                }
            }
        }
        guard !positions.isEmpty else { return nil }

        if let targetExtent = normalizeToExtent, targetExtent > 0 {
            var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            for p in positions {
                lo = simd_min(lo, p)
                hi = simd_max(hi, p)
            }
            let center = (lo + hi) * 0.5
            let span = hi - lo
            let maxDim = max(span.x, max(span.y, span.z))
            if maxDim > 1e-6 {
                let scale = targetExtent / maxDim
                for i in 0..<positions.count {
                    positions[i] = (positions[i] - center) * scale
                }
            }
        }

        let vertexCount = positions.count
        let posSource = SCNGeometrySource(
            data: positions.withUnsafeBytes { Data($0) },
            semantic: .vertex,
            vectorCount: vertexCount,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let normSource = SCNGeometrySource(
            data: normals.withUnsafeBytes { Data($0) },
            semantic: .normal,
            vectorCount: vertexCount,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        var indices = [UInt32](repeating: 0, count: vertexCount)
        for i in 0..<vertexCount { indices[i] = UInt32(i) }
        let element = SCNGeometryElement(
            data: indices.withUnsafeBytes { Data($0) },
            primitiveType: .triangles,
            primitiveCount: vertexCount / 3,
            bytesPerIndex: MemoryLayout<UInt32>.size
        )
        return SCNGeometry(sources: [posSource, normSource], elements: [element])
    }
}
