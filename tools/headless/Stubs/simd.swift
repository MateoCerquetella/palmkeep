import Foundation
// Only the maths, like the real one: a file that wants an Entity has to import RealityKit itself, or Xcode stops there.

public typealias simd_float4 = SIMD4<Float>

public struct simd_float4x4 {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    public init(_ c0: SIMD4<Float>, _ c1: SIMD4<Float>, _ c2: SIMD4<Float>, _ c3: SIMD4<Float>) {
        columns = (c0, c1, c2, c3)
    }
    public static var identity: simd_float4x4 {
        simd_float4x4([1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1])
    }
    public static func * (a: simd_float4x4, b: simd_float4x4) -> simd_float4x4 {
        func mul(_ v: SIMD4<Float>) -> SIMD4<Float> {
            a.columns.0 * v.x + a.columns.1 * v.y + a.columns.2 * v.z + a.columns.3 * v.w
        }
        return simd_float4x4(mul(b.columns.0), mul(b.columns.1), mul(b.columns.2), mul(b.columns.3))
    }
    public static func * (a: simd_float4x4, v: SIMD4<Float>) -> SIMD4<Float> {
        a.columns.0 * v.x + a.columns.1 * v.y + a.columns.2 * v.z + a.columns.3 * v.w
    }
    /// (Of a place: a turn and a move, no scale.)
    public var inverse: simd_float4x4 {
        let (x, y, z, t) = columns
        func along(_ a: SIMD4<Float>) -> Float { -(a * t).sum() }
        return simd_float4x4([x.x, y.x, z.x, 0], [x.y, y.y, z.y, 0], [x.z, y.z, z.z, 0], [along(x), along(y), along(z), 1])
    }
}
public let matrix_identity_float4x4 = simd_float4x4.identity

public struct simd_quatf: Equatable {
    public var vector: SIMD4<Float> // ix, iy, iz, r
    public init(ix: Float, iy: Float, iz: Float, r: Float) { vector = [ix, iy, iz, r] }
    public init(vector: SIMD4<Float>) { self.vector = vector }
    public init(angle: Float, axis: SIMD3<Float>) {
        let len = (axis * axis).sum().squareRoot()
        let n = len > 0 ? axis / len : SIMD3<Float>(0, 1, 0)
        let s = Foundation.sin(angle / 2)
        vector = [n.x * s, n.y * s, n.z * s, Foundation.cos(angle / 2)]
    }
    public var imag: SIMD3<Float> { SIMD3(vector.x, vector.y, vector.z) }
    public var real: Float { vector.w }
    public var conjugate: simd_quatf { simd_quatf(ix: -vector.x, iy: -vector.y, iz: -vector.z, r: vector.w) }
    public var normalized: simd_quatf { simd_quatf(vector: vector / (vector * vector).sum().squareRoot()) }
    public var inverse: simd_quatf { simd_quatf(vector: SIMD4<Float>(-vector.x, -vector.y, -vector.z, vector.w) / (vector * vector).sum()) }
    public static func * (a: simd_quatf, b: simd_quatf) -> simd_quatf {
        let v = a.imag * b.real + b.imag * a.real + cross(a.imag, b.imag)
        let w = a.real * b.real - (a.imag * b.imag).sum()
        return simd_quatf(ix: v.x, iy: v.y, iz: v.z, r: w)
    }
    public func act(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let t = cross(imag, p) * 2
        return p + t * real + cross(imag, t)
    }
}

@inline(__always) func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

public func simd_slerp(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
    var bv = b.vector
    var d = (a.vector * bv).sum()
    if d < 0 { bv = -bv; d = -d }
    var v = a.vector + (bv - a.vector) * t
    let l = (v * v).sum().squareRoot()
    if l > 1e-6 { v /= l }
    return simd_quatf(vector: v)
}
public func simd_dot(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a * b).sum() }
public func simd_dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
public func simd_length_squared(_ v: SIMD2<Float>) -> Float { (v * v).sum() }
public func simd_length_squared(_ v: SIMD3<Float>) -> Float { (v * v).sum() }
public func simd_length(_ v: SIMD2<Float>) -> Float { simd_length_squared(v).squareRoot() }
public func simd_length(_ v: SIMD3<Float>) -> Float { simd_length_squared(v).squareRoot() }
public func simd_distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { simd_length(a - b) }
public func simd_distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_length(a - b) }
public func simd_normalize(_ v: SIMD3<Float>) -> SIMD3<Float> { v / simd_length(v) }
public func simd_normalize(_ v: SIMD2<Float>) -> SIMD2<Float> { v / simd_length(v) }
public func simd_cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
