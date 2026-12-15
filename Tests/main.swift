import simd
import Foundation
import CoreGraphics
let projectsFolder = FileManager.default.temporaryDirectory.appendingPathComponent("MeshWorks-project-check-"+UUID().uuidString)
try FileManager.default.createDirectory(at:projectsFolder,withIntermediateDirectories:true)
let projectStore = ProjectStore(directory:projectsFolder)
let firstProject = try projectStore.create(.part,named:"Plate")
let secondProject = try projectStore.create(.part,named:"Plate")
let assemblyProject = try projectStore.create(.assembly,named:"Assembly")
precondition(firstProject.lastPathComponent == "Plate.meshworks" && secondProject.lastPathComponent == "Plate 2.meshworks")
let initialProjects = try projectStore.entries()
precondition(assemblyProject.pathExtension == "mwassembly" && initialProjects.count == 3)
precondition(projectStore.availableName("../Escape",kind:.part) == nil)
let importedProject = try projectStore.importDocument(firstProject)
precondition(importedProject.lastPathComponent == "Plate 3.meshworks")
let unrelatedFile = projectsFolder.appendingPathComponent("notes.txt")
try Data("keep".utf8).write(to:unrelatedFile)
try projectStore.removeOldProjects()
let remainingProjects = try projectStore.entries()
precondition(remainingProjects.isEmpty && FileManager.default.fileExists(atPath:unrelatedFile.path))
try FileManager.default.removeItem(at:projectsFolder)
let box = Feature()
let movedFace = box.settingFaceDistance(from:V(0,0,0),to:V(0,0,10),normal:V(0,0,1),distance:15)!
precondition(movedFace.offset == 5 && movedFace.valid)
precondition(box.settingFaceDistance(from:.zero,to:V(0,0,10),normal:V(0,0,-1),distance:15)?.offset == 5)
precondition(box.settingFaceDistance(from:.zero,to:V(0,0,10),normal:V(0,0,1),distance:-1) == nil)
let rotatedPlane = Placement.angled(on:.front,origin:V(5,8,10),angles:V(12,18,25))
let angledFeature = Feature(frame:rotatedPlane)
let shift = V(3,-4,5)
let shiftedFeature = angledFeature.translated(by:shift)!
precondition(length(shiftedFeature.map(V(shiftedFeature.center.x,shiftedFeature.center.y,shiftedFeature.offset))-angledFeature.map(V(angledFeature.center.x,angledFeature.center.y,angledFeature.offset))-shift)<0.001)
let hole = Feature(shape:.circle,width:10,offset:-1,depth:12,cut:true)
for plane in Plane.allCases {
    var a = box, b = hole
    a.plane = plane
    b.plane = plane
    let part = [a,b].rebuild()
    print(plane,part.count,part.volume)
    precondition(abs(part.volume - 23216.84) < 1)
    precondition(part.stl().count == 84 + 50 * part.flatMap(\.triangles).count)
}
precondition([box,box].rebuild().volume == 24000)
let example = [Feature(width:64,height:42,depth:8),
               Feature(shape:.circle,width:28,offset:8,depth:14),
               Feature(shape:.circle,width:14,offset:-1,depth:24,cut:true),
               Feature(shape:.circle,center:P(-24,-13),width:6,offset:-1,depth:10,cut:true,count:2,spacing:48),
               Feature(shape:.circle,center:P(-24,13),width:6,offset:-1,depth:10,cut:true,count:2,spacing:48)]
