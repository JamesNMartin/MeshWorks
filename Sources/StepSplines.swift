import Foundation
import simd

/// Parsed STEP argument lists and NURBS curves/surfaces for the importer.
indirect enum StepArg {
    case list([StepArg]), ref(Int), number(Double), text(String), enumeration(String), unset, typed(String,[StepArg])
    var refValue:Int? { if case .ref(let r) = self { return r }; return nil }
    var numberValue:Double? { if case .number(let n) = self { return n }; return nil }
    var items:[StepArg] { if case .list(let l) = self { return l }; return [] }

    /// Parse "(a,b,(c,d),NAME(e))" into a list.
    static func parse(_ s:String) -> StepArg {
        let chars = Array(s.utf8)
        var i = 0
        func skip() { while i < chars.count, chars[i] == 32 || chars[i] == 10 || chars[i] == 13 || chars[i] == 9 { i += 1 } }
        func value() -> StepArg {
            skip()
            guard i < chars.count else { return .unset }
            let c = chars[i]
            if c == 40 { // (
                i += 1
                var out = [StepArg]()
                skip()
                if i < chars.count, chars[i] == 41 { i += 1; return .list(out) }
                while i < chars.count {
                    out.append(value())
                    skip()
                    if i < chars.count, chars[i] == 44 { i += 1; continue }
                    if i < chars.count, chars[i] == 41 { i += 1 }
                    break
                }
                return .list(out)
            }
            if c == 35 { // #
                i += 1; var n = 0
                while i < chars.count, chars[i] >= 48, chars[i] <= 57 { n = n*10+Int(chars[i]-48); i += 1 }
                return .ref(n)
            }
            if c == 39 { // 'text'
                i += 1; var t = [UInt8]()
                while i < chars.count {
                    if chars[i] == 39 { if i+1 < chars.count, chars[i+1] == 39 { t.append(39); i += 2; continue }; i += 1; break }
                    t.append(chars[i]); i += 1
                }
                return .text(String(decoding:t,as:UTF8.self))
            }
            if c == 46 && i+1 < chars.count && (chars[i+1] >= 65 && chars[i+1] <= 90 || chars[i+1] == 95) { // .ENUM.
                i += 1; let s0 = i
                while i < chars.count, chars[i] != 46 { i += 1 }
                let name = String(decoding:chars[s0..<i],as:UTF8.self); i += 1
                return .enumeration(name)
            }
            if c == 36 || c == 42 { i += 1; return .unset }
            if c >= 65 && c <= 90 || c == 95 { // TYPED(...)
                let s0 = i
                while i < chars.count, chars[i] >= 65 && chars[i] <= 90 || chars[i] >= 48 && chars[i] <= 57 || chars[i] == 95 { i += 1 }
                let name = String(decoding:chars[s0..<i],as:UTF8.self)
                skip()
                if i < chars.count, chars[i] == 40 { return .typed(name,value().items) }
                return .typed(name,[])
            }
            let s0 = i
            while i < chars.count, chars[i] != 44, chars[i] != 41, chars[i] != 40 { i += 1 }
            let raw = String(decoding:chars[s0..<i],as:UTF8.self).trimmingCharacters(in:.whitespaces)
            return Double(raw).map { .number($0) } ?? .unset
        }
        // Complex entity: "(A(..) B(..))" → list of typed values.
        let trimmed = s.trimmingCharacters(in:.whitespaces)
        if trimmed.hasPrefix("("), let second = trimmed.dropFirst().first(where:{ $0 != " " }), second.isLetter {
            i = 1
            var parts = [StepArg]()
            while i < chars.count {
                skip()
                if chars[i] == 41 { break }
                parts.append(value())
            }
            return .list(parts)
        }
        return value()
    }
}

/// Non-uniform rational B-spline (curve when `vCount == 1`).
struct NURBS {
    var degreeU:Int, degreeV:Int
    var knotsU:[Float], knotsV:[Float]
    var points:[[V]]          // [u][v]
    var weights:[[Float]]
    var rangeU:ClosedRange<Float> { knotsU[degreeU]...knotsU[knotsU.count-degreeU-1] }
    var rangeV:ClosedRange<Float> { knotsV[degreeV]...knotsV[knotsV.count-degreeV-1] }

