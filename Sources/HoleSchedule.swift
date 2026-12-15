import Foundation
import simd

struct HoleSchedule {
    struct Row {
        let step:Int
        let copy:Int
        let mirrored:Bool
        let body:UUID
        let kind:HoleSpec.Kind
        let thread:HoleSpec.MetricThread?
        let tapDepth:Float?
        let center:V
        let direction:V
        let bore:Float
        let head:Float?
        let seat:Float?
        let angle:Float?
        let depth:Float?
    }
    let rows:[Row]

    init(_ features:[Feature]) {
        guard let resolved = features.supported() else { rows = []; return }
        var result = [Row]()
        for (index,f) in resolved.steps.enumerated() where !resolved.inactive.contains(index) && f.canDrill {
            let spec = f.hole
            f.instances { copy,mirrored in
                let source = f.instancePoint(V(f.center.x,f.center.y,f.offset),copy:copy)
                let center = mirrored ? f.mirror!.point(source) : source
                let axis = mirrored ? f.mirror!.direction(f.axis) : f.axis
                let direction = axis * (f.depth < 0 ? -1 : 1)
                let kind = spec?.kind ?? .simple
                result.append(Row(step:index+1,copy:copy,mirrored:mirrored,body:f.bodyID,
                                  kind:kind,thread:spec?.thread,
                                  tapDepth:spec?.thread == nil ? nil : (spec?.threadDepth ?? (f.endCondition == .through ? nil : abs(f.depth))),
                                  center:center,direction:direction,bore:f.width,
                                  head:kind == .simple ? nil : spec?.diameter,
                                  seat:kind == .counterbore ? spec?.recess : nil,
                                  angle:kind == .countersink ? spec?.angle : nil,
                                  depth:f.endCondition == .through ? nil : abs(f.depth)))
            }
        }
        rows = result
    }

    var csv:Data {
        var lines = ["Step,Copy,Mirrored,Body,Type,Thread,TapDepth_mm,X_mm,Y_mm,Z_mm,AxisX,AxisY,AxisZ,Bore_mm,Head_mm,Seat_mm,Cone_deg,Depth_mm,Through_all"]
        func n(_ value:Float?) -> String { value.map { String(format:"%.6f",$0) } ?? "" }
        for row in rows {
            let body = row.body == .primarySolid ? "Main" : row.body.uuidString
            let fields = [String(row.step),String(row.copy+1),row.mirrored ? "Yes" : "No",body,row.kind.rawValue,row.thread?.rawValue ?? "",n(row.tapDepth),
                          n(row.center.x),n(row.center.y),n(row.center.z),
                          n(row.direction.x),n(row.direction.y),n(row.direction.z),
                          n(row.bore),n(row.head),n(row.seat),n(row.angle),n(row.depth),row.depth == nil ? "Yes" : "No"]
            lines.append(fields.joined(separator:","))
        }
        return Data((lines.joined(separator:"\r\n")+"\r\n").utf8)
    }
}

#if canImport(UIKit)
import UIKit
extension Editor {
    func shareHoleSchedule() {
        let table = HoleSchedule(part)
        guard !table.rows.isEmpty else { message("This part has no active circular cuts to list."); return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hole-schedule.csv")
        do {
            try table.csv.write(to:url,options:.atomic)
            let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = actions
            present(sheet,animated:true)
        } catch { message(error.localizedDescription) }
    }
}
#endif