let faces = example.rebuild()
print(faces.count,faces.volume)
let expected = 64*42*8 + (14*14*14 - 7*7*22 - 4*9*8) * 24 * sin(Double.pi/24)
precondition(abs(Double(faces.volume)-expected)<2)
print("Boundary edges",faces.boundaries().count)
precondition([box].rebuild().boundaries().count == 12)
let reverse = Feature(offset:10,depth:-10)
precondition(abs([reverse].rebuild().volume-24000) < 0.1)
let slot = Feature(shape:.slot,width:30,height:10,depth:5)
let slotVolume = (20*10+25*24*sin(Double.pi/24))*5
precondition(abs(Double([slot].rebuild().volume)-slotVolume) < 0.1)
let pattern = Feature(width:10,height:10,depth:10,count:3,spacing:20)
precondition(abs([pattern].rebuild().volume-3000)<0.1)
var disabled = hole
disabled.suppressed = true
precondition(abs([box,disabled].rebuild().volume-24000)<0.1)
let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try JSONEncoder().encode(example).write(to:file)
defer { try? FileManager.default.removeItem(at:file) }
let reopened = try readPart(at:file)
precondition(reopened.count == example.count && reopened.rebuild().volume == faces.volume)
func checkVolume(_ f:[Feature], _ expected:Double, accuracy:Double = 1.0) {
    let mesh = f.rebuild()
    let actual = Double(mesh.volume)
    precondition(abs(actual-expected)<accuracy,"Expected \(expected), got \(actual)")
}
let areaFactor = 24*sin(Double.pi/24)
for plane in Plane.allCases {
    for direction:Float in [-1,1] {
        var ring = Feature(plane:plane,center:P(15*direction,0),width:10,height:12,revolution:360)
        precondition(ring.valid)
        checkVolume([ring],300*12*areaFactor)
        ring.revolution = -90
        checkVolume([ring],300*3*areaFactor)
        ring.center.x = 5
        checkVolume([ring],100*3*areaFactor)
        precondition(ring.solid(0).flatMap(\.triangles).allSatisfy { $0[0] != $0[1] && $0[0] != $0[2] && $0[1] != $0[2] })
    }
}
precondition(!Feature(revolution:360).valid)
let flange = Feature(plane:.front,center:P(10,5),width:20,height:10,revolution:360)
let holes = Feature(shape:.circle,center:P(14,0),width:4,offset:-1,depth:12,cut:true,count:4,patternArc:360)
checkVolume([flange,holes],(400-4*4)*10*areaFactor)
let elbow = Feature(shape:.circle,center:P(18,0),width:8,revolution:90)
checkVolume([elbow],16*areaFactor*18*areaFactor/2)
let groove = Feature(plane:.front,center:P(10,5),width:4,height:12,cut:true,revolution:360)
checkVolume([box,groove],24000-80*10*areaFactor)
let repeated = Feature(center:P(20,0),width:4,height:6,depth:3,count:3,patternArc:180)
checkVolume([repeated],216)
let encoded = try JSONEncoder().encode([flange,holes])
let restored = try JSONDecoder().decode([Feature].self,from:encoded)
precondition(restored[0].revolution == 360 && restored[1].patternArc == 360)
let plate = Feature(width:50,height:50,depth:5)
var torus = Feature(shape:.circle,plane:.front,center:P(15,0),width:8,revolution:360)
let halfTorus = 16*areaFactor*15*areaFactor
checkVolume([plate,torus],12500+halfTorus)
torus.cut = true
checkVolume([plate,torus],12500-halfTorus)
let lShape = [P(0,0),P(10,0),P(10,4),P(4,4),P(4,10),P(0,10)]
for vertices in [lShape,Array(lShape.reversed())] {
    let path = Sketch(vertices)
    precondition(path.valid && path.triangles?.count == 4)
    checkVolume([Feature(depth:5,sketch:path)],320)
    checkVolume([box,Feature(offset:-1,depth:12,cut:true,sketch:path)],23360)
    checkVolume([Feature(revolution:90,sketch:path)],(100*4+16*6)*areaFactor/4)
}
precondition(!Sketch([P(0,0),P(2,2),P(0,2),P(2,0)]).valid)
precondition(!Sketch([P(0,0),P(2,0),P(4,0)]).valid)
var constrained = Sketch([P(0,0),P(8,0),P(8,3),P(0,3)])
constrained.edges = [.init(axis:.horizontal,distance:12),.init(axis:.vertical),.init(axis:.horizontal),.init(axis:.vertical)]
let resized = constrained.solved(pin:0,at:P(0,0))!
precondition(abs(resized.points[2].x-12)<0.002)
constrained.edges[2].distance = 8
precondition(constrained.solved(pin:0,at:.zero) == nil)
let saved = try JSONEncoder().encode(Feature(sketch:resized))
let decoded = try JSONDecoder().decode(Feature.self,from:saved)
precondition(decoded.sketch == resized)
let symmetric = Feature(offset:3,depth:10,endCondition:.symmetric)
precondition(symmetric.startZ == -2 && symmetric.endZ == 8)
let thicker = symmetric.resizing(to:20,fromStart:true)!
precondition(thicker.startZ == -7 && thicker.endZ == 13)
for plane in Plane.allCases {
    let deep = Feature(plane:plane,offset:-32,depth:120)
    let through = Feature(shape:.circle,plane:plane,width:10,cut:true,endCondition:.through)
    checkVolume([deep,through],120*(2400-25*areaFactor))
    let resized = deep.resizing(to:40,fromStart:true)!
    precondition(resized.endZ == deep.endZ && resized.startZ == 48)
}
let flipped = Feature(offset:8,depth:-2).resizing(to:6,fromStart:true)!
precondition(flipped.offset == 12 && flipped.endZ == 6)
let bevel = Finish(kind:.chamfer,size:2)
let radius = Finish(kind:.fillet,size:2)
let corners = Dictionary(uniqueKeysWithValues:(0..<4).map { ($0,radius) })
let rounded = Feature(treatment:EdgeTreatment(corners:corners))
precondition(rounded.valid)
checkVolume([rounded],(2400-16+4*areaFactor)*10)
let oneCorner = Feature(treatment:EdgeTreatment(corners:[1:bevel]))
checkVolume([oneCorner],23980)
let topBevel = Feature(treatment:EdgeTreatment(end:bevel))
checkVolume([topBevel],24000-100*4+4*8.0/3)
let reverseBevel = Feature(depth:-10,treatment:EdgeTreatment(start:bevel))
checkVolume([reverseBevel],24000-100*4+4*8.0/3)
let both = Feature(treatment:EdgeTreatment(start:radius,end:bevel))
precondition(both.valid && both.resizing(to:3,fromStart:false) == nil)
let cap = Feature(shape:.circle,width:20,treatment:EdgeTreatment(end:bevel))
checkVolume([cap],areaFactor*(800+2*(100+80+64)/3),accuracy:2)
let badCorner = Feature(width:3,height:4,treatment:EdgeTreatment(corners:corners))
precondition(!badCorner.valid)
let bevelCut = Feature(width:10,height:10,depth:12,cut:true,treatment:EdgeTreatment(corners:[0:bevel]))
checkVolume([box,bevelCut],23020)
for loop in [lShape, Array(lShape.reversed())] {
    let trimmed = Feature(sketch:Sketch(loop),treatment:EdgeTreatment(corners:[loop.firstIndex(of:P(4,4))!:bevel]))
    precondition(trimmed.valid)
    checkVolume([trimmed],660)
}
let finishedData = try JSONEncoder().encode(rounded)
let loaded = try JSONDecoder().decode(Feature.self,from:finishedData)
precondition(loaded.treatment == rounded.treatment && loaded.valid)
let cylinder = Feature(shape:.circle,width:20).solid(0)
precondition(cylinder.boundaries().count == 96)
let shaded = SurfaceNormals(cylinder)
precondition(dot(shaded.at(cylinder[2].points[0],on:cylinder[2]),V(1,0,0)) > 0.99999)
let cube = box.solid(0)
let hard = SurfaceNormals(cube)
precondition(hard.at(cube[1].points[0],on:cube[1]) == cube[1].normal)
let seat = Datum(point:V(0,0,10),normal:V(0,0,1))
let bottom = Datum(point:.zero,normal:V(0,0,-1))
let onTop = Mate(kind:.coincident,moving:bottom,target:seat)
let shaft = Feature(shape:.circle,width:8,depth:25)
let base = Component(name:"Plate",features:[box],fixed:true)
var pin = Component(name:"Pin",features:[shaft])
pin.placement.translation = V(50,0,30)
var assy = Assembly(parts:[base,pin])
precondition(assy.constrain(1,to:0,by:onTop))
precondition(assy.poses()![1].translation == V(50,0,10))
let coax = Mate(kind:.concentric,moving:seat,target:Datum(point:V(8,5,0),normal:V(0,0,1)))
precondition(assy.constrain(1,to:0,by:coax))
precondition(assy.poses()![1].translation == V(8,5,10))
precondition(!assy.constrain(1,to:0,by:Mate(kind:.distance,moving:bottom,target:seat,gap:6)))
precondition(!assy.move(0,by:V(2,0,0),degrees:.zero))
assy.parts[0].fixed = false
precondition(!assy.constrain(0,to:1,by:onTop))
precondition(assy.move(0,by:V(3,0,0),degrees:V(0,0,90)))
precondition(length(assy.poses()![1].translation-V(-2,8,10)) < 0.001)
precondition(assy.valid)
var repeatedAssembly = assy
precondition(repeatedAssembly.linearPattern(1,count:3,step:V(12,0,0)))
precondition(repeatedAssembly.valid && repeatedAssembly.parts.count == 4)
precondition(repeatedAssembly.parts[2].parent == nil && repeatedAssembly.parts[2].mates.isEmpty)
precondition(length(repeatedAssembly.poses()![2].translation-V(10,8,10)) < 0.001)
precondition(length(repeatedAssembly.poses()![3].translation-V(22,8,10)) < 0.001)
let repeatedBOM = try repeatedAssembly.billOfMaterials()
precondition(repeatedBOM.contains("\"Pin\",3"))
precondition(!repeatedAssembly.linearPattern(1,count:13,step:V(1,0,0)))
precondition(!repeatedAssembly.linearPattern(1,count:3,step:.zero))
precondition(repeatedAssembly.parts.count == 4)
var radialSource = Component(name:"Bolt",features:[shaft])
radialSource.placement.translation = V(10,0,0)
var circularAssembly = Assembly(parts:[radialSource])
precondition(circularAssembly.circularPattern(0,count:4,arc:360,axis:.top,pivot:.zero,rotate:true))
precondition(circularAssembly.parts.count == 4 && circularAssembly.valid)
precondition(length(circularAssembly.poses()![1].translation-V(0,10,0)) < 0.001)
precondition(length(circularAssembly.poses()![2].translation-V(-10,0,0)) < 0.001)
precondition(length(circularAssembly.poses()![3].translation-V(0,-10,0)) < 0.001)
precondition(length(circularAssembly.parts[1].placement.rotation.act(V(1,0,0))-V(0,1,0)) < 0.001)
var unrotatedAssembly = Assembly(parts:[radialSource])
precondition(unrotatedAssembly.circularPattern(0,count:3,arc:-180,axis:.top,pivot:.zero,rotate:false))
precondition(length(unrotatedAssembly.poses()![1].translation-V(0,-10,0)) < 0.001)
precondition(unrotatedAssembly.parts[1].placement.orientation == radialSource.placement.orientation)
precondition(!unrotatedAssembly.circularPattern(0,count:4,arc:360,axis:.top,pivot:V(10,0,0),rotate:true))
let data = try JSONEncoder().encode(assy)
var assemblyCopy = try JSONDecoder().decode(Assembly.self,from:data)
precondition(assemblyCopy.valid && assemblyCopy.rebuild().count == 56)
assemblyCopy.remove(0)
precondition(assemblyCopy.valid && assemblyCopy.parts[0].parent == nil)
precondition(length(assemblyCopy.poses()![0].translation-V(-2,8,10)) < 0.001)
let patterned = Component(name:"Pattern",features:[holes])
let bore = patterned.cylinder(at:Datum(point:V(0,16,5),normal:V(0,-1,0)),feature:0)!
precondition(length(bore.point-V(0,14,0))<0.001)
let bom = try Assembly(parts:[base,pin,pin]).billOfMaterials()
precondition(bom.contains("2,\"Pin\",2"))
let block1 = Component(name:"Block 1",features:[box])
var block2 = Component(name:"Block 2",features:[box])
block2.placement.translation.x = 50
let overlapping = Assembly(parts:[block1,block2]).rebuild()
let overlap = Assembly.interferences(in:overlapping)
precondition(overlap.count == 1 && abs(overlap[0].volume-4000) < 0.1)
precondition(Assembly.interferences(in:Assembly.exploded(overlapping)).isEmpty)
block2.placement.translation.x = 60
precondition(Assembly.interferences(in:Assembly(parts:[block1,block2]).rebuild()).isEmpty)
let bored = Component(name:"Bored",features:[box,hole])
let small = Component(name:"Small",features:[shaft])
precondition(Assembly.interferences(in:Assembly(parts:[bored,small]).rebuild()).isEmpty)
for workPlane in Plane.allCases {
    for sign:Float in [-1,1] {
        let normal = workPlane.map(V(0,0,sign))
        let startPoint = workPlane.map(V(3,6,7))
        let draft = Feature.onFace(startPoint,normal:normal,shape:.rectangle)!
        precondition(draft.offset == 7 && draft.depth == 10*sign)
        let ray = normalize(V(1,-1,1))
        let projected = draft.project(startPoint-ray*20,direction:ray)!
        precondition(length(projected-P(3,6)) < 0.001)
        let block = draft.drawn(from:P(0,2),to:P(5,14))
        precondition(block.width == 5 && block.height == 12)
        checkVolume([block],600)
    }
}
precondition(Feature.onFace(.zero,normal:normalize(V(1,1,0)),shape:.circle)?.frame != nil)
let tracedCircle = (0...64).map { i -> P in
    let t = Float(i)*Float.pi/32
    return P(12+7*cos(t),6+7*sin(t))
}
let roundStroke = box.traced(tracedCircle,snap:true)!
precondition(roundStroke.shape == .circle && roundStroke.width == 14 && roundStroke.center == P(12,6))
func tracedLoop(_ points:[P]) -> [P] {
    var result = [P]()
    for i in points.indices {
        for j in 0..<10 {
            let delta = points[(i+1)%points.count]-points[i]
            result.append(points[i]+delta*Float(j)/10)
        }
    }
    return result+[points[0]]
}
let tracedRect = box.traced(tracedLoop(box.outline),snap:true)!
precondition(tracedRect.shape == .rectangle && tracedRect.width == 60 && tracedRect.height == 40)
let tracedL = box.traced(tracedLoop(lShape),snap:true)!
precondition(tracedL.sketch?.points.count == 6)
checkVolume([tracedL],640)
precondition(box.traced(Array(tracedCircle.prefix(18)),snap:false) == nil)
let blockViews = DrawingView.allCases.map { Projection($0,faces:box.solid(0)) }
for projection in blockViews {
    print(projection.view,projection.size,projection.strokes.count)
    if projection.view != .iso {
        precondition(projection.strokes.count == 4 && !projection.strokes.contains(where: { $0.hidden }))
    }
}
let frontBore = Projection(.front,faces:[box,hole].rebuild())
print("Hole",frontBore.strokes.filter(\.hidden))
precondition(frontBore.strokes.filter(\.hidden).count == 2)
let topBore = Projection(.top,faces:[box,hole].rebuild())
precondition(topBore.strokes.filter { !$0.hidden }.count == 52)
let dxf = String(decoding:frontBore.dxf(hidden:false),as:UTF8.self)
precondition(!dxf.contains("HIDDEN") && dxf.components(separatedBy:"LINE").count == 5)
let views = DrawingView.allCases.map { Projection($0,faces:faces,features:example) }
var sheet = Drawing(name:"Mounting plate",views:views)
precondition(views[0].circles.count == 6)
sheet.callouts.append(.init(view:.top,circle:views[0].circles.first(where:{$0.radius == 7})!,position:P(36,5)))
sheet.dimensions.append(.init(view:.top,a:P(-24,13),b:P(24,13),offset:15))
let topLayout = sheet.layouts[0]
let projectedCorner = topLayout.sheet(views[0].low)
let closest = sheet.nearest(projectedCorner,within:1)!
precondition(closest.0 == .top && length(closest.2-projectedCorner) < 0.001)
precondition(sheet.layouts[0].origin.x == sheet.layouts[1].origin.x)
precondition(sheet.layouts[1].origin.y == sheet.layouts[2].origin.y)
for paper in Drawing.Paper.allCases {
    sheet.paper = paper
    let output = try sheet.pdf()
    precondition(output.starts(with:Data("%PDF".utf8)))
    if let path = ProcessInfo.processInfo.environment["MESHWORKS_DRAWING_DIR"] {
        try output.write(to:URL(fileURLWithPath:path).appendingPathComponent("Plate-\(paper.rawValue).pdf"))
    }
}
let checkPart = [Feature(),Feature(shape:.circle,width:12,offset:-1,depth:12,cut:true)]
var tapped = Feature(shape:.circle,width:HoleSpec.MetricThread.m6.tapDrill,offset:-1,depth:12,cut:true)
tapped.hole = HoleSpec(kind:.simple,diameter:10,recess:3,thread:.m6,threadDepth:8)
precondition(tapped.valid && tapped.name.contains("M6x1"))
let threadedPart = [Feature(),tapped]
let restoredThread = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(threadedPart))
precondition(restoredThread[1].hole?.thread == .m6)
precondition(restoredThread[1].hole?.threadDepth == 8)
let earlierHole = try JSONDecoder().decode(HoleSpec.self,from:Data(#"{"kind":"Hole","diameter":10,"recess":3,"angle":90,"thread":"M6x1"}"#.utf8))
precondition(earlierHole.thread == .m6 && earlierHole.threadDepth == nil)
var overTapped = tapped
overTapped.hole?.threadDepth = 13
precondition(!overTapped.valid)
overTapped.endCondition = .through
precondition(overTapped.valid)
precondition(abs(threadedPart.rebuild().volume - (24000-Float.pi*6.25*10)) < 1)
let threadedSchedule = HoleSchedule(threadedPart)
precondition(threadedSchedule.rows.count == 1 && threadedSchedule.rows[0].thread == .m6)
precondition(threadedSchedule.rows[0].tapDepth == 8)
precondition(String(decoding:threadedSchedule.csv,as:UTF8.self).contains("Hole,M6x1,8.000000,"))
let checkSheet = Drawing(name:"Control",views:[Projection(.top,faces:checkPart.rebuild(),features:checkPart)])
var holeSheet = checkSheet
holeSheet.holeRows = HoleSchedule(checkPart).rows
precondition(holeSheet.holeRows.count == 1)
for paper in Drawing.Paper.allCases {
    holeSheet.paper = paper
    let pdf = try holeSheet.pdf()
    precondition(CGPDFDocument(CGDataProvider(data:pdf as CFData)!)?.numberOfPages == 2)
    holeSheet.holeRows = Array(repeating:holeSheet.holeRows[0],count:25)
    let extended = try holeSheet.pdf()
    precondition(CGPDFDocument(CGDataProvider(data:extended as CFData)!)?.numberOfPages == 3)
    holeSheet.showsHoleSchedule = false
    let hiddenSchedule = try holeSheet.pdf()
    precondition(CGPDFDocument(CGDataProvider(data:hiddenSchedule as CFData)!)?.numberOfPages == 1)
    holeSheet.showsHoleSchedule = true
    holeSheet.holeRows = HoleSchedule(checkPart).rows
}
let xy = checkSheet.layouts[0]
let start = checkSheet.nearest(xy.sheet(P(-30,-20)),within:0.1)!
let end = checkSheet.nearest(xy.sheet(P(30,-20)),within:0.1)!
precondition(abs(length(end.1-start.1)-60)<tolerance)
let smallSection = LoftSection(Feature(width:10,height:10,offset:20))
let taper = Feature(width:20,height:20,loft:[smallSection])
precondition(taper.valid)
checkVolume([taper],20*(400+200+100)/3.0)
let rail = SweepPath(points:[.zero,V(0,0,30),V(30,0,30)])
let bent = Feature(width:6,height:4,sweepPath:rail)
precondition(bent.valid)
checkVolume([bent],24*60)
let filletedPath = SweepPath(points:rail.points,radius:10)
let elbowSweep = Feature(shape:.circle,width:4,sweepPath:filletedPath)
precondition(elbowSweep.valid)
checkVolume([elbowSweep],4*areaFactor*(40+5*Double.pi),accuracy:1)
let crossing = Feature(width:20,height:20,sweepPath:SweepPath(points:[.zero,V(0,0,2),V(1,0,2)]))
precondition(!crossing.valid)
let transition = Feature(width:20,height:20,loft:[LoftSection(Feature(shape:.circle,width:20,offset:15))])
precondition(transition.valid)
print("Transition",transition.solid(0).count,transition.solid(0).volume)
func manifold(_ mesh: [Face]) -> Bool {
    var pairs = [V:[V:Int]]()
    for face in mesh {
        for i in face.points.indices {
            let a = face.points[i], b = face.points[(i+1)%face.points.count]
            pairs[a,default:[:]][b,default:0] += 1
        }
    }
    for (a,links) in pairs {
        for (b,n) in links where n != 1 || pairs[b]?[a] != 1 { return false }
    }
    return true
}
let multi = Feature(width:20,height:20,loft:[smallSection,LoftSection(Feature(width:20,height:20,offset:40))])
checkVolume([multi],40*(400+200+100)/3.0)
let spatial = Feature(width:4,height:2,sweepPath:SweepPath(points:[.zero,V(0,0,30),V(20,0,30),V(20,30,30)]))
checkVolume([spatial],640)
let concaveSweep = Feature(sketch:Sketch(lShape),sweepPath:SweepPath(points:[.zero,V(0,0,20)]))
checkVolume([concaveSweep],1280)
for advanced in [taper,bent,elbowSweep,transition,multi,spatial,concaveSweep] {
    precondition(advanced.valid && manifold(advanced.solid(0)))
    let loaded = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(advanced))
    precondition(loaded.valid && loaded.solid(0).volume == advanced.solid(0).volume)
}
var railCut = Feature(width:4,height:4,offset:-2,cut:true,sweepPath:SweepPath(points:[.zero,V(0,0,20)]))
checkVolume([box,railCut],23840)
let loftCut = Feature(width:10,height:10,cut:true,loft:[LoftSection(Feature(width:5,height:5,offset:10))])
checkVolume([box,loftCut],24000-10*(100+50+25)/3.0)
var plateBase = Feature(width:40,height:20,depth:8,uid:UUID())
let capLink = plateBase.supportingSketch(hit:V(3,2,8),normal:V(0,0,1),shape:.circle)!
var post = capLink
post.width = 8
post.depth = 12
post.uid = UUID()
let blindChild = post.supportingSketch(hit:V(0,0,20),normal:V(0,0,1),shape:.rectangle)!
let positionedPost = post.settingFaceDistance(from:V(0,0,8),to:V(0,0,8),normal:V(0,0,1),distance:5)!
precondition([plateBase,positionedPost,blindChild].supported()?.steps[2].origin.z == 25)
var tip = blindChild
tip.width = 2; tip.height = 2; tip.depth = 3
plateBase.depth = 15
plateBase.center = P(7,10)
let chain = [plateBase,post,tip]
let refreshed = chain.supported()!.steps
precondition(length(refreshed[2].origin-V(7,10,27))<tolerance)
checkVolume(chain,12000+16*areaFactor*12+12)
precondition([post,plateBase].supported() == nil)
var muted = plateBase
muted.suppressed = true
precondition([muted,post,tip].rebuild().isEmpty)
let angled = Feature(width:30,height:12,depth:8,angle:45,uid:UUID())
let n = normalize(V(1,1,0))
var bracket = angled.supportingSketch(hit:15*n+V(0,0,4),normal:n,shape:.rectangle)!
bracket.width = 6; bracket.height = 4; bracket.depth = 5
precondition(length(bracket.axis-n)<0.0001)
checkVolume([angled,bracket],3000)
let pt = P(1,-2)
let worldPoint = bracket.map(V(pt.x,pt.y,0))
precondition(length(bracket.project(worldPoint+bracket.axis*9,direction:-bracket.axis)!-pt)<0.001)
let reference = Placement.angled(on:.top,origin:V(5,8,2),angles:V(20,30,45))
let angledBase = Feature(width:40,height:30,depth:20,frame:reference)
let throughTilt = Feature(shape:.circle,width:6,cut:true,endCondition:.through,frame:reference)
checkVolume([angledBase,throughTilt],24000-9*areaFactor*20)
let linkedFile = try JSONEncoder().encode(chain)
let linkedCopy = try JSONDecoder().decode([Feature].self,from:linkedFile)
precondition(linkedCopy.supported()!.steps[2].origin == refreshed[2].origin)
// On-model rail edits preserve all other stations and the parent placement.
let stationBase = Feature(width:20,height:10,offset:12,loft:[LoftSection(Feature(width:20,height:10,offset:-12))],uid:UUID(),frame:reference)
let inserted = stationBase.addingStation(after:0)!
precondition(inserted.stationCount == 3 && inserted.profile(at:1).offset == 0)
precondition(inserted.profile(at:1).origin == stationBase.origin)
var resizedSection = inserted.profile(at:1)
resizedSection.width = 12
let tapered = inserted.replacingProfile(at:1,with:resizedSection)
precondition(tapered.valid && tapered.width == 20 && tapered.profile(at:2).width == 20)
precondition(tapered.uid == stationBase.uid && tapered.profile(at:1).width == 12)
checkVolume([tapered],3840)
let extended = tapered.addingStation(after:2)!
precondition(extended.profile(at:3).offset == -24)
checkVolume([tapered.removingStation(1)!],4800)
precondition(stationBase.removingStation(1) == nil && stationBase.removingStation(0) == nil)
resizedSection.offset = 14
precondition(!inserted.replacingProfile(at:1,with:resizedSection).valid)
let pathBase = Feature(shape:.circle,center:P(4,5),width:6,offset:8,sweepPath:SweepPath(points:[.zero,V(0,0,40),V(40,0,40)],radius:8))
precondition(pathBase.pathOrigin == V(4,5,8))
let morePoints = pathBase.addingStation(after:1)!
precondition(morePoints.sweepPath!.points[1] == V(0,0,20))
precondition(morePoints.removingStation(2)!.sweepPath!.points == pathBase.sweepPath!.points)
precondition(pathBase.addingStation(after:3)!.sweepPath!.points.last == V(80,0,40))
precondition(pathBase.addingStation(after:0) == nil)
var tooTight = pathBase
tooTight.sweepPath?.radius = 30
precondition(tooTight.valid && tooTight.addingStation(after:1) == nil)

let screenAxes = [P(2,0),P(0,2),P(0.1,0)]
let shiftedSection = stationBase.movingStation(1,by:P(10,-6),axes:screenAxes,snap:true)!
precondition(shiftedSection.profile(at:1).center == P(5,-3) && shiftedSection.center == .zero)
let shiftedPath = pathBase.movingStation(3,by:P(6,8),axes:[P(2,0),P.zero,P(0,2)],snap:true)!
precondition(shiftedPath.sweepPath!.points[2] == V(43,0,44))
let pairedHoles = Feature(shape:.circle,center:P(8,0),width:4,cut:true,count:2,spacing:12,endCondition:.through,mirror:MirrorPlane(plane:.right))
let pairedPart = [box,pairedHoles]
checkVolume(pairedPart,24000-4*4*areaFactor*10)
let pairedDrawing = Projection(.top,faces:pairedPart.rebuild(),features:pairedPart)
precondition(pairedDrawing.circles.count == 4)
let reflectedBore = Component(name:"Symmetry",features:pairedPart).cylinder(at:Datum(point:V(-22,0,5),normal:V(1,0,0)),feature:1)!
precondition(length(reflectedBore.point-V(-20,0,0)) < tolerance)
var mirrorBlock = Feature(center:P(14,0),width:8,height:8,depth:5,uid:UUID(),mirror:MirrorPlane(plane:.right,offset:1))
checkVolume([mirrorBlock],640)
let childOnMirror = mirrorBlock.supportingSketch(hit:V(-12,0,5),normal:V(0,0,1),shape:.circle)!
precondition(childOnMirror.support?.mirrored == true)
let sideOnMirror = mirrorBlock.supportingSketch(hit:V(-16,0,2.5),normal:V(-1,0,0),shape:.rectangle)!
precondition(sideOnMirror.support?.mirrored == true)
mirrorBlock.mirror?.offset = 3
let movedChildren = [mirrorBlock,childOnMirror,sideOnMirror].supported()!.steps
precondition(length(movedChildren[1].origin-V(-8,0,5)) < tolerance)
precondition(length(movedChildren[2].origin-V(-12,0,2.5)) < tolerance)
let savedSymmetry = try JSONEncoder().encode(movedChildren)
let restoredSymmetry = try JSONDecoder().decode([Feature].self,from:savedSymmetry)
precondition(restoredSymmetry.supported()?.steps[1].origin == movedChildren[1].origin)
mirrorBlock.mirror = nil
precondition([mirrorBlock,childOnMirror].supported() == nil)
let diagonalMirror = MirrorPlane(plane:.top,offset:40,faceNormal:normalize(V(1,1,1)))
var diagonal = tapered
diagonal.mirror = diagonalMirror
precondition(abs(diagonal.solid(0,mirrored:true).volume-3840)<1)
precondition(length(diagonalMirror.point(diagonalMirror.point(V(1,2,3)))-V(1,2,3)) < 0.001)
var same = box
same.mirror = MirrorPlane(plane:.right)
checkVolume([same],24000)

for opening in Shell.Opening.allCases {
    for depth:Float in [10,-10] {
        var vessel = Feature(width:20,height:12,depth:depth,endCondition:.symmetric,frame:reference,shell:Shell(thickness:2,opening:opening))
        let voidHeight:Double = 10-(opening.atStart ? 0 : 2)-(opening.atEnd ? 0 : 2)
        precondition(vessel.valid && manifold(vessel.solid(0)))
        checkVolume([vessel],2400-16*8*voidHeight)
        vessel.shape = .circle
        precondition(vessel.valid && manifold(vessel.solid(0)))
        let innerRadius = 10-2/cos(Double.pi/48)
        checkVolume([vessel],areaFactor*(1000-innerRadius*innerRadius*voidHeight))
        for profile in [Profile.hexagon,.slot] {
            vessel.shape = profile
            precondition(vessel.valid && manifold(vessel.solid(0)))
        }
    }
}
for loop in [lShape,Array(lShape.reversed())] {
    var vessel = Feature(sketch:Sketch(loop),shell:Shell(thickness:1))
    precondition(vessel.valid && manifold(vessel.solid(0)))
    checkVolume([vessel],640-28*9)
    vessel.shell?.thickness = 2.1
    precondition(!vessel.valid)
}
var thin = Feature(width:20,height:10,depth:2,shell:Shell(thickness:2))
precondition(!thin.valid)
thin.shell?.opening = .both
precondition(thin.valid && manifold(thin.solid(0)))
thin.treatment = EdgeTreatment(corners:[0:Finish(kind:.fillet,size:3)])
precondition(thin.valid && manifold(thin.solid(0)))
thin.shell?.thickness = 3.5
precondition(!thin.valid)
let tray = Feature(width:40,height:30,depth:14,shell:Shell(thickness:2))
let drain = Feature(shape:.circle,width:4,cut:true,endCondition:.through)
checkVolume([tray,drain],40*30*14-36*26*12-8*areaFactor)
let trayFile = try JSONEncoder().encode(tray)
let decodedTray = try JSONDecoder().decode(Feature.self,from:trayFile)
precondition(decodedTray.valid && decodedTray.shell?.thickness == 2)
var linkedTray = tray
linkedTray.uid = UUID()
let floorSketch = linkedTray.supportingSketch(hit:V(3,1,2),normal:V(0,0,1),shape:.circle)!
linkedTray.shell?.thickness = 3
precondition([linkedTray,floorSketch].supported()?.steps[1].origin == V(0,0,3))
linkedTray.shell?.opening = .both
precondition([linkedTray,floorSketch].supported() == nil)
linkedTray.depth = -14
linkedTray.shell?.opening = .start
let insideEnd = linkedTray.supportingSketch(hit:V(3,0,-11),normal:V(0,0,1),shape:.rectangle)!
linkedTray.depth = -16
precondition([linkedTray,insideEnd].supported()?.steps[1].origin == V(0,0,-13))

// Circular sketch edges persist as analytic dimensions. Only the render and
// Boolean outlines are tessellated, retaining control-point identity.
let leftArc = P(-10,0), rightArc = P(10,0)
var halfDisc = Sketch([leftArc,rightArc])
halfDisc.edges[0].arc = Sketch.Arc.through(P(0,-10),from:leftArc,to:rightArc)
precondition(halfDisc.valid && halfDisc.points.count == 2 && halfDisc.sampled?.count == 25)
precondition(halfDisc.nearestEdge(to:P(0,-10),closed:true,within:0.2) == 0)
precondition(halfDisc.nearestEdge(to:P(0,0),closed:true,within:0.2) == 1)
precondition(halfDisc.solved(pin:0,at:P(-12,0)) == nil)
let halfSolid = Feature(depth:6,sketch:halfDisc)
precondition(halfSolid.valid && manifold(halfSolid.solid(0)))
checkVolume([halfSolid],300*areaFactor)
let halfRoundTrip = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(halfSolid))
precondition(halfRoundTrip.sketch == halfDisc)
halfDisc.edges[1].arc = Sketch.Arc.through(P(0,10),from:rightArc,to:leftArc)
precondition(halfDisc.valid && halfDisc.cornerIndices == [0,24])
checkVolume([Feature(depth:6,sketch:halfDisc)],600*areaFactor)
checkVolume([box,Feature(plane:.top,cut:true,sketch:halfDisc,endCondition:.through)],24000-1000*areaFactor)
var clockwiseArc = Sketch([leftArc,rightArc])
clockwiseArc.edges[0].arc = Sketch.Arc.through(P(0,10),from:leftArc,to:rightArc)
precondition(clockwiseArc.signedArea < 0)
checkVolume([Feature(depth:-6,sketch:clockwiseArc)],300*areaFactor)
let longArc = Sketch.Arc.through(P(0,20),from:leftArc,to:rightArc)!
let longPath = longArc.samples(from:leftArc,to:rightArc)!
precondition(longArc.major && longArc.clockwise && abs(longArc.radius-12.5)<0.001)
precondition(length(longPath[longPath.count/2]-P(0,20)) < tolerance)
precondition(Sketch.Arc.through(P(0,0),from:leftArc,to:rightArc) == nil)
var arch = Sketch([P(-10,-10),P(10,-10),rightArc,leftArc])
arch.edges[2].arc = .init(radius:10,clockwise:false)
arch.edges[2].axis = .horizontal
arch.edges[2].distance = 20
let archBase = Feature(depth:8,sketch:arch,uid:UUID())
precondition(archBase.valid && manifold(archBase.solid(0)))
checkVolume([archBase],1600+400*areaFactor)
let archChild = archBase.supportingSketch(hit:V(-10,-5,4),normal:V(-1,0,0),shape:.rectangle)!
var alteredArch = archBase
alteredArch.sketch?.edges[2].arc?.radius = 22
precondition(alteredArch.outline.count != archBase.outline.count)
precondition([alteredArch,archChild].supported()!.steps[1].origin == V(-10,-5,4))
let roundedArch = Feature(sketch:arch,treatment:EdgeTreatment(corners:[0:Finish(kind:.fillet,size:2)]))
precondition(roundedArch.valid && manifold(roundedArch.solid(0)))
let arcLoft = Feature(sketch:arch,loft:[LoftSection(Feature(shape:.circle,width:12,offset:14))])
precondition(arcLoft.valid && manifold(arcLoft.solid(0)))
let arcSweep = Feature(sketch:arch,sweepPath:SweepPath(points:[.zero,V(0,0,20)]))
precondition(arcSweep.valid && manifold(arcSweep.solid(0)))
var invalidArc = arch
invalidArc.edges[2].arc?.radius = 8
precondition(!invalidArc.valid)
let largerArch = arch.driving(2,to:21.5,radius:true)!
precondition(largerArch.edges[2].distance == 20 && largerArch.edges[2].axis == .horizontal)
precondition(largerArch.driving(2,to:44,radius:false) == nil)
let longerChord = largerArch.driving(2,to:24,radius:false)!
precondition(longerChord.edges[2].arc?.radius == 21.5)
precondition(arch.driving(0,to:10,radius:true) == nil)
for vertices in [[P(0,0),P(20,0),P(20,15),P(0,15)], [P(0,0),P(0,15),P(20,15),P(20,0)], lShape,Array(lShape.reversed())] {
    let source = Sketch(vertices)
    for i in vertices.indices {
        let rounded = source.replacingCorner(i,kind:.fillet,size:1)!
        precondition(rounded.tangentAtBothEnds(i) && rounded.points.count == vertices.count+1)
        precondition(length(rounded.tangentCorner(i)!-vertices[i]) < 0.001)
        let adjusted = rounded.driving(i,to:2,radius:true)!
        precondition(adjusted.tangentAtBothEnds(i) && adjusted.points.count == rounded.points.count)
        precondition(rounded.driving(i,to:80,radius:true) == nil)
        precondition(manifold(Feature(sketch:adjusted).solid(0)))
        let bevel = source.replacingCorner(i,kind:.chamfer,size:1)!
        precondition(bevel.edges[i].arc == nil && abs(length(bevel.points[i+1]-bevel.points[i])-sqrt(2))<0.001)
    }
}
var lockedCorner = Sketch(lShape)
lockedCorner.edges[0].distance = 10
precondition(lockedCorner.replacingCorner(0,kind:.fillet,size:1) == nil)