    static func expand(_ mults:[StepArg],_ knots:[StepArg]) -> [Float]? {
        let m = mults.compactMap(\.numberValue), k = knots.compactMap(\.numberValue)
        guard m.count == k.count, !k.isEmpty, m.allSatisfy({ $0 >= 1 && $0 < 64 }) else { return nil }
        return zip(m,k).flatMap { Array(repeating:Float($1),count:Int($0)) }
    }
    /// Cox–de Boor basis values for one parameter.
    static func basis(_ t:Float,_ p:Int,_ knots:[Float]) -> (Int,[Float]) {
        let n = knots.count-p-1
        var span = p
        let tt = min(max(t,knots[p]),knots[n])
        while span < n-1 && tt >= knots[span+1] { span += 1 }
        var N = [Float](repeating:0,count:p+1), left = [Float](repeating:0,count:p+1), right = left
        N[0] = 1
        if p > 0 {
            for j in 1...p {
                left[j] = tt-knots[span+1-j]; right[j] = knots[span+j]-tt
                var saved:Float = 0
                for r in 0..<j {
                    let d = right[r+1]+left[j-r]
                    let temp = d == 0 ? 0 : N[r]/d
                    N[r] = saved+right[r+1]*temp
                    saved = left[j-r]*temp
                }
                N[j] = saved
            }
        }
        return (span,N)
    }
    func point(_ u:Float,_ v:Float = 0) -> V {
        let (su,nu) = NURBS.basis(u,degreeU,knotsU)
        let (sv,nv) = points[0].count == 1 ? (0,[Float(1)]) : NURBS.basis(v,degreeV,knotsV)
        var sum = V.zero, w:Float = 0
        for i in 0...degreeU {
            let iu = su-degreeU+i
            for j in nv.indices {
                let iv = points[0].count == 1 ? 0 : sv-degreeV+j
                let b = nu[i]*nv[j]*weights[iu][iv]
                sum += points[iu][iv]*b; w += b
            }
        }
        return w == 0 ? sum : sum/w
    }
    func normal(_ u:Float,_ v:Float) -> V {
        let hu = (rangeU.upperBound-rangeU.lowerBound)*1e-3, hv = (rangeV.upperBound-rangeV.lowerBound)*1e-3
        let u0 = max(rangeU.lowerBound,u-hu), u1 = min(rangeU.upperBound,u+hu)
        let v0 = max(rangeV.lowerBound,v-hv), v1 = min(rangeV.upperBound,v+hv)
        return cross(point(u1,v)-point(u0,v),point(u,v1)-point(u,v0))
    }
    /// Closest parameters to `p` (grid seed, then local refinement).
    func project(_ p:V,seedU:Int = 24,seedV:Int = 24) -> (Float,Float) {
        let curve = points[0].count == 1
        var best = (rangeU.lowerBound,rangeV.lowerBound), bestD = Float.infinity
        let nv = curve ? 0 : seedV
        for i in 0...seedU {
            let u = rangeU.lowerBound+(rangeU.upperBound-rangeU.lowerBound)*Float(i)/Float(seedU)
            for j in 0...nv {
                let v = curve ? 0 : rangeV.lowerBound+(rangeV.upperBound-rangeV.lowerBound)*Float(j)/Float(seedV)
                let d = length_squared(point(u,v)-p)
                if d < bestD { bestD = d; best = (u,v) }
            }
        }
        var stepU = (rangeU.upperBound-rangeU.lowerBound)/Float(seedU)
        var stepV = curve ? 0 : (rangeV.upperBound-rangeV.lowerBound)/Float(seedV)
        for _ in 0..<40 {
            var improved = false
            for (du,dv) in [(stepU,Float(0)),(-stepU,0),(0,stepV),(0,-stepV)] where du != 0 || dv != 0 {
                let u = min(max(best.0+du,rangeU.lowerBound),rangeU.upperBound)
                let v = curve ? 0 : min(max(best.1+dv,rangeV.lowerBound),rangeV.upperBound)
                let d = length_squared(point(u,v)-p)
                if d < bestD { bestD = d; best = (u,v); improved = true }
            }
            if !improved { stepU /= 2; stepV /= 2 }
        }
        return best
    }
}

/// Anything the spline-face triangulator can use.
protocol UVSurface {
    func point(_ u:Float,_ v:Float) -> V
    func normal(_ u:Float,_ v:Float) -> V
    func project(_ p:V,seedU:Int,seedV:Int) -> (Float,Float)
}
extension NURBS: UVSurface {}

/// A surface given by a function over a parameter rectangle (extrusion or
/// revolution of a curve).
struct SweptSurface: UVSurface {
    var rangeU:ClosedRange<Float>, rangeV:ClosedRange<Float>
    var f:(Float,Float) -> V
    func point(_ u:Float,_ v:Float) -> V { f(u,v) }
    func normal(_ u:Float,_ v:Float) -> V {
        let hu = (rangeU.upperBound-rangeU.lowerBound)*1e-3, hv = (rangeV.upperBound-rangeV.lowerBound)*1e-3
        return cross(f(u+hu,v)-f(u-hu,v),f(u,v+hv)-f(u,v-hv))
    }
    func project(_ p:V,seedU:Int,seedV:Int) -> (Float,Float) {
        var best = (rangeU.lowerBound,rangeV.lowerBound), bestD = Float.infinity
        for i in 0...seedU {
            let u = rangeU.lowerBound+(rangeU.upperBound-rangeU.lowerBound)*Float(i)/Float(seedU)
            for j in 0...seedV {
                let v = rangeV.lowerBound+(rangeV.upperBound-rangeV.lowerBound)*Float(j)/Float(seedV)
                let d = length_squared(f(u,v)-p)
                if d < bestD { bestD = d; best = (u,v) }
            }
        }
        var su = (rangeU.upperBound-rangeU.lowerBound)/Float(seedU), sv = (rangeV.upperBound-rangeV.lowerBound)/Float(seedV)
        for _ in 0..<48 {
            var improved = false
            for (du,dv) in [(su,Float(0)),(-su,0),(0,sv),(0,-sv)] {
                let u = min(max(best.0+du,rangeU.lowerBound),rangeU.upperBound), v = min(max(best.1+dv,rangeV.lowerBound),rangeV.upperBound)
                let d = length_squared(f(u,v)-p)
                if d < bestD { bestD = d; best = (u,v); improved = true }
            }
            if !improved { su /= 2; sv /= 2 }
        }
        return best
    }
}
