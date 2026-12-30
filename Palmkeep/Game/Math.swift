import Foundation
import simd

extension simd_float4x4 {
    var translation: SIMD3<Float> { SIMD3<Float>(columns.3.x, columns.3.y, columns.3.z) }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3<Float>(x, y, z) }
}

extension SIMD3 where Scalar == Float {
    /// The same vector with y dropped to 0.
    var flat: SIMD3<Float> { SIMD3<Float>(x, 0, z) }
    var xz: SIMD2<Float> { SIMD2<Float>(x, z) }
}

func yawRotation(_ yaw: Float) -> simd_quatf {
    simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
}

/// Rotation that turns +Z (where models face) toward `direction` on the ground plane.
func facing(_ direction: SIMD3<Float>) -> simd_quatf {
    let d = direction.flat
    guard simd_length(d) > 1e-5 else { return yawRotation(0) }
    return yawRotation(atan2(d.x, d.z))
}

func rotateY(_ v: SIMD3<Float>, by angle: Float) -> SIMD3<Float> {
    let c = cos(angle)
    let s = sin(angle)
    return SIMD3<Float>(v.x * c + v.z * s, v.y, -v.x * s + v.z * c)
}

/// Whether `t`, which has just grown by `dt`, passed one of its `n` beats a second. By its own clock and not once a frame: slow motion
/// would pile up whatever comes with each.
func beats(_ n: Float, _ t: Float, _ dt: Float) -> Bool { Int(t * n) != Int((t - dt) * n) }

func lerp(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
    a + (b - a) * t
}

func distanceToSegment(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
    let ab = b - a
    let lengthSquared = max(simd_length_squared(ab), 1e-6)
    let t = min(max(simd_dot(p - a, ab) / lengthSquared, 0), 1)
    return simd_distance(p, a + ab * t)
}

/// Keeps a short history of a moving point so we can measure throw speed.
struct MotionSampler {
    private var samples: [(t: Double, p: SIMD3<Float>)] = []

    mutating func add(_ p: SIMD3<Float>, at t: Double) {
        samples.append((t: t, p: p))
        while let first = samples.first, t - first.t > 0.25 {
            samples.removeFirst()
        }
    }

    mutating func reset() { samples.removeAll() }

    /// Average velocity over the last `window` seconds.
    func velocity(over window: Double = 0.08) -> SIMD3<Float> {
        guard let last = samples.last else { return .zero }
        var base = last
        for sample in samples where last.t - sample.t <= window {
            base = sample
            break
        }
        let dt = Float(last.t - base.t)
        guard dt > 0.005 else { return .zero }
        return (last.p - base.p) / dt
    }
}

/// The rotation that turns the x, y and z axes onto `x`, `y` and `z` (an orthonormal basis).
func basisRotation(x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) -> simd_quatf {
    // Matrix entries m[row][column], with the basis vectors as columns.
    let m00 = x.x, m10 = x.y, m20 = x.z
    let m01 = y.x, m11 = y.y, m21 = y.z
    let m02 = z.x, m12 = z.y, m22 = z.z
    let trace = m00 + m11 + m22
    if trace > 0 {
        let s = (trace + 1).squareRoot() * 2
        return simd_quatf(ix: (m21 - m12) / s, iy: (m02 - m20) / s, iz: (m10 - m01) / s, r: 0.25 * s)
    } else if m00 > m11 && m00 > m22 {
        let s = (1 + m00 - m11 - m22).squareRoot() * 2
        return simd_quatf(ix: 0.25 * s, iy: (m01 + m10) / s, iz: (m02 + m20) / s, r: (m21 - m12) / s)
    } else if m11 > m22 {
        let s = (1 + m11 - m00 - m22).squareRoot() * 2
        return simd_quatf(ix: (m01 + m10) / s, iy: 0.25 * s, iz: (m12 + m21) / s, r: (m02 - m20) / s)
    } else {
        let s = (1 + m22 - m00 - m11).squareRoot() * 2
        return simd_quatf(ix: (m02 + m20) / s, iy: (m12 + m21) / s, iz: 0.25 * s, r: (m10 - m01) / s)
    }
}