let toolID = UUID()
let mainCube = Feature(width:20,height:20,depth:10,uid:UUID())
let sideCube = Feature(center:P(10,0),width:20,height:20,depth:10,uid:toolID,body:toolID)
let solids = [mainCube,sideCube]
let separate = solids.rebuildBodies()
precondition(separate.ids == [.primarySolid,toolID] && separate.faces.volume == 8000)
precondition(Set(separate.faces.map(\.bodySlot)) == [0,1])
let scopedCut = Feature(shape:.circle,center:P(4,0),width:4,cut:true,endCondition:.through,body:toolID)
let notched = (solids+[scopedCut]).rebuildBodies()
precondition(notched.solids[.primarySolid]?.volume == 4000)
precondition(abs(Double(notched.solids[toolID]!.volume)-(4000-40*areaFactor)) < 0.01)
precondition([scopedCut,sideCube].supported() == nil)
for kind in BodyBoolean.Operation.allCases {
    var merge = Feature(boolean:BodyBoolean(operation:kind,tool:toolID))
    let merged = (solids+[merge]).rebuildBodies()
    let expected:Float = kind == .union ? 6000 : 2000
    precondition(merged.ids == [.primarySolid] && merged.errors.isEmpty && abs(merged.faces.volume-expected) < 0.01)
    precondition((solids+[merge,scopedCut]).supported() == nil)
    merge.boolean?.keepTool = true
    let retained = (solids+[merge]).rebuildBodies()
    precondition(retained.ids.count == 2 && retained.solids[toolID]?.volume == 4000)
    precondition(abs((retained.solids[.primarySolid]?.volume ?? 0)-expected) < 0.01)
    let loaded = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(solids+[merge]))
    precondition(loaded.rebuildBodies().faces.volume == retained.faces.volume)
    merge.suppressed = true
    checkVolume(solids+[merge],8000)
}
let reverseCut = Feature(body:toolID,boolean:BodyBoolean(operation:.subtract,tool:.primarySolid))
let reversedBodies = (solids+[reverseCut]).rebuildBodies()
precondition(reversedBodies.ids == [toolID] && reversedBodies.faces.bounds.low.x == 10)
var farCube = sideCube
farCube.center.x = 80
let emptyIntersection = [mainCube,farCube,Feature(boolean:BodyBoolean(operation:.intersect,tool:toolID))].rebuildBodies()
precondition(emptyIntersection.errors[2] != nil && emptyIntersection.ids.count == 2)
var suppressedTool = sideCube
suppressedTool.suppressed = true
let missingTool = [mainCube,suppressedTool,scopedCut,reverseCut]
precondition(missingTool.supported()?.inactive == [1,2,3])
checkVolume(missingTool,4000)

