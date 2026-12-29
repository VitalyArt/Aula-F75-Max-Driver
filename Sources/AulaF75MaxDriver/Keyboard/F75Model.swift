import SceneKit

/// Reads the tightly packed Float32 / UInt32 subset produced by export-glb.swift.
/// Only the app's own bundled model is accepted.
@MainActor
struct F75Model {
    struct Part {
        let geometry: SCNGeometry
        let transform: simd_float4x4
        let role: String
        let key: String?
        let physical: Bool
        let roughness: CGFloat
        let metal: CGFloat
        let width: CGFloat

        @MainActor func node() -> SCNNode {
            let shape = geometry.copy() as! SCNGeometry
            shape.materials = [geometry.firstMaterial!.copy() as! SCNMaterial]
            let node = SCNNode(geometry: shape)
            node.simdTransform = transform
            node.isHidden = role == "selection"
            return node
        }
    }

    private struct Document: Decodable {
        struct View: Decodable { let byteOffset, byteLength: Int }
        struct Accessor: Decodable { let bufferView, componentType, count: Int; let type: String }
        struct Primitive: Decodable { let attributes: [String:Int]; let indices, material: Int }
        struct Mesh: Decodable { let primitives: [Primitive] }
        struct Info: Decodable {
            let role: String
            let key: Int
            let grain: [CGFloat]?
            let physical: Bool
        }
        struct Node: Decodable { let mesh: Int; let matrix: [Float]; let extras: Info }
        struct PBR: Decodable {
            let baseColorFactor: [Double]
            let metallicFactor, roughnessFactor: CGFloat
        }
        struct Material: Decodable { let pbrMetallicRoughness: PBR }
        struct Image: Decodable { let bufferView: Int }
        struct Metadata: Decodable { let keyIds: [String] }
        let bufferViews: [View]
        let accessors: [Accessor]
        let meshes: [Mesh]
        let nodes: [Node]
        let materials: [Material]
        let images: [Image]
        let extras: Metadata
    }

    let parts: [Part]

    init() throws {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        let invalid = CocoaError(.fileReadCorruptFile)
        guard let url = bundle.url(forResource: "F75Max", withExtension: "glb", subdirectory: "F75")
                ?? bundle.url(forResource: "F75Max", withExtension: "glb") else { throw invalid }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        func word(_ offset: Int) -> Int {
            data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        guard data.count >= 28, word(0) == 0x46546c67, word(4) == 2, word(8) == data.count else { throw invalid }
        let end = 20 + word(12)
        guard end+8 <= data.count, word(end+4) == 0x004e4942 else { throw invalid }
        let doc = try JSONDecoder().decode(Document.self, from: data[20..<end])
        guard doc.nodes.count == 351, doc.extras.keyIds.count == 80, doc.images.count == 3 else { throw invalid }
        let blocks = try doc.bufferViews.map { view -> Data in
            let start = end+8+view.byteOffset
            guard start >= end+8, view.byteLength > 0, start+view.byteLength <= data.count else { throw invalid }
            return data.subdata(in: start..<(start+view.byteLength))
        }
        guard let polymer = NSImage(data: blocks[doc.images[0].bufferView]),
              let normal = NSImage(data: blocks[doc.images[1].bufferView]) else { throw invalid }
        parts = try doc.nodes.map { node -> Part in
            let primitive = doc.meshes[node.mesh].primitives[0]
            let info = node.extras
            var sources = [SCNGeometrySource]()
            func append(_ name: String, _ semantic: SCNGeometrySource.Semantic, _ size: Int) throws {
                guard let index = primitive.attributes[name] else { throw invalid }
                let a = doc.accessors[index]
                let bytes = blocks[a.bufferView]
                guard a.componentType == 5126, a.type == "VEC\(size)", bytes.count == a.count*size*4 else { throw invalid }
                sources.append(SCNGeometrySource(data: bytes, semantic: semantic, vectorCount: a.count,
                    usesFloatComponents: true, componentsPerVector: size, bytesPerComponent: 4,
                    dataOffset: 0, dataStride: size*4))
            }
            try append("POSITION", .vertex, 3)
            try append("NORMAL", .normal, 3)
            if primitive.attributes["TEXCOORD_0"] != nil {
                try append(info.grain == nil ? "TEXCOORD_0" : "TEXCOORD_1", .texcoord, 2)
            }
            let idx = doc.accessors[primitive.indices]
            guard idx.componentType == 5125, idx.count % 3 == 0, blocks[idx.bufferView].count == idx.count*4,
                  node.matrix.count == 16 else { throw invalid }
            let element = SCNGeometryElement(data: blocks[idx.bufferView], primitiveType: .triangles,
                                              primitiveCount: idx.count/3, bytesPerIndex: 4)
            let geometry = SCNGeometry(sources: sources, elements: [element])
            let material = SCNMaterial()
            let pbr = doc.materials[primitive.material].pbrMetallicRoughness
            material.diffuse.contents = NSColor(srgbRed: pow(pbr.baseColorFactor[0],1/2.2),
                green: pow(pbr.baseColorFactor[1],1/2.2), blue: pow(pbr.baseColorFactor[2],1/2.2), alpha: 1)
            if let g = info.grain {
                guard g.count == 4 else { throw invalid }
                material.multiply.contents = polymer
                material.normal.contents = normal
                material.normal.intensity = 0.46
                var t = SCNMatrix4MakeScale(g[0],g[1],1)
                t.m41 = g[2]; t.m42 = g[3]
                for map in [material.normal,material.multiply] {
                    map.contentsTransform = t
                    map.wrapS = .repeat
                    map.wrapT = .repeat
                    map.mipFilter = .linear
                    map.maxAnisotropy = 4
                }
            }
            geometry.materials = [material]
            let transform = node.matrix.withUnsafeBytes { $0.loadUnaligned(as: simd_float4x4.self) }
            let key = doc.extras.keyIds.indices.contains(info.key) ? doc.extras.keyIds[info.key] : nil
            return Part(geometry: geometry, transform: transform, role: info.role, key: key,
                        physical: info.physical, roughness: pbr.roughnessFactor, metal: pbr.metallicFactor,
                        width: (info.grain?.first ?? 0.5)*2)
        }
    }
}
