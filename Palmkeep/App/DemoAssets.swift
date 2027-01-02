#if DEBUG && targetEnvironment(simulator)
import Foundation
import Metal
import RealityKit
import simd
import UIKit

/// `-demo assets`: every model read from its USDZ and from the same thing compiled with small textures, what's in each of them, how long
/// it took and how much memory it holds.
extension Demo {
    static func assets() async {
        for kind in ["reality", "usdz", "reality", "usdz"] {
            var kept: [Entity] = []
            let before = footprint(), start = Date.now
            for name in Art.names {
                guard let url = Bundle.main.url(forResource: name, withExtension: kind) else {
                    print("PALMKEEP_ASSET \(kind) \(name) missing")
                    continue
                }
                let began = Date.now
                do {
                    let model = try await Entity(contentsOf: url)
                    let ms = Int(Date.now.timeIntervalSince(began) * 1000)
                    for line in describe(model) { print("PALMKEEP_ASSET \(kind) \(name) \(line)") }
                    print("PALMKEEP_TIME \(kind) \(name) \(ms) ms")
                    kept.append(model)
                } catch { print("PALMKEEP_ASSET \(kind) \(name) failed: \(error)") }
            }
            print("PALMKEEP_TIME \(kind) all \(kept.count): \(Int(Date.now.timeIntervalSince(start) * 1000)) ms, \(footprint() - before) MB more")
            try? await Task.sleep(for: .seconds(2))
            print("PALMKEEP_TIME \(kind) two seconds later: \(footprint() - before) MB more")
            kept.removeAll()
            try? await Task.sleep(for: .seconds(4))
        }
        print("PALMKEEP_SHOT done")
    }

    /// What the system says the app holds, in MB.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private static func describe(_ entity: Entity, _ path: String = "") -> [String] {
        let here = path + "/" + entity.name
        func f(_ v: SIMD3<Float>) -> String { String(format: "%.4f,%.4f,%.4f", v.x, v.y, v.z) }
        var line = "\(here) \(type(of: entity)) at \(f(entity.position)) scale \(f(entity.scale)) turn \(String(format: "%.3f", entity.orientation.angle))"
        let clips = entity.availableAnimations
        if !clips.isEmpty { line += " clips \(clips.count) of \(clips.map { String(format: "%.3f", $0.definition.duration) }.joined(separator: " ")) s" }
        if let joints = (entity as? ModelEntity)?.jointNames, !joints.isEmpty { line += " joints \(joints.count) \(joints[0])...\(joints[joints.count - 1])" }
        var lines: [String] = []
        if let model = entity.components[ModelComponent.self] {
            let box = model.mesh.bounds
            line += " mesh \(f(box.min)) to \(f(box.max)), \(model.materials.count) materials"
            for material in model.materials { lines.append("\(here) - \(describe(material))") }
        }
        lines.insert(line, at: 0)
        return lines + entity.children.flatMap { describe($0, here) }
    }

    private static func describe(_ material: any RealityKit.Material) -> String {
        func rgba(_ color: UIColor) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return String(format: "%.3f %.3f %.3f %.2f", r, g, b, a)
        }
        func picture(_ t: MaterialParameters.Texture?) -> String {
            guard let t else { return "none" }
            return "\(t.resource.width)x\(t.resource.height) f\(t.resource.pixelFormat.rawValue) m\(t.resource.mipmapLevelCount) \(t.swizzle)"
        }
        guard let pbr = material as? PhysicallyBasedMaterial else { return "\(type(of: material))" }
        return "PBR base \(rgba(pbr.baseColor.tint)) [\(picture(pbr.baseColor.texture))] glow \(rgba(pbr.emissiveColor.color)) x\(pbr.emissiveIntensity) "
            + "[\(picture(pbr.emissiveColor.texture))] rough \(pbr.roughness.scale) [\(picture(pbr.roughness.texture))] metal \(pbr.metallic.scale) [\(picture(pbr.metallic.texture))] "
            + "normal [\(picture(pbr.normal.texture))] shade [\(picture(pbr.ambientOcclusion.texture))] culls \(pbr.faceCulling) \(pbr.blending)"
    }
}
#endif