for sign:Float in [-1,1] {
    let entry:Float = sign < 0 ? 10 : 0
    for kind in HoleSpec.Kind.allCases {
        let spec = HoleSpec(kind:kind,diameter:10,recess:3)
        var drill = Feature(shape:.circle,width:6,offset:entry,depth:sign*8,cut:true,hole:spec)
        precondition(drill.valid && manifold(drill.solid(1)))
        let extra:Double
        switch kind {
        case .simple: extra = 0
        case .counterbore: extra = (25-9)*3
        case .countersink: extra = (25+15+9)*2/3.0-2*9
        }
        checkVolume([box,drill],24000-areaFactor*(9*8+extra))
        drill.endCondition = .through
        checkVolume([box,drill],24000-areaFactor*(9*10+extra))
        if sign < 0 {
            let view = Projection(.top,faces:[box,drill].rebuild(),features:[box,drill])
            precondition(view.circles.count == (kind == .simple ? 1 : 2))
        }
    }
    let draftBlock = Feature(width:20,height:20,depth:sign*10,uid:UUID(),draft:atan(0.2)*180/Float.pi)
    precondition(draftBlock.valid && manifold(draftBlock.solid(0)))
    checkVolume([draftBlock],(400+320+256)*10/3.0)
    let normal = normalize(V(1,0,0.2*sign))
    let draftChild = draftBlock.supportingSketch(hit:V(9,0,5*sign),normal:normal,shape:.circle)
    precondition(draftChild != nil && length(draftChild!.axis-normal)<0.001)
    let flared = Feature(width:20,height:20,depth:sign*10,draft:-atan(0.2)*180/Float.pi)
    checkVolume([flared],(400+480+576)*10/3.0)
}
precondition(!Feature(width:10,height:10,depth:12,draft:45).valid)
precondition(!Feature(shape:.circle,width:8,depth:-1,cut:true,hole:HoleSpec(kind:.countersink,diameter:14,recess:3)).valid)
let draftSketch = Feature(depth:4,sketch:Sketch(lShape),draft:5)
precondition(draftSketch.valid && manifold(draftSketch.solid(0)))
let draftedCut = Feature(width:10,height:10,offset:10,depth:-5,cut:true,draft:atan(0.2)*180/Float.pi)
checkVolume([box,draftedCut],24000-(100+80+64)*5/3.0)

