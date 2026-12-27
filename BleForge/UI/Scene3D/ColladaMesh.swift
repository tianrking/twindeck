import Foundation
import simd

/// Static COLLADA geometry for URDF visuals. No external files, scripts, or textures
/// are loaded. Node transforms are baked into the local, meter-scale triangle soup.
final class ColladaMesh: NSObject, XMLParserDelegate {
    typealias Point = SIMD3<Float>
    private var source = ""
    private var arrays: [String: String] = [:]
    private var strides: [String: Int] = [:]
    private var vertices: [String: String] = [:]
    private var vertexID = ""
    private var geometry = ""
    private var parts: [String: [Point]] = [:]
    private var instances: [(String, simd_float4x4)] = []
    private var stack: [simd_float4x4] = []
    private var unit: Float = 1
    private var up = "Y_UP"
    private var capture = ""
    private var buffer = ""
    private var primitive = ""
    private var vertexSource = ""
    private var offset = 0
    private var width = 0
    private var counts: [Int] = []
    private var totalVertices = 0
    private var sceneCount = 0
    private var invalid = false
    private static let limit = 1_500_000

    static func hasHeader(_ data: Data) -> Bool {
        data.prefix(2048).range(of: Data("<COLLADA".utf8)) != nil
    }

    static func triangles(_ data: Data) -> ([Point], [Point])? {
        guard data.count <= 26 * 1024 * 1024, hasHeader(data),
              data.range(of: Data("<!DOCTYPE".utf8)) == nil else { return nil }
        let decoder = ColladaMesh()
        let xml = XMLParser(data: data)
        xml.shouldResolveExternalEntities = false
        xml.delegate = decoder
        guard xml.parse(), !decoder.invalid else { return nil }
        return decoder.assemble()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        let ref = String((a["source"] ?? "").dropFirst())
        switch name {
        case "unit":
            if let raw = a["meter"] { unit = Float(raw) ?? 0 }
        case "geometry":
            geometry = a["id"] ?? ""
            if geometry.isEmpty || parts[geometry] != nil { invalid = true }
        case "source": source = a["id"] ?? ""
        case "accessor": strides[source] = Int(a["stride"] ?? "3") ?? 0
        case "vertices": vertexID = a["id"] ?? ""
        case "triangles", "polylist":
            primitive = name
            counts = []
            width = 0
            vertexSource = ""
        case "input":
            if !primitive.isEmpty {
                guard let slot = Int(a["offset"] ?? "0"), (0..<32).contains(slot) else {
                    invalid = true
                    return
                }
                width = max(width, slot + 1)
                if a["semantic"] == "VERTEX" {
                    offset = slot
                    vertexSource = vertices[ref] ?? ""
                }
            } else if a["semantic"] == "POSITION" {
                vertices[vertexID] = ref
            }
        case "visual_scene":
            sceneCount += 1
            if sceneCount > 1 { invalid = true }
        case "node":
            guard stack.count < 128 else { invalid = true; parser.abortParsing(); return }
            stack.append(stack.last ?? matrix_identity_float4x4)
        case "instance_geometry":
            if instances.count < 4096, let url = a["url"], url.hasPrefix("#"), let transform = stack.last {
                instances.append((String(url.dropFirst()), transform))
            } else { invalid = true }
        case "float_array", "vcount", "p", "matrix", "up_axis", "translate", "rotate", "scale":
            capture = name
            buffer = ""
        case "polygons", "trifans", "tristrips", "instance_controller", "instance_node", "skew":
            invalid = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !capture.isEmpty {
            buffer.append(string)
            if buffer.utf8.count > 26 * 1024 * 1024 { invalid = true; parser.abortParsing() }
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer {
            if name == capture { capture = ""; buffer = "" }
            if invalid { parser.abortParsing() }
        }
        switch name {
        case "float_array": arrays[source] = buffer
        case "up_axis": up = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        case "geometry":
            if parts[geometry]?.isEmpty != false { invalid = true }
            geometry = ""
            arrays.removeAll()
            strides.removeAll()
            vertices.removeAll()
        case "vcount":
            for token in tokens(buffer) {
                guard counts.count < Self.limit / 3, let n = Int(token), (3...4096).contains(n) else { invalid = true; return }
                counts.append(n)
            }
        case "p":
            if !primitive.isEmpty && !appendFaces() { invalid = true }
        case "triangles", "polylist": primitive = ""
        case "node": _ = stack.popLast()
        case "matrix", "translate", "rotate", "scale":
            if let parent = stack.last {
                guard let transform = transform(name) else { invalid = true; return }
                stack[stack.count - 1] = parent * transform
            }
        default: break
        }
    }

    private func transform(_ name: String) -> simd_float4x4? {
        var m = matrix_identity_float4x4
        guard buffer.utf8.count <= 2048 else { return nil }
        let words = buffer.split(whereSeparator: \.isWhitespace)
        let a = words.compactMap { Float($0) }
        guard a.count == words.count, a.allSatisfy(\.isFinite) else { return nil }
        switch (name, a.count) {
        case ("matrix", 16):
            for i in 0..<16 { m[i % 4][i / 4] = a[i] }
        case ("translate", 3): m[3] = SIMD4(a[0], a[1], a[2], 1)
        case ("scale", 3): for i in 0..<3 { m[i][i] = a[i] }
        case ("rotate", 4):
            let axis = Point(a[0], a[1], a[2])
            guard simd_length_squared(axis) > 1e-12 else { return nil }
            m = simd_float4x4(simd_quatf(angle: a[3] * .pi / 180, axis: simd_normalize(axis)))
        default: return nil
        }
        return m
    }

    // Scan scalar tokens lazily. Splitting a large index list into an array of
    // Substrings can consume hundreds of MB before the vertex cap is checked.
    private func tokens(_ text: String) -> AnyIterator<Substring> {
        var tail = text[...]
        return AnyIterator {
            tail = tail.drop(while: \.isWhitespace)
            if tail.isEmpty { return nil }
            let end = tail.firstIndex(where: \.isWhitespace) ?? tail.endIndex
            defer { tail = tail[end...] }
            return tail[..<end]
        }
    }

    private func appendFaces() -> Bool {
        guard width > 0, offset < width, let raw = arrays[vertexSource],
              let stride = strides[vertexSource], (3...16).contains(stride) else { return false }
        var values: [Float] = []
        for token in tokens(raw) {
            guard values.count < 3 * Self.limit, let value = Float(token), value.isFinite else { return false }
            values.append(value)
        }
        var indices: [Int] = []
        var slot = 0
        for token in tokens(buffer) {
            if slot == offset {
                guard indices.count < Self.limit, let index = Int(token), index >= 0, index < values.count / stride else { return false }
                indices.append(index * stride)
            }
            slot = (slot + 1) % width
        }
        guard slot == 0, !indices.isEmpty else { return false }
        var cursor = 0
        var face = 0
        while cursor < indices.count {
            let n = primitive == "triangles" ? 3 : (face < counts.count ? counts[face] : 0)
            guard n >= 3, cursor + n <= indices.count else { return false }
            for i in 1..<(n - 1) {
                totalVertices += 3
                guard totalVertices <= Self.limit else { return false }
                for v in [cursor, cursor + i, cursor + i + 1] {
                    let j = indices[v]
                    parts[geometry, default: []].append(Point(values[j], values[j + 1], values[j + 2]))
                }
            }
            cursor += n
            face += 1
        }
        return primitive == "triangles" || counts.count == face
    }

    private func assemble() -> ([Point], [Point])? {
        guard unit.isFinite, unit > 0, !instances.isEmpty else { return nil }
        var positions: [Point] = []
        var normals: [Point] = []
        for (id, matrix) in instances {
            guard let points = parts[id], positions.count + points.count <= Self.limit else { return nil }
            for point in points {
                let p = matrix * SIMD4(point, 1) * unit
                let v: Point
                switch up {
                case "Z_UP": v = Point(p.x, p.y, p.z)
                case "Y_UP": v = Point(p.x, -p.z, p.y)
                case "X_UP": v = Point(-p.z, p.y, p.x)
                default: return nil
                }
                guard simd_length_squared(v).isFinite else { return nil }
                positions.append(v)
                let n = positions.count
                if n % 3 == 0 {
                    let cross = simd_cross(positions[n-2] - positions[n-3], v - positions[n-3])
                    let len = simd_length(cross)
                    let normal = len.isFinite && len > 1e-12 ? cross / len : Point(0, 0, 1)
                    normals.append(contentsOf: [normal, normal, normal])
                }
            }
        }
        return positions.isEmpty ? nil : (positions, normals)
    }
}
