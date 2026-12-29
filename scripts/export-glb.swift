// swift scripts/export-glb.swift F75Max.scn F75Max.glb
import SceneKit

typealias JSON = [String: Any]
let board = try SCNScene(url: URL(fileURLWithPath: CommandLine.arguments[1])).rootNode.childNodes[0]
var binary = Data()
var views = [JSON](), accessors = [JSON](), materials = [JSON](), meshes = [JSON](), nodes = [JSON]()
var textures = [JSON](), images = [JSON]()
var viewsByData = [Data:Int]()
func view(_ bytes: Data) -> Int {
    if let found = viewsByData[bytes] { return found }
    while binary.count % 4 != 0 { binary.append(0) }
    views.append(["buffer":0, "byteOffset":binary.count, "byteLength":bytes.count])
    binary.append(bytes)
    viewsByData[bytes] = views.count-1
    return views.count-1
}
func texture(_ bytes: Data) -> Int {
    let id = view(bytes)
    if let found = images.firstIndex(where: { $0["bufferView"] as? Int == id }) { return found }
    textures.append(["source":images.count])
    images.append(["mimeType":"image/png", "bufferView":id])
    return images.count-1
}
func attribute(_ values:[Float], _ size:Int, position:Bool = false) -> Int {
    var a:JSON = ["bufferView":view(values.withUnsafeBytes { Data($0) }),"componentType":5126,
                  "type":"VEC\(size)","count":values.count/size]
    if position {
        let axes = (0..<3).map { axis in stride(from:axis,to:values.count,by:3).map { values[$0] } }
        a["min"] = axes.map { $0.min()! }
        a["max"] = axes.map { $0.max()! }
    }
    accessors.append(a)
    return accessors.count-1
}
func read(_ source:SCNGeometrySource) -> [Float] {
    precondition(source.bytesPerComponent == 4 && source.usesFloatComponents)
    return source.data.withUnsafeBytes { bytes in
        var values = [Float]()
        for i in 0..<source.vectorCount {
            for j in 0..<source.componentsPerVector {
                values.append(bytes.loadUnaligned(fromByteOffset:source.dataOffset+i*source.dataStride+j*4,as:Float.self))
            }
        }
        return values
    }
}
func scalar(_ value:Any?, _ fallback:Double) -> Double {
    if let n = value as? NSNumber { return n.doubleValue }
    return Double((value as? NSColor)?.usingColorSpace(.sRGB)?.redComponent ?? CGFloat(fallback))
}
var keys = [String]()
for (i,node) in board.childNodes.enumerated() {
    let geometry = node.geometry!
    let m = geometry.firstMaterial!
    let role:String
    if node.name == "LCD" { role = "lcd" }
    else if let key = node.name {
        if !keys.contains(key) { keys.append(key) }
        if node.isHidden { role = "selection" }
        else if geometry is SCNBox { role = "lamp" }
        else if geometry is SCNText || geometry is SCNShape { role = "legend" }
        else { role = "cap" }
    } else { role = i == 23 ? "capsLock" : "shell" }
    let name = role + ":" + String(i)
    var attributes = ["POSITION":attribute(read(geometry.sources(for:.vertex)[0]),3,position:true)]
    var normals = read(geometry.sources(for:.normal)[0])
    for j in stride(from:0,to:normals.count,by:3) {
        let v = SIMD3<Float>(normals[j],normals[j+1],normals[j+2])
        let n = simd_length_squared(v) > 0 ? simd_normalize(v) : SIMD3<Float>(0,0,1)
        normals[j] = n.x; normals[j+1] = n.y; normals[j+2] = n.z
    }
    attributes["NORMAL"] = attribute(normals,3)
    if let src = geometry.sources(for:.texcoord).first {
        var uv = read(src)
        // Preserve the local UVs used by the native cap shaders.
        if m.normal.contents is Data { attributes["TEXCOORD_1"] = attribute(uv,2) }
        let t = m.normal.contentsTransform
        for j in stride(from:0,to:uv.count,by:2) {
            uv[j] = uv[j]*Float(t.m11)+Float(t.m41)
            uv[j+1] = uv[j+1]*Float(t.m22)+Float(t.m42)
        }
        attributes["TEXCOORD_0"] = attribute(uv,2)
    }
    if role == "cap" {
        let count = geometry.sources(for:.vertex)[0].vectorCount
        precondition(count == 169)
        let positions = read(geometry.sources(for:.vertex)[0])
        var colors = [Float]()
        for j in 0..<count {
            let ring = j/28
            let x = positions[j*3] / positions[0]
            let shade = [Float](arrayLiteral:0.045,0.05,0.12,0.54,1,0.93,0.75)[ring]
            let f = min(1,shade*(1-0.37*x))
            colors.append(contentsOf:[f,f,f,1])
        }
        attributes["COLOR_0"] = attribute(colors,4)
    }
    var indices = [UInt32]()
    for e in geometry.elements {
        precondition(e.primitiveType == .triangles && [2,4].contains(e.bytesPerIndex))
        e.data.withUnsafeBytes { data in
            for j in 0..<(e.primitiveCount*3) {
                indices.append(e.bytesPerIndex == 2 ? UInt32(data.loadUnaligned(fromByteOffset:j*2,as:UInt16.self)) :
                    data.loadUnaligned(fromByteOffset:j*4,as:UInt32.self))
            }
        }
    }
    let index = accessors.count
    accessors.append(["bufferView":view(indices.withUnsafeBytes { Data($0) }),"componentType":5125,
                      "type":"SCALAR","count":indices.count])
    let gray = scalar(m.diffuse.contents,0.05)
    let albedo = pow(gray,2.2)
    var pbr:JSON = ["baseColorFactor":[albedo,albedo,albedo,1],"metallicFactor":scalar(m.metalness.contents,0),
                    "roughnessFactor":scalar(m.roughness.contents,0.5)]
    if let map = m.multiply.contents as? Data { pbr["baseColorTexture"] = ["index":texture(map)] }
    var mat:JSON = ["name":name,"pbrMetallicRoughness":pbr,"doubleSided":true,
                    "emissiveFactor":role == "legend" ? [0.4,0.4,0.4] : [0,0,0]]
    if let normal = m.normal.contents as? Data { mat["normalTexture"] = ["index":texture(normal),"scale":m.normal.intensity] }
    if role == "lcd",let data = m.diffuse.contents as? Data {
        mat["emissiveTexture"] = ["index":texture(data)]
        mat["emissiveFactor"] = [1,1,1]
    }
    if i == 349 { mat["emissiveFactor"] = [0.7,0.7,0.7] }
    materials.append(mat)
    meshes.append(["name":name,"primitives":[["attributes":attributes,"indices":index,"material":i] as JSON]])
    let transform = node.simdTransform * node.simdPivot.inverse
    let matrix:[Float] = (0..<16).map { transform[$0/4][$0%4] }
    var extras:JSON = ["key":keys.firstIndex(of:node.name ?? "") ?? -1,"role":role,"hidden":node.isHidden]
    if m.normal.contents is Data {
        let t = m.normal.contentsTransform
        extras["grain"] = [t.m11,t.m22,t.m41,t.m42]
    }
    extras["physical"] = m.lightingModel == .physicallyBased
    nodes.append(["name":name,"matrix":matrix,"mesh":i,"extras":extras])
}
precondition(keys.count == 80 && nodes.count == 351)
let doc:JSON = ["asset":["version":"2.0","generator":"AULA F75 Max SceneKit export","copyright":"Adapted from F75 by keshavV20, CC BY 4.0"],
    "scene":0,"scenes":[["nodes":Array(nodes.indices)]],"nodes":nodes,"meshes":meshes,"materials":materials,
    "textures":textures,"images":images,"extras":["keyIds":keys],"accessors":accessors,"bufferViews":views,
    "buffers":[["byteLength":binary.count]]]
var json = try JSONSerialization.data(withJSONObject:doc,options:[.sortedKeys,.withoutEscapingSlashes])
while json.count % 4 != 0 { json.append(32) }
while binary.count % 4 != 0 { binary.append(0) }
func words(_ values:UInt32...) -> Data { values.withUnsafeBytes { Data($0) } }
var glb = words(0x46546c67,2,UInt32(28+json.count+binary.count),UInt32(json.count),0x4e4f534a)
glb.append(json)
glb.append(words(UInt32(binary.count),0x004e4942))
glb.append(binary)
try glb.write(to:URL(fileURLWithPath:CommandLine.arguments[2]),options:.atomic)
print("\(nodes.count) nodes, \(keys.count) keys, \(images.count) maps, \(glb.count) bytes")