func checkSection(_ features:[Feature],_ axis:Plane,_ offset:Float,_ area:Double) {
    let faces = features.rebuild()
    for flipped in [true,false] {
        let plane = SectionPlane(axis:axis,offset:offset,flipped:flipped)
        let mesh = SectionMesh(faces:faces,plane:plane)
        precondition(mesh.complete && abs(mesh.area-area)<0.02,"section \(axis) \(offset) got \(mesh.area) expected \(area)")
        precondition(!mesh.triangles.isEmpty && mesh.triangles.count%3 == 0 && !Projection.dxf(mesh.edges).isEmpty)
        precondition(mesh.triangles.allSatisfy { abs(dot($0,plane.normal)-offset)<0.0001 })
    }
}
checkSection([box],.top,5,2400)
checkSection([box,hole],.top,5,2400-25*areaFactor)
checkSection([box,hole],.front,0,500)
checkSection([box,hole],.right,0,300)
checkSection([tray],.top,6,1200-36*26)
checkSection(solids,.top,5,800)
checkSection([box,draftedCut],.top,7.5,2400-81)
for kind in [HoleSpec.Kind.counterbore,.countersink] {
    let drill = Feature(shape:.circle,width:6,offset:10,depth:-12,cut:true,hole:HoleSpec(kind:kind,diameter:10,recess:3))
    checkSection([box,drill],.top,9,2400-(kind == .counterbore ? 25 : 16)*areaFactor)
    checkSection([box,drill],.top,5,2400-9*areaFactor)
}
checkSection([box,Feature(shape:.circle,center:P(18,0),width:6,offset:10,depth:-12,cut:true,endCondition:.through,hole:HoleSpec(kind:.counterbore,diameter:12,recess:3))],.front,0,522)

let plateMeasure = SolidMeasure(box.solid(0))!
precondition(abs(plateMeasure.area-6800)<1e-6 && length(plateMeasure.centroid-D3(0,0,5))<1e-6)
let steel = SolidMaterial(name:"Steel",density:7.85)
let measuredPlate = MassReport([.init(name:"Plate",shape:plateMeasure,material:steel)])!
precondition(abs(measuredPlate.mass!-188.4)<1e-6)
let expectedMoments = D3(1700,3700,5200)*(188.4/12)
precondition(length(measuredPlate.inertia!-expectedMoments)<1e-6)
let boreMeasure = SolidMeasure([box,hole].rebuild())!
precondition(length(boreMeasure.centroid-D3(0,0,5))<0.001 && abs(boreMeasure.volume-(24000-250*areaFactor))<0.05)
let matA = SolidMaterial(name:"A",density:1)
let matB = SolidMaterial(name:"B",density:3)
var assigned = solids
assigned.assign(matA,to:.primarySolid)
assigned.assign(matB,to:toolID)
let restoredMaterials = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(assigned))
precondition(restoredMaterials.material(for:toolID)==matB && restoredMaterials.material(for:.primarySolid)==matA)
let rowA = MassReport.Row(name:"A",shape:SolidMeasure(mainCube.solid(0))!,material:matA)
let rowB = MassReport.Row(name:"B",shape:SolidMeasure(sideCube.solid(1))!,material:matB)
let weightedReport = MassReport([rowA,rowB])!
precondition(abs(weightedReport.mass!-16)<1e-8 && length(weightedReport.center-D3(7.5,0,5))<1e-8)
precondition(abs(weightedReport.inertia!.z-(16*800/12.0+300))<1e-6)
precondition(weightedReport.csv.contains("Total") && weightedReport.csv.contains("Izz_g_mm2"))
let partialReport = MassReport([rowA,.init(name:"B",shape:rowB.shape,material:nil)])!
precondition(partialReport.mass == nil && partialReport.inertia == nil && abs(partialReport.center.x-5)<1e-8)
let ruler = RulerSegment(a:V(-5,0,0),b:V(5,0,0))
let skewLine = RulerSegment(a:V(0,-10,4),b:V(0,10,4))
precondition(abs(ruler.gap(to:skewLine).distance-4)<0.0001)
precondition(abs(RulerSegment.angle(ruler.direction,skewLine.direction)-90)<0.0001)
precondition(abs(ruler.gap(to:RulerSegment(a:V(8,4,0),b:V(12,4,0))).distance-5)<0.0001)
precondition(abs(ruler.gap(to:RulerSegment(a:V(-1,1,0),b:V(1,-1,0))).distance)<0.0001)
let splitEdges = [box,hole].rebuild().boundaries(merge:true)
precondition(splitEdges.contains { abs(length($0.0-$0.1)-60)<0.001 })

var linkedLoop = Sketch([P(0,0),P(24,0),P(26,17),P(3,18)])
linkedLoop.edges[0].fixed = .zero
linkedLoop.edges[0].axis = .horizontal
let squareCorner = linkedLoop.linked(1,to:0,kind:.perpendicular)!
precondition(abs(squareCorner.vector(1).x)<0.002 && squareCorner.points[1] == P(24,0))
let alignedTop = squareCorner.linked(2,to:0,kind:.parallel)!
let equalTop = alignedTop.linked(2,to:0,kind:.equal)!
precondition(equalTop.valid && abs(length(equalTop.vector(2))-24)<0.002)
precondition(equalTop.solved(pin:0,at:P(3,1)) == nil)
precondition(equalTop.driving(2,to:35,radius:false) == nil)
let linkedDrive = equalTop.driving(0,to:28,radius:false)!
precondition(abs(length(linkedDrive.vector(2))-28)<0.002 && linkedDrive.points[0] == .zero)
let decodedLoop = try JSONDecoder().decode(Sketch.self,from:JSONEncoder().encode(linkedDrive))
precondition(decodedLoop == linkedDrive && decodedLoop.valid)
var fixedLoop = equalTop
fixedLoop.edges[1].fixed = fixedLoop.points[1]
precondition(fixedLoop.driving(0,to:33,radius:false) == nil)
let slant = linkedLoop.angled(1,degrees:65)!
precondition(abs(atan2(slant.vector(1).y,slant.vector(1).x)*180/Float.pi-65)<0.001)
precondition(slant.angled(0,degrees:400) == nil)
var remapped = Sketch([P(0,0),P(30,0),P(30,30),P(0,30)])
remapped.edges[0].alignment = .init(index:2,perpendicular:false)
let remappedFillet = remapped.replacingCorner(1,kind:.fillet,size:2)!
precondition(remappedFillet.edges[0].alignment?.index == 3 && remappedFillet.valid)
remapped.remove(2)
precondition(remapped.edges[0].alignment == nil && remapped.valid)
remapped.edges[0].equalTo = 200
precondition(!remapped.valid && remapped.solved(pin:0,at:.zero) == nil)
let penStart = Sketch().stroke(from:.zero,to:P(30,0.8),scale:5,infer:true)!
let penSide = penStart.sketch.stroke(from:P(30,1),to:P(30.3,20),scale:5,infer:true)!
let penTop = penSide.sketch.stroke(from:P(30,20),to:P(0,20),scale:5,infer:true)!
let penLoop = penTop.sketch.stroke(from:P(0,20),to:P(1,1),scale:5,infer:true)!
precondition(penLoop.closed && penLoop.sketch.valid && penLoop.sketch.edges.map(\.axis) == [.horizontal,.vertical,.horizontal,.vertical])
precondition(Sketch().stroke(from:.zero,to:P(30,0.8),scale:5,infer:false)?.sketch.points.last == P(30,0.8))

let outlineBox = Sketch([P(0,0),P(40,0),P(40,20),P(0,20)])
let scaledBox = outlineBox.scaled(by:2)!
precondition(scaledBox.points[0] == P(-20,-10) && abs(scaledBox.signedArea-3200)<0.001)
var measuredBox = outlineBox
measuredBox.edges[0].distance = 40
precondition(measuredBox.scaled(by:1.5)?.edges[0].distance == 60)
var pinnedBox = outlineBox
pinnedBox.edges[0].fixed = pinnedBox.points[0]
precondition(pinnedBox.scaled(by:2) == nil && outlineBox.scaled(by:0) == nil)
let enlargedBox = outlineBox.offsetLoop(2)!
precondition(abs(enlargedBox.signedArea-1056)<0.001 && enlargedBox.points[0] == P(-2,-2))
precondition(outlineBox.offsetLoop(-11) == nil && outlineBox.offsetLoop(-10) == nil)
let reflectedBox = outlineBox.reflected(acrossX:false)!
precondition(abs(reflectedBox.offsetLoop(-2)!.signedArea+576)<0.001)
let roundBox = outlineBox.replacingCorner(0,kind:.fillet,size:3)!
precondition(roundBox.scaled(by:2)?.edges[0].arc?.radius == 6)
let largerRound = roundBox.offsetLoop(2)!
precondition(largerRound.edges[0].arc?.radius == 5 && largerRound.tangentAtBothEnds(0))
precondition(roundBox.offsetLoop(-3) == nil)
let reflectedRound = roundBox.reflected(acrossX:true)!
precondition(reflectedRound.tangentAtBothEnds(0) && reflectedRound.reflected(acrossX:true) == roundBox)
precondition(linkedLoop.offsetLoop(1) == nil && fixedLoop.reflected(acrossX:false) == nil)
precondition(slant.reflected(acrossX:true)?.edges[1].angle == -65)
let offsetArch = Sketch([P(-10,-10),P(10,-10),P(10,0),P(-10,0)])
var curvedArch = offsetArch
curvedArch.edges[2].arc = .init(radius:15,clockwise:false)
let archOffset = curvedArch.offsetLoop(1)!
precondition(archOffset.valid && archOffset.edges[2].arc?.radius == 16)

let arrayID = UUID()
var matrixFeature = Feature(width:4,height:6,depth:5,count:3,spacing:12,uid:arrayID,
                            patternLayout:PatternLayout(rows:2,rowPitch:14,direction:90))
precondition(matrixFeature.valid && matrixFeature.activeCopies == [0,1,2,12,13,14])
precondition(length(matrixFeature.instancePoint(.zero,copy:14)-V(-14,24,0))<0.0001)
checkVolume([matrixFeature],720,accuracy:0.01)
let matrixChild = matrixFeature.supportingSketch(hit:V(-14,12,5),normal:V(0,0,1),shape:.circle)!
precondition(matrixChild.support?.instance == 13)
matrixFeature.count = 4
precondition(length(matrixFeature.supportFrame(matrixChild.support!)!.translation-V(-14,12,5))<0.001)
precondition(matrixFeature.togglingCopy(0) == nil)
let matrixSkip = matrixFeature.togglingCopy(13)!
precondition(matrixSkip.activeCopies.count == 7 && matrixSkip.supportFrame(matrixChild.support!) == nil)
precondition([matrixSkip,matrixChild].supported() == nil)
checkVolume([matrixSkip],840,accuracy:0.01)
var matrixMirror = matrixSkip
matrixMirror.mirror = MirrorPlane(plane:.right,offset:10)
checkVolume([matrixMirror],1680,accuracy:0.01)
let matrixData = try JSONEncoder().encode(matrixSkip)
let restoredArray = try JSONDecoder().decode(Feature.self,from:matrixData)
precondition(restoredArray.patternLayout == matrixSkip.patternLayout)
var excessiveArray = matrixFeature
excessiveArray.editPattern { $0.rows = 12 }
precondition(!excessiveArray.valid)
let boreGrid = Feature(shape:.circle,center:P(-16,-8),width:4,offset:-1,depth:12,cut:true,count:3,spacing:16,
                       patternLayout:PatternLayout(rows:2,rowPitch:16,skipped:[1]))
let gridFaces = [box,boreGrid].rebuild()
checkVolume([box,boreGrid],24000-5*40*areaFactor,accuracy:0.05)
precondition(Projection(.top,faces:gridFaces,features:[box,boreGrid]).circles.count==5)
let gridPart = Component(name:"Grid",features:[box,boreGrid])
precondition(gridPart.cylinder(at:Datum(point:V(2,8,5),normal:V(-1,0,0)),feature:1) != nil)
precondition(gridPart.cylinder(at:Datum(point:V(2,-8,5),normal:V(-1,0,0)),feature:1) == nil)
var wheelPattern = Feature(center:P(20,5),width:2,height:6,depth:4,count:4,patternArc:360,patternLayout:PatternLayout(pivot:P(10,5)))
precondition(length(wheelPattern.instancePoint(V(21,5,0),copy:1)-V(10,16,0))<0.0001)
wheelPattern.editPattern { $0.keepOrientation = true }
precondition(length(wheelPattern.instancePoint(V(21,5,0),copy:1)-V(11,15,0))<0.0001)
wheelPattern.patternArc = -180
precondition(length(wheelPattern.instancePoint(V(20,5,0),copy:3)-V(0,5,0))<0.0001)
checkVolume([wheelPattern],192,accuracy:0.01)
var spanGrid = matrixFeature
spanGrid.editPattern { $0.fixedSpan = true }
let densified = spanGrid.resizingPattern(columns:7,rows:3)!
precondition(length(densified.patternAnchor(30)-spanGrid.patternAnchor(15))<0.0001)
precondition(densified.spacing == 6 && densified.layoutOptions.rowPitch == 7)
precondition(densified.resizingPattern(columns:12,rows:4) == nil)
var staggered = densified
staggered.editPattern { $0.stagger = true }
precondition(length(staggered.patternAnchor(12)-densified.patternAnchor(12)-V(0,3,0))<0.0001)
precondition(staggered.patternAnchor(24) == densified.patternAnchor(24))
let centerDrag = wheelPattern.movingStation(0,by:P(6,-12),axes:[P(2,0),P(0,-3),.zero],snap:true,pivot:true)!
precondition(centerDrag.layoutOptions.pivot == P(13,9) && centerDrag.center == wheelPattern.center)

func checkPatternBatch(_ tool:Feature,base:[Face]) {
    let step = tool.resolved(against:base)
    var sequential = base,batched = base
    step.instances { i,m in sequential = combine(sequential,step.solid(6,copy:i,mirrored:m),cut:step.cut) }
    step.combineInstances(6,into:&batched)
    precondition(abs(sequential.volume-batched.volume)<0.02)
    let a = SolidMeasure(sequential)!,b = SolidMeasure(batched)!
    precondition(abs(a.area-b.area)<0.05 && length(a.centroid-b.centroid)<0.001)
    precondition(Set(sequential.map(\.id)) == Set(batched.map(\.id)))
}
checkPatternBatch(boreGrid,base:box.solid(0))
checkPatternBatch(matrixMirror,base:[])
checkPatternBatch(Feature(width:8,height:6,offset:5,depth:8,count:4,spacing:10),base:box.solid(0))
checkPatternBatch(Feature(width:8,height:6,offset:5,depth:8,count:4,spacing:8),base:box.solid(0))
checkPatternBatch(Feature(width:8,height:6,offset:5,depth:8,count:4,spacing:4),base:box.solid(0))
checkPatternBatch(Feature(shape:.circle,center:P(-18,-11),width:4,offset:8,depth:-6,cut:true,count:4,spacing:12,endCondition:.through,patternLayout:PatternLayout(rows:2,rowPitch:22,skipped:[13])),base:faces)

let cachedGrid = BodyPreview(part:[box],editing:nil)
precondition(cachedGrid.render(nil).faces.volume == 24000)
precondition(cachedGrid.render(boreGrid).faces.volume == gridFaces.volume)
precondition(cachedGrid.render(hole).faces.volume == [box,hole].rebuild().volume)
precondition(cachedGrid.render(nil).faces.volume == 24000)
let cachedLinked = BodyPreview(part:[mainCube,matrixFeature,matrixChild],editing:1)
precondition(!cachedLinked.render(matrixSkip).errors.isEmpty)
precondition(cachedLinked.render(matrixFeature).faces.volume == [mainCube,matrixFeature,matrixChild].rebuild().volume)
let cachedBodies = BodyPreview(part:solids,editing:nil)
let previewUnion = Feature(body:.primarySolid,boolean:BodyBoolean(operation:.union,tool:toolID))
precondition(cachedBodies.render(previewUnion).ids == [.primarySolid])
precondition(cachedBodies.render(nil).ids == [.primarySolid,toolID])

func dxfFixture(_ records:String) -> Data {
    Data(("0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n1\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"+records.replacingOccurrences(of:" ",with:"\n")+"\n0\nENDSEC\n0\nEOF\n").utf8)
}
let nestedFixture = dxfFixture("0 LWPOLYLINE 8 Sheet 90 4 70 1 10 0 20 0 10 4 20 0 10 4 20 2 10 0 20 2 0 CIRCLE 8 Bores 10 2 20 1 40 0.5 0 CIRCLE 8 Bores 10 2 20 1 40 0.2 0 LINE 10 0 20 10 11 1 21 10 0 TEXT 1 Test")
let dxfSource = try DXFDrawing(data:nestedFixture)
precondition(dxfSource.units == .inch)
let dxfLoops = try dxfSource.contours(unit:.inch,centered:false)
precondition(dxfLoops.profiles.count==3 && dxfLoops.ignored==2)
precondition(dxfLoops.profiles[1].layer == "Bores" && dxfLoops.profiles[1].feature.width==25.4)
let dxfSteps = try dxfLoops.newBody([0,1,2],on:Feature(plane:.right),depth:5)
precondition(dxfSteps.map(\.cut)==[false,true,false] && dxfSteps[0].createsBody && dxfSteps.allSatisfy { $0.plane == .right })
checkVolume(dxfSteps,5*(8-areaFactor*(0.25-0.04))*25.4*25.4,accuracy:0.2)
precondition(([box]+dxfSteps).rebuildBodies().ids.count==2)
let dxfArc = try DXFDrawing(data:dxfFixture("0 LINE 10 0 20 0 11 10 21 0 0 LINE 10 10 20 10 11 10 21 0 0 LINE 10 0 20 0 11 0 21 10 0 ARC 10 5 20 10 40 5 50 0 51 180")).contours(unit:.mm,centered:false)
precondition(dxfArc.profiles.count == 1 && dxfArc.profiles[0].feature.sketch!.edges.compactMap(\.arc).first?.radius == 5)
let curvedDXF = try DXFDrawing(data:dxfFixture("0 LWPOLYLINE 90 2 70 1 10 0 20 0 42 -2 10 10 20 0")).contours(unit:.mm,centered:false)
precondition(curvedDXF.profiles.count==1 && curvedDXF.profiles[0].feature.sketch!.edges[0].arc?.major==true)
for src in [Feature(center:P(3,2),angle:30,sketch:curvedArch),Feature(shape:.slot,width:35,height:10),Feature(shape:.circle,width:16),Feature(sketch:roundBox),curvedDXF.profiles[0].feature] {
    let drawing = try DXFDrawing(data:src.profileDXF())
    let back = try drawing.contours(unit:.mm,centered:false)
    precondition(drawing.units == .mm && back.profiles.count == 1)
    precondition(abs(src.solid(0).volume-back.profiles[0].feature.solid(0).volume)<0.1)
}
let sectionFile = Projection.dxf(SectionMesh(faces:[box,hole].rebuild(),plane:SectionPlane(axis:.top,offset:5)).edges)
let sectionLoops = try DXFDrawing(data:sectionFile).contours(unit:.mm,centered:false)
precondition(sectionLoops.profiles.count==2)
let closedSection = try sectionLoops.newBody([0,1],on:Feature(),depth:10)
checkVolume(closedSection,24000-250*areaFactor,accuracy:0.1)
let crossedLoops = try DXFDrawing(data:dxfFixture("0 CIRCLE 10 0 20 0 40 5 0 CIRCLE 10 7 20 0 40 5")).contours(unit:.mm,centered:true)
precondition((try? crossedLoops.newBody([0,1],on:Feature(),depth:3)) == nil)
precondition((try? DXFDrawing(data:dxfFixture("0 LINE 10 nan 20 0 11 1 21 1"))) == nil)
let dxfSample = try DXFDrawing(data:dxfFixture("0 LWPOLYLINE 8 PLATE 90 4 70 1 10 -36 20 -18 10 36 20 -18 42 1 10 36 20 18 10 -36 20 18 42 1 0 CIRCLE 8 HOLES 10 -36 20 0 40 7 0 CIRCLE 8 HOLES 10 36 20 0 40 7 0 CIRCLE 8 HOLES 10 0 20 0 40 11 0 LINE 10 50 20 20 11 54 21 20 0 TEXT 1 ignored"))
let importedPlate = try dxfSample.contours(unit:.mm,centered:false)
precondition(importedPlate.profiles.count==4 && importedPlate.ignored==2)
let importedPlateSteps = try importedPlate.newBody([0,1,2,3],on:Feature(),depth:6)
checkVolume(importedPlateSteps,6*(2592+areaFactor*105),accuracy:0.1)
let importedPlateData = try JSONEncoder().encode(importedPlateSteps)
let reopenedPlate = try JSONDecoder().decode([Feature].self,from:importedPlateData)
precondition(reopenedPlate.allSatisfy(\.valid) && reopenedPlate.rebuildBodies().ids.count==1)
let farDrawing = try DXFDrawing(data:dxfFixture("0 CIRCLE 10 1000000 20 -2000000 40 0.5"))
let movedDrawing = try farDrawing.contours(unit:.inch,centered:true)
let unmovedDrawing = try farDrawing.contours(unit:.inch,centered:false)
precondition(movedDrawing.profiles.first?.feature.center == .zero && unmovedDrawing.profiles.isEmpty)
let tiltedDrawing = try? DXFDrawing(data:dxfFixture("0 CIRCLE 10 0 20 0 40 2 210 1 220 0 230 0"))
precondition(tiltedDrawing == nil)
let broken = Data(nestedFixture.dropLast(6))
precondition((try? DXFDrawing(data:broken)) == nil)
let dxfChain = try DXFDrawing(data:dxfFixture("0 LINE 10 0 20 0 11 0 21 2 0 LINE 10 0 20 2 11 2 21 2 0 LINE 10 2 20 2 11 0 21 0 0 LINE 10 0 20 2 11 3 21 3")).contours(unit:.mm,centered:false)
precondition(dxfChain.profiles.isEmpty && dxfChain.ignored == 1)
print("All checks passed")
