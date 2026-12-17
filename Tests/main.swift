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
// Slot mate: a pin in a 20 mm-travel slot along x lands at the nearer end,
// keeps its height, and can then slide within the slot.
var slotAssy = Assembly(parts:[Component(name:"Plate",features:[Feature(width:60,height:30,depth:5)],fixed:true),
                               Component(name:"Pin",features:[Feature(shape:.circle,width:6,depth:20)])])
slotAssy.parts[1].placement.translation = V(25,7,3)
let slotMate = Mate(kind:.slot,moving:Datum(point:.zero,normal:V(0,0,1)),target:Datum(point:.zero,normal:V(0,0,1)),gap:10,along:V(1,0,0))
precondition(slotMate.valid && slotAssy.constrain(1,to:0,by:slotMate))
precondition(length(slotAssy.poses()![1].translation-V(10,0,3)) < 1e-3, "slot \(slotAssy.poses()![1].translation)")
precondition(slotAssy.move(1,by:V(-5,0,0),degrees:.zero) && length(slotAssy.poses()![1].translation-V(5,0,3)) < 1e-3)
// Cam mate: a 40×20 plate cam about z; the follower above it rises by
// the plate's y-extent change: +10 at 90°, +11.21 at 45°, back at 180°.
var camAssy = Assembly(parts:[Component(name:"Cam",features:[Feature(width:40,height:20,depth:5)]),
                             Component(name:"Follower",features:[Feature(width:6,height:6,depth:5)])])
camAssy.parts[1].placement.translation = V(0,13,0)
let camZ = Datum(point:.zero,normal:V(0,0,1))
precondition(camAssy.cam(1,to:0,axis:camZ,direction:V(0,1,0)))
precondition(!camAssy.cam(0,to:1,axis:camZ,direction:V(0,1,0)))      // no cam loops
precondition(length(camAssy.poses()![1].translation-V(0,13,0)) < 1e-4)
precondition(camAssy.move(0,by:.zero,degrees:V(0,0,45)))
precondition(abs(camAssy.poses()![1].translation.y-(13+30*sqrt(0.5)-10)) < 0.05, "cam 45 \(camAssy.poses()![1].translation)")
precondition(camAssy.move(0,by:.zero,degrees:V(0,0,45)))
precondition(abs(camAssy.poses()![1].translation.y-23) < 0.05, "cam 90 \(camAssy.poses()![1].translation)")
let camFrames = camAssy.motionFrames(0,axis:.top,degrees:90,steps:6)!
precondition(abs(camFrames.last![1].translation.y-13) < 0.05)
let camData = try! JSONEncoder().encode(camAssy)
precondition(try! JSONDecoder().decode(Assembly.self,from:camData).parts[1].cam?.valid == true)
// Roller cam: an eccentric Ø20 disc (centre 5 mm off the axis) and a
// Ø10 roller; turning the cam 90° moves the roller from √(15²−5²) to 20.
var rollAssy = Assembly(parts:[Component(name:"Cam",features:[Feature(shape:.circle,center:P(5,0),width:20,depth:5)]),
                              Component(name:"Roller",features:[Feature(shape:.circle,width:10,depth:5)])])
rollAssy.parts[1].placement.translation = V(0,sqrt(200),0)
precondition(rollAssy.cam(1,to:0,axis:camZ,direction:V(0,1,0),roller:5))
precondition(abs(rollAssy.parts[1].cam!.base-sqrt(200)) < 0.1, "roller base \(rollAssy.parts[1].cam!.base)")
precondition(rollAssy.move(0,by:.zero,degrees:V(0,0,90)))
precondition(abs(rollAssy.poses()![1].translation.y-20) < 0.1, "roller 90 \(rollAssy.poses()![1].translation)")
precondition(!rollAssy.cam(1,to:0,axis:camZ,direction:V(0,1,0),roller:-1))
// Gear mate: turning the driver 10° about z turns the driven gear −20°
// (ratio 2) about its own axis, which stays put.
var gearAssy = Assembly(parts:[Component(name:"Pinion",features:[Feature(shape:.circle,width:20,depth:5)]),
                              Component(name:"Wheel",features:[Feature(shape:.circle,width:40,depth:5)])])
gearAssy.parts[1].placement.translation = V(30,0,0)
let gearZ = Datum(point:.zero,normal:V(0,0,1))
precondition(gearAssy.gear(1,to:0,axis:gearZ,driverAxis:gearZ,ratio:2))
precondition(!gearAssy.gear(0,to:1,axis:gearZ,driverAxis:gearZ,ratio:2))   // no gear loops
precondition(gearAssy.move(0,by:.zero,degrees:V(0,0,10)))
let gearPose = gearAssy.poses()![1]
let gearAngle = 2*atan2(gearPose.rotation.imag.z,gearPose.rotation.real)*180/Float.pi
precondition(abs(gearAngle+20) < 0.01 && length(gearPose.translation-V(30,0,0)) < 1e-4, "gear \(gearAngle)")
let gearFrames = gearAssy.motionFrames(0,axis:.top,degrees:90,steps:9)!
let gearLast = gearFrames.last![1], gearLastAngle = 2*atan2(gearLast.rotation.imag.z,gearLast.rotation.real)*180/Float.pi
precondition(gearFrames.count == 10 && Swift.min(abs(gearLastAngle+200),abs(gearLastAngle-160)) < 0.05, "motion \(gearLastAngle)")
let gearRound = try JSONDecoder().decode(Assembly.self,from:JSONEncoder().encode(gearAssy))
precondition(gearRound.parts[1].gear?.ratio == 2)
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
// Auto hole-position dimensions: the mounting plate's holes sit at a few
// distinct X and Y positions; each gets one baseline dimension.
let autoDims = Drawing.holePositionDimensions(views[0])
let autoXs = Set(views[0].circles.map { ($0.center.x*100).rounded() }).filter { abs($0/100-views[0].low.x) > 0.01 }
let autoYs = Set(views[0].circles.map { ($0.center.y*100).rounded() }).filter { abs($0/100-views[0].low.y) > 0.01 }
precondition(autoDims.count == autoXs.count+autoYs.count && autoDims.allSatisfy { $0.a == views[0].low }, "auto dims \(autoDims.count)")
// Side holes: a hole drilled from the front shows as a circle in the front
// view and gets its two position dimensions there too.
var sideBlock = Feature(width:60,height:20,depth:30)
var sideHole = Feature(shape:.circle,plane:.front,center:P(10,15),width:6,depth:-40); sideHole.cut = true; sideHole.offset = 20
let sideFront = Projection(.front,faces:[sideBlock,sideHole].rebuild(),features:[sideBlock,sideHole])
precondition(sideFront.circles.count >= 1 && Drawing.holePositionDimensions(sideFront).count == 2, "front holes \(sideFront.circles.count) \(Drawing.holePositionDimensions(sideFront).count)")
_ = sideBlock
// Slots: a 16×5 slot cut linked to its sketch shows in the top view; its
// centre joins the position dimensions, plus length 16 and width 5.
var slotSk = Feature(shape:.slot,center:P(0,-10),width:16,height:5,offset:8); slotSk.sketchOnly = true; slotSk.uid = UUID()
var slotCt = Feature(depth:-4,cut:true); slotCt.profile = slotSk.uid
let slotBlock = Feature(width:60,height:40,depth:8)
let slotTop = Projection(.top,faces:[slotBlock,slotSk,slotCt].rebuild(),features:[slotBlock,slotSk,slotCt])
precondition(slotTop.slots?.count == 1 && abs(slotTop.slots![0].length-16) < 1e-4, "slots \(String(describing:slotTop.slots))")
let slotSizes = Drawing.slotSizeDimensions(slotTop)
precondition(slotSizes.count == 2 && abs(length(slotSizes[0].b-slotSizes[0].a)-16) < 1e-3 && abs(length(slotSizes[1].b-slotSizes[1].a)-5) < 1e-3)
precondition(Drawing.holePositionDimensions(slotTop).count == 2)
precondition(Projection(.front,faces:[slotBlock,slotSk,slotCt].rebuild(),features:[slotBlock,slotSk,slotCt]).slots == nil)
// Steps: an 8 mm plate with a 22 mm boss on it shows one intermediate
// level in the front view (8 above the bottom); the top view has none.
let stepPlate = Feature(width:60,height:40,depth:8)
let stepBoss = Feature(width:20,height:20,offset:8,depth:22)
let stepFront = Projection(.front,faces:[stepPlate,stepBoss].rebuild())
let stepDims = Drawing.stepDimensions(stepFront)
precondition(stepDims.count == 1 && abs(length(stepDims[0].b-stepDims[0].a)-8) < 1e-3, "steps \(stepDims.map { length($0.b-$0.a) })")
precondition(Drawing.stepDimensions(Projection(.top,faces:[stepPlate,stepBoss].rebuild())).isEmpty)
precondition(Drawing.stepDimensions(Projection(.front,faces:[stepPlate].rebuild())).isEmpty)
// Pattern spacing: the mounting plate's two 2-copy hole rows share one
// pitch (48 mm along X), dimensioned once in the top view.
let pitchDims = Drawing.patternDimensions(views[0])
precondition(views[0].pitches?.count == 2 && pitchDims.count == 1 && pitchDims.allSatisfy { abs(length($0.b-$0.a)-48) < 1e-3 }, "pitch \(pitchDims.map { length($0.b-$0.a) })")
precondition(Drawing.patternDimensions(views[1]).isEmpty)
// Corner finish notes: a block with R3 on all four vertical corners and a
// 2 mm chamfer on none gets one "4X R3" note in the top view, at a corner.
var ntBlock = Feature(width:40,height:20,depth:10)
ntBlock.treatment = EdgeTreatment(corners:[0:Finish(kind:.fillet,size:3),1:Finish(kind:.fillet,size:3),2:Finish(kind:.fillet,size:3),3:Finish(kind:.fillet,size:3)])
let ntTop = Projection(.top,faces:[ntBlock].rebuild(),features:[ntBlock])
precondition(ntTop.notes?.count == 1 && ntTop.notes![0].text == "4X R3" && abs(abs(ntTop.notes![0].at.x)-20) < 1e-3, "notes \(String(describing:ntTop.notes))")
var ntMixed = ntBlock; ntMixed.treatment!.corners[1] = Finish(kind:.chamfer,size:2)
precondition(Set(Projection(.top,faces:[ntMixed].rebuild(),features:[ntMixed]).notes!.map(\.text)) == ["3X R3","2 × 45°"])
precondition(Projection(.front,faces:[ntBlock].rebuild(),features:[ntBlock]).notes == nil)
// Top-edge fillet R2 on a 10 mm tall block: noted in the front view at the
// top of the silhouette; not in the top view.
var ntCap = Feature(width:40,height:20,depth:10); ntCap.treatment = EdgeTreatment(end:Finish(kind:.fillet,size:2))
let ntCapFront = Projection(.front,faces:[ntCap].rebuild(),features:[ntCap])
precondition(ntCapFront.notes?.count == 1 && ntCapFront.notes![0].text == "R2" && abs(ntCapFront.notes![0].at.y-ntCapFront.high.y) < 1e-3, "cap notes \(String(describing:ntCapFront.notes)) \(ntCapFront.high)")
precondition(Projection(.top,faces:[ntCap].rebuild(),features:[ntCap]).notes == nil)
// Draft: a 5° drafted block shows "5° draft" in the front view, with arms
// 5° apart; none in the top view.
var dfBlock = Feature(width:40,height:20,depth:10); dfBlock.draft = 5
let dfFront = Projection(.front,faces:[dfBlock].rebuild(),features:[dfBlock])
let dfNote = dfFront.notes?.first { $0.text == "5° draft" }
precondition(dfNote != nil && abs(acos(dot(normalize(dfNote!.arms![0]),normalize(dfNote!.arms![1])))*180 / .pi-5) < 0.01, "draft \(String(describing:dfFront.notes))")
precondition(Projection(.top,faces:[dfBlock].rebuild(),features:[dfBlock]).notes?.contains { $0.text.contains("draft") } != true)
// Picked angles: a horizontal and a 30°-rising edge meet at (10,0).
let paNote = Drawing.angleNote(.init(view:.top,a:[P(0,0),P(10,0)],b:[P(10,0),P(10+cos(.pi/6)*5,sin(.pi/6)*5)]))!
precondition(paNote.text == "150.0°" && length(paNote.at-P(10,0)) < 1e-4, "picked angle \(paNote.text) \(paNote.at)")
precondition(Drawing.angleNote(.init(view:.top,a:[P(0,0),P(1,0)],b:[P(0,1),P(1,1)])) == nil)
// Hole callouts: a 2-copy Ø6 hole through a 4 mm plate reads "2X Ø6 THRU";
// a blind Ø10 × 2 pocket "Ø10 ↧ 2"; none in the front view.
var hcPlate = Feature(width:60,height:40,depth:4)
var hcHoles = Feature(shape:.circle,center:P(-20,-10),width:6,depth:-10,cut:true); hcHoles.offset = 4
hcHoles.count = 2; hcHoles.spacing = 40
var hcPocket = Feature(shape:.circle,center:P(0,10),width:10,depth:-2,cut:true); hcPocket.offset = 4
let hcSteps = [hcPlate,hcHoles,hcPocket]
let hcTop = Projection(.top,faces:hcSteps.rebuild(),features:hcSteps)
let hcTexts = Set((hcTop.notes ?? []).map(\.text))
precondition(hcTexts.contains("2X Ø6 THRU") && hcTexts.contains("Ø10 ↧ 2"), "hole callouts \(hcTexts)")
precondition(Projection(.front,faces:hcSteps.rebuild(),features:hcSteps).notes?.contains { $0.text.contains("Ø") } != true)
// Hole Wizard callouts.
var hwCb = Feature(shape:.circle,width:6.6,depth:-10,cut:true); hwCb.hole = HoleSpec(kind:.counterbore,diameter:11,recess:6.4)
precondition(hwCb.holeCallout(through:true) == "Ø6.6 THRU ⌴ Ø11 ↧ 6.4")
var hwCs = hwCb; hwCs.hole = HoleSpec(kind:.countersink,diameter:12,recess:1)
precondition(hwCs.holeCallout(through:false) == "Ø6.6 ↧ 10 ⌵ Ø12 × 90°")
var hwTap = Feature(shape:.circle,width:5,depth:-12,cut:true); hwTap.hole = HoleSpec(kind:.simple,diameter:5,recess:1,thread:.m6,threadDepth:10)
precondition(hwTap.holeCallout(through:false) == "M6x1 ↧ 10 (Ø5 ↧ 12)", hwTap.holeCallout(through:false))
var hwPlate = hcPlate; hwPlate.depth = 10
var hwHole = hwCb; hwHole.offset = 10; hwHole.depth = -12
let hwTop = Projection(.top,faces:[hwPlate,hwHole].rebuild(),features:[hwPlate,hwHole])
precondition(hwTop.notes?.map(\.text) == ["Ø6.6 THRU ⌴ Ø11 ↧ 6.4"], "wizard view \(String(describing:hwTop.notes?.map(\.text)))")
// Circular pattern: 6 holes around 360° get "6X 60°" with arms 60° apart.
var cpPlate = Feature(shape:.circle,width:60,depth:5)
var cpHoles = Feature(shape:.circle,center:P(20,0),width:4,depth:-8,cut:true,count:6,patternArc:360); cpHoles.offset = 5
let cpTop = Projection(.top,faces:[cpPlate,cpHoles].rebuild(),features:[cpPlate,cpHoles])
let cpNote = cpTop.notes?.first { $0.text == "6X 60°" }
precondition(cpNote != nil && cpTop.notes!.contains { $0.text == "6X Ø4 THRU" }, "circular \(String(describing:cpTop.notes?.map(\.text)))")
precondition(abs(acos(dot(normalize(cpNote!.arms![0]),normalize(cpNote!.arms![1])))*180 / .pi-60) < 0.01)
// ...a "Ø40 B.C." note, no linear pitch, and only the centre located.
precondition(cpTop.notes!.contains { $0.text == "Ø40 B.C." } && Drawing.patternDimensions(cpTop).isEmpty)
precondition(Drawing.holePositionDimensions(cpTop).count == 2, "bc positions \(Drawing.holePositionDimensions(cpTop).count)")
// Revolve Reverse direction (PropertyManager): a negative angle sweeps
// the other way with the same volume.
var rvPos = Feature(shape:.rectangle,plane:.front,center:P(15,10),width:10,height:20,offset:0,depth:10); rvPos.revolution = 90
var rvNeg = rvPos; rvNeg.revolution = -90
let rvA = [rvPos].rebuild(), rvB = [rvNeg].rebuild()
precondition(rvNeg.valid && abs(rvA.volume-rvB.volume) < 0.01 && rvA.bounds.low.y < -19 && rvB.bounds.high.y > 19)
// Open sketches: a thin cut along an open path, and a thin revolve of an
// open L path about the sketch's vertical axis (refused across the axis).
var obPath = Sketch(); obPath.construction = [Sketch.Centerline(a:P(-10,0),b:P(10,0))]
var obCut = Feature(plane:.top); obCut.sketch = obPath; obCut.rib = 2; obCut.depth = -4; obCut.offset = 10; obCut.cut = true
precondition(obCut.valid && abs([Feature(width:40,height:40,offset:0,depth:10),obCut].rebuild().volume-15840) < 0.5)
var obL = Sketch(); obL.construction = [Sketch.Centerline(a:P(10,0),b:P(10,20)),Sketch.Centerline(a:P(10,20),b:P(20,20))]
var obRev = Feature(plane:.front); obRev.sketch = obL; obRev.rib = 2; obRev.depth = 2; obRev.endCondition = .symmetric; obRev.revolution = 360
let obVol = [obRev].rebuild().volume
precondition(obRev.valid && abs(obVol-4398) < 60, "thin revolve \(obVol)")
var obHalf = obRev; obHalf.revolution = 180
precondition(obHalf.valid && abs([obHalf].rebuild().volume-obVol/2) < 5)
var obAcross = obRev; obAcross.sketch?.construction = [Sketch.Centerline(a:P(-5,0),b:P(5,0))]
precondition(!obAcross.valid)
var obAxis = obRev; obAxis.revolveAxis = 0
let obAxisVol = [obAxis].rebuild().volume   // the arm left over sweeps a 2 mm disc of radius 10
precondition(obAxis.valid && abs(obAxisVol-Float.pi*100*2) < 15, "arm disc \(obAxisVol)")
// Thin revolve about a separate centerline: the axis x = -5 is left out of
// the path, so the L wall revolves about it (radius grows by 5).
var obAbout = obRev
obAbout.sketch?.construction = [Sketch.Centerline(a:P(-5,-10),b:P(-5,30))] + obL.construction!
obAbout.revolveAxis = 0
let obAboutVol = [obAbout].rebuild().volume
precondition(obAbout.valid && obAboutVol > obVol*1.3 && obAboutVol < obVol*1.6, "about centerline \(obAboutVol) vs \(obVol)")
// Sweep along an open 2D sketch: a Ø4 circle on Top follows an L of
// centerlines drawn on Front (30 up, then 20 across), linked by pathRef.
var swPathSketch = Sketch(); swPathSketch.construction = [Sketch.Centerline(a:P(0,0),b:P(0,30)),Sketch.Centerline(a:P(0,30),b:P(20,30))]
var swPathStep = Feature(plane:.front); swPathStep.sketch = swPathSketch; swPathStep.sketchOnly = true; swPathStep.uid = UUID()
precondition(swPathStep.openPathWorld?.count == 3 && swPathStep.openPathWorld?[1].z == 30)
var swProfile = Feature(shape:.circle,width:4,height:4,offset:0,depth:1)
swProfile.sweepPath = swProfile.sweepPath(along:swPathStep.openPathWorld!)
swProfile.pathRef = swPathStep.uid
let swResolved = [swPathStep,swProfile].supported()
let swVol = [swPathStep,swProfile].rebuild().volume
precondition(swProfile.valid && swResolved != nil && abs(swVol-Float.pi*4*50) < 40, "open path sweep \(swVol)")
// Boundary Cut removes exactly the Boundary boss's volume, and a boundary
// takes width and depth guides together (curves in both directions).
let bcBlock = Feature(width:60,height:60,offset:0,depth:60)
var bcBoss = Feature(width:30,height:30,offset:10,loft:[LoftSection(Feature(width:20,height:20,offset:30)),LoftSection(Feature(width:30,height:30,offset:50))])
bcBoss.boundary = true
var bcCut = bcBoss; bcCut.cut = true
let bcVol = [bcBoss].rebuild().volume
precondition(bcCut.valid && abs([bcBlock].rebuild().volume-[bcBlock,bcCut].rebuild().volume-bcVol) < 1)
var bcBoth = bcBoss; bcBoth.guide = [P(15,10),P(20,30),P(15,50)]; bcBoth.guideY = [P(15,10),P(20,30),P(15,50)]
var bcOne = bcBoss; bcOne.guide = bcBoth.guide
let bcOneVol = [bcOne].rebuild().volume, bcBothVol = [bcBoth].rebuild().volume
precondition(bcBoth.valid && bcOneVol > bcVol && bcBothVol > bcOneVol, "guides \(bcVol) \(bcOneVol) \(bcBothVol)")
// Construction toggle: a square outline → four centerlines (plus the
// existing axis) → back to the same square, the axis kept as construction.
var ctSquare = Sketch([P(0,0),P(10,0),P(10,10),P(0,10)])
ctSquare.construction = [Sketch.Centerline(a:P(-5,-20),b:P(-5,20))]
let ctLines = ctSquare.outlineToConstruction()!
precondition(ctLines.points.isEmpty && ctLines.construction?.count == 5 && ctLines.isOpen)
let ctBack = ctLines.constructionToOutline()!
precondition(abs(abs(ctBack.signedArea)-100) < 0.01 && ctBack.construction?.count == 1)
// A circle now becomes a ring of short centerlines (a closed path).
let ctRing = Sketch.circle(center:.zero,radius:5)!.outlineToConstruction()!
precondition(ctRing.construction!.count >= 12 && ctRing.construction!.allSatisfy { abs(simd_length($0.a)-5) < 0.01 } && ctSquare.constructionToOutline() == nil)
// Scribe: a 10 × 4 rectangle wrapped onto a radius-20 drum adds no
// volume; its lines lie on the drum (distance 20 from the axis).
let scDrum = Feature(shape:.circle,plane:.front,center:P(0,0),width:40,height:40,offset:-30,depth:60)
var scLines = Feature(shape:.rectangle,plane:.top,width:10,height:4,offset:20,depth:1); scLines.wrap = 20; scLines.scribe = true
precondition(scLines.valid && abs([scDrum,scLines].rebuild().volume-[scDrum].rebuild().volume) < 0.001)
let scSegs = [scDrum,scLines].scribeLines()
precondition(scSegs.count > 4 && scSegs.allSatisfy { s in [s.0,s.1].allSatisfy { abs(simd_length(SIMD2<Float>($0.x,$0.z))-20) < 0.01 } }, "scribe \(scSegs.count)")
var scFlat = Feature(shape:.rectangle,plane:.top,width:10,height:4,offset:5,depth:1); scFlat.scribe = true
precondition([scFlat].scribeLines().count == 4 && [scFlat].scribeLines().allSatisfy { $0.0.z == 5 })
// Revolve cone in a side view: a profile with a 30° slope (from the axis)
// revolved on Front about its vertical axis shows a "30°" note in the
// front view, with arms 30° apart; the top view (axis end-on) has none.
var rcSketch = Sketch([P(0,0),P(20,0),P(20,10),P(20-tan(Float.pi/6)*20,30),P(0,30)])
var rcCone = Feature(plane:.front); rcCone.sketch = rcSketch; rcCone.revolution = 360; rcCone.depth = 10
precondition(rcCone.valid)
let rcFront = Projection(.front,faces:[rcCone].rebuild(),features:[rcCone])
let rcNote = rcFront.notes?.first { $0.text == "30°" }
precondition(rcNote != nil && abs(acos(dot(normalize(rcNote!.arms![0]),normalize(rcNote!.arms![1])))*180 / .pi-30) < 0.05, "cone \(String(describing:rcFront.notes))")
precondition(rcNote!.at.x > 10, "cone note on the right \(rcNote!.at)")
precondition(Projection(.top,faces:[rcCone].rebuild(),features:[rcCone]).notes?.contains { $0.text == "30°" } != true)
// Face draft in a side view: the block's +X face drafted 8° about its
// base (pull +Z) shows "8° draft" in the front view with arms 8° apart.
let fdFaceBlock = Feature(width:40,height:30,offset:0,depth:20)
var fdFaceStep = Feature(); fdFaceStep.faceDraft = FaceDraft(point:V(20,0,10),normal:V(1,0,0),pull:V(0,0,1),neutral:0,degrees:8)
precondition(fdFaceStep.valid)
let fdFaceFront = Projection(.front,faces:[fdFaceBlock,fdFaceStep].rebuild(),features:[fdFaceBlock,fdFaceStep])
let fdFaceNote = fdFaceFront.notes?.first { $0.text == "8° draft" }
precondition(fdFaceNote != nil && abs(acos(dot(normalize(fdFaceNote!.arms![0]),normalize(fdFaceNote!.arms![1])))*180 / .pi-8) < 0.05, "face draft \(String(describing:fdFaceFront.notes))")
precondition(Projection(.top,faces:[fdFaceBlock,fdFaceStep].rebuild(),features:[fdFaceBlock,fdFaceStep]).notes?.contains { $0.text == "8° draft" } != true)
// A half revolve (180°) of the same cone still shows its 30° slope.
var rcHalf = rcCone; rcHalf.revolution = 180
precondition(Projection(.front,faces:[rcHalf].rebuild(),features:[rcHalf]).notes?.contains { $0.text == "30°" } == true)
// Cam on picked faces: a camshaft with a small round lobe (feature 0, r 10)
// and an off-centre lobe (feature 1, reaching 25). Following lobe 0 only,
// the follower stays put as the shaft turns; following the whole part it
// rises. An offset roller follower sees a different rise.
var cmAssy = Assembly(parts:[])
var cmShaft = Component(name:"Shaft",features:[Feature(shape:.circle,width:20,offset:0,depth:10),
    Feature(shape:.circle,center:P(10,0),width:30,offset:20,depth:10)])
cmShaft.fixed = true
let cmFollower = Component(name:"Follower",features:[Feature(width:4,height:4,offset:0,depth:4)])
cmAssy.parts = [cmShaft,cmFollower]
let cmAxis = Datum(point:.zero,normal:V(0,0,1))
var cmLobe = cmAssy
precondition(cmLobe.cam(1,to:0,axis:cmAxis,direction:V(1,0,0),roller:2,feature:0))
precondition(cmLobe.parts[1].cam?.faces != nil)
let cmLobeExt = cmLobe.parts[1].cam!.extents
precondition((cmLobeExt.max()!-cmLobeExt.min()!) < 0.2, "lobe 0 is round \(cmLobeExt.min()!) \(cmLobeExt.max()!)")
var cmWhole = cmAssy
precondition(cmWhole.cam(1,to:0,axis:cmAxis,direction:V(1,0,0),roller:2))
let cmWholeExt = cmWhole.parts[1].cam!.extents
precondition(cmWholeExt.max()!-cmWholeExt.min()! > 15, "whole part rises \(cmWholeExt.max()!-cmWholeExt.min()!)")
var cmOffset = cmAssy
precondition(cmOffset.cam(1,to:0,axis:cmAxis,direction:V(1,0,0),roller:2,offset:6))
precondition(cmOffset.parts[1].cam?.offset == 6 && abs(cmOffset.parts[1].cam!.extents[0]-cmWholeExt[0]) > 0.1)
precondition(!cmAssy.cam(1,to:0,axis:cmAxis,direction:V(1,0,0),offset:6))   // offset needs a roller
// 3D sketch on-face, limited to the face: a point related to the top of a
// 40 × 40 × 10 block (x, y ±20) is pulled back inside when moved off it.
let ofFaces = [Feature(width:40,height:40,offset:0,depth:10)].rebuild()
let ofRegion = Feature.faceRegion(ofFaces,hit:V(5,5,10),normal:V(0,0,1))!
let ofCode = Feature.encode(plane:V(5,5,10),normal:V(0,0,1),region:ofRegion)
precondition(Feature.faceRegion(decoding:ofCode)?.count == ofRegion.count)
var of3D = Feature(); of3D.sketch3D = [V(0,0,10),V(0,0,40)]; of3D.sketch3DOnFace = [0:ofCode]
precondition(of3D.valid)
let ofMoved = of3D.related3D([V(100,3,30),V(0,0,40)])
precondition(abs(ofMoved[0].x-20) < 1e-3 && abs(ofMoved[0].y-3) < 1e-3 && abs(ofMoved[0].z-10) < 1e-3, "on face \(ofMoved[0])")
let ofInside = of3D.related3D([V(7,-4,12),V(0,0,40)])
precondition(abs(ofInside[0].x-7) < 1e-3 && abs(ofInside[0].z-10) < 1e-3)
// 3D sketch relations follow the model: a line normal to a block's top
// face, and a point on that face, made on a 10 mm block, follow the block
// when it is made 25 mm tall.
var fmBlock = Feature(width:40,height:40,offset:0,depth:10); fmBlock.uid = UUID()
var fm3D = Feature(); fm3D.uid = UUID()
fm3D.sketch3D = [V(0,0,10),V(0,0,30),V(15,5,40)]
fm3D.sketch3DAlong = [Feature.modelRelation("F",V(0,0,1),anchor:(fmBlock.uid!,V(0,0,10))),""]
fm3D.sketch3DOnFace = [0:Feature.encode(plane:V(0,0,10),normal:V(0,0,1),region:nil)]
fm3D.sketch3DOnFaceRef = [0:fmBlock.uid!]
precondition(fm3D.valid && Feature.modelDirection(fm3D.sketch3DAlong![0])?.kind == "F")
var fmTall = fmBlock; fmTall.depth = 25
let fmSteps = [fmTall,fm3D].supported()!.steps
let fmPts = fmSteps[1].sketch3D!
precondition(abs(fmPts[0].z-25) < 1e-3 && abs(fmPts[1].x-fmPts[0].x) < 1e-3 && abs(fmPts[1].y-fmPts[0].y) < 1e-3 && fmPts[1].z > fmPts[0].z, "follow \(fmPts)")
// …and a turned face: a line normal to the block's +X side face turns
// with the block (30° about Z); a line parallel to its top-front edge too.
var fmTurn3D = Feature(); fmTurn3D.uid = UUID()
fmTurn3D.sketch3D = [V(20,0,5),V(40,0,5),V(40,0,25)]
fmTurn3D.sketch3DAlong = [Feature.modelRelation("F",V(1,0,0),anchor:(fmBlock.uid!,V(20,0,5))),""]
precondition(fmTurn3D.valid)
var fmTurned = fmBlock; fmTurned.angle = 30
let fmTurnPts = [fmTurned,fmTurn3D].supported()!.steps[1].sketch3D!
let fmTurnDir = normalize(fmTurnPts[1]-fmTurnPts[0])
precondition(abs(fmTurnDir.x-cos(Float.pi/6)) < 1e-3 && abs(fmTurnDir.y-sin(Float.pi/6)) < 1e-3, "turned normal \(fmTurnDir)")
var fmEdge3D = Feature(); fmEdge3D.uid = UUID()
fmEdge3D.sketch3D = [V(0,-30,10),V(20,-30,10),V(20,-30,30)]
fmEdge3D.sketch3DAlong = [Feature.modelRelation("E",V(1,0,0),anchor:(fmBlock.uid!,V(0,-20,10))),""]
let fmEdgePts = [fmTurned,fmEdge3D].supported()!.steps[1].sketch3D!
let fmEdgeDir = normalize(fmEdgePts[1]-fmEdgePts[0])
precondition(abs(abs(fmEdgeDir.x)-cos(Float.pi/6)) < 1e-3 && abs(abs(fmEdgeDir.y)-sin(Float.pi/6)) < 1e-3, "turned edge \(fmEdgeDir)")
// Spline handle strength: a stronger start handle carries the start
// direction further (the curve bulges more), weight 1 = no weights.
let hwPts = [V(0,0,0),V(40,0,0)]
let hwPlain = Feature.spline3D(hwPts,handles:[V(0,1,0),V(0,1,0)])
precondition(Feature.spline3D(hwPts,handles:[V(0,1,0),V(0,1,0)],weights:[1,1]).elementsEqual(hwPlain) { length($0-$1) < 1e-6 })
let hwStrong = Feature.spline3D(hwPts,handles:[V(0,1,0),V(0,1,0)],weights:[3,3])
precondition(hwStrong.map(\.y).max()! > hwPlain.map(\.y).max()!*2.5, "strength \(hwStrong.map(\.y).max()!) vs \(hwPlain.map(\.y).max()!)")
var hwSketch = Feature(); hwSketch.sketch3D = [V(0,0,0),V(0,0,20),V(20,10,40)]; hwSketch.sketch3DSpline = true
hwSketch.sketch3DHandles = [V(0,0,1),.zero,V(1,0,0)]; hwSketch.sketch3DHandleWeights = [2,1,0.5]
precondition(hwSketch.valid)
hwSketch.sketch3DHandleWeights = [20,1,1]; precondition(!hwSketch.valid)
// AI plans with side features: a Ø6 hole through the front face, a Ø4 × 8
// blind hole in the right face and a 10 × 6 × 5 boss on the back of a
// 60 × 40 × 20 block (sizes stated in the prompt).
var aiSide = DesignPlan(name:"Side Block",material:nil,steps:[
    DesignPlan.Step(kind:.base,shape:.rectangle,width:60,length:40,height:20),
    DesignPlan.Step(kind:.hole,shape:.circle,name:"Cross Hole",width:6,x:10,face:.front,z:10),
    DesignPlan.Step(kind:.hole,shape:.circle,name:"Side Hole",width:4,height:8,y:5,face:.right,z:12),
    DesignPlan.Step(kind:.boss,shape:.rectangle,name:"Back Boss",width:10,length:6,height:5,x:-15,face:.back,z:8)])
aiSide = aiSide.sanitized(prompt:"60 x 40 x 20 block with a 6 mm cross hole through the front, a 4 mm side hole 8 deep and a raised boss on the back")
precondition(aiSide.steps.count == 4 && aiSide.steps.allSatisfy { $0.kind == .base || $0.onSide }, "side kept \(aiSide.steps.map(\.name))")
let aiSideBuilt = aiSide.features()!
let aiSideVol = aiSideBuilt.steps.rebuild().volume
let aiSideExpected = Float(60*40*20) - Float.pi*9*40 - Float.pi*4*8 + 10*6*5
precondition(aiSideBuilt.notes.isEmpty && abs(aiSideVol-aiSideExpected) < 25, "side volume \(aiSideVol) vs \(aiSideExpected) \(aiSideBuilt.notes)")
let aiSideBounds = aiSideBuilt.steps.rebuild().bounds
precondition(abs(aiSideBounds.high.y-25) < 0.01 && abs(aiSideBounds.low.y+20) < 0.01, "boss on the back \(aiSideBounds)")
// A side feature placed off its face is pulled back onto it.
var aiOff = DesignPlan(name:"Off",material:nil,steps:[DesignPlan.Step(kind:.base,shape:.rectangle,width:60,length:40,height:20),
    DesignPlan.Step(kind:.hole,shape:.circle,width:6,x:100,face:.front,z:50)]).sanitized(prompt:"block with a hole in the front")
precondition(abs(aiOff.steps[1].x-26) < 0.01 && abs(aiOff.steps[1].z!-16.5) < 0.01, "clamped \(aiOff.steps[1])")
// AI turned part: a stepped shaft Ø30 × 10, Ø20 × 25, Ø20 × 5 (merged),
// Ø12 × 15, with a Ø6 × 10 centre bore in the top. One revolve replaces the
// block base; the bore is cut from the top at z = 55.
var aiTurn = DesignPlan(name:"Shaft",material:"Steel",steps:[
    DesignPlan.Step(kind:.base,shape:.circle,width:30,height:55),
    DesignPlan.Step(kind:.hole,shape:.circle,name:"Centre Bore",width:6,height:10)])
aiTurn.turned = [.init(diameter:30,length:10),.init(diameter:20,length:25),.init(diameter:20,length:5),.init(diameter:12,length:15)]
aiTurn = aiTurn.sanitized(prompt:"stepped steel shaft with a 6 mm centre bore")
precondition(aiTurn.turned?.count == 3)
let aiTurnBuilt = aiTurn.features()!
let aiTurnVol = aiTurnBuilt.steps.rebuild().volume
let aiTurnExpected = Float.pi*(225*10+100*30+36*15-9*10)
precondition(aiTurnBuilt.steps.contains { $0.revolution == 360 } && abs(aiTurnVol-aiTurnExpected)/aiTurnExpected < 0.02, "turned \(aiTurnVol) vs \(aiTurnExpected) \(aiTurnBuilt.notes)")
precondition(abs(aiTurnBuilt.steps.rebuild().bounds.high.z-55) < 0.01)
// Edit with AI: add to an existing part that is off-centre (a 40 × 30 × 12
// block centred at (50, 20)): a Ø8 centre hole on top, a Ø4 hole through
// the front face and a 10 × 10 × 6 boss on top. The plan's coordinates are
// from the part's own centre.
var eaBlock = Feature(shape:.rectangle,plane:.top,center:P(50,20),width:40,height:30,offset:0); eaBlock.depth = 12; eaBlock.uid = UUID()
let eaBase = DesignPlan.baseStep(for:[eaBlock])!
precondition(abs(eaBase.width-40) < 0.01 && abs(eaBase.length!-30) < 0.01 && abs(eaBase.height!-12) < 0.01)
var eaPlan = DesignPlan(name:"Edit",material:nil,steps:[eaBase,
    DesignPlan.Step(kind:.hole,shape:.circle,name:"Centre Bore",width:8),
    DesignPlan.Step(kind:.hole,shape:.circle,name:"Cross Hole",width:4,x:-12,face:.front,z:6),
    DesignPlan.Step(kind:.boss,shape:.rectangle,name:"Boss",width:10,length:10,height:6,x:10)])
eaPlan = eaPlan.sanitized(prompt:"add an 8 mm centre bore, a 4 mm cross hole through the front and a raised boss, round",fixedBase:true)
precondition(eaPlan.steps[0].shape == .rectangle)
let eaBuilt = eaPlan.features(existing:[eaBlock])!
precondition(eaBuilt.steps.first?.uid == eaBlock.uid && eaBuilt.notes.isEmpty, "edit notes \(eaBuilt.notes)")
let eaVol = eaBuilt.steps.rebuild().volume
let eaExpected = Float(40*30*12) - Float.pi*16*12 - Float.pi*4*30 + 600
precondition(abs(eaVol-eaExpected) < 20, "edit volume \(eaVol) vs \(eaExpected)")
let eaBounds = eaBuilt.steps.rebuild().bounds
precondition(abs(eaBounds.high.z-18) < 0.01 && abs(eaBounds.low.x-30) < 0.01, "edit bounds \(eaBounds)")
// Scribe lines in drawings: a 10 × 4 split line on a 30 × 20 × 5 block's
// top shows as 4 visible strokes from the top and hidden from the bottom.
var dsBlock = Feature(shape:.rectangle,plane:.top,width:30,height:20,offset:0); dsBlock.depth = 5
var dsScribe = Feature(shape:.rectangle,plane:.top,width:10,height:4,offset:5,depth:1); dsScribe.scribe = true
let dsFaces = [dsBlock,dsScribe].rebuild()
let dsPlain = Projection(.top,faces:dsFaces,features:[dsBlock]).strokes
let dsTop = Projection(.top,faces:dsFaces,features:[dsBlock,dsScribe]).strokes
precondition(dsTop.filter { !$0.hidden }.count == dsPlain.filter { !$0.hidden }.count+4, "scribe top \(dsTop.count) vs \(dsPlain.count)")
var dsUnder = dsScribe; dsUnder.offset = 0
let dsUnderTop = Projection(.top,faces:[dsBlock,dsUnder].rebuild(),features:[dsBlock,dsUnder]).strokes
precondition(dsUnderTop.filter(\.hidden).count == dsPlain.filter(\.hidden).count+4 && dsUnderTop.filter { !$0.hidden }.count == dsPlain.filter { !$0.hidden }.count, "scribe underneath hidden")
// IGES trimmed surfaces (144/142): the same plate with an Ø8 hole as six
// planes (108 and 190, some normals pointing in) trimmed by composite line
// loops (102 of 110), arcs (100) for the hole, and a cylinder (192) bounded
// by both circles. Faces are turned to agree; volume as the solid.
func igesTrimmed(splineTop:Bool = false,paramHole:Bool = false) -> String {
    var ents = [(Int,[String],Int)]()
    func add(_ type:Int,_ params:[Any],transform:Int = 0) -> Int { ents.append((type,params.map { "\($0)" },transform)); return 2*ents.count-1 }
    func line(_ a:(Double,Double,Double),_ b:(Double,Double,Double)) -> Int { add(110,[a.0,a.1,a.2,b.0,b.1,b.2]) }
    func loop(_ pts:[(Double,Double,Double)]) -> Int {
        let segs = pts.indices.map { line(pts[$0],pts[($0+1)%pts.count]) }
        return add(142,[0,0,0,add(102,[segs.count]+segs),1])
    }
    func circle(_ z:Double) -> Int { add(142,[0,0,0,add(100,[z,0,0,4,0,4,0]),1]) }
    func pt(_ x:Double,_ y:Double,_ z:Double) -> Int { add(116,[x,y,z]) }
    func dir(_ x:Double,_ y:Double,_ z:Double) -> Int { add(123,[x,y,z]) }
    let c:[(Double,Double)] = [(-15,-10),(15,-10),(15,10),(-15,10)]
    // Bottom: plane 108 with its normal pointing up (into the part).
    _ = add(144,[add(108,[0,0,1,0,0,0,0,0,0]),1,1,loop(c.map { ($0.0,$0.1,0) }),circle(0)])
    if splineTop {
        // Top as a flat degree-1 spline (u = x, v = y) trimmed only in
        // parameter space (142 with no model-space curve).
        let top = add(128,[1,1,1,1,0,0,1,0,0, -15,-15,15,15, -10,-10,10,10, 1,1,1,1, -15,-10,10, 15,-10,10, -15,10,10, 15,10,10, -15,15,-10,10])
        let segs = c.indices.map { line((c[$0].0,c[$0].1,0),(c[($0+1)%4].0,c[($0+1)%4].1,0)) }
        let outer = add(142,[0,top,add(102,[segs.count]+segs),0,1])
        let hole = add(142,[0,top,add(100,[0,0,0,4,0,4,0]),0,1])
        _ = add(144,[top,1,1,outer,hole])
    } else {
    // Top: plane 190 pointing up.
    _ = add(144,[add(190,[pt(0,0,10),dir(0,0,1)]),1,1,loop(c.map { ($0.0,$0.1,10) }),circle(10)])
    }
    // Sides: 108 planes, alternating outward and inward normals.
    let normals:[(Double,Double,Double)] = [(0,-1,0),(-1,0,0),(0,1,0),(1,0,0)]
    for i in 0..<4 {
        let a = c[i], b = c[(i+1)%4], nrm = normals[i]
        _ = add(144,[add(108,[nrm.0,nrm.1,nrm.2,0,0,0,0,0,0]),1,0,loop([(a.0,a.1,0),(b.0,b.1,0),(b.0,b.1,10),(a.0,a.1,10)])])
    }
    if paramHole {
        // The hole's cylinder trimmed only in (u, v): the seam rectangle
        // u 0…2π, v 0…10.
        let cyl = add(192,[pt(0,0,0),dir(0,0,1),4.0])
        let uv:[(Double,Double)] = [(0,0),(2*Double.pi,0),(2*Double.pi,10),(0,10)]
        let segs = uv.indices.map { line((uv[$0].0,uv[$0].1,0),(uv[($0+1)%4].0,uv[($0+1)%4].1,0)) }
        _ = add(144,[cyl,1,0,add(142,[0,cyl,add(102,[segs.count]+segs),0,1])])
    } else {
    _ = add(144,[add(192,[pt(0,0,0),dir(0,0,1),4.0]),1,1,circle(0),circle(10)])
    }
    var d = [String](), pl = [String]()
    for (k,e) in ents.enumerated() {
        let de = 2*k+1, record = ([String(e.0)]+e.1).joined(separator:",")+";"
        var rest = Substring(record), first = pl.count+1, count = 0
        while !rest.isEmpty { pl.append(String(rest.prefix(64)).padding(toLength:64,withPad:" ",startingAt:0)+String(format:"%8d",de)+"P"+String(format:"%7d",pl.count+1)); rest = rest.dropFirst(64); count += 1 }
        d.append(String(format:"%8d%8d%8d%8d%8d%8d%8d%8d%8@",e.0,first,0,0,0,0,e.2,0,"00000000")+"D"+String(format:"%7d",de))
        d.append(String(format:"%8d%8d%8d%8d%8d",e.0,0,0,count,0)+String(repeating:" ",count:24)+String(format:"%8d",0)+"D"+String(format:"%7d",de+1))
        first = 0
    }
    let g = "1H,,1H;,1HT,1HT,1HT,1HT,32,38,6,308,15,1HT,1.,2,2HMM,1,0.1,1H0,0.001,100.,1H0,1H0,11,0,1H0;".padding(toLength:72,withPad:" ",startingAt:0)+"G      1"
    let sLine = "test".padding(toLength:72,withPad:" ",startingAt:0)+"S      1"
    let t = String(format:"S%7dG%7dD%7dP%7d",1,1,d.count,pl.count).padding(toLength:72,withPad:" ",startingAt:0)+"T      1"
    return ([sLine,g]+d+pl+[t]).joined(separator:"\n")
}
let itText = igesTrimmed()
precondition(itText.split(separator:"\n").allSatisfy { $0.count == 80 }, "IGES 144 test widths")
let itTris: [[V]]
do { itTris = try IGES.solid(Data(itText.utf8)) } catch { preconditionFailure("IGES 144 \(error)") }
let itVol = itTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(itVol-(6000-Float.pi*160)) < 0.01*6000, "IGES 144 volume \(itVol)")
let itParamTris: [[V]]
do { itParamTris = try IGES.solid(Data(igesTrimmed(paramHole:true).utf8)) } catch { preconditionFailure("IGES 144 cylinder in (u, v) \(error)") }
let itParamVol = itParamTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(itParamVol-(6000-Float.pi*160)) < 0.01*6000, "IGES 144 cylinder (u, v) volume \(itParamVol)")
let itSplineTris: [[V]]
do { itSplineTris = try IGES.solid(Data(igesTrimmed(splineTop:true).utf8)) } catch { preconditionFailure("IGES 144 parameter-space \(error)") }
let itSplineVol = itSplineTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(itSplineVol-(6000-Float.pi*160)) < 0.01*6000, "IGES 144 parameter-space volume \(itSplineVol)")
// Wrap onto a cone: a 10 × 10 scribe on a cone of radius 20 at the sketch
// origin, 10° half-angle, axis along Y at z = 0: every point lies on the
// cone (distance from axis = 20 + y·tan 10°). A 1 mm emboss builds with
// about area × height of volume.
var cwScribe = Feature(shape:.rectangle,plane:.top,width:10,height:10,offset:20,depth:1); cwScribe.wrap = 20; cwScribe.wrapTaper = 10; cwScribe.scribe = true
precondition(cwScribe.valid)
let cwSegs = [cwScribe].scribeLines()
let cwTan = tan(Float(10) * .pi/180)
precondition(cwSegs.count > 4 && cwSegs.allSatisfy { s in [s.0,s.1].allSatisfy { abs(simd_length(SIMD2<Float>($0.x,$0.z))-(20+$0.y*cwTan)) < 0.01 } }, "cone scribe")
var cwEmboss = cwScribe; cwEmboss.scribe = nil
let cwVol = [cwEmboss].rebuild().volume
precondition(abs(cwVol-102.5) < 3, "cone emboss \(cwVol)")
var cwBad = cwEmboss; cwBad.wrapTaper = 80; precondition(!cwBad.valid)
var cwNoWrap = Feature(shape:.rectangle,plane:.top,width:10,height:10,offset:20,depth:1); cwNoWrap.wrapTaper = 10; precondition(!cwNoWrap.valid)
// Wrap onto a sphere (R 20, centre at the origin, sketch plane touching
// its top at z 20): scribe points lie on the sphere and keep their distance
// from the origin as arc length; a 1 mm emboss builds; too big is refused.
var sphScribe = Feature(shape:.rectangle,plane:.top,width:10,height:10,offset:20,depth:1); sphScribe.wrap = 20; sphScribe.wrapSphere = true; sphScribe.scribe = true
precondition(sphScribe.valid)
let sphSegs = [sphScribe].scribeLines()
precondition(sphSegs.count > 4 && sphSegs.allSatisfy { s in [s.0,s.1].allSatisfy { abs(simd_length($0)-20) < 0.01 } }, "sphere scribe")
let sphCorner = sphSegs.flatMap { [$0.0,$0.1] }.max { $0.x+$0.y < $1.x+$1.y }!
precondition(abs(20*acos(sphCorner.z/20)-Float(50).squareRoot()) < 0.05, "sphere arc length")
var sphEmboss = sphScribe; sphEmboss.scribe = nil
let sphVol = [sphEmboss].rebuild().volume
precondition(sphVol > 95 && sphVol < 110, "sphere emboss \(sphVol)")
var sphBig = Feature(shape:.rectangle,plane:.top,width:70,height:70,offset:20,depth:1); sphBig.wrap = 20; sphBig.wrapSphere = true; precondition(!sphBig.valid)
// Open IGES surface sets: the trimmed plate without its top face doesn't
// close, so the solid import refuses it but the open import gives a
// surface body (two-sided, not solid) that adds no volume.
func igesWithoutTop() -> String {
    // Drop the top face (the second 144; each entity has two directory
    // lines) by retyping its first line as an unused entity type.
    var lines = igesTrimmed().split(separator:"\n").map(String.init)
    var seen = 0
    for k in lines.indices where lines[k].count == 80 && lines[k][lines[k].index(lines[k].startIndex,offsetBy:72)] == "D" && lines[k].hasPrefix("     144") {
        seen += 1
        if seen == 3 { lines[k] = "     406"+lines[k].dropFirst(8); break }
    }
    return lines.joined(separator:"\n")
}
let osOpenText = igesWithoutTop()
precondition((try? IGES.solid(Data(osOpenText.utf8))) == nil, "open set refused as solid")
let osTris = try! IGES.solid(Data(osOpenText.utf8),open:true)
var osBody = Feature(); osBody.surfaceMesh = osTris; osBody.uid = UUID()
precondition(osBody.valid && osBody.isReference)
precondition([osBody].rebuild().isEmpty && [osBody].surfaceFaces().count == 2*osTris.count, "surface body faces")
// One edge for construction: a 20 × 10 rectangle's top edge becomes a
// reference-only line; the other three are the open path (U shape, 40 mm
// long). A 2 mm thin extrude 5 tall follows only them. Toggling the line
// back makes it part of the path (closed loop of 60 mm).
let ecRect = Sketch([P(-10,-5),P(10,-5),P(10,5),P(-10,5)])
let ecOne = ecRect.edgeToConstruction(2)!
precondition(ecOne.isOpen && ecOne.construction!.count == 4 && ecOne.construction!.filter { $0.reference == true }.count == 1)
let ecUPath = ecOne.chainedPath!
let ecLen = (1..<ecUPath.count).reduce(Float(0)) { $0 + simd_length(ecUPath[$1]-ecUPath[$1-1]) }
precondition(abs(ecLen-40) < 0.01, "U path \(ecLen)")
var ecThin = Feature(plane:.top); ecThin.sketch = ecOne; ecThin.rib = 2; ecThin.depth = 5
precondition(ecThin.valid && ecThin.ribPath?.count == 4)
let ecVol = [ecThin].rebuild().volume
precondition(abs(ecVol-2*5*40) < 20, "thin U \(ecVol)")
let ecBack = ecOne.togglingReference(ecOne.construction!.firstIndex { $0.reference == true }!)!
precondition(ecBack.construction!.allSatisfy { $0.reference == nil } && ecBack.constructionToOutline() != nil)
// Curved edges too: the bottom edge bent into an arc becomes a run of
// short reference lines; the path is the other three straight edges.
var ecArc = ecRect; ecArc.edges[0].arc = Sketch.Arc(radius:20,clockwise:false)
let ecArcOne = ecArc.edgeToConstruction(0)!
precondition(ecArcOne.construction!.filter { $0.reference == true }.count > 2 && ecArcOne.construction!.filter { $0.reference != true }.count == 3)
let ecArcPath = ecArc.edgeToConstruction(2)!.chainedPath!
precondition(ecArcPath.count > 5, "path follows the arc \(ecArcPath.count)")
// Stated sizes win over the model's base (the "too small" AI runs).
let sbA = DesignPlan.statedBase(in:"A 60 × 40 mm aluminum mounting plate, 5 mm thick, rounded corners")
precondition(sbA.width == 60 && sbA.length == 40 && sbA.height == 5, "\(sbA)")
let sbB = DesignPlan.statedBase(in:"A round steel flange 80 mm across and 8 mm thick with a 30 mm bore")
precondition(sbB.width == 80 && sbB.length == nil && sbB.height == 8, "\(sbB)")
let sbC = DesignPlan.statedBase(in:"A PLA phone stand base 90 x 70 x 6 mm with a slot")
precondition(sbC.width == 90 && sbC.length == 70 && sbC.height == 6, "\(sbC)")
let sbD = DesignPlan.statedBase(in:"a 2 by 3 inch plate 0.25 in thick")
precondition(abs(sbD.width!-50.8) < 0.01 && abs(sbD.length!-76.2) < 0.01 && abs(sbD.height!-6.35) < 0.01, "\(sbD)")
let sbF = DesignPlan.statedBase(in:"a round plate with six 6 mm diameter holes and a Ø20 bore, 100 mm across and 5 mm thick")
precondition(sbF.width == 100 && sbF.height == 5, "\(sbF)")
let sbE = DesignPlan.statedBase(in:"a bracket with holes")
precondition(sbE.width == nil && sbE.length == nil && sbE.height == nil)
var sbPlan = DesignPlan(name:"Stand",material:nil,steps:[DesignPlan.Step(kind:.base,shape:.rectangle,width:30,length:20,height:2)])
sbPlan = sbPlan.sanitized(prompt:"A PLA phone stand base 90 × 70 × 6 mm")
precondition(sbPlan.steps[0].width == 90 && sbPlan.steps[0].length == 70 && sbPlan.steps[0].height == 6)
precondition(abs(sbPlan.features()!.steps.rebuild().volume-37800) < 1)
// Split line projected onto a curved face: an 8 × 8 square on a plane
// 20 above a lying cylinder (R 10, axis along Y) lands on the cylinder.
var spCyl = Feature(shape:.circle,plane:.front,center:P(0,0),width:20,height:20,offset:0); spCyl.depth = 40
var spLine = Feature(shape:.rectangle,plane:.top,center:P(0,-20),width:8,height:8,offset:20,depth:1); spLine.scribe = true; spLine.scribeProject = true
precondition(spLine.valid)
let spSegs = [spCyl,spLine].scribeLines()
precondition(spSegs.count >= 8 && spSegs.allSatisfy { s in [s.0,s.1].allSatisfy { abs(simd_length(SIMD2<Float>($0.x,$0.z))-10) < 0.15 && $0.z > 0 } }, "projected split \(spSegs.count)")
// Off the model: nothing lands.
var spMiss = spLine; spMiss.center = P(100,-20)
precondition([spCyl,spMiss].scribeLines().isEmpty)
var spWrapBad = spLine; spWrapBad.wrap = 10; precondition(!spWrapBad.valid)
// Projected emboss/deboss onto the same lying cylinder: 8 × 8, 1 mm,
// stands along the curved face's normal (≈ 64 mm³ added or removed).
let peBase = [spCyl].rebuild().volume
var peUp = Feature(shape:.rectangle,plane:.top,center:P(0,-20),width:8,height:8,offset:20,depth:1); peUp.embossProject = true
precondition(peUp.valid)
let peUpVol = [spCyl,peUp].rebuild().volume-peBase
precondition(abs(peUpVol-64) < 8, "projected emboss \(peUpVol)")
var peIn = peUp; peIn.cut = true; peIn.depth = -1
let peInVol = peBase-[spCyl,peIn].rebuild().volume
precondition(abs(peInVol-64) < 8, "projected deboss \(peInVol)")
let peTop = [spCyl,peUp].rebuild().bounds.high.z
precondition(abs(peTop-11) < 0.2, "raised to R+1 \(peTop)")
var peOff = peUp; peOff.center = P(100,-20)
precondition([spCyl,peOff].supported() == nil)
let peSaved = String(decoding:try! JSONEncoder().encode([spCyl,peUp].supported()!.steps),as:UTF8.self)
precondition(!peSaved.contains("tris"))
// Direction 2 curve: a Ø20 cylinder lofted from z 0 to 30, pulled through
// a 3D sketch that bulges the +X side out to x = 16 at mid-height. The end
// sections stay exact; the mid ring reaches the curve; volume grows.
var d2Curve = Feature(); d2Curve.uid = UUID(); d2Curve.sketch3D = [V(10,0,0),V(14,0,7.5),V(16,0,15),V(14,0,22.5),V(10,0,30)]
var d2Loft = Feature(shape:.circle,width:20,height:20,offset:0,loft:[LoftSection(Feature(shape:.circle,width:20,height:20,offset:30))])
d2Loft.uid = UUID()
let d2Plain = [d2Curve,d2Loft].rebuild()
d2Loft.guideRefs = [d2Curve.uid!]
precondition(d2Loft.valid)
let d2Faces = [d2Curve,d2Loft].rebuild()
let d2Mid: Float = d2Faces.flatMap(\.points).filter { abs($0.z-15) < 2 }.map(\.x).max() ?? 0
precondition(abs(d2Mid-16) < 0.6, "direction 2 bulge \(d2Mid)")
precondition(d2Faces.volume > d2Plain.volume+100, "volume \(d2Faces.volume) vs \(d2Plain.volume)")
let d2Ends = d2Faces.flatMap(\.points).filter { abs($0.z) < 1e-3 || abs($0.z-30) < 1e-3 }
precondition(d2Ends.allSatisfy { (p: V) -> Bool in simd_length(SIMD2<Float>(p.x,p.y)) < 10.01 }, "ends exact")
// The −X side is untouched.
let d2MidPts: [V] = d2Faces.flatMap(\.points).filter { abs($0.z-15) < 2 }
let d2MinX: Float = d2MidPts.map(\.x).min() ?? 0
precondition(abs(d2MinX+10) < 0.3, "−X side \(d2MinX)")
var d2After = d2Loft; d2After.guideRefs = [UUID()]
precondition([d2Curve,d2After].supported() == nil)
precondition(!String(decoding:try! JSONEncoder().encode([d2Curve,d2Loft].supported()!.steps),as:UTF8.self).contains("curves\":[["))
// Face fillet between a flat face and a cylinder (axis along the face's
// normal), revolved: section area r²(1−π/4) at centroid radius R ± 0.2234r.
let cfPlate = Feature(width:60,height:60,offset:0,depth:10)
let cfBoss = Feature(shape:.circle,width:20,height:20,offset:10,depth:10)
let cfBase = [cfPlate,cfBoss].rebuild().volume
func cfRing(_ z0:Float,_ z1:Float,_ r:Float = 10) -> [V] { (0..<48).flatMap { k -> [V] in let t = Float(k)/48*2*Float.pi; return [V(r*cos(t),r*sin(t),z0),V(r*cos(t),r*sin(t),z1)] } }
let cfSquare:(Float) -> [V] = { z in [V(-30,-30,z),V(30,-30,z),V(30,30,z),V(-30,30,z)] }
// Concave: plate top (z 10) to the boss side, R3: adds 2π·10.670·1.931.
let cfIn = FaceFillet.cylinderFeature(plane:cfSquare(10),planePick:V(20,0,10),planeNormal:V(0,0,1),cylinder:cfRing(10,20),cylinderPick:V(10,0,15),cylinderNormal:V(1,0,0),radius:3)!
let cfInAdded = [cfPlate,cfBoss,cfIn].rebuild().volume-cfBase
precondition(!cfIn.cut && abs(cfInAdded-129.5) < 4, "boss base fillet \(cfInAdded)")
// Convex: boss top (z 20) to its side, R2: removes 2π·9.553·0.858.
let cfTop = FaceFillet.cylinderFeature(plane:cfRing(20,20).map { $0*0.5+V(0,0,10) },planePick:V(3,0,20),planeNormal:V(0,0,1),cylinder:cfRing(10,20),cylinderPick:V(10,0,15),cylinderNormal:V(1,0,0),radius:2)!
let cfTopRemoved = cfBase-[cfPlate,cfBoss,cfTop].rebuild().volume
precondition(cfTop.cut && abs(cfTopRemoved-51.5) < 3, "boss top round \(cfTopRemoved)")
// Convex: a Ø20 hole's top edge in the plate, R2: removes 2π·10.447·0.858.
let cfHole = Feature(shape:.circle,width:20,height:20,offset:10,depth:-10,cut:true)
let cfHoleBase = [cfPlate,cfHole].rebuild().volume
let cfHoleRound = FaceFillet.cylinderFeature(plane:cfSquare(10),planePick:V(20,0,10),planeNormal:V(0,0,1),cylinder:cfRing(0,10),cylinderPick:V(10,0,5),cylinderNormal:V(-1,0,0),radius:2)!
let cfHoleRemoved = cfHoleBase-[cfPlate,cfHole,cfHoleRound].rebuild().volume
precondition(cfHoleRound.cut && abs(cfHoleRemoved-56.3) < 3, "hole round \(cfHoleRemoved)")
// A half cylinder (the +X side, as on a slot's round end): the fillet
// covers only that half, on that side.
let cfHalf = cfRing(10,20).filter { $0.x >= -1e-3 }
let cfHalfF = FaceFillet.cylinderFeature(plane:cfSquare(10),planePick:V(20,0,10),planeNormal:V(0,0,1),cylinder:cfHalf,cylinderPick:V(10,0,15),cylinderNormal:V(1,0,0),radius:3)!
let cfHalfSolid = [cfHalfF].rebuild()
precondition(abs(cfHalfSolid.volume-129.5/2) < 4, "half fillet volume \(cfHalfSolid.volume)")
precondition(cfHalfSolid.flatMap(\.points).allSatisfy { $0.x > -0.5 }, "half fillet on the +X side")
// Face fillet onto a cone: a boss drafted from Ø24 at the plate (z 10) to
// Ø16 at z 20. A wider corner (≈112°) holds less than the square one.
var cfCone = Feature(shape:.circle,width:24,height:24,offset:10,depth:10); cfCone.draft = atan(0.4)*180/Float.pi
let cfConeBase = [cfPlate,cfCone].rebuild().volume
let cfConeSide: [V] = (0..<48).flatMap { k -> [V] in let t = Float(k)/48*2*Float.pi; return [V(12*cos(t),12*sin(t),10),V(8*cos(t),8*sin(t),20)] }
let cfConeF = FaceFillet.cylinderFeature(plane:cfSquare(10),planePick:V(25,0,10),planeNormal:V(0,0,1),cylinder:cfConeSide,cylinderPick:V(10,0,15),cylinderNormal:normalize(V(1,0,0.4)),radius:3)!
let cfConeAdded = [cfPlate,cfCone,cfConeF].rebuild().volume-cfConeBase
// Corner 180−68.2=111.8°: area r²(cot(θ/2)−(π−θ)/2) with θ=111.8°.
let cfTheta: Float = (180-atan(2.5)*180/Float.pi)*Float.pi/180
let cfArea: Float = 9*(1/tan(cfTheta/2)-(Float.pi-cfTheta)/2)
precondition(!cfConeF.cut && abs(cfConeAdded/(2*Float.pi*12*cfArea)-1) < 0.1, "cone fillet \(cfConeAdded) vs \(2*Float.pi*12*cfArea)")
// Dragging a 3D spline handle tip: round trip to the same tip, strength
// from the tip's distance, untouched points stay automatic.
var shSpline = Feature(); shSpline.uid = UUID(); shSpline.sketch3D = [V(0,0,0),V(10,0,0),V(20,0,0)]; shSpline.sketch3DSpline = true
let shTips = shSpline.splineHandleTips!
precondition(shTips.count == 3 && abs(shTips[1].tip.x-20) < 1e-4, "automatic tip \(shTips[1].tip)")
let shDragged = shSpline.settingSplineTip(1,V(10,15,0))!
precondition(shDragged.valid && length(shDragged.splineHandleTips![1].tip-V(10,15,0)) < 1e-3)
precondition(abs(shDragged.sketch3DHandleWeights![1]-1.5) < 1e-4 && shDragged.sketch3DHandles![0] == .zero)
precondition((shDragged.anySweepPath?.points.map(\.y).max() ?? 0) > 1, "curve bends toward the handle")
precondition(shSpline.settingSplineTip(1,V(10,0,0)) == nil)
// Face fillet onto a tilted cylinder: a Ø20 pin leaning 30° on a plate.
// The swept mesh closes (positive volume), sits in the corner, and adds
// a bit more than the square pin's ring (the meeting curve is longer).
let tfAxis = normalize(V(sin(Float.pi/6),0,cos(Float.pi/6)))
var tfPin = Feature(shape:.circle,width:20,height:20,offset:0,depth:30)
tfPin.frame = Placement.basis(origin:V(0,0,10)-tfAxis*5,x:normalize(cross(V(0,1,0),tfAxis)),z:tfAxis)
let tfBase = [cfPlate,tfPin].rebuild().volume
let tfSide = [tfPin].rebuild().filter { abs(dot(normalize($0.normal),tfAxis)) < 0.05 }
let tfPick = V(0,0,10)+tfAxis*10/tfAxis.z+normalize(cross(V(0,1,0),tfAxis))*0+V(0,10,0)
let tfF = FaceFillet.tiltedFeature(plane:cfSquare(10),planePick:V(25,0,10),planeNormal:V(0,0,1),cylinder:tfSide.flatMap(\.points),cylinderNormals:tfSide.map(\.normal),cylinderPick:tfPick,cylinderNormal:V(0,1,0),radius:3)!
let tfOwn = [tfF].rebuild().volume
let tfAdded = [cfPlate,tfPin,tfF].rebuild().volume-tfBase
precondition(!tfF.cut && tfOwn > 129.5 && tfOwn < 260, "tilted fillet size \(tfOwn)")
precondition(tfAdded > 0.9*tfOwn-20 && tfAdded < tfOwn+1, "tilted fillet added \(tfAdded) of \(tfOwn)")
// Tilted cone: the same 30° lean, drafted Ø24 → Ø16 over 20 (a tapered
// pin). The fillet closes, merges cleanly and sits in the corner.
var tcPin = tfPin; tcPin.width = 24; tcPin.height = 24; tcPin.depth = 20; tcPin.draft = atan(0.2)*180/Float.pi
let tcBase = [cfPlate,tcPin].rebuild().volume
let tcAll = [tcPin].rebuild()
let tcSide = tcAll.filter { let d = abs(dot(normalize($0.normal),tfAxis)); return d > 0.05 && d < 0.9 }
let tcF = FaceFillet.tiltedFeature(plane:cfSquare(10),planePick:V(25,0,10),planeNormal:V(0,0,1),cylinder:tcSide.flatMap(\.points),cylinderNormals:tcSide.map(\.normal),cylinderPick:tcSide[0].points[0],cylinderNormal:tcSide[0].normal,radius:3)
precondition(tcF != nil, "tilted cone fillet")
let tcOwn = [tcF!].rebuild().volume
let tcAdded = [cfPlate,tcPin,tcF!].rebuild().volume-tcBase
precondition(!tcF!.cut && tcOwn > 100 && tcOwn < 400 && abs(tcAdded-tcOwn) < 0.1*tcOwn+5, "tilted cone \(tcOwn) added \(tcAdded)")
// Two cylinders: a Ø20 branch standing on a Ø40 pipe along X (a tee).
let ccMain = Feature(shape:.circle,plane:.right,width:40,height:40,offset:-40,depth:80)
let ccBranch = Feature(shape:.circle,width:20,height:20,offset:0,depth:30)
let ccBase = [ccMain,ccBranch].rebuild().volume
let ccA = [ccMain].rebuild().filter { abs(normalize($0.normal).x) < 0.05 }
let ccB = [ccBranch].rebuild().filter { abs(normalize($0.normal).z) < 0.05 }
let ccF = FaceFillet.cylindersFeature(a:ccA.flatMap(\.points),normalsA:ccA.map(\.normal),pickA:V(30,0,20),normalA:V(0,0,1),b:ccB.flatMap(\.points),normalsB:ccB.map(\.normal),pickB:V(10,0,25),normalB:V(1,0,0),radius:3)
precondition(ccF != nil && ccF!.cut == false, "tee fillet")
let ccOwn = [ccF!].rebuild().volume
let ccAdded = [ccMain,ccBranch,ccF!].rebuild().volume-ccBase
// 90° corner fore and aft, 120° at the sides: ≈ 2π·10·1.2 ≈ 75.
precondition(ccOwn > 65 && ccOwn < 90 && abs(ccAdded-ccOwn) < 0.1*ccOwn+5, "tee \(ccOwn) added \(ccAdded)")
// Same-size cylinders (a cross) are refused.
precondition(FaceFillet.cylindersFeature(a:ccA.flatMap(\.points),normalsA:ccA.map(\.normal),pickA:V(30,0,20),normalA:V(0,0,1),b:ccA.flatMap(\.points),normalsB:ccA.map(\.normal),pickB:V(30,0,20),normalB:V(0,0,1),radius:3) == nil)
// Helix: R10, pitch 5, 3 turns about Z; a Ø2 circle swept along it is a
// spring of volume π·1²·3·√((2π·10)²+5²) ≈ 594.
var hxCurve = Feature(); hxCurve.uid = UUID()
hxCurve.helix = Helix(center:.zero,axis:V(0,0,1),start:V(1,0,0),radius:10,pitch:5,turns:3)
hxCurve.sketch3D = hxCurve.helix!.controlPoints
precondition(hxCurve.valid && hxCurve.sketch3D!.count <= 200)
let hxPts = hxCurve.sketch3DPath!.points
precondition(length(hxPts.first!-V(10,0,0)) < 1e-4 && length(hxPts.last!-V(10,0,15)) < 1e-3, "helix ends")
precondition(hxPts.allSatisfy { abs(simd_length(SIMD2<Float>($0.x,$0.y))-10) < 1e-3 })
var hxProfile = Feature(shape:.circle,plane:.front,center:P(10,0),width:2,height:2,offset:0); hxProfile.uid = UUID()
var hxSpring = hxProfile; hxSpring.depth = 1
hxSpring.sweepPath = hxSpring.sweepPath(along:hxPts); hxSpring.pathRef = hxCurve.uid
let hxVol = [hxCurve,hxSpring].rebuild().volume
precondition(abs(hxVol-594) < 30, "spring volume \(hxVol)")
// Editing the helix re-runs the sweep (4 turns: 4/3 the volume).
var hxCurve4 = hxCurve; hxCurve4.helix!.turns = 4; hxCurve4.sketch3D = hxCurve4.helix!.controlPoints
let hxVol4 = [hxCurve4,hxSpring].rebuild().volume
precondition(abs(hxVol4/hxVol-4.0/3) < 0.05, "edited helix \(hxVol4)")
// Taper narrows the top; a flat spiral grows outwards by the pitch a turn.
var hxCone = hxCurve.helix!; hxCone.taper = -10
precondition(simd_length(SIMD2<Float>(hxCone.points.last!.x,hxCone.points.last!.y)) < 8)
var hxSpiral = hxCurve.helix!; hxSpiral.spiral = true
precondition(abs(hxSpiral.points.last!.z) < 1e-4 && abs(simd_length(SIMD2<Float>(hxSpiral.points.last!.x,hxSpiral.points.last!.y))-25) < 1e-3)
precondition(!Helix(center:.zero,axis:V(0,0,1),start:V(1,0,0),radius:10,pitch:0,turns:3).valid)
// Move/Copy Body: move the main body 30 along X and turn it 90° about Z;
// copy it as a second body; later features on the moved body follow it.
let mbBlock = Feature(width:20,height:10,offset:0,depth:5)
var mbMove = Feature(); mbMove.bodyMove = BodyMove(translation:V(30,0,0),axis:V(0,0,1),angle:90,pivot:.zero)
precondition(mbMove.valid && mbMove.treeKind == "Body-Move/Copy")
let mbMoved = [mbBlock,mbMove].rebuild()
let mbBounds = mbMoved.bounds
precondition(abs(mbMoved.volume-1000) < 1 && abs(mbBounds.low.x-25) < 1e-3 && abs(mbBounds.high.x-35) < 1e-3 && abs(mbBounds.high.y-10) < 1e-3, "moved \(mbBounds)")
var mbCopy = Feature(); mbCopy.uid = UUID(); mbCopy.body = mbCopy.uid
mbCopy.bodyMove = BodyMove(translation:V(0,40,0),copyOf:.primarySolid)
precondition(mbCopy.valid)
let mbBodies = [mbBlock,mbCopy].rebuildBodies()
precondition(mbBodies.ids.count == 2 && abs(mbBodies.faces.volume-2000) < 1, "copy \(mbBodies.ids.count) \(mbBodies.faces.volume)")
precondition(abs((mbBodies.solids[mbCopy.uid!] ?? []).bounds.low.y-35) < 1e-3)
var mbNoop = Feature(); mbNoop.bodyMove = BodyMove()
precondition(!mbNoop.valid)
// Mounting boss: Ø8 × 10 on a plate, Ø3 × 8 hole, four 4 × 6 × 1.2 gussets.
let mtPlate = Feature(width:40,height:40,offset:0,depth:5)
var mtBoss = Feature(shape:.circle,width:8,height:8,offset:5,depth:10)
let mtPlain = [mtPlate,mtBoss].rebuild().volume
mtBoss.mountingBoss = MountingBoss()
precondition(mtBoss.valid)
let mtVol = [mtPlate,mtBoss].rebuild().volume
// + gussets 4·(½·4.3·6·1.2) (minus the 0.3 inside the boss) − hole π·1.5²·8.
let mtExpect = mtPlain+4*(0.5*4*6*1.2)-Float.pi*2.25*8
precondition(abs(mtVol-mtExpect) < 6, "mounting boss \(mtVol) vs \(mtExpect)")
let mtTop = [mtPlate,mtBoss].rebuild().flatMap(\.points).filter { abs($0.z-15) < 1e-3 }
precondition(mtTop.contains { abs(simd_length(SIMD2<Float>($0.x,$0.y))-1.5) < 0.05 }, "hole at the top")
var mtBad = mtBoss; mtBad.mountingBoss!.hole = 9
precondition(!mtBad.valid)
// Snap hook on a plate top: beam 1.5 × 10 plus a 1 × 2 hook, 4 wide:
// (15 + 1) × 4 = 64 above the plate; the hook reaches x = 2.5.
let shPlate = Feature(width:40,height:40,offset:0,depth:5)
let shHook = SnapHook(base:V(0,0,5),up:V(0,0,1),facing:V(1,0,0)).feature()!
let shAdded = [shPlate,shHook].rebuild().volume-[shPlate].rebuild().volume
precondition(abs(shAdded-64) < 1, "snap hook \(shAdded)")
let snapPts: [V] = [shHook].rebuild().flatMap(\.points)
let snapMaxX: Float = snapPts.map(\.x).max() ?? 0
let snapMaxZ: Float = snapPts.map(\.z).max() ?? 0
let snapMaxY: Float = snapPts.map(\.y).max() ?? 0
precondition(abs(snapMaxX-2.5) < 1e-3 && abs(snapMaxZ-15) < 1e-3 && abs(snapMaxY-2) < 1e-3, "hook extents \(snapMaxX) \(snapMaxZ) \(snapMaxY)")
precondition(SnapHook(base:.zero,up:V(0,0,1),facing:V(1,0,0),hookHeight:12).feature() == nil)
// Delete Face: deleting a through hole's wall fills the hole (the plate's
// full volume again); deleting a pocket floor makes it a through hole.
let dfPlate = Feature(width:40,height:40,offset:0,depth:5)
let dfHole = Feature(shape:.circle,width:10,height:10,offset:5,depth:-5,cut:true)
var dfDel = Feature(); dfDel.deleteFace = DeleteFace(point:V(5,0,2.5),normal:V(-1,0,0))
precondition(dfDel.valid)
let dfFilled = [dfPlate,dfHole,dfDel].rebuild().volume
precondition(abs(dfFilled-8000) < 1, "hole filled \(dfFilled)")
let dfPocket = Feature(width:10,height:10,offset:5,depth:-2,cut:true)
var dfFloor = Feature(); dfFloor.deleteFace = DeleteFace(point:V(0,0,3),normal:V(0,0,1))
let dfThrough = [dfPlate,dfPocket,dfFloor].rebuild().volume
// The floor's opening is the pocket's rim, refilled flat at z 3 – the same
// solid: deleting a flat face and filling its flat opening is a no-op.
precondition(abs(dfThrough-(8000-200)) < 1, "pocket floor \(dfThrough)")
// A fillet-like curved face whose openings are not flat is refused.
var dfMiss = Feature(); dfMiss.deleteFace = DeleteFace(point:V(100,100,100),normal:V(0,0,1))
precondition([dfPlate,dfMiss].rebuildBodies().errors[1] != nil)
// Auxiliary view: a wedge (Front profile 20 long, 20 → 10 high, 8 deep)
// has one angled face; looking square onto it shows its true length √500.
var axWedge = Feature(plane:.front); axWedge.sketch = Sketch([P(0,0),P(20,0),P(20,10),P(0,20)]); axWedge.depth = 8
let axFaces = [axWedge].rebuild()
let axNormals = Projection.angledNormals(axFaces)
precondition(axNormals.count == 1, "angled faces \(axNormals)")
let axView = Projection.auxiliary(faces:axFaces,normal:axNormals[0])!
// The angled face's long edges show at true length (the whole part shows,
// so the view itself is wider).
// Its two 8 mm cross edges are √500 apart (collinear long edges merge with
// the bottom face's, so the gap between the cross edges is the check).
let axCross: [Float] = axView.strokes.filter { !$0.hidden && abs(simd_length($0.a-$0.b)-8) < 0.05 }.map { ($0.a.y+$0.b.y)/2 }
let axTrue = axCross.contains { a in axCross.contains { b in abs(a-b-sqrt(500)) < 0.05 } }
precondition(axView.view == .auxiliary && axTrue, "aux true length \(axCross)")
precondition(!DrawingView.allCases.contains(.auxiliary))
// Break view: a 200 × 20 bar with a Ø6 hole at each end; taking out the
// middle 60 % shortens the view but dimensions still read true.
let bvBar = Feature(width:200,height:20,offset:0,depth:10)
let bvHoles = [Feature(shape:.circle,center:P(-90,0),width:6,height:6,offset:10,depth:-10,cut:true),Feature(shape:.circle,center:P(90,0),width:6,height:6,offset:10,depth:-10,cut:true)]
let bvTop = Projection(.top,faces:([bvBar]+bvHoles).rebuild(),features:[bvBar]+bvHoles)
let bvBroken = bvTop.broken(from:bvTop.low.x+40,to:bvTop.low.x+160)!
precondition(bvBroken.size.x < 90 && abs(bvBroken.size.x+bvBroken.breakShift-200) < 1e-3, "broken size \(bvBroken.size.x)")
precondition(bvBroken.circles.count == bvTop.circles.count && bvBroken.circles.count >= 2)
let bvCenters = bvBroken.circles.map(\.center).sorted { $0.x < $1.x }
precondition(abs(bvBroken.trueLength(bvCenters.first!,bvCenters.last!)-180) < 0.01, "hole spacing across the break")
precondition(bvBroken.strokes.allSatisfy { $0.a.x <= bvBroken.high.x+1e-3 && $0.b.x <= bvBroken.high.x+1e-3 })
precondition(bvTop.broken(from:bvTop.low.x+1,to:bvTop.low.x+150) == nil)
var bvSheet = Drawing(name:"bar",views:[bvTop]); bvSheet.breakRange = [0.2,0.8]
precondition(bvSheet.shown[0].breakAt != nil && (try? bvSheet.pdf()) != nil)
// Broken-out section: a 40 × 40 × 20 block with a Ø10 pocket bored 15 in
// from the back (y 5 → 20) is hidden from the front (y −20); a window 30 deep reaches it.
let boBlock = Feature(width:40,height:40,offset:0,depth:20)
var boPocket = Feature(shape:.circle,plane:.front,center:P(0,10),width:10,height:10,offset:-20,depth:15,cut:true)
let boFaces = [boBlock,boPocket].rebuild()
precondition(abs(boFaces.volume-(32000-Float.pi*25*15)) < 30, "pocket \(boFaces.volume)")
let boPlain = Projection(.front,faces:boFaces)
let boView = Projection.brokenOut(faces:boFaces,x0:-12,z0:2,x1:12,z1:18,depth:30)!
precondition(!boView.hatch.isEmpty && boView.view == .front, "hatched floor")
let boHiddenBefore = boPlain.strokes.filter(\.hidden).count, boHiddenAfter = boView.strokes.filter(\.hidden).count
precondition(boHiddenAfter < boHiddenBefore, "pocket now visible \(boHiddenBefore) → \(boHiddenAfter)")
precondition(Projection.brokenOut(faces:boFaces,x0:100,z0:100,x1:110,z1:110,depth:5) == nil)
var boSheet = Drawing(name:"block",views:[boPlain]); boSheet.brokenOut = boView
precondition(boSheet.shown[0].hatch.count == boView.hatch.count && (try? boSheet.pdf()) != nil)
// USDZ: a stored zip whose one file (model.usda) starts on a 64-byte
// boundary, in millimetres with Z up (checked with usdchecker --arkit).
let uzData = [Feature(width:40,height:20,offset:0,depth:10)].rebuild().usdz(name:"Bracket 2")
let uzOffset = 30+Int(uzData[26])+(Int(uzData[27]) << 8)+Int(uzData[28])+(Int(uzData[29]) << 8)
precondition(uzData[0] == 0x50 && uzData[1] == 0x4b && uzOffset%64 == 0, "usdz alignment \(uzOffset)")
let uzText = String(decoding:uzData[uzOffset...].prefix(400),as:UTF8.self)
precondition(uzText.hasPrefix("#usda 1.0") && uzText.contains("metersPerUnit = 0.001") && uzText.contains("defaultPrim = \"Bracket_2\""))
// With an appearance on the boss: two meshes, the boss's material red;
// written out for usdchecker.
var uzColored = [Feature(width:40,height:20,offset:0,depth:10),Feature(shape:.circle,width:10,height:10,offset:10,depth:5)]
uzColored[1].appearance = V(1,0,0)
let uzColorData = uzColored.rebuild().usdz(name:"Colored",colors:uzColored.appearanceColors)
let uzColorOffset = 30+Int(uzColorData[26])+(Int(uzColorData[27]) << 8)+Int(uzColorData[28])+(Int(uzColorData[29]) << 8)
let uzColorText = String(decoding:uzColorData[uzColorOffset...],as:UTF8.self)
precondition(uzColorText.contains("def Mesh \"Body\"") && uzColorText.contains("def Mesh \"Body_1\"") && uzColorText.contains("diffuseColor = (1, 0, 0)"), "colored usdz")
try? uzColorData.write(to:URL(fileURLWithPath:"/tmp/MeshWorksColored.usdz"))
// 3MF with the same appearance: a base-material palette (default + red),
// and only the boss's triangles point at the red entry.
let tmColor = uzColored.rebuild()
let tmData = tmColor.threeMF(name:"Colored",colors:uzColored.appearanceColors)
let tmText = String(decoding:tmData,as:UTF8.self)
precondition(tmText.contains("<base name=\"Appearance 1\" displaycolor=\"#FF0000\"/>") && tmText.contains("pid=\"2\" pindex=\"0\""), "3mf palette")
let tmRed = tmText.components(separatedBy:"p1=\"1\"").count-1
let tmAll = tmText.components(separatedBy:"<triangle ").count-1
let tmMesh = IndexedMesh(tmColor)
precondition(tmMesh.triangleFaces.count == tmMesh.triangles.count && tmRed > 0 && tmRed < tmAll, "red \(tmRed) of \(tmAll)")
precondition(!String(decoding:tmColor.threeMF(),as:UTF8.self).contains("basematerials"))
// 3MF keeps its unpadded entries.
precondition(Int([Feature(width:4,height:4,depth:4)].rebuild().threeMF()[28]) == 0)
// Split body: a 40 × 20 × 10 block cut at x = 10 makes two bodies of
// 6000 and 2000; later features can target either.
let spBlock = Feature(width:40,height:20,offset:0,depth:10)
var spSplit = Feature(); spSplit.uid = UUID(); spSplit.body = spSplit.uid
spSplit.splitBody = SplitBody(point:V(10,0,0),normal:V(1,0,0),source:.primarySolid)
precondition(spSplit.valid)
let spBodies = [spBlock,spSplit].rebuildBodies()
let spMain = (spBodies.solids[.primarySolid] ?? []).volume, spNew = (spBodies.solids[spSplit.uid!] ?? []).volume
precondition(spBodies.ids.count == 2 && abs(spMain-6000) < 1 && abs(spNew-2000) < 1, "split \(spMain) \(spNew)")
precondition((spBodies.solids[spSplit.uid!] ?? []).bounds.low.x > 9.99)
var splitMiss = spSplit; splitMiss.splitBody!.point = V(100,0,0)
precondition([spBlock,splitMiss].rebuildBodies().errors[1] != nil)
// Filled surface: a 20 × 20 square boundary whose sides rise and fall
// (z = 3·sin) gets a smooth patch through it: it meets the boundary, stays
// within its heights (a harmonic patch), and a flat square fills flat.
let fsLoop: [V] = (0..<80).map { k -> V in
    let t = Float(k)/80*4, side = Int(t), f = t-Float(side)
    let p: P = [P(-10+20*f,-10),P(10,-10+20*f),P(10-20*f,10),P(-10,10-20*f)][side]
    return V(p.x,p.y,3*sin(f*Float.pi)*(side%2 == 0 ? 1 : -1))
}
let fsTris = FilledSurface.triangles(boundary:fsLoop)!
let fsPts = fsTris.flatMap { $0 }
let fsZ: [Float] = fsPts.map(\.z)
precondition((fsZ.max() ?? 9) <= 3.01 && (fsZ.min() ?? -9) >= -3.01, "harmonic bounds")
precondition(fsLoop.allSatisfy { b in fsPts.contains { length($0-b) < 0.6 } }, "meets the boundary")
var fsStep = Feature(); fsStep.surfaceMesh = fsTris
precondition(fsStep.valid)
let fsFlat = FilledSurface.triangles(boundary:[V(0,0,5),V(10,0,5),V(10,10,5),V(0,10,5)])!
precondition(fsFlat.allSatisfy { $0.allSatisfy { abs($0.z-5) < 1e-3 } })
let fsArea: Float = fsFlat.reduce(0) { $0+length(cross($1[1]-$1[0],$1[2]-$1[0]))/2 }
precondition(abs(fsArea-100) < 0.5, "flat fill area \(fsArea)")
// A non-star outline (a C shape) is refused.
precondition(FilledSurface.triangles(boundary:[V(0,0,0),V(10,0,0),V(10,2,0),V(2,2,0),V(2,8,0),V(10,8,0),V(10,10,0),V(0,10,0)]) == nil)
// Ruled surface: a 30 mm line along X, ribbon square to Z, 10 wide: a
// 300 mm² strip in the XY plane; tapered 90° from Z is the same strip.
let rsPerp = RuledSurface.triangles(path:[V(0,0,0),V(15,0,0),V(30,0,0)],vector:V(0,0,1),width:10)!
let rsArea: Float = rsPerp.reduce(0) { $0+length(cross($1[1]-$1[0],$1[2]-$1[0]))/2 }
precondition(abs(rsArea-300) < 1e-2 && rsPerp.allSatisfy { $0.allSatisfy { abs($0.z) < 1e-5 } }, "ruled \(rsArea)")
let rsUp = RuledSurface.triangles(path:[V(0,0,0),V(30,0,0)],vector:V(0,0,1),width:10,taper:0)!
precondition(rsUp.flatMap { $0 }.map(\.z).max()! > 9.99)
precondition(RuledSurface.triangles(path:[V(0,0,0),V(0,0,10)],vector:V(0,0,1),width:5) == nil)
// Intersection curve: a 40 × 20 × 10 block with a Ø10 through hole, cut by
// the plane z = 5: an outer loop of 120 and the hole's loop (~31.4).
let icFaces = [Feature(width:40,height:20,offset:0,depth:10),Feature(shape:.circle,width:10,height:10,offset:10,depth:-10,cut:true)].rebuild()
let icLoops = icFaces.intersectionLoops(point:V(0,0,5),normal:V(0,0,1))
func icLength(_ l:[V]) -> Float { zip(l,l.dropFirst()).reduce(0) { $0+length($1.1-$1.0) } }
precondition(icLoops.count == 2 && abs(icLength(icLoops[0])-120) < 0.1 && abs(icLength(icLoops[1])-31.4) < 0.5, "loops \(icLoops.map(icLength))")
precondition(icLoops.allSatisfy { $0.count <= 200 && $0.allSatisfy { abs($0.z-5) < 1e-4 } && length($0.first!-$0.last!) < 1e-2 })
var icSketch = Feature(); icSketch.sketch3D = icLoops[0]
precondition(icSketch.valid)
precondition(icFaces.intersectionLoops(point:V(0,0,50),normal:V(0,0,1)).isEmpty)
// Projected curve: a 10 × 10 square sketch at z = 30 projected down onto
// an R20 drum lying along X lands on the drum (radius 20 from its axis).
let pcDrum = [Feature(shape:.circle,plane:.right,width:40,height:40,offset:-20,depth:40)].rebuild()
var pcSketch = Feature(width:10,height:10,offset:30); pcSketch.sketchOnly = true
let pcPts = pcSketch.projectedCurve(onto:pcDrum)!
precondition(pcPts.count > 20 && pcPts.allSatisfy { abs(simd_length(SIMD2<Float>($0.y,$0.z))-20) < 0.3 }, "on the drum")
var pcStep = Feature(); pcStep.sketch3D = pcPts
precondition(pcStep.valid)
var pcOff = pcSketch; pcOff.center = P(200,0)
precondition(pcOff.projectedCurve(onto:pcDrum) == nil)
// Insert part: another part's solid (a drilled plate) joins as its own body
// with the same volume, alongside this part's main body.
let ipOther = [Feature(width:30,height:20,offset:0,depth:5),Feature(shape:.circle,width:6,height:6,offset:5,depth:-5,cut:true)]
let ipInserted = Feature.insertedPart(ipOther,name:"Plate")!
let ipHere = [Feature(width:10,height:10,offset:20,depth:10),ipInserted].rebuildBodies()
precondition(ipHere.ids.count == 2 && abs((ipHere.solids[ipInserted.uid!] ?? []).volume-ipOther.rebuild().volume) < 0.5, "inserted body")
precondition(Feature.insertedPart([],name:"Empty") == nil)
// Save bodies: the split block's two bodies become two parts whose
// volumes add up to the original; written to a scratch folder and read back.
let sbParts = [spBlock,spSplit].savedBodies(name:"Block")
precondition(sbParts.count == 2 && sbParts[0].name == "Block - Body 1", "\(sbParts.map(\.name))")
precondition(abs(sbParts.map { $0.steps.rebuild().volume }.reduce(0,+)-8000) < 1)
let sbDir = FileManager.default.temporaryDirectory.appendingPathComponent("MeshWorksSaveBodies-\(UUID().uuidString)")
try FileManager.default.createDirectory(at:sbDir,withIntermediateDirectories:true)
let sbStore = ProjectStore(directory:sbDir)
let sbURL = try sbStore.save(sbParts[1].steps,named:sbParts[1].name)
let sbURL2 = try sbStore.save(sbParts[1].steps,named:sbParts[1].name)
precondition(sbURL != sbURL2 && sbURL2.lastPathComponent.hasPrefix("Block - Body 2 2"))
let sbBack = try JSONDecoder().decode([Feature].self,from:Data(contentsOf:sbURL))
precondition(abs(sbBack.rebuild().volume-2000) < 1)
try? FileManager.default.removeItem(at:sbDir)
precondition([Feature(width:4,height:4,depth:4)].savedBodies(name:"One").count == 1)
// Body mates (the screenshot case): a 60 × 40 × 2 plate with a Ø10 hole,
// and a separate Ø20 boss (Ø10 bore, 10 tall) floating 8 above it and off to
// the side. Concentric bore→hole, then its bottom coincident with the plate
// top, seats the boss on the plate over the hole.
let bmPlate = Feature(width:60,height:40,offset:0,depth:2)
let bmHole = Feature(shape:.circle,width:10,height:10,offset:2,depth:-2,cut:true)
var bmBoss = Feature(shape:.circle,width:20,height:20,offset:10,depth:10); bmBoss.center = P(7,-4)
bmBoss.uid = UUID(); bmBoss.body = bmBoss.uid
var bmBore = Feature(shape:.circle,width:10,height:10,offset:20,depth:-10,cut:true); bmBore.center = P(7,-4); bmBore.body = bmBoss.uid
var bmPart = [bmPlate,bmHole,bmBoss,bmBore]
func bmFaces(_ part:[Feature]) -> [Face] { part.rebuildBodies().faces }
func bmStart(_ faces:[Face],_ hit:V,_ normal:V) -> Int {
    faces.indices.filter { dot(normalize(faces[$0].normal),normal) > 0.99 && abs(dot(hit-faces[$0].points[0],normalize(faces[$0].normal))) < 1e-3 }
        .min { length(faces[$0].points.reduce(V.zero,+)/Float(faces[$0].points.count)-hit) < length(faces[$1].points.reduce(V.zero,+)/Float(faces[$1].points.count)-hit) }!
}
// Bore wall facing +X (inside the bore, the wall at x = 7-5 faces +X).
var bmFacesNow = bmFaces(bmPart)
let bmBoreHit = V(2,-4,15), bmHoleHit = V(-5,0,1)
let bmBorePick = BodyMate.pick(bmFacesNow,start:bmStart(bmFacesNow,bmBoreHit,V(1,0,0)),hit:bmBoreHit)
let bmHolePick = BodyMate.pick(bmFacesNow,start:bmStart(bmFacesNow,bmHoleHit,V(1,0,0)),hit:bmHoleHit)
precondition(bmBorePick.isCylinder && bmHolePick.isCylinder && abs(bmBorePick.radius!-5) < 0.2, "cylinder picks")
precondition(BodyMate.kinds(bmBorePick,bmHolePick) == [.concentric])
let bmConc = BodyMate.move(bmBorePick,to:bmHolePick,kind:.concentric)!
precondition(abs(bmConc.translation.x+7) < 0.1 && abs(bmConc.translation.y-4) < 0.1 && abs(bmConc.translation.z) < 1e-3 && bmConc.angle == 0, "concentric \(bmConc)")
var bmStep1 = Feature(); bmStep1.uid = UUID(); bmStep1.body = bmBoss.uid; bmStep1.bodyMove = bmConc
bmPart.append(bmStep1)
// Boss bottom (z = 10, facing down) coincident with the plate top (z = 2).
bmFacesNow = bmFaces(bmPart)
let bmBottomHit = V(0,8,10), bmTopHit = V(20,10,2)
let bmBottom = BodyMate.pick(bmFacesNow,start:bmStart(bmFacesNow,bmBottomHit,V(0,0,-1)),hit:bmBottomHit)
let bmTop = BodyMate.pick(bmFacesNow,start:bmStart(bmFacesNow,bmTopHit,V(0,0,1)),hit:bmTopHit)
precondition(!bmBottom.isCylinder && !bmTop.isCylinder && BodyMate.kinds(bmBottom,bmTop) == [.coincident,.distance,.parallel,.perpendicular,.angle])
let bmCoin = BodyMate.move(bmBottom,to:bmTop,kind:.coincident)!
precondition(abs(bmCoin.translation.z+8) < 1e-3 && abs(bmCoin.translation.x) < 1e-3 && bmCoin.angle == 0, "coincident \(bmCoin)")
var bmStep2 = Feature(); bmStep2.uid = UUID(); bmStep2.body = bmBoss.uid; bmStep2.bodyMove = bmCoin
bmPart.append(bmStep2)
let bmBossNow = bmPart.rebuildBodies().solids[bmBoss.uid!]!.bounds
precondition(abs(bmBossNow.low.z-2) < 1e-3 && abs(bmBossNow.low.x+10) < 0.1 && abs(bmBossNow.low.y+10) < 0.1, "seated \(bmBossNow)")
// Already mated: nothing to do.
bmFacesNow = bmFaces(bmPart)
let bmBottom2 = BodyMate.pick(bmFacesNow,start:bmStart(bmFacesNow,V(0,8,2),V(0,0,-1)),hit:V(0,8,2))
precondition(BodyMate.move(bmBottom2,to:bmTop,kind:.coincident) == nil)
// Distance 3 lifts it 3 off; plane-to-cylinder pairs are refused.
precondition(abs(BodyMate.move(bmBottom2,to:bmTop,kind:.distance,distance:3)!.translation.z-3) < 1e-3)
precondition(BodyMate.kinds(bmBorePick,bmTop) == [.tangent] && BodyMate.kinds(bmTop,bmBorePick).isEmpty && BodyMate.move(bmBorePick,to:bmTop,kind:.coincident) == nil)
// A tilted face: a side wall (facing +X) coincident with the plate top turns 90°.
let bmSide = BodyMate.Pick(point:V(10,0,15),normal:V(1,0,0))
let bmTurn = BodyMate.move(bmSide,to:bmTop,kind:.coincident)!
precondition(abs(bmTurn.angle-90) < 1e-3)
let bmTurned = bmTurn.apply(V(10,0,15)+V(1,0,0))-bmTurn.apply(V(10,0,15))
precondition(abs(bmTurned.z+1) < 1e-4 && abs(bmTurn.apply(V(10,0,15)).z-2) < 1e-4, "turned face lands on the plate, facing down")
// Same-body mate: a boss extruded into the plate's own body, floating
// and off-centre. Concentric (its outside to the plate hole) then
// coincident (bottom to plate top) moves the boss step itself; the
// result is one body with the boss seated over the hole.
var sbmBoss = Feature(shape:.circle,width:20,height:20,offset:10,depth:10); sbmBoss.center = P(7,-4)
var sbmPart = [bmPlate,bmHole,sbmBoss]
var sbmFaces = sbmPart.rebuild()
let sbmSideHit = V(17,-4,15), sbmHoleHit = V(-5,0,1)
let sbmSide = BodyMate.pick(sbmFaces,start:bmStart(sbmFaces,sbmSideHit,V(1,0,0)),hit:sbmSideHit)
let sbmHole = BodyMate.pick(sbmFaces,start:bmStart(sbmFaces,sbmHoleHit,V(1,0,0)),hit:sbmHoleHit)
precondition(BodyMate.movableStep(sbmPart,index:2) == 2 && BodyMate.movableStep(sbmPart,index:0) == 0)
sbmPart[2] = BodyMate.moved(sbmPart[2],by:BodyMate.move(sbmSide,to:sbmHole,kind:.concentric)!)
sbmFaces = sbmPart.rebuild()
let sbmBottomHit = V(0,8,10), sbmTopHit = V(20,10,2)
let sbmBottom = BodyMate.pick(sbmFaces,start:bmStart(sbmFaces,sbmBottomHit,V(0,0,-1)),hit:sbmBottomHit)
let sbmTop = BodyMate.pick(sbmFaces,start:bmStart(sbmFaces,sbmTopHit,V(0,0,1)),hit:sbmTopHit)
sbmPart[2] = BodyMate.moved(sbmPart[2],by:BodyMate.move(sbmBottom,to:sbmTop,kind:.coincident)!)
precondition(sbmPart[2].valid)
let sbmResult = sbmPart.rebuildBodies()
let sbmBounds = sbmPart.rebuild().bounds
precondition(sbmResult.ids.count == 1 && abs(sbmBounds.high.z-12) < 1e-3, "boss top at 12: \(sbmBounds)")
// The boss covers the hole now: volume = plate − hole + boss (Ø20 × 10).
let sbmExpected = 60*40*2-Float.pi*25*2+Float.pi*100*10
precondition(abs(sbmPart.rebuild().volume-sbmExpected) < 15, "seated volume \(sbmPart.rebuild().volume) vs \(sbmExpected)")
// A step attached to a face can't be moved this way.
var sbmAttached = sbmPart; sbmAttached[2].support = FaceLink(parent:UUID(),instance:0,surface:.end)
precondition(BodyMate.movableStep(sbmAttached,index:2) == nil)
// Perpendicular, Angle and Tangent mates.
let bmPerp = BodyMate.move(BodyMate.Pick(point:V(0,0,5),normal:V(0,0,1)),to:bmTop,kind:.perpendicular)!
precondition(abs(bmPerp.angle-90) < 1e-3 && abs(dot(bmPerp.apply(V(0,0,6))-bmPerp.apply(V(0,0,5)),V(0,0,1))) < 1e-4)
let bmAng = BodyMate.move(BodyMate.Pick(point:.zero,normal:V(1,0,0)),to:bmTop,kind:.angle,distance:30)!
let bmAngN = normalize(bmAng.apply(V(1,0,0))-bmAng.apply(.zero))
precondition(abs(dot(bmAngN,V(0,0,1))-cos(Float.pi/6)) < 1e-3, "angle 30")
precondition(BodyMate.move(BodyMate.Pick(point:.zero,normal:V(1,0,0)),to:bmTop,kind:.angle,distance:200) == nil)
// An R5 pin standing up (axis Z through (30,0)) laid on the plate top (z = 2):
// its axis turns flat and sits 5 above the top.
let bmPin = BodyMate.Pick(point:V(35,0,10),normal:V(1,0,0),axis:V(0,0,1),center:V(30,0,10),radius:5)
precondition(BodyMate.kinds(bmPin,bmTop) == [.tangent] && BodyMate.kinds(bmTop,bmPin).isEmpty)
let bmTan = BodyMate.move(bmPin,to:bmTop,kind:.tangent)!
let bmTanAxis = bmTan.apply(V(30,0,11))-bmTan.apply(V(30,0,10))
precondition(abs(bmTanAxis.z) < 1e-4 && abs(bmTan.apply(V(30,0,10)).z-7) < 1e-3, "tangent \(bmTan)")
// Move face (push/pull): a 40 × 20 × 10 block's top pulled 5 → 12000,
// pushed 3 → 5600; its +X side pulled 2 → 8400. A drilled plate's top
// pulled 3 keeps the hole (adds (area − hole) × 3).
let mfBlock = [Feature(width:40,height:20,offset:0,depth:10)]
func mfVolume(_ base:[Feature],_ p:V,_ n:V,_ d:Float) -> Float {
    var step = Feature(); step.moveFace = MoveFace(point:p,normal:n,distance:d)
    precondition(step.valid)
    let r = (base+[step]).rebuildBodies()
    precondition(r.errors[base.count] == nil, "move face error")
    return r.faces.volume
}
let mfUp = mfVolume(mfBlock,V(5,5,10),V(0,0,1),5), mfDown = mfVolume(mfBlock,V(5,5,10),V(0,0,1),-3), mfSide = mfVolume(mfBlock,V(20,0,5),V(1,0,0),2)
precondition(abs(mfUp-12000) < 1 && abs(mfDown-5600) < 1 && abs(mfSide-8400) < 1, "move face \(mfUp) \(mfDown) \(mfSide)")
let mfPlate = [Feature(width:60,height:40,offset:0,depth:2),Feature(shape:.circle,width:10,height:10,offset:2,depth:-2,cut:true)]
let mfPlateUp = mfVolume(mfPlate,V(20,10,2),V(0,0,1),3)
let mfPlateWant = mfPlate.rebuild().volume+(2400-Float.pi*25)*3
precondition(abs(mfPlateUp-mfPlateWant) < 5, "plate pull \(mfPlateUp) vs \(mfPlateWant)")
var mfCurved = Feature(); mfCurved.moveFace = MoveFace(point:V(5,0,5),normal:V(1,0,0),distance:2)
precondition([Feature(shape:.circle,width:10,height:10,offset:0,depth:10),mfCurved].rebuildBodies().errors[1] != nil)
// Replace face: the block's top (z = 10) onto a face plane at z = 14 is a
// 4 mm pull; non-parallel or in-line faces are refused.
let rfMove = MoveFace.replacing(point:V(0,0,10),normal:V(0,0,1),onto:V(50,50,14),targetNormal:V(0,0,-1))!
precondition(abs(rfMove.distance-4) < 1e-5)
precondition(MoveFace.replacing(point:V(0,0,10),normal:V(0,0,1),onto:V(0,0,14),targetNormal:V(1,0,0)) == nil)
precondition(MoveFace.replacing(point:V(0,0,10),normal:V(0,0,1),onto:V(9,9,10),targetNormal:V(0,0,1)) == nil)
// Appearance: a feature's colour is saved and reported by step index; body
// appearance colours every step of that body only; out-of-range is clamped.
var apPart = [Feature(width:40,height:20,depth:10),bmBoss]
apPart[0].appearance = V(1,0,0)
let apBack = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(apPart))
precondition(apBack.appearanceColors == [0:V(1,0,0)])
let apBody = apPart.settingBodyAppearance(bmBoss.uid!,V(0,0,1))
precondition(apBody.appearanceColors == [0:V(1,0,0),1:V(0,0,1)])
precondition(apBody.settingBodyAppearance(.primarySolid,nil).appearanceColors == [1:V(0,0,1)])
var apWild = apPart; apWild[0].appearance = V(2,-1,0.5)
precondition(apWild.appearanceColors[0] == V(1,0,0.5))
precondition(Appearance.presets.count == 12 && Appearance.presets.allSatisfy { $0.color.max() <= 1 && $0.color.min() >= 0 })
// Planar surface: a 40 × 20 rectangle sketch at z = 7 fills 800 mm² on
// z = 7 facing +Z; a Ø10 circle on the front plane fills ~78.5 facing −Y.
var psRect = Feature(width:40,height:20,offset:7); psRect.sketchOnly = true
let psTris = psRect.planarSurface()!
let psArea: Float = psTris.reduce(0) { $0+length(cross($1[1]-$1[0],$1[2]-$1[0]))/2 }
precondition(abs(psArea-800) < 0.1 && psTris.allSatisfy { $0.allSatisfy { abs($0.z-7) < 1e-4 } && cross($0[1]-$0[0],$0[2]-$0[0]).z > 0 }, "planar \(psArea)")
var psCircle = Feature(shape:.circle,plane:.front,width:10,height:10); psCircle.sketchOnly = true
let psCircleTris = psCircle.planarSurface()!
let psCircleArea: Float = psCircleTris.reduce(0) { $0+length(cross($1[1]-$1[0],$1[2]-$1[0]))/2 }
let psCircleN = normalize(cross(psCircleTris[0][1]-psCircleTris[0][0],psCircleTris[0][2]-psCircleTris[0][0]))
precondition(abs(psCircleArea-78.5) < 1.5 && abs(dot(psCircleN,normalize(psCircle.direction(V(0,0,1))))-1) < 1e-3, "planar circle \(psCircleArea)")
var psStep = Feature(); psStep.surfaceMesh = psTris
precondition(psStep.valid)
// Body tools on a 10 × 10 × 10 block centred at (20,0): mirror across
// x = 0 merged (2000) or as a new body; linear ×3 at 15 along X merged
// (3000); circular ×4 at 90° about Z (4000); delete empties it.
var btBlock = Feature(width:10,height:10,offset:0,depth:10); btBlock.center = P(20,0)
func btRun(_ op:BodyOp,newBody:Bool) -> BodyResult {
    var step = Feature(); step.uid = UUID(); step.bodyOp = op
    if newBody { step.body = step.uid }
    precondition(step.valid)
    return [btBlock,step].rebuildBodies()
}
let btMirror = btRun(BodyOp(kind:.mirror,source:.primarySolid,direction:V(1,0,0)),newBody:false)
precondition(abs(btMirror.faces.volume-2000) < 1 && btMirror.ids.count == 1, "mirror merged \(btMirror.faces.volume)")
let btMirrorNew = btRun(BodyOp(kind:.mirror,source:.primarySolid,direction:V(1,0,0)),newBody:true)
precondition(btMirrorNew.ids.count == 2 && abs((btMirrorNew.solids[btMirrorNew.ids[1]] ?? []).bounds.high.x+15) < 1e-3)
let btLinear = btRun(BodyOp(kind:.linear,source:.primarySolid,direction:V(1,0,0),count:3,spacing:15),newBody:false)
precondition(abs(btLinear.faces.volume-3000) < 1 && abs(btLinear.faces.bounds.high.x-55) < 1e-3, "linear \(btLinear.faces.volume)")
let btCircular = btRun(BodyOp(kind:.circular,source:.primarySolid,count:4,spacing:90),newBody:false)
precondition(abs(btCircular.faces.volume-4000) < 1 && abs(btCircular.faces.bounds.low.y+25) < 1e-3, "circular \(btCircular.faces.volume)")
let btDelete = btRun(BodyOp(kind:.delete,source:.primarySolid),newBody:false)
precondition(btDelete.faces.isEmpty)
precondition(!BodyOp(kind:.linear,source:.primarySolid,count:1).valid && !BodyOp(kind:.circular,source:.primarySolid,spacing:400).valid)
// Scale body: the cube ×2 about its centre → 8000, still centred at (20,0,5);
// (1,1,3) about the origin → 3000, top at z = 30. Zero or negative refused.
var btScale = BodyOp(kind:.scale,source:.primarySolid); btScale.factors = V(2,2,2); btScale.aboutCentre = true
let btScaled = btRun(btScale,newBody:false).faces
let btScaledMid = (btScaled.bounds.low+btScaled.bounds.high)/2
precondition(abs(btScaled.volume-8000) < 1 && length(btScaledMid-V(20,0,5)) < 1e-3, "scale \(btScaled.volume)")
var btStretch = BodyOp(kind:.scale,source:.primarySolid); btStretch.factors = V(1,1,3)
let btStretched = btRun(btStretch,newBody:false).faces
precondition(abs(btStretched.volume-3000) < 1 && abs(btStretched.bounds.high.z-30) < 1e-3)
var btBadScale = btStretch; btBadScale.factors = V(1,0,1)
precondition(!btBadScale.valid)
// Table driven pattern rows.
precondition(PatternTable.parse("20, 0; 0, 15\n20 15") == [P(20,0),P(0,15),P(20,15)])
precondition(PatternTable.parse("20") == nil && PatternTable.parse("a, b") == nil && PatternTable.parse(" ; ") == nil)
// Body names agree everywhere: the main body and a new body are "Body 1"
// and "Body 2" both in bodies(before:) (the Combine panel) and in the
// layout names (tree menu, editor captions).
var bnNew = Feature(width:10,height:10,offset:20,depth:5); bnNew.uid = UUID(); bnNew.body = bnNew.uid
let bnPart = [Feature(width:30,height:20,depth:5),bnNew]
let bnNames = bnPart.bodies(before:nil)
precondition(bnNames.map(\.name) == bnNames.map { bnPart.bodyLayout.name($0.id) } && bnNames.map(\.name) == ["Body 1","Body 2"], "\(bnNames.map(\.name))")
// Ellipse profile: 40 × 20, extruded 10 → π·20·10·10 (72-sided: 6275);
// its sketch round-trips and it can be cut.
let elSolid = [Feature(shape:.ellipse,width:40,height:20,depth:10)].rebuild()
precondition(abs(elSolid.volume-6275) < 3 && abs(elSolid.bounds.high.x-20) < 1e-3 && abs(elSolid.bounds.high.y-10) < 0.01, "ellipse \(elSolid.volume)")
precondition(Feature(shape:.ellipse,width:40,height:20).placedSketch?.points.count == 72)
let elCut = [Feature(width:60,height:40,depth:10),Feature(shape:.ellipse,width:40,height:20,offset:10,depth:-10,cut:true)].rebuild()
precondition(abs(elCut.volume-(24000-6275)) < 5, "ellipse cut \(elCut.volume)")
// Sensors: a 40 × 20 × 10 aluminium block (2.70 g/cm³) is 21.6 g; a mass
// sensor above 20 g alerts, below 20 g doesn't; volume, area and size X
// read 8000, 2800 and 40. Sensors add no geometry; no material → no mass.
var snBlock = Feature(width:40,height:20,depth:10); snBlock.material = SolidMaterial.samples[0]
var snMass = Feature(); snMass.uid = UUID(); snMass.sensor = Sensor(kind:.mass,limit:20)
precondition(snMass.valid && snMass.isReference)
let snPart = [snBlock,snMass]
precondition(abs(snPart.rebuild().volume-8000) < 0.5, "sensor adds no geometry")
let snStatus = snPart.sensorStatus[1]!
precondition(snStatus.alert && snStatus.text.hasPrefix("21.6 g"), snStatus.text)
precondition(!Sensor(kind:.mass,above:false,limit:20).alerts(Sensor(kind:.mass,limit:20).value(snPart)!))
precondition(abs(Sensor(kind:.volume,limit:0).value(snPart)!-8000) < 0.5 && abs(Sensor(kind:.area,limit:0).value(snPart)!-2800) < 0.5 && abs(Sensor(kind:.sizeX,limit:0).value(snPart)!-40) < 1e-3)
precondition(Sensor(kind:.mass,limit:1).value([Feature(width:4,height:4,depth:4)]) == nil)
let snBack = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(snPart))
precondition(snBack[1].sensor == snMass.sensor)
precondition(snMass.treeKind == "Sensor-Mass")
// Drawing BOM + balloons: base + 2 pins → 2 rows (Pin ×2), one balloon
// per row on the iso view, outside the view; 1 page. 10 distinct parts →
// 8 rows on the sheet and a second BOM sheet.
var bomPin2 = pin; bomPin2.id = UUID(); bomPin2.placement.translation.x += 30
let bomAssy = Assembly(parts:[base,pin,bomPin2])
let bomRows = bomAssy.bomItems()
precondition(bomRows.map(\.quantity) == [1,2] && bomRows[1].name == "Pin" && bomRows[1].anchors.count == 2 && bomRows.map(\.item) == [1,2], "\(bomRows)")
var bomSheet = Drawing(name:"Assy",views:DrawingView.allCases.prefix(4).map { Projection($0,faces:bomAssy.rebuild()) })
bomSheet.bom = bomRows
let bomBalloons = bomSheet.balloonPlacements()
precondition(bomBalloons.count == 2 && Set(bomBalloons.map(\.item)) == [1,2] && length(bomBalloons[0].center-bomBalloons[1].center) >= 7.9)
let bomPDF = try bomSheet.pdf()
try? bomPDF.write(to:URL(fileURLWithPath:"/tmp/MeshWorksBOM.pdf"))
precondition(CGPDFDocument(CGDataProvider(data:bomPDF as CFData)!)?.numberOfPages == 1)
bomSheet.bom = (1...10).map { Drawing.BOMItem(item:$0,name:"Part \($0)",quantity:1,anchors:[]) }
let bomLong = try bomSheet.pdf()
precondition(CGPDFDocument(CGDataProvider(data:bomLong as CFData)!)?.numberOfPages == 2)
bomSheet.showsBOM = false
let bomOff = try bomSheet.pdf()
precondition(CGPDFDocument(CGDataProvider(data:bomOff as CFData)!)?.numberOfPages == 1)
// Sketched bend and jog on a straight 100 mm sheet (t 2, R 2): a 90° bend
// at 60 leaves legs 60 and 40 at right angles; a 10 mm jog at 30 keeps
// the end parallel, 10 mm over, with 2 bends; too-close or past-the-end
// positions are refused.
let jgFlat = SheetMetal(path:[P(0,0),P(100,0)],thickness:2,radius:2)
precondition(jgFlat.valid)
let jgBend = jgFlat.bent(at:60,degrees:90)!
precondition(jgBend.path.count == 3 && length(jgBend.path[1]-P(60,0)) < 1e-4 && length(jgBend.path[2]-P(60,40)) < 1e-3 && jgBend.bends.count == 1)
let jgJog = jgFlat.jogged(at:30,offset:10)!
precondition(jgJog.path.count == 4 && jgJog.bends.count == 2 && abs(jgJog.path[3].y-10) < 1e-3 && abs(normalize(jgJog.path[3]-jgJog.path[2]).x-1) < 1e-4, "\(jgJog.path)")
precondition(abs(jgJog.pathLength-100) < 1e-3 && abs(jgJog.path[3].x-90) < 1e-3)
precondition(jgFlat.bent(at:100.5,degrees:90) == nil && jgFlat.bent(at:0.001,degrees:90) == nil && jgFlat.bent(at:50,degrees:0) == nil)
// The jog's bends need room: a 45° jog of 0.5 mm with R2 bends is too tight.
precondition(jgFlat.jogged(at:50,offset:0.5,degrees:45) == nil)
let jgDown = jgFlat.jogged(at:30,offset:-10,degrees:45)!
precondition(abs(jgDown.path.last!.y+10) < 1e-3 && jgDown.foldedOutline != nil)
// Advanced hole: 40×40×20 plate, Ø6 bore with a Ø11×5 counterbore on top
// and a Ø10×3 counterbore on the far side: removes π(5.5²·5+3²·12+5²·3)
// (48-gon ≈ 0.99714 of a circle). Through gives the same; a 90° far-side
// countersink Ø12→Ø6 removes a frustum; too-long stacks are refused.
let ahPlate = Feature(width:40,height:40,depth:20)
var ahHole = Feature(shape:.circle,width:6,offset:20,depth:-20,cut:true)
ahHole.hole = HoleSpec(kind:.simple,diameter:6,recess:1,near:[.counterbore(11,5)],far:[.counterbore(10,3)])
precondition(ahHole.valid && ahHole.hole!.isAdvanced)
let ahWant = Float.pi*(5.5*5.5*5+9*12+25*3)*0.99714
let ahVol = [ahPlate,ahHole].rebuild().volume
precondition(abs(32000-ahVol-ahWant) < 3, "advanced hole removed \(32000-ahVol) want \(ahWant)")
var ahThru = ahHole; ahThru.endCondition = .through
let ahThruVol = [ahPlate,ahThru].rebuild().volume
precondition(abs(ahThruVol-ahVol) < 3, "through \(ahThruVol) vs \(ahVol)")
var ahSink = ahThru; ahSink.hole!.near = nil; ahSink.hole!.far = [.countersink(12,angle:90,to:6)]
let ahSinkWant = (Float.pi*9*17+Float.pi*(36+18+9))*0.99714
let ahSinkVol = [ahPlate,ahSink].rebuild().volume
precondition(abs(32000-ahSinkVol-ahSinkWant) < 4, "far countersink removed \(32000-ahSinkVol) want \(ahSinkWant)")
var ahLong = ahHole; ahLong.hole!.near = [.counterbore(11,18)]
precondition(!ahLong.valid)
precondition(ahHole.holeCallout(through:false).contains("FAR SIDE"), ahHole.holeCallout(through:false))
// Advanced hole text: "11x5, 12v90" → counterbore then a countersink down to
// the bore; round-trips through describe; bad text is refused.
let ahParsed = HoleSpec.parseElements("11x5, 12v90",bore:6)!
precondition(ahParsed.count == 2 && ahParsed[0] == .counterbore(11,5) && ahParsed[1].endDiameter == 6 && abs(ahParsed[1].length-3) < 1e-4)
precondition(HoleSpec.describe(ahParsed) == "11x5, 12v90" && HoleSpec.parseElements(HoleSpec.describe(ahParsed),bore:6) == ahParsed)
precondition(HoleSpec.parseElements("9-7x4",bore:6)! == [HoleSpec.Element(diameter:9,length:4,endDiameter:7)] && HoleSpec.parseElements("",bore:6)! == [])
precondition(HoleSpec.parseElements("5v90",bore:6) == nil && HoleSpec.parseElements("abc",bore:6) == nil && HoleSpec.parseElements("11x",bore:6) == nil)
// Parting line: a 40×20×10 box pulled +Z parts round its top edge (one
// planar loop at z 10, 120 long) with 4 square walls flagged; a revolved
// ball-ish part (Ø20 circle extrude with a 2 mm chamfer both ends would be
// planar too) — pulled +X the box parts on a loop in the x = 20 plane.
let plBox = [Feature(width:40,height:20,depth:10)].rebuild()
let plZ = plBox.partingLines(pull:V(0,0,1))
func plLen(_ l:[V]) -> Float { zip(l,l.dropFirst()).reduce(0) { $0+length($1.1-$1.0) } }
precondition(plZ.loops.count == 1 && abs(plLen(plZ.loops[0])-120) < 0.01 && abs(plZ.undrafted-1200/2800) < 1e-3 && abs((plZ.planarAt ?? -1)-10) < 1e-3, "\(plZ.loops.map(plLen)) \(plZ.undrafted) \(String(describing:plZ.planarAt))")
let plX = plBox.partingLines(pull:V(1,0,0))
precondition(plX.loops.count == 1 && abs(plLen(plX.loops[0])-60) < 0.01 && abs((plX.planarAt ?? -1)-20) < 1e-3)
// A sphere-like revolve parts at its equator: every loop point at z ≈ 0.
var plBall = Feature(shape:.circle,width:20,offset:-10,depth:20); plBall.treatment = EdgeTreatment(start:Finish(kind:.fillet,size:4),end:Finish(kind:.fillet,size:4))
let plBallFaces = [plBall].rebuild()
precondition(!plBallFaces.isEmpty)
let plB = plBallFaces.partingLines(pull:V(0,0,1))
precondition(!plB.loops.isEmpty && plB.loops[0].allSatisfy { $0.z > -10.001 && $0.z < 10.001 })
// Boolean T-junctions: a plate with a through hole still parts in one
// loop round its full top outline (+ the hole's rim).
let plHoled = [Feature(width:50,height:40,depth:8),Feature(shape:.circle,center:P(10,0),width:10,offset:8,depth:-8,cut:true)].rebuild()
let plH = plHoled.partingLines(pull:V(0,0,1))
precondition(plH.loops.count == 2 && abs(plLen(plH.loops[0])-180) < 0.01, "\(plH.loops.map(plLen))")
// Intersection curves still chain the same way after the refactor.
precondition(plBox.intersectionLoops(point:V(0,0,5),normal:V(0,0,1)).count == 1)
// Tooling split: 40×20×10 box, parting at z 10 (its top), margin 10 →
// block 60×40×30; cavity (above) 60·40·10 = 24000, core 60·40·20 − 8000 =
// 40000; the part body is kept (8000).
let tsPart = [Feature(width:40,height:20,depth:10)]
let tsSteps = ToolingSplit.steps(for:tsPart,pullUp:true,at:10,margin:10)!
let tsBodies = (tsPart+tsSteps).rebuildBodies()
let tsVols = [tsSteps[2].uid!,tsSteps[0].uid!,UUID.primarySolid].map { (tsBodies.solids[$0] ?? []).volume }
precondition(abs(tsVols[0]-24000) < 2 && abs(tsVols[1]-40000) < 2 && abs(tsVols[2]-8000) < 1, "\(tsVols)")
// Pulling down: the split-off side is below the plane (at z 0, all block).
let tsDown = ToolingSplit.steps(for:tsPart,pullUp:false,at:0,margin:10)!
let tsDownB = (tsPart+tsDown).rebuildBodies()
precondition(abs((tsDownB.solids[tsDown[2].uid!] ?? []).volume-24000) < 2)
precondition(ToolingSplit.steps(for:tsPart,pullUp:true,at:50,margin:10) == nil)
// A drafted box (5°) parts flat at its base (z 0) pulling up; the cavity
// above holds the whole impression: block-above minus the part volume.
var tsDrafted = Feature(width:40,height:20,depth:10); tsDrafted.draft = 5
let tsDraftPart = [tsDrafted]
let tsDraftVol = tsDraftPart.rebuild().volume
let tsDraftPL = tsDraftPart.rebuild().partingLines(pull:V(0,0,1))
precondition(abs((tsDraftPL.planarAt ?? -1)) < 1e-3 && tsDraftPL.undrafted < 1e-4, "\(String(describing:tsDraftPL.planarAt)) \(tsDraftPL.undrafted)")
let tsDS = ToolingSplit.steps(for:tsDraftPart,pullUp:true,at:0,margin:10)!
let tsDB = (tsDraftPart+tsDS).rebuildBodies()
let tsCav = (tsDB.solids[tsDS[2].uid!] ?? []).volume, tsCore = (tsDB.solids[tsDS[0].uid!] ?? []).volume
precondition(abs(tsCav-(60*40*20-tsDraftVol)) < 3 && abs(tsCore-60*40*10) < 2, "cavity \(tsCav) core \(tsCore)")
// Decal: on the +X wall of a box, 20 wide at aspect 0.5 → 20×10, upright
// (up = +Z), right = +Y as seen from outside; corners lifted off the wall;
// a decal adds no geometry and survives a save; a top-face decal is upright
// along +Y.
let dcPNG = Data([0x89,0x50,0x4E,0x47,1,2,3])
let dcWall = Decal.placed(png:dcPNG,at:V(20,0,5),normal:V(1,0,0),width:20,aspect:0.5)!
precondition(dcWall.up == V(0,0,1) && abs(dcWall.height-10) < 1e-5)
let dcCorners = dcWall.corners()
precondition(dcCorners.allSatisfy { abs($0.x-20.02) < 1e-5 } && abs(dcCorners[1].y-10) < 1e-4 && abs(dcCorners[2].z-10) < 1e-4, "\(dcCorners)")
precondition(Decal.placed(png:dcPNG,at:.zero,normal:V(0,0,1),width:10,aspect:1)!.up == V(0,1,0))
var dcStep = Feature(); dcStep.uid = UUID(); dcStep.decal = dcWall
precondition(dcStep.valid && dcStep.isReference && dcStep.treeKind == "Decal")
let dcPart = [Feature(width:40,height:20,depth:10),dcStep]
precondition(abs(dcPart.rebuild().volume-8000) < 0.5)
let dcBack = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(dcPart))
precondition(dcBack[1].decal == dcWall)
precondition(Decal.placed(png:Data(),at:.zero,normal:V(0,0,1),width:10,aspect:1) == nil)
// Decal trimming: a 30×10 decal centred on the top of a 40×20 plate at
// x 15 hangs 10 mm past the edge → 20×10 = 200 mm² remains; over a Ø6
// through hole that area loses the hole (≈ 28.2); uv stays inside 0…1.
func dcArea(_ m:[(p:V,uv:SIMD2<Float>)]) -> Float { stride(from:0,to:m.count,by:3).reduce(0) { $0+length(cross(m[$1+1].p-m[$1].p,m[$1+2].p-m[$1].p))/2 } }
let dcPlate = [Feature(width:40,height:20,depth:10)].rebuild()
let dcOver = Decal.placed(png:dcPNG,at:V(15,0,10),normal:V(0,0,1),width:30,aspect:1.0/3)!
precondition(abs(dcArea(dcOver.mesh(on:dcPlate))-200) < 0.01, "\(dcArea(dcOver.mesh(on:dcPlate)))")
let dcHoled = [Feature(width:40,height:20,depth:10),Feature(shape:.circle,width:6,offset:10,depth:-10,cut:true)].rebuild()
let dcMid = Decal.placed(png:dcPNG,at:V(0,0,10),normal:V(0,0,1),width:20,aspect:0.5)!
let dcMidMesh = dcMid.mesh(on:dcHoled)
precondition(abs(dcArea(dcMidMesh)-(200-28.19)) < 0.3 && dcMidMesh.allSatisfy { $0.uv.x > -1e-4 && $0.uv.x < 1.0001 && $0.uv.y > -1e-4 && $0.uv.y < 1.0001 }, "\(dcArea(dcMidMesh))")
precondition(dcMid.mesh(on:dcPlate.filter { $0.normal.z < 0.5 }).isEmpty)
// Half ellipse: the top edge of a 40×20 rectangle becomes a half ellipse
// bulging 10 up; samples lie on (x/20)² + ((y−10)/10)² = 1 within 0.5%,
// and the area grows by π·20·10/2 within 0.5%.
var heRect = Sketch([P(-20,-10),P(20,-10),P(20,10),P(-20,10)])
var heEdge = 0
for k in 0..<4 where heRect.points[k].y > 9 && heRect.points[(k+1)%4].y > 9 { heEdge = k }
let heSketch = heRect.halfEllipse(heEdge,depth:10)!
let heSamples = heSketch.segment(heEdge)!
var heWorst:Float = 0
for q in heSamples { let ex = q.x/20, ey = (q.y-10)/10; heWorst = max(heWorst,abs(ex*ex+ey*ey-1)) }
let heWant:Float = 800+Float.pi*100
let heArea = Float(abs(Sketch(heSketch.sampled!).signedArea))
precondition(heWorst < 0.01 && abs(heArea-heWant) < 0.005*heWant, "worst \(heWorst) area \(heArea)")
precondition(heRect.halfEllipse(heEdge,depth:0) == nil)
heRect = heSketch
// USDZ with a decal: the package holds model.usda then decal_0.png, the
// usda has a textured Decal_0 mesh; a decal off the model adds nothing.
let dcUSDZ = dcHoled.usdz(name:"Plate",decals:[dcMid])
let dcText = String(decoding:dcUSDZ,as:UTF8.self)
precondition(dcText.contains("decal_0.png") && dcText.contains("def Mesh \"Decal_0\"") && dcText.contains("UsdUVTexture") && dcUSDZ.range(of:dcPNG) != nil)
let dcOff = Decal.placed(png:dcPNG,at:V(0,0,99),normal:V(0,0,1),width:5,aspect:1)!
precondition(!String(decoding:dcHoled.usdz(decals:[dcOff]),as:UTF8.self).contains("Decal_0"))
// Partial ellipse 90° on the same 40-wide top edge, bulging 6: radii
// along 20/sin45 = 28.28, across 6/(1−cos45) = 20.49; samples on that
// ellipse within 1%, the top point 6 above the edge; 320° bulges past the
// edge ends; out-of-range sweeps are refused.
let peRect = Sketch([P(-20,-10),P(20,-10),P(20,10),P(-20,10)])
var peEdge = 0
for k in 0..<4 where peRect.points[k].y > 9 && peRect.points[(k+1)%4].y > 9 { peEdge = k }
let peSketch = peRect.partialEllipse(peEdge,depth:6,sweep:90)!
let peAlong:Float = 20/sin(Float.pi/4), peAcross:Float = 6/(1-cos(Float.pi/4)), peCY:Float = 10-peAcross*cos(Float.pi/4)
var peWorst:Float = 0, peHigh:Float = -1
for q in peSketch.segment(peEdge)! { let ex = q.x/peAlong, ey = (q.y-peCY)/peAcross; peWorst = max(peWorst,abs(ex*ex+ey*ey-1)); peHigh = max(peHigh,q.y) }
precondition(peWorst < 0.01 && abs(peHigh-16) < 0.05, "worst \(peWorst) top \(peHigh)")
let peWide = peRect.partialEllipse(peEdge,depth:20,sweep:300)
precondition(peWide == nil || peWide!.segment(peEdge)!.contains { abs($0.x) > 20.5 })
precondition(peRect.partialEllipse(peEdge,depth:6,sweep:10) == nil && peRect.partialEllipse(peEdge,depth:6,sweep:340) == nil)
// Parting surface: from the box's top-edge parting line (z 10), 15 wide,
// pulled +Z: flat at z 10, outward to the 70×50 outline (area 70·50 −
// 40·20 = 2700, give or take the corner mitres); a stepped loop works too.
let psLoop = plZ.loops[0]
let psTris = PartingSurface.triangles(loop:psLoop,pull:V(0,0,1),width:15)!
let psPts = psTris.flatMap { $0 }
let psArea = psTris.reduce(Float(0)) { $0+length(cross($1[1]-$1[0],$1[2]-$1[0]))/2 }
precondition(psPts.allSatisfy { abs($0.z-10) < 1e-4 } && psPts.map { abs($0.x) }.max()! > 34 && psArea > 2300 && psArea < 2800, "area \(psArea)")
var psStep = [V](); for k in 0...40 { let a = Float(k)/40*2*Float.pi; psStep.append(V(20*cos(a),20*sin(a),cos(a) > 0 ? 5 : 0)) }
psStep[40] = psStep[0]
let psStepped = PartingSurface.triangles(loop:psStep,pull:V(0,0,1),width:10)!
precondition(psStepped.flatMap { $0 }.map { length(P($0.x,$0.y)) }.max()! > 29)
precondition(PartingSurface.triangles(loop:Array(psLoop.dropLast()),pull:V(0,0,1),width:15) == nil)
// Calculator entry: arithmetic in typed lengths and numbers.
precondition(DocumentUnits.parseNumber("40/4+2") == 12 && DocumentUnits.parseNumber("2×(5−1)") == 8 && DocumentUnits.parseNumber("7÷2") == 3.5)
precondition(DocumentUnits.parseNumber("=W*2") == nil && DocumentUnits.parseNumber("3+") == nil && DocumentUnits.parseNumber("1,5") == 1.5)
precondition(DocumentUnits().parseLength("10+5 mm") == 15)
// Shape tools: corner and center rectangles, circle.
let shRect = Sketch.rectangle(P(10,8),P(-10,-2))!
precondition(abs(shRect.signedArea-200) < 0.01 && shRect.edges[0].axis == .horizontal && shRect.edges[1].axis == .vertical)
precondition(abs(Sketch.centerRectangle(P(0,0),P(5,3))!.signedArea-60) < 0.01)
let shCircle = Sketch.circle(center:P(3,4),radius:10)!
precondition(abs(shCircle.signedArea-Double.pi*100) < 1.5, "circle area \(shCircle.signedArea)")
precondition(Sketch.rectangle(P(0,0),P(5,0)) == nil && Sketch.circle(center:.zero,radius:0) == nil)
// Freehand: a hand-drawn square (jittered) gives 4 straight corners;
// a circle-ish loop gives a smooth spline profile of about the same area;
// an open stroke is refused.
var fhSquare:[P] = []
for k in 0..<4 {
    let a = [P(0,0),P(40,0),P(40,40),P(0,40)][k], b = [P(40,0),P(40,40),P(0,40),P(0,0)][k]
    for j in 0..<30 { let t = Float(j)/30; fhSquare.append(a+(b-a)*t+P(sin(Float(j*7+k))*0.15,cos(Float(j*5+k))*0.15)) }
}
fhSquare.append(P(0.2,0.1))
let fhS = Sketch.freehand(fhSquare)
precondition(fhS != nil && fhS!.points.count == 4 && fhS!.edges.allSatisfy { $0.spline == nil } && abs(abs(fhS!.signedArea)-1600) < 40, "freehand square \(String(describing:fhS?.points))")
var fhCircle:[P] = []
for i in 0...120 {
    let t:Float = Float(i)/120*2*Float.pi
    let r:Float = 20+sin(t*3)*0.2
    fhCircle.append(P(cos(t)*r,sin(t)*r))
}
let fhC = Sketch.freehand(fhCircle)
let fhDisc:Float = Float.pi*400
precondition(fhC != nil && fhC!.edges.contains { $0.spline != nil } && abs(Float(abs(fhC!.signedArea))-fhDisc)/fhDisc < 0.04, "freehand circle \(String(describing:fhC.map { abs($0.signedArea) }))")
var fhBoss = Feature(sketch:fhC!); fhBoss.depth = 10
precondition(fhBoss.valid && abs(fhBoss.solid(0).volume-fhDisc*10)/(fhDisc*10) < 0.05)
precondition(Sketch.freehand((0...60).map { P(Float($0),sin(Float($0)/6)*5) }) == nil)
// Equations in inches: width = w with w = 2 and bindingUnit 25.4 builds 50.8 mm;
// draft (an angle) is not scaled; nil keeps millimetres.
var eqIn = Feature(); eqIn.variables = [Variable(name:"w",expression:"2")]; eqIn.uid = UUID()
var eqBox = Feature(shape:.rectangle,plane:.top,center:.zero,width:10,height:10,offset:0,depth:5)
eqBox.uid = UUID(); eqBox.bindings = ["width":"w","draft":"w"]; eqBox.bindingUnit = 25.4
let eqResolved = [eqIn,eqBox].supported()?.steps.last
precondition(eqResolved.map { abs($0.width-50.8) < 1e-3 && $0.draft == 2 } == true, "inch binding \(String(describing:eqResolved?.width))")
var eqBoxMM = eqBox; eqBoxMM.bindingUnit = nil
precondition([eqIn,eqBoxMM].supported()?.steps.last?.width == 2)
precondition(Feature.isLengthBinding("L3") && !Feature.isLengthBinding("angle") && !Feature.isLengthBinding("count"))
// Document units: in inches the same callouts read in inches.
let duSaved = DocumentUnits.current
var duInch = DocumentUnits(); duInch.length = .inches; duInch.lengthDecimals = 3; DocumentUnits.current = duInch
let duTop = Projection(.top,faces:hcSteps.rebuild(),features:hcSteps)
precondition(Set((duTop.notes ?? []).map(\.text)).contains("2X Ø0.236 THRU"), "inch notes \(String(describing:duTop.notes?.map(\.text)))")
DocumentUnits.current = duSaved
var hcMore = hcHoles; hcMore.center = P(-20,10)
let hcMerged = Projection(.top,faces:(hcSteps+[hcMore]).rebuild(),features:hcSteps+[hcMore])
precondition(hcMerged.notes?.contains { $0.text == "4X Ø6 THRU" } == true, "merged \(String(describing:hcMerged.notes?.map(\.text)))")
// Angles: a hexagon gets one "6X 120°" note; a square block none.
var ntHex = Feature(width:20,height:20,depth:5); ntHex.shape = .hexagon
let ntHexTop = Projection(.top,faces:[ntHex].rebuild(),features:[ntHex])
precondition(ntHexTop.notes?.map(\.text) == ["6X 120°"] && ntHexTop.notes![0].arms?.count == 2, "hex \(String(describing:ntHexTop.notes?.map(\.text)))")
precondition(Projection(.top,faces:[Feature(width:20,height:10,depth:5)].rebuild(),features:[Feature(width:20,height:10,depth:5)]).notes == nil)
var autoSheet = sheet; autoSheet.holePositions = true
let autoPDF = try autoSheet.pdf().count, plainPDF = try sheet.pdf().count
precondition(autoPDF > plainPDF)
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
// Inch export: written in inches with $INSUNITS 1; reading it back with
// the file's own unit gives the same millimetre profile.
for src in [Feature(shape:.slot,width:35,height:10),Feature(shape:.circle,width:16),Feature(sketch:roundBox)] {
    let inchDrawing = try DXFDrawing(data:src.profileDXF(units:.inch))
    let inchBack = try inchDrawing.contours(unit:inchDrawing.units ?? .mm,centered:false)
    precondition(inchDrawing.units == .inch && abs(src.solid(0).volume-inchBack.profiles[0].feature.solid(0).volume) < 0.1, "inch dxf")
}
let inchLines = String(decoding:Projection.dxf([Stroke2D(a:P(0,0),b:P(25.4,0),hidden:false)],units:.inch),as:UTF8.self)
precondition(inchLines.contains("1.000000") && inchLines.contains("$INSUNITS\r\n70\r\n1"))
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
// Design-tree sketches: independent sketch steps drive linked features.
var sketchStep = Feature(width:40,height:20)
sketchStep.sketchOnly = true
sketchStep.uid = UUID()
precondition(sketchStep.valid && [sketchStep].rebuild().isEmpty)
var linkedBoss = Feature(width:1,height:1,depth:5)
linkedBoss.uid = UUID()
linkedBoss.profile = sketchStep.uid
let linkedPart = [sketchStep,linkedBoss]
precondition(abs(linkedPart.rebuild().volume-4000) < 0.5)
let resolvedLinked = linkedPart.supported()!.steps
precondition(resolvedLinked[1].width == 40 && resolvedLinked[1].height == 20)
var widened = linkedPart
widened[0].width = 50
precondition(abs(widened.rebuild().volume-5000) < 0.5)
var offSketch = linkedPart
offSketch[0].suppressed = true
precondition(offSketch.rebuild().isEmpty && offSketch.supported()!.inactive == [0,1])
precondition([linkedBoss,sketchStep].supported() == nil)
var cutSketch = Feature(shape:.circle,width:10,offset:5)
cutSketch.sketchOnly = true
cutSketch.uid = UUID()
var linkedCut = Feature(shape:.rectangle,offset:5,depth:-5,cut:true)
linkedCut.uid = UUID()
linkedCut.profile = cutSketch.uid
let twoSketches = linkedPart+[cutSketch,linkedCut]
let expectedCut: Double = 4000-25*areaFactor*5
precondition(abs(Double(twoSketches.rebuild().volume)-expectedCut) < 1)
let reopenedSketches = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(twoSketches))
precondition(reopenedSketches.allSatisfy(\.valid) && abs(reopenedSketches.rebuild().volume-twoSketches.rebuild().volume) < 0.01)
var badSketch = sketchStep
badSketch.cut = true
precondition(!badSketch.valid)
var faceSketch = Feature(width:10,height:10)
faceSketch.sketchOnly = true
faceSketch.uid = UUID()
faceSketch.support = FaceLink(parent:linkedBoss.uid!,instance:0,surface:.end,mirrored:false)
var faceBoss = Feature(depth:3)
faceBoss.profile = faceSketch.uid
faceBoss.uid = UUID()
precondition(abs((linkedPart+[faceSketch,faceBoss]).rebuild().volume-4300) < 0.5)

for shape in Profile.allCases {
    var parametric = Feature(shape:shape,center:P(3,-2),width:30,height:12)
    parametric.angle = 30
    let placed = parametric.placedSketch!
    var converted = parametric
    converted.sketch = placed
    converted.center = .zero
    converted.angle = 0
    let a = abs(Feature(shape:shape,width:30,height:12).solid(0).volume), b = abs(converted.solid(0).volume)
    precondition(abs(a-b) < 0.02*a, "\(shape) \(a) \(b)")
    let la = parametric.outline.reduce(P(0,0)) { $0+$1 }/Float(parametric.outline.count)
    let lb = converted.outline.reduce(P(0,0)) { $0+$1 }/Float(converted.outline.count)
    precondition(length(la-lb) < 0.3, "\(shape) centroid")
}
var slotSketch = Feature(shape:.slot,center:P(0,-17),width:16,height:5,offset:8)
slotSketch.sketchOnly = true
slotSketch.uid = UUID()
var slotCut = Feature(depth:-4,cut:true)
slotCut.uid = UUID()
slotCut.profile = slotSketch.uid
precondition(IndexedMesh((example+[slotSketch,slotCut]).rebuild()).isClosed)
// Multi-contour sketches: holes and islands extrude together.
func circleLoop(_ c:P,_ r:Float) -> Sketch {
    var k = Sketch([c+P(r,0),c+P(-r,0)])
    k.edges[0].arc = .init(radius:r,clockwise:false)
    k.edges[1].arc = .init(radius:r,clockwise:false)
    return k
}
var plateSketch = Feature(width:60,height:40)
plateSketch.sketchOnly = true
plateSketch.uid = UUID()
plateSketch.contours = [circleLoop(P(-15,0),5),circleLoop(P(15,0),5)]
precondition(plateSketch.valid)
var plateBoss = Feature(depth:8)
plateBoss.uid = UUID()
plateBoss.profile = plateSketch.uid
let holeArea = Double(Feature(shape:.circle,width:10,depth:1).solid(0).volume)
let platePart = [plateSketch,plateBoss]
let plateFaces = platePart.rebuild()
precondition(abs(Double(plateFaces.volume)-(2400-2*holeArea)*8) < 2, "plate \(plateFaces.volume)")
precondition(IndexedMesh(plateFaces).isClosed)
// Crossing loops are refused: two overlapping circles, a circle cutting
// the outline, and one touching it; nested and separate ones stay valid.
var crossSketch = plateSketch
crossSketch.contours = [circleLoop(P(-3,0),5),circleLoop(P(3,0),5)]
precondition(!crossSketch.valid)
crossSketch.contours = [circleLoop(P(28,0),5)]
precondition(!crossSketch.valid)
crossSketch.contours = [circleLoop(P(25,0),5)]
precondition(!crossSketch.valid)
precondition(!Feature.loopsCross([P(0,0),P(1,0),P(1,1)],[P(5,5),P(6,5),P(6,6)]))
var islandSketch = plateSketch
islandSketch.contours = [circleLoop(P(0,0),12),circleLoop(P(0,0),6)]
var islandPart = platePart
islandPart[0] = islandSketch
let ringArea = Double(Feature(shape:.circle,width:24,depth:1).solid(0).volume)
let coreArea = Double(Feature(shape:.circle,width:12,depth:1).solid(0).volume)
precondition(abs(Double(islandPart.rebuild().volume)-(2400-ringArea+coreArea)*8) < 2)
var ringCutSketch = Feature(shape:.rectangle,width:20,height:20,offset:8)
ringCutSketch.sketchOnly = true
ringCutSketch.uid = UUID()
ringCutSketch.contours = [circleLoop(P(0,0),4)]
var ringCut = Feature(depth:-3,cut:true)
ringCut.uid = UUID()
ringCut.profile = ringCutSketch.uid
let pocket = [Feature(width:60,height:40,depth:8),ringCutSketch,ringCut]
let smallCore = Double(Feature(shape:.circle,width:8,depth:1).solid(0).volume)
precondition(abs(Double(pocket.rebuild().volume)-(19200-(400-smallCore)*3)) < 2)
let reopenedRegions = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(islandPart))
precondition(reopenedRegions.supported()!.steps[1].contours?.count == 2)
// Reference planes drive sketches placed on them.
var offsetPlane = Feature(plane:.top,offset:20)
offsetPlane.planeOnly = true
offsetPlane.uid = UUID()
precondition(offsetPlane.valid)
var planeSketch = Feature(width:10,height:10)
planeSketch.sketchOnly = true
planeSketch.uid = UUID()
planeSketch.planeRef = offsetPlane.uid
var planeBoss = Feature(depth:5)
planeBoss.uid = UUID()
planeBoss.profile = planeSketch.uid
let planePart = [offsetPlane,planeSketch,planeBoss]
let planeFaces = planePart.rebuild()
precondition(abs(planeFaces.volume-500) < 0.1 && abs(planeFaces.bounds.low.z-20) < 0.001, "plane \(planeFaces.bounds)")
var movedPlane = planePart
movedPlane[0].offset = 35
precondition(abs(movedPlane.rebuild().bounds.low.z-35) < 0.001)
precondition([planeSketch,offsetPlane].supported() == nil)
var facePlane = Feature(offset:3)
facePlane.planeOnly = true
facePlane.uid = UUID()
facePlane.support = FaceLink(parent:linkedBoss.uid!,instance:0,surface:.end,mirrored:false)
var faceDrivenSketch = Feature(width:4,height:4)
faceDrivenSketch.sketchOnly = true
faceDrivenSketch.uid = UUID()
faceDrivenSketch.planeRef = facePlane.uid
var faceDrivenBoss = Feature(depth:2)
faceDrivenBoss.uid = UUID()
faceDrivenBoss.profile = faceDrivenSketch.uid
let facePlanePart = linkedPart+[facePlane,faceDrivenSketch,faceDrivenBoss]
let facePlaneFaces = facePlanePart.rebuild()
precondition(abs(facePlaneFaces.bounds.high.z-10) < 0.001 && abs(facePlaneFaces.volume-(4000+32)) < 0.5, "face plane \(facePlaneFaces.bounds) \(facePlaneFaces.volume)")
var deeperBoss = facePlanePart
deeperBoss[1].depth = 9
precondition(abs(deeperBoss.rebuild().bounds.high.z-14) < 0.001)
let reopenedPlanes = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(facePlanePart))
precondition(reopenedPlanes.allSatisfy(\.valid) && reopenedPlanes.supported() != nil)
// Equations: expressions, global variables and bound dimensions.
precondition(try! Expression.evaluate("2+3*4^2/8-(1)") == 7)
precondition(abs(try! Expression.evaluate("sin(30)*2 + sqrt(16) + max(1,5,3) - -1")-11) < 1e-9)
precondition(abs(try! Expression.evaluate("pi*2e1/10")-2 * .pi) < 1e-9)
precondition((try? Expression.evaluate("2+")) == nil && (try? Expression.evaluate("foo*2")) == nil && (try? Expression.evaluate("1/0")) == nil)
precondition((try? [Variable(name:"a",expression:"b"),Variable(name:"b",expression:"1")].values()) == nil)
var equations = Feature()
equations.variables = [Variable(name:"plate",expression:"40"),Variable(name:"thick",expression:"plate/8")]
equations.uid = UUID()
precondition(equations.valid)
var drivenPlate = Feature(width:1,height:1,depth:1)
drivenPlate.uid = UUID()
drivenPlate.bindings = ["width":"plate*1.5","height":"plate","depth":"thick"]
let drivenPart = [equations,drivenPlate]
precondition(abs(drivenPart.rebuild().volume-60*40*5) < 0.5)
var resizedDriven = drivenPart
resizedDriven[0].variables![0].expression = "20"
precondition(abs(resizedDriven.rebuild().volume-30*20*2.5) < 0.1)
var brokenDriven = drivenPart
brokenDriven[0].variables!.removeFirst()
precondition(brokenDriven.supported() == nil)
var drivenSketch = slotSketch
drivenSketch.bindings = ["width":"plate/2"]
var drivenSlotPart = [equations]+[Feature(width:60,height:40,depth:8),drivenSketch,slotCut]
precondition(drivenSlotPart.supported()!.steps[3].width == 20)
drivenSlotPart[0].variables![0].expression = "48"
precondition(drivenSlotPart.supported()!.steps[3].width == 24)
let reopenedEquations = try JSONDecoder().decode([Feature].self,from:JSONEncoder().encode(drivenPart))
precondition(reopenedEquations.allSatisfy(\.valid) && abs(reopenedEquations.rebuild().volume-12000) < 0.5)
// STEP export: references resolve, each edge used twice in opposite senses.
func checkStep(_ faces:[Face],solids expected:Int) -> String {
    let text = String(decoding:faces.step(name:"Plate's test",date:Date(timeIntervalSince1970:0)),as:UTF8.self)
    precondition(text.hasPrefix("ISO-10303-21;") && text.hasSuffix("END-ISO-10303-21;\n"))
    var defined = Set<Int>(), entities = [Int:String]()
    for line in text.split(separator:"\n") where line.hasPrefix("#") {
        let parts = line.split(separator:"=",maxSplits:1)
        let id = Int(parts[0].dropFirst())!
        precondition(defined.insert(id).inserted)
        entities[id] = String(parts[1])
    }
    var uses = [Int:[Bool]]()
    for (_,body) in entities {
        var scanner = body[...]
        while let r = scanner.firstIndex(of:"#") {
            scanner = scanner[scanner.index(after:r)...]
            let digits = scanner.prefix { $0.isNumber }
            precondition(defined.contains(Int(digits)!), "dangling #\(digits)")
        }
        if body.hasPrefix("ORIENTED_EDGE") {
            let ref = Int(body.split(separator:"#")[1].prefix { $0.isNumber })!
            uses[ref,default:[]].append(body.contains(".T.)"))
        }
    }
    let curves = entities.filter { $0.value.hasPrefix("EDGE_CURVE") }.keys
    precondition(curves.allSatisfy { uses[$0]?.count == 2 && uses[$0]![0] != uses[$0]![1] }, "edge use")
    precondition(entities.values.filter { $0.hasPrefix("MANIFOLD_SOLID_BREP") }.count == expected)
    precondition(text.contains("SI_UNIT(.MILLI.,.METRE.)") && text.contains("Plates test"))
    return text
}
_ = checkStep(example.rebuild(),solids:1)
_ = checkStep(platePart.rebuild(),solids:1)
_ = checkStep((linkedPart+[Feature(shape:.circle,center:P(100,0),width:10,depth:4)]).rebuild(),solids:2)
// Convert Entities: the top face of a plate with a bore gives the plate
// outline plus the bore as a hole; a side face gives its rectangle.
let convertPart = [Feature(width:64,height:42,depth:8),Feature(shape:.circle,center:P(15,0),width:10,offset:-1,depth:20,cut:true)]
let convertFaces = convertPart.rebuild()
let topLoops = convertFaces.convertedLoops(at:V(-20,0,8),normal:V(0,0,1),base:Feature(plane:.top,offset:8))!
func loopArea(_ p:[P]) -> Float { abs(p.indices.reduce(0) { $0 + p[$1].x*p[($1+1)%p.count].y - p[$1].y*p[($1+1)%p.count].x })/2 }
precondition(abs(loopArea(topLoops.outer)-64*42) < 0.5 && topLoops.outer.count == 4, "outer \(topLoops.outer)")
precondition(topLoops.holes.count == 1 && abs(loopArea(topLoops.holes[0])-Float.pi*25) < 1, "holes \(topLoops.holes.map(loopArea))")
var convertedSketch = Sketch(topLoops.outer)
precondition(convertedSketch.valid && Sketch(topLoops.holes[0]).valid)
let sideLoops = convertFaces.convertedLoops(at:V(0,-21,4),normal:V(0,-1,0),base:Feature(plane:.front,offset:21))!
precondition(abs(loopArea(sideLoops.outer)-64*8) < 0.5 && sideLoops.holes.isEmpty, "side \(sideLoops.outer)")
precondition(sideLoops.outer.allSatisfy { (-0.01...8.01).contains($0.y) }, "front plane local y is height")
precondition(convertFaces.convertedLoops(at:V(0,0,30),normal:V(0,0,1),base:Feature(plane:.top)) == nil)
// The demo plate's top face (boss, bore, four holes, a slot) converts to
// a valid sketch: BSP slivers are dropped and near-duplicate points merged.
var demoConvert = [Feature(width:64,height:42,depth:8),Feature(shape:.circle,width:28,offset:8,depth:14),
    Feature(shape:.circle,width:14,offset:-1,depth:24,cut:true),
    Feature(shape:.circle,center:P(-24,-13),width:6,offset:-1,depth:10,cut:true,count:2,spacing:48),
    Feature(shape:.circle,center:P(-24,13),width:6,offset:-1,depth:10,cut:true,count:2,spacing:48)]
var demoSlot = Feature(shape:.slot,center:P(0,-17),width:16,height:5,offset:8); demoSlot.sketchOnly = true; demoSlot.uid = UUID()
var demoSlotCut = Feature(depth:-4,cut:true); demoSlotCut.profile = demoSlot.uid
demoConvert += [demoSlot,demoSlotCut]
for k in demoConvert.indices where demoConvert[k].uid == nil { demoConvert[k].uid = UUID() }
var demoBase = demoConvert[0].supportingSketch(hit:V(-28,0,8),normal:V(0,0,1),shape:.rectangle)!
demoBase.center = .zero; demoBase.angle = 0; demoBase.sketch = nil
let demoLoops = demoConvert.rebuild().convertedLoops(at:V(-28,0,8),normal:V(0,0,1),base:demoBase)!
demoBase.sketch = Sketch(demoLoops.outer); demoBase.contours = demoLoops.holes.map { Sketch($0) }; demoBase.sketchOnly = true
precondition(demoLoops.holes.count == 6 && demoBase.valid, "demo convert \(demoLoops.holes.count) holes valid \(demoBase.valid)")
// AI design plans become linked sketch + feature steps.
let plan = DesignPlan(name:"Plate",material:"aluminum",steps:[
    .init(kind:.base,shape:.rectangle,width:60,length:40,height:5,cornerRadius:4),
    .init(kind:.boss,shape:.circle,width:20,height:10),
    .init(kind:.hole,shape:.circle,width:5,x:0,y:0,columns:2,rows:2,spacingX:46,spacingY:26),
    .init(kind:.cut,shape:.circle,width:8),
    .init(kind:.boss,shape:.circle,width:10,height:5,x:500,y:500)])
let planned = plan.features()!
precondition(planned.steps.count == 8 && planned.notes.count == 1, "plan \(planned.steps.count) \(planned.notes)")
precondition(planned.steps.filter(\.isSketch).count == 4 && planned.steps[1].material?.name == "Aluminum")
let planBuilt = planned.steps.rebuildBodies()
precondition(planBuilt.errors.isEmpty)
let planVolume = planBuilt.faces.volume
let planExpected:Float = 60*40*5 - 4*(16-Float.pi*4)*5 + Float.pi*100*10 - 4*Float.pi*6.25*5 - Float.pi*16*15
precondition(abs(planVolume-planExpected)/planExpected < 0.02, "plan volume \(planVolume) vs \(planExpected)")
let bolts = DesignPlan(name:"Flange",steps:[.init(kind:.base,shape:.circle,width:80,height:6),
    .init(kind:.hole,shape:.circle,width:6,circularCount:6,circleRadius:30)]).features()!
precondition(bolts.steps.last!.patternArc == 360 && bolts.steps.last!.count == 6)
precondition(DesignPlan(name:"Nothing",steps:[.init(kind:.cut,shape:.circle,width:5)]).features() == nil)
let planJSON = try! JSONDecoder().decode(DesignPlan.self,from:JSONEncoder().encode(plan))
precondition(planJSON == plan)
// Cleaning a model's plan: the three real on-device outputs from the Duo.
func cleanedVolume(_ json:String,_ prompt:String) -> (DesignPlan,Float) {
    let p = try! JSONDecoder().decode(DesignPlan.self,from:Data(json.utf8)).sanitized(prompt:prompt)
    return (p,p.features()!.steps.rebuildBodies().faces.volume)
}
let rawPlate = #"{"material":"Aluminum","steps":[{"cornerRadius":2,"width":60,"shape":"rectangle","length":40,"y":0,"kind":"base","name":"Base","height":5,"x":0},{"cornerRadius":2,"width":60,"shape":"rectangle","length":40,"y":0,"kind":"boss","name":"Base","height":5,"x":0},{"y":2,"rows":2,"shape":"rectangle","length":14,"spacingY":18,"kind":"hole","spacingX":38,"name":"Corner Holes","height":5,"cornerRadius":2,"columns":2,"width":14,"x":2},{"cornerRadius":2,"width":10,"shape":"circle","length":10,"y":0,"circleRadius":10,"kind":"hole","name":"Bolt Circles","height":5,"x":0},{"cornerRadius":2,"width":10,"shape":"circle","length":10,"y":0,"circleRadius":10,"kind":"hole","name":"Centre Bore","height":5,"x":0}],"name":"Aluminum Mounting Plate"}"#
let (cleanPlate,plateVol) = cleanedVolume(rawPlate,"A 60 × 40 mm aluminum mounting plate, 5 mm thick, rounded corners, with four corner holes")
precondition(cleanPlate.steps.count == 2 && cleanPlate.steps[1].columns == 2 && cleanPlate.steps[1].shape == .circle && cleanPlate.steps[1].height == nil, "plate \(cleanPlate.steps)")
precondition(abs(plateVol-(2400*5-4*(4-Float.pi)*5-4*Float.pi*49*5)) < 60, "plate vol \(plateVol)")
let rawFlange = #"{"name":"Steel Flange","material":"Steel","steps":[{"shape":"rectangle","length":8,"name":"Base","width":80,"kind":"base","x":0,"height":8,"y":0},{"shape":"rectangle","length":8,"name":"Flange Base","width":80,"kind":"boss","x":0,"y":0},{"shape":"circle","length":30,"name":"Corner Bore","width":30,"columns":2,"rows":2,"spacingX":70,"kind":"hole","x":0,"y":0,"spacingY":70,"circleRadius":30},{"shape":"circle","length":10,"name":"Bolt Circle","width":10,"columns":6,"circularCount":6,"spacingX":13.33,"kind":"hole","x":0,"y":0,"spacingY":13.33,"circleRadius":10},{"shape":"circle","length":30,"name":"Centre Bore","width":30,"kind":"hole","x":0,"y":0,"circleRadius":30}]}"#
let (cleanFlange,flangeVol) = cleanedVolume(rawFlange,"A round steel flange 80 mm across and 8 mm thick with a 30 mm bore and six bolt holes")
precondition(cleanFlange.steps[0].shape == .circle && cleanFlange.steps.map(\.kind) == [.base,.hole,.hole], "flange \(cleanFlange.steps.map(\.name))")
let boltRing = cleanFlange.steps.first { $0.circularCount == 6 }!
precondition(boltRing.circleRadius! > 21 && boltRing.circleRadius! < 34, "bolt radius \(boltRing.circleRadius!)")
precondition(abs(flangeVol-Float.pi*8*(1600-225-6*25)) < 0.03*flangeVol, "flange vol \(flangeVol)")
let rawStand = #"{"material":"PLA","name":"PLA Phone Stand Base","steps":[{"shape":"rectangle","cornerRadius":5,"y":0,"width":90,"name":"Base","kind":"base","length":70,"height":6,"x":0},{"shape":"rectangle","y":0,"width":90,"name":"Base Footprint","kind":"cut","length":70,"height":6,"x":0},{"shape":"slot","y":35,"width":10,"name":"Cable Slot","kind":"cut","length":70,"height":6,"x":45}]}"#
let (cleanStand,standVol) = cleanedVolume(rawStand,"A PLA phone stand base 90 × 70 × 6 mm with a slot for a cable")
precondition(cleanStand.steps.count == 2 && standVol > 90*70*6*0.8 && standVol < 90*70*6, "stand \(cleanStand.steps) \(standVol)")
// Second-round Duo outputs: tiny sizes repaired, omissions reported.
let (fixedPlate,_) = cleanedVolume(#"{"name":"Mounting Plate","material":"Aluminum","steps":[{"shape":"rectangle","name":"Base","length":40,"kind":"base","width":60,"height":5,"x":0,"y":0},{"columns":2,"spacingY":30,"shape":"circle","name":"Corner Holes","width":2,"kind":"hole","rows":2,"x":0,"y":0,"spacingX":50,"circleRadius":2}]}"#,"A 60 × 40 mm aluminum mounting plate, 5 mm thick, rounded corners, with four corner holes")
precondition(fixedPlate.steps[0].cornerRadius == 4 && fixedPlate.steps[1].width == 3 && fixedPlate.missing == nil, "fixed plate \(fixedPlate.steps)")
let (fixedFlange,_) = cleanedVolume(#"{"name":"Steel Flange","material":"Steel","steps":[{"y":0,"width":80,"kind":"base","x":0,"length":80,"shape":"circle","height":8,"name":"Base"},{"y":0,"shape":"circle","name":"Centre Bore","width":0.5,"kind":"hole","x":0},{"y":0,"width":10,"kind":"hole","x":0,"circularCount":6,"circleRadius":20.125,"shape":"circle","name":"Bolt Holes"}]}"#,"A round steel flange 80 mm across and 8 mm thick with a 30 mm bore and six bolt holes")
precondition(fixedFlange.steps[1].width == 30 && fixedFlange.steps[2].circleRadius! > 21, "fixed flange \(fixedFlange.steps)")
let plainStand = try! JSONDecoder().decode(DesignPlan.self,from:Data(#"{"name":"Stand","material":"PLA","steps":[{"width":90,"x":0,"kind":"base","length":70,"shape":"rectangle","name":"Base","height":6,"y":0}]}"#.utf8)).sanitized(prompt:"A PLA phone stand base 90 × 70 × 6 mm with a slot for a cable")
precondition(plainStand.missing == nil && plainStand.added == ["Slot"] && plainStand.steps.last!.shape == .slot, "stand fill \(plainStand.steps)")
let standBuilt = plainStand.features()!
precondition(standBuilt.steps.filter { !$0.isSketch }.count == 2 && standBuilt.steps.rebuildBodies().faces.volume < 90*70*6, "stand slot cut")
let bareFlange = try! JSONDecoder().decode(DesignPlan.self,from:Data(#"{"name":"F","steps":[{"width":80,"kind":"base","height":8,"shape":"circle","x":0,"y":0}]}"#.utf8)).sanitized(prompt:"A round steel flange 80 mm across and 8 mm thick with a 30 mm bore and six bolt holes")
precondition(bareFlange.added == ["Centre Bore","Bolt Holes"] && bareFlange.steps[1].width == 30 && bareFlange.steps[2].circularCount == 6 && bareFlange.steps[2].circleRadius! > 21, "flange fill \(bareFlange.steps)")
let barePlate = try! JSONDecoder().decode(DesignPlan.self,from:Data(#"{"name":"P","steps":[{"width":60,"length":40,"kind":"base","height":5,"shape":"rectangle","x":0,"y":0}]}"#.utf8)).sanitized(prompt:"60 x 40 plate with four 5 mm corner holes")
let plateFill = barePlate.features()!
precondition(barePlate.added == ["Corner Holes"] && barePlate.steps[1].width == 5 && plateFill.steps.rebuildBodies().errors.isEmpty && plateFill.notes.count == 1, "plate fill \(barePlate.steps) \(plateFill.notes)")
precondition(DesignPlan.size(before:["holes"],in:"four 6.5 mm holes") == 6.5 && DesignPlan.size(before:["bore"],in:"a ø12 bore") == 12)
// Up To Body: a boss under two bodies stops at the chosen one, skipping
// the nearer body; a body the axis misses can't resolve.
let lowBodyID = UUID(), highBodyID = UUID()
var lowBody = Feature(width:40,height:40,offset:20,depth:4); lowBody.uid = lowBodyID; lowBody.body = lowBodyID
var highBody = Feature(width:40,height:40,offset:40,depth:4); highBody.uid = highBodyID; highBody.body = highBodyID
var toBody = Feature(shape:.circle,width:8,depth:5); toBody.uid = UUID(); toBody.endCondition = .upToBody; toBody.upToBody = highBodyID
precondition(toBody.valid)
var noTarget = toBody; noTarget.upToBody = nil
precondition(!noTarget.valid)
let toBodyResolved = [lowBody,highBody,toBody].supported()!.steps
precondition(abs(toBodyResolved[2].depth-40) < 0.01, "up to body \(toBodyResolved[2].depth)")
var toLow = toBody; toLow.upToBody = lowBodyID
precondition(abs([lowBody,highBody,toLow].supported()!.steps[2].depth-20) < 0.01)
var missBody = toBody; missBody.center = P(100,0)
precondition([lowBody,highBody,missBody].supported() == nil)
precondition([lowBody,highBody,toBodyResolved[2]].supported()!.steps[2].depth == toBodyResolved[2].depth)
// Thin Feature: a 40 × 30 box wall 2 thick, 10 tall: (40·30 − 36·26)·10;
// a tube from a circle; a wall too thick for the profile is invalid.
var thinBox = Feature(width:40,height:30,depth:10); thinBox.thin = 2
precondition(thinBox.valid)
let thinVolume = [thinBox].rebuild().volume
precondition(abs(thinVolume-(1200-936)*10) < 1, "thin box \(thinVolume)")
var thinTube = Feature(shape:.circle,center:P(5,5),width:20,depth:8); thinTube.thin = 1
let tubeVolume = [thinTube].rebuild().volume
precondition(abs(tubeVolume-Float.pi*(100-81)*8) < 0.03*tubeVolume, "thin tube \(tubeVolume)")
var thinTooThick = Feature(width:40,height:30,depth:10); thinTooThick.thin = 16
precondition(!thinTooThick.valid)
var thinWithHole = thinBox; thinWithHole.hole = HoleSpec(kind:.simple,diameter:10,recess:3)
precondition(!thinWithHole.valid)
var thinCut = Feature(width:40,height:30,depth:10)
var thinCutTool = Feature(width:20,height:20,offset:5,depth:5,cut:true); thinCutTool.thin = 2
let thinCutVolume = [thinCut,thinCutTool].rebuild().volume
precondition(abs(thinCutVolume-(12000-(400-256)*5)) < 1, "thin cut \(thinCutVolume)")
let thinRoundTrip = try! JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(thinBox))
precondition(thinRoundTrip.thin == 2)
_ = thinCut
// Rib: a front-plane centerline from (-20,5) to (20,5) thickened 3 and
// extruded Up To Next lands on a wall; an L of two centerlines chains;
// a disconnected centerline is invalid.
func ribSketch(_ lines:[Sketch.Centerline]) -> Sketch {
    var s = Sketch([P(-1,-1),P(1,-1),P(1,1),P(-1,1)])
    s.construction = lines
    return s
}
var ribFeature = Feature(plane:.top,depth:10)
ribFeature.sketch = ribSketch([Sketch.Centerline(a:P(-20,5),b:P(20,5))])
ribFeature.rib = 3
precondition(ribFeature.valid)
let ribVolume = [ribFeature].rebuild().volume
precondition(abs(ribVolume-40*3*10) < 0.5, "rib volume \(ribVolume)")
// Rib draft 5°: 3 thick at the sketch plane, 3+2·tan5°·10 at the part.
var ribDraft = ribFeature; ribDraft.draft = 5
let ribDraftEnd = 3+2*tan(Float(5)*Float.pi/180)*10
let ribDraftVolume = [ribDraft].rebuild().volume
precondition(ribDraft.valid && abs(ribDraftVolume-40*(3+ribDraftEnd)/2*10) < 1, "rib draft \(ribDraftVolume)")
precondition(IndexedMesh([ribDraft].rebuild()).isClosed)
var ribBadDraft = ribFeature; ribBadDraft.draft = 60
precondition(!ribBadDraft.valid)
// Parallel to sketch: the 40 mm path grows 8 mm in-plane, 3 thick about
// the plane: 40·8·3 = 960 mm³, centred on the sketch plane.
var ribPar = ribFeature; ribPar.ribReach = 8; ribPar.endCondition = .symmetric; ribPar.depth = 3
let ribParFaces = [ribPar].rebuild()
precondition(ribPar.valid && abs(ribParFaces.volume-960) < 0.5 && abs(ribParFaces.bounds.low.z+1.5) < 1e-3 && abs(ribParFaces.bounds.high.y-13) < 1e-3, "parallel rib \(ribParFaces.volume) \(ribParFaces.bounds)")
var ribParNeg = ribPar; ribParNeg.ribReach = -8
precondition(abs([ribParNeg].rebuild().bounds.low.y+3) < 1e-3)
var ribParBad = ribPar; ribParBad.depth = 5
precondition(!ribParBad.valid)
var ribL = ribFeature
ribL.sketch = ribSketch([Sketch.Centerline(a:P(0,0),b:P(20,0)),Sketch.Centerline(a:P(0,20),b:P(0,0))])
precondition(ribL.ribPath?.count == 3 && ribL.valid)
let ribLVolume = [ribL].rebuild().volume
precondition(abs(ribLVolume-(20+20)*3*10) < 10, "L rib \(ribLVolume)")
var ribGap = ribFeature
ribGap.sketch = ribSketch([Sketch.Centerline(a:P(0,0),b:P(20,0)),Sketch.Centerline(a:P(0,10),b:P(0,30))])
precondition(!ribGap.valid)
var ribNone = ribFeature; ribNone.sketch = ribSketch([])
precondition(!ribNone.valid)
// Up to next: rib under a roof at z 30 grows to the roof.
var ribRoof = Feature(width:60,height:40,offset:30,depth:4); ribRoof.uid = UUID()
var ribUp = ribFeature; ribUp.endCondition = .upToNext; ribUp.uid = UUID()
let ribUpResolved = [ribRoof,ribUp].supported()!.steps[1]
precondition(abs(ribUpResolved.depth-30) < 0.01, "rib up to next \(ribUpResolved.depth)")
// Mirror Entities keeping the original, and Linear Sketch Pattern: extra
// loops that become separate regions of the same sketch.
var patSketchStep = Feature(plane:.top)
var patLoop = Sketch([P(5,0),P(15,0),P(15,8),P(5,8)])
patLoop.construction = [Sketch.Centerline(a:P(0,-10),b:P(0,20))]
patSketchStep.sketch = patLoop; patSketchStep.sketchOnly = true; patSketchStep.uid = UUID()
let mirroredStep = patSketchStep.mirroringCopy(across:0)!
precondition(mirroredStep.contours?.count == 1 && mirroredStep.contours![0].points.allSatisfy { $0.x <= -5+0.001 })
var mirrorBoss = Feature(depth:2); mirrorBoss.uid = UUID(); mirrorBoss.profile = mirroredStep.uid
let mirrorVolume = [mirroredStep,mirrorBoss].rebuild().volume
precondition(abs(mirrorVolume-2*80*2) < 0.5, "mirror copy volume \(mirrorVolume)")
var mirrorStraddle = patSketchStep; mirrorStraddle.sketch!.construction = [Sketch.Centerline(a:P(10,-10),b:P(10,20))]
precondition(mirrorStraddle.mirroringCopy(across:0) == nil, "overlapping mirror copy must be refused")
let gridStep = patSketchStep.linearSketchPattern(columns:3,rows:2,dx:15,dy:12)!
precondition(gridStep.contours?.count == 5)
var gridBoss = Feature(depth:1); gridBoss.uid = UUID(); gridBoss.profile = gridStep.uid
let gridVolume = [gridStep,gridBoss].rebuild().volume
precondition(abs(gridVolume-6*80) < 0.5, "pattern volume \(gridVolume)")
precondition(patSketchStep.linearSketchPattern(columns:3,rows:1,dx:5,dy:0) == nil, "overlapping pattern must be refused")
// Circular Sketch Pattern: six 4 × 4 squares at radius 20 around the
// origin; a 90° turn keeps a square's horizontal relation (swapped).
var ringStep = Feature(plane:.top)
var ringLoop = Sketch([P(18,-2),P(22,-2),P(22,2),P(18,2)])
ringLoop.edges[0].axis = .horizontal
ringStep.sketch = ringLoop; ringStep.sketchOnly = true; ringStep.uid = UUID()
let ringed = ringStep.circularSketchPattern(count:6,degrees:360)!
precondition(ringed.contours?.count == 5)
var ringBoss = Feature(depth:3); ringBoss.uid = UUID(); ringBoss.profile = ringed.uid
let circRingVolume = [ringed,ringBoss].rebuild().volume
precondition(abs(circRingVolume-6*16*3) < 0.5, "ring volume \(circRingVolume)")
let quarterTurn = ringLoop.rotated(about:.zero,degrees:90)!
precondition(quarterTurn.edges[0].axis == .vertical && abs(quarterTurn.points[0].x-2) < 1e-4)
precondition(ringLoop.rotated(about:.zero,degrees:30)!.edges[0].axis == .free)
precondition(ringStep.circularSketchPattern(count:30,degrees:360) == nil, "crowded ring must be refused")
let arcSpread = ringStep.circularSketchPattern(count:3,degrees:90)!
precondition(arcSpread.contours!.last!.points.allSatisfy { $0.y > 17 }, "last copy at 90°")
// Configurations: a "Large" variant overrides plate = 60 and suppresses
// a bore; switching back to Default restores both; resolution keeps the
// stored values so switching repeatedly is stable.
var cfgEq = Feature()
cfgEq.variables = [Variable(name:"plate",expression:"40"),Variable(name:"thick",expression:"plate/8")]
cfgEq.uid = UUID()
var cfgPlate = Feature(width:1,height:1,depth:1); cfgPlate.uid = UUID()
cfgPlate.bindings = ["width":"plate","height":"plate","depth":"thick"]
var cfgBore = Feature(shape:.circle,width:10,offset:-1,depth:30,cut:true); cfgBore.uid = UUID()
cfgEq.configurations = [Configuration(name:"Large",values:["plate":"60"],suppressed:[cfgBore.uid!])]
precondition(cfgEq.valid)
let cfgPart = [cfgEq,cfgPlate,cfgBore]
let cfgDefault = cfgPart.rebuild().volume
precondition(abs(cfgDefault-(1600*5-Float.pi*25*5)) < 2, "default \(cfgDefault)")
let cfgLargePart = cfgPart.activating(configuration:"Large")
precondition(cfgLargePart[0].activeConfiguration == "Large" && cfgLargePart[0].valid)
let cfgLarge = cfgLargePart.rebuild().volume
precondition(abs(cfgLarge-3600*7.5) < 2, "large \(cfgLarge)")
let cfgStored = cfgLargePart.supported()!.steps
let cfgBack = cfgStored.activating(configuration:nil)
precondition(abs(cfgBack.rebuild().volume-cfgDefault) < 0.5, "back to default")
precondition(cfgBack[2].suppressed == false)
var cfgBadName = cfgEq; cfgBadName.configurations!.append(Configuration(name:"Large"))
precondition(!cfgBadName.valid)
var cfgBadVar = cfgEq; cfgBadVar.configurations = [Configuration(name:"X",values:["nope":"1"])]
precondition(!cfgBadVar.valid)
var cfgBadActive = cfgEq; cfgBadActive.activeConfiguration = "Missing"
precondition(!cfgBadActive.valid)
var cfgOnFeature = cfgPlate; cfgOnFeature.configurations = []
precondition(!cfgOnFeature.valid)
precondition(cfgPart.activating(configuration:"Nope")[0].activeConfiguration == nil)
// Perpendicular and Angle mates orient a part's face relative to the
// target face; Angle stores degrees in gap and must lie in 0…180.
let mateBase = Component(name:"Base",features:[Feature(width:40,height:40,depth:5)],fixed:true)
var mateArm = Component(name:"Arm",features:[Feature(width:10,height:4,depth:30)])
mateArm.placement.translation = V(0,0,20)
var mateAssy = Assembly(parts:[mateBase,mateArm])
let armFace = Datum(point:V(0,2,15),normal:V(0,1,0))
let baseTop = Datum(point:V(0,0,5),normal:V(0,0,1))
precondition(mateAssy.constrain(1,to:0,by:Mate(kind:.perpendicular,moving:armFace,target:baseTop)))
let perpNormal = mateAssy.poses()![1].rotation.act(armFace.normal)
precondition(abs(dot(perpNormal,V(0,0,1))) < 0.001, "perpendicular \(perpNormal)")
var angleAssy = Assembly(parts:[mateBase,mateArm])
precondition(angleAssy.constrain(1,to:0,by:Mate(kind:.angle,moving:armFace,target:baseTop,gap:30)))
let angledNormal = angleAssy.poses()![1].rotation.act(armFace.normal)
precondition(abs(acos(min(1,dot(angledNormal,V(0,0,1))))*180 / .pi-30) < 0.05, "angle \(angledNormal)")
precondition(!Mate(kind:.angle,moving:armFace,target:baseTop,gap:200).valid)
let angleCoded = try! JSONDecoder().decode(Mate.self,from:JSONEncoder().encode(Mate(kind:.angle,moving:armFace,target:baseTop,gap:45)))
precondition(angleCoded.kind == .angle && angleCoded.gap == 45)
// Limit distance clamps the face gap into [min,max]; Tangent rests a
// cylinder axis one radius above a plane, parallel to it.
var limitAssy = Assembly(parts:[mateBase,mateArm])
let armBottom = Datum(point:V(0,0,0),normal:V(0,0,-1))
precondition(limitAssy.constrain(1,to:0,by:Mate(kind:.limit,moving:armBottom,target:baseTop,gap:2,gapMax:8)))
let limitHeight = limitAssy.poses()![1].point(armBottom.point).z-5
precondition(abs(limitHeight-8) < 0.01, "limit \(limitHeight)")
var limitLow = Assembly(parts:[mateBase,mateArm]); limitLow.parts[1].placement.translation = V(0,0,5.5)
precondition(limitLow.constrain(1,to:0,by:Mate(kind:.limit,moving:armBottom,target:baseTop,gap:2,gapMax:8)))
precondition(abs(limitLow.poses()![1].point(armBottom.point).z-7) < 0.01)
var limitInside = Assembly(parts:[mateBase,mateArm]); limitInside.parts[1].placement.translation = V(0,0,10)
precondition(limitInside.constrain(1,to:0,by:Mate(kind:.limit,moving:armBottom,target:baseTop,gap:2,gapMax:8)))
precondition(abs(limitInside.poses()![1].point(armBottom.point).z-10) < 0.01)
precondition(!Mate(kind:.limit,moving:armBottom,target:baseTop,gap:8,gapMax:2).valid)
precondition(!Mate(kind:.limit,moving:armBottom,target:baseTop,gap:2).valid)
let rollerAxis = Datum(point:V(0,0,0),normal:V(0,0.6,0.8))
var tangentAssy = Assembly(parts:[mateBase,mateArm])
precondition(tangentAssy.constrain(1,to:0,by:Mate(kind:.tangent,moving:rollerAxis,target:baseTop,gap:4)))
let tangentPose = tangentAssy.poses()![1]
precondition(abs(dot(tangentPose.rotation.act(rollerAxis.normal),V(0,0,1))) < 0.001)
precondition(abs(tangentPose.point(rollerAxis.point).z-9) < 0.01, "tangent \(tangentPose.point(rollerAxis.point))")
precondition(!Mate(kind:.tangent,moving:rollerAxis,target:baseTop,gap:0).valid)
let limitCoded = try! JSONDecoder().decode(Mate.self,from:JSONEncoder().encode(Mate(kind:.limit,moving:armBottom,target:baseTop,gap:1,gapMax:3)))
precondition(limitCoded.kind == .limit && limitCoded.gapMax == 3)
// Drawing Section A-A: a plate with a through bore, cut at mid-depth.
let secPart = [Feature(width:30,height:20,depth:10),Feature(shape:.circle,center:.zero,width:8,offset:-1,depth:20,cut:true)]
let secView = Projection.section(faces:secPart.rebuild())!
precondition(secView.view == .section && abs(secView.cut ?? 99) < 1e-4)
precondition(!secView.hatch.isEmpty)
let secQuarter = Projection.section(faces:secPart.rebuild(),at:0.25)!
precondition(abs(secQuarter.cut!+5) < 1e-4 && Projection.section(faces:secPart.rebuild(),at:0) == nil)
precondition(secView.hatch.allSatisfy { h in let m = (h.a+h.b)/2; return abs(m.x) >= 4-0.01 }, "hatch inside the bore")
precondition(abs(secView.size.x-30) < 0.01 && abs(secView.size.y-10) < 0.01, "section size \(secView.size)")
// Bore walls show as vertical lines at x = ±4 in the section.
precondition([Float(-4),4].allSatisfy { x in secView.strokes.contains { !$0.hidden && abs($0.a.x-x) < 0.01 && abs($0.b.x-x) < 0.01 } })
var secSheet = Drawing(name:"Section",views:DrawingView.allCases.filter { $0 != .section && $0 != .detail }.map { Projection($0,faces:secPart.rebuild(),features:secPart) })
secSheet.section = secView; secSheet.showsSection = true
precondition(secSheet.shown.map(\.view) == [.top,.front,.right,.section])
precondition(try! secSheet.pdf().count > 1000)
// Detail view B: strokes clipped to a circle and magnified 2x.
let detFront = Projection(.front,faces:secPart.rebuild(),features:secPart)
let detView = Projection.detail(of:detFront,center:P(15,5),radius:4)!
precondition(detView.view == .detail && detView.magnify == 2 && abs(detView.size.x-16) < 1e-4)
precondition(!detView.strokes.isEmpty && detView.strokes.allSatisfy { length($0.a-P(15,5)) <= 8.01 && length($0.b-P(15,5)) <= 8.01 })
// The right edge x=15 runs from z=1 to z=9 inside the circle → 16 long at 2x.
precondition(detView.strokes.contains { abs($0.a.x-15) < 1e-3 && abs($0.b.x-15) < 1e-3 && abs(abs($0.b.y-$0.a.y)-16) < 0.01 })
precondition(Projection.detail(of:detFront) != nil)
var detSheet = secSheet; detSheet.showsSection = false; detSheet.detail = detView; detSheet.showsDetail = true
precondition(detSheet.shown.last?.view == .detail)
precondition(try! detSheet.pdf().count > 1000)
// Trim outline: a 20×20 square cut by a vertical centerline at x = 4,
// tapping the right part, leaves a 14×20 rectangle.
var toSketch = Sketch([P(-10,-10),P(10,-10),P(10,10),P(-10,10)])
toSketch.construction = [Sketch.Centerline(a:P(4,-12),b:P(4,12))]
let toTrimmed = toSketch.trimmingOutline(by:0,removing:P(8,0))!
precondition(abs(abs(toTrimmed.signedArea)-280) < 1e-3 && toTrimmed.points.count == 4, "trim outline \(toTrimmed.signedArea)")
precondition(toTrimmed.points.allSatisfy { $0.x <= 4+1e-4 })
precondition(toSketch.trimmingOutline(by:0,removing:P(4,0)) == nil)            // on the line
var toMiss = toSketch; toMiss.construction = [Sketch.Centerline(a:P(15,-12),b:P(15,12))]
precondition(toMiss.trimmingOutline(by:0,removing:P(20,0)) == nil)             // misses
// IGES: every record is 80 columns, sections are in order, the
// terminate line counts them, and a box gives its 12 edges.
let igesText = String(decoding:[Feature(width:30,height:20,depth:10)].rebuild().iges(name:"Box"),as:UTF8.self)
let igesLines = igesText.split(separator:"\n").map(String.init)
precondition(igesLines.allSatisfy { $0.count == 80 }, "IGES widths \(Set(igesLines.map(\.count)))")
let igesSections = igesLines.map { $0[$0.index($0.startIndex,offsetBy:72)] }
precondition(String(igesSections).range(of:"^S+G+D+P+T$",options:.regularExpression) != nil)
let igesD = igesSections.filter { $0 == "D" }.count, igesP = igesSections.filter { $0 == "P" }.count
precondition(igesD == 24, "IGES entities \(igesD/2)")
precondition(igesLines.last!.hasPrefix(String(format:"S%7dG%7dD%7dP%7d",1,igesSections.filter { $0 == "G" }.count,igesD,igesP)))
precondition(igesLines.filter { $0.hasPrefix("110,") }.count == 12)
precondition(igesLines.first { $0.hasSuffix("G      1") }!.hasPrefix("1H,,1H;,3HBox,"))
// IGES import: a 30×20 rectangle from our own writer (z = 0 lines) plus
// a hand-written full-circle arc reads back as a DXF profile with a hole.
let igRect: [(V,V)] = [(V(0,0,0),V(30,0,0)),(V(30,0,0),V(30,20,0)),(V(30,20,0),V(0,20,0)),(V(0,20,0),V(0,0,0)),(V(1,1,5),V(2,2,5))]
var igText = String(decoding:IGES.lines(igRect,name:"R"),as:UTF8.self)
// Add a circle (type 100, centre 15,10, r 4) as directory 11/12 and parameter line.
var igLines = igText.split(separator:"\n").map(String.init)
let igDCount = igLines.filter { $0.dropFirst(72).hasPrefix("D") }.count, igPCount = igLines.filter { $0.dropFirst(72).hasPrefix("P") }.count
func igPad(_ s:String,_ c:String,_ n:Int) -> String { s.padding(toLength:72,withPad:" ",startingAt:0)+c+String(format:"%7d",n) }
let igArcD = [String(format:"%8d%8d%8d%8d%8d%8d%8d%8d%@",100,igPCount+1,0,0,0,0,0,0,"00000000")+"D"+String(format:"%7d",igDCount+1),
              String(format:"%8d%8d%8d%8d%8d",100,0,0,1,0)+String(repeating:" ",count:24)+String(format:"%8d",0)+"D"+String(format:"%7d",igDCount+2)]
let igArcP = "100,0.,15.,10.,19.,10.,19.,10.;".padding(toLength:64,withPad:" ",startingAt:0)+String(format:"%8d",igDCount+1)+"P"+String(format:"%7d",igPCount+1)
let igLastD = igLines.lastIndex { $0.dropFirst(72).hasPrefix("D") }!
igLines.insert(contentsOf:igArcD,at:igLastD+1)
igLines.insert(igArcP,at:igLines.lastIndex { $0.dropFirst(72).hasPrefix("P") }!+1)
igText = igLines.joined(separator:"\n")
let igRead = try! IGES.profileDXF(Data(igText.utf8))
precondition(igRead.ignored == 1, "ignored \(igRead.ignored)")      // the z = 5 line
let igDrawing = try! DXFDrawing(data:Data(igRead.dxf.utf8))
let igContours = try! igDrawing.contours(unit:.mm,centered:false)
precondition(!igContours.profiles.isEmpty, "IGES profiles")
precondition((try? IGES.profileDXF(Data("hello".utf8))) == nil)
// IGES solid (186): 30×20×10 plate with a Ø8 hole. Lines, full-circle
// arcs (the top one placed by a 124 transform), planes and a cylinder.
func igesSolid() -> String {
    var ents = [(Int,[String],Int)]()
    func add(_ type:Int,_ params:[Any],transform:Int = 0) -> Int { ents.append((type,params.map { "\($0)" },transform)); return 2*ents.count-1 }
    let corners:[(Double,Double)] = [(-15,-10),(15,-10),(15,10),(-15,10)]
    var vl = [Any](); vl.append(10)
    for z in [0.0,10.0] { for c in corners { vl += [c.0,c.1,z] } }
    vl += [4.0,0.0,0.0,4.0,0.0,10.0]
    let verts = add(502,vl)
    let up = add(124,[1,0,0,0, 0,1,0,0, 0,0,1,10])
    func line(_ a:Int,_ b:Int) -> [Any] { let l = add(110,[0,0,0,1,0,0]); return [l,verts,a,verts,b] }
    var el = [[Any]]()
    for i in 0..<4 { el.append(line(i+1,(i+1)%4+1)) }            // 1-4 bottom
    for i in 0..<4 { el.append(line(i+5,(i+1)%4+5)) }            // 5-8 top
    for i in 0..<4 { el.append(line(i+1,i+5)) }                  // 9-12 vertical
    el.append([add(100,[0,0,0,4,0,4,0]),verts,9,verts,9])        // 13 bottom circle
    el.append([add(100,[0,0,0,4,0,4,0],transform:up),verts,10,verts,10]) // 14 top circle
    let edges = add(504,[el.count]+el.flatMap { $0 })
    func loop(_ es:[(Int,Int)]) -> Int { add(508,[es.count]+es.flatMap { [0,edges,$0.0,$0.1,0] as [Any] }) }
    func pt(_ x:Double,_ y:Double,_ z:Double) -> Int { add(116,[x,y,z]) }
    func dir(_ x:Double,_ y:Double,_ z:Double) -> Int { add(123,[x,y,z]) }
    func plane(_ n:(Double,Double,Double)) -> Int { add(190,[pt(0,0,0),dir(n.0,n.1,n.2)]) }
    var faces = [(Int,Int)]()
    faces.append((add(510,[plane((0,0,-1)),2,1,loop([(1,1),(2,1),(3,1),(4,1)]),loop([(13,1)])]),1))
    faces.append((add(510,[add(190,[pt(0,0,10),dir(0,0,1)]),2,1,loop([(5,1),(6,1),(7,1),(8,1)]),loop([(14,1)])]),1))
    for i in 0..<4 {
        let n:[(Double,Double,Double)] = [(0,-1,0),(1,0,0),(0,1,0),(-1,0,0)]
        faces.append((add(510,[add(190,[pt(corners[i].0,corners[i].1,0),dir(n[i].0,n[i].1,n[i].2)]),1,1,loop([(i+1,1),((i+1)%4+9,1),(i+5,0),(i+9,0)])]),1))
    }
    let cyl = add(192,[pt(0,0,0),dir(0,0,1),4.0])
    faces.append((add(510,[cyl,2,1,loop([(13,1)]),loop([(14,1)])]),0))
    let shell = add(514,[faces.count]+faces.flatMap { [$0.0,$0.1] as [Any] })
    _ = add(186,[shell,1,0])
    var d = [String](), pl = [String]()
    for (k,e) in ents.enumerated() {
        let de = 2*k+1, record = ([String(e.0)]+e.1).joined(separator:",")+";"
        var rest = Substring(record), first = pl.count+1, count = 0
        while !rest.isEmpty { pl.append(String(rest.prefix(64)).padding(toLength:64,withPad:" ",startingAt:0)+String(format:"%8d",de)+"P"+String(format:"%7d",pl.count+1)); rest = rest.dropFirst(64); count += 1 }
        d.append(String(format:"%8d%8d%8d%8d%8d%8d%8d%8d%8@",e.0,first,0,0,0,0,e.2,0,"00000000")+"D"+String(format:"%7d",de))
        d.append(String(format:"%8d%8d%8d%8d%8d",e.0,0,0,count,0)+String(repeating:" ",count:24)+String(format:"%8d",0)+"D"+String(format:"%7d",de+1))
        first = 0
    }
    let g = "1H,,1H;,1HT,1HT,1HT,1HT,32,38,6,308,15,1HT,1.,2,2HMM,1,0.1,1H0,0.001,100.,1H0,1H0,11,0,1H0;".padding(toLength:72,withPad:" ",startingAt:0)+"G      1"
    let sLine = "test".padding(toLength:72,withPad:" ",startingAt:0)+"S      1"
    let t = String(format:"S%7dG%7dD%7dP%7d",1,1,d.count,pl.count).padding(toLength:72,withPad:" ",startingAt:0)+"T      1"
    return ([sLine,g]+d+pl+[t]).joined(separator:"\n")
}
let igText2 = igesSolid()
precondition(igText2.split(separator:"\n").allSatisfy { $0.count == 80 }, "IGES test widths")
let igSolid = try! IGES.solid(Data(igText2.utf8))
let igVol = igSolid.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(igVol-(6000-Float.pi*160)) < 0.01*6000, "IGES solid \(igVol)")
precondition((try? IGES.solid(IGES.lines([(V(0,0,0),V(1,0,0))]))) == nil)
// Per-configuration plain dimensions: "Tall" makes the plate 25 deep
// without any equation; Default returns to 10; a configured dimension
// with no stored Default is invalid.
var pdPlate = Feature(width:20,height:20,depth:10); pdPlate.uid = UUID()
var pdEq = Feature(); pdEq.variables = []
pdEq.configurations = [Configuration(name:"Tall",dimensions:[Configuration.key(pdPlate.uid!,"depth"):25])]
pdEq.dimensionDefaults = [Configuration.key(pdPlate.uid!,"depth"):10]
pdEq.uid = UUID()
precondition(pdEq.valid)
let pdDefault = [pdEq,pdPlate].supported()!.steps[1].depth
let pdTall = [pdEq,pdPlate].activating(configuration:"Tall").supported()!.steps[1].depth
precondition(pdDefault == 10 && pdTall == 25, "dims \(pdDefault) \(pdTall)")
// Idempotent: resolving the resolved Tall steps keeps 25, and switching back gives 10.
let pdResolved = [pdEq,pdPlate].activating(configuration:"Tall").supported()!.steps
precondition(pdResolved.supported()!.steps[1].depth == 25 && pdResolved.activating(configuration:nil).supported()!.steps[1].depth == 10)
var pdNoDefault = pdEq; pdNoDefault.dimensionDefaults = nil
precondition(!pdNoDefault.valid)
var pdBadKey = pdEq; pdBadKey.dimensionDefaults = ["nonsense":1]
precondition(!pdBadKey.valid)
// Boundary: three square sections 20 / 30 / 20 blended smoothly bulge
// past the straight loft through the same sections; one extra section is
// required.
var bLoft = Feature(width:20,height:20)
bLoft.loft = [LoftSection(Feature(width:30,height:30,offset:10)),LoftSection(Feature(width:20,height:20,offset:20))]
precondition(bLoft.valid)
let ruledVolume = [bLoft].rebuild().volume
var bSmooth = bLoft; bSmooth.boundary = true
precondition(bSmooth.valid && bSmooth.name.hasPrefix("Boundary"))
let smoothVolume = [bSmooth].rebuild().volume
precondition(smoothVolume > ruledVolume+50 && smoothVolume < 30*30*20, "boundary \(smoothVolume) vs loft \(ruledVolume)")
var bOne = Feature(width:20,height:20); bOne.loft = [LoftSection(Feature(width:30,height:30,offset:10))]; bOne.boundary = true
precondition(!bOne.valid)
var bNone = Feature(width:20,height:20); bNone.boundary = true
precondition(!bNone.valid)
// Angled reference plane: Top at offset 5 turned 30° about the X line at
// y = 10: the hinge stays put, local Y tilts up, normal leans to −Y.
var apBase = Feature(plane:.top); apBase.offset = 5
let apPlane = apBase.angledPlane(degrees:30,hinge:10,aboutY:false)!
precondition(length(apPlane.map(V(7,0,0))-V(7,10,5)) < 1e-4, "hinge \(apPlane.map(V(7,0,0)))")
precondition(length(apPlane.map(V(0,10,0))-V(0,10+10*cos(Float.pi/6),5+10*sin(Float.pi/6))) < 1e-4)
precondition(length(apPlane.axis-V(0,-sin(Float.pi/6),cos(Float.pi/6))) < 1e-4)
// Front plane turned 90° about its Y axis lands on Right's orientation (±).
let apFront = Feature(plane:.front).angledPlane(degrees:90,hinge:0,aboutY:true)!
precondition(abs(abs(dot(apFront.axis,Plane.right.map(V(0,0,1))))-1) < 1e-4)
// A sketch on the angled plane builds a boss along its normal.
var apBoss = Feature(plane:apPlane.plane,center:.zero,width:10,height:10,depth:4); apBoss.frame = apPlane.frame
precondition(abs([apBoss].rebuild().volume-400) < 0.5)
// Flex: a 20×20×60 block twisted 90° keeps its volume (each slice is
// rotated); tapered to 50% the volume is 24000·(1 − ½ + ¼/3) = 14000.
// Bent 90°, the volume is unchanged to first order and the top moves over.
var fxBlock = Feature(width:20,height:20,depth:60)
fxBlock.uid = UUID()
var fxStep = Feature(); fxStep.flex = Flex(mode:.twist,amount:90)
precondition(fxStep.valid)
let fxTwist = [fxBlock,fxStep].rebuild()
precondition(abs(fxTwist.volume-24000) < 0.01*24000, "twist volume \(fxTwist.volume)")
precondition(IndexedMesh(fxTwist).isClosed, "twist closed")
fxStep.flex = Flex(mode:.taper,amount:50)
let fxTaper = [fxBlock,fxStep].rebuild()
precondition(abs(fxTaper.volume-14000) < 0.01*14000, "taper volume \(fxTaper.volume)")
fxStep.flex = Flex(mode:.bend,amount:90)
let fxBend = [fxBlock,fxStep].rebuild()
precondition(abs(fxBend.volume-24000) < 0.03*24000 && fxBend.bounds.high.x > 30, "bend \(fxBend.volume) \(fxBend.bounds.high)")
precondition(!Flex(mode:.taper,amount:100).valid)
// Point deform: lift the top of a 40×40×20 block 3 mm at its centre with
// a 10 mm radius: added volume 3·2π·R²/6 = π·100.
var fxPlate = Feature(width:40,height:40,depth:20); fxPlate.uid = UUID()
var fxDeform = Feature(); fxDeform.flex = Flex(mode:.deform,amount:3,axis:2,point:V(0,0,20),radius:10)
precondition(fxDeform.valid)
let fxDented = [fxPlate,fxDeform].rebuild()
precondition(abs(fxDented.volume-32000-Float.pi*100) < 0.05*Float.pi*100 && IndexedMesh(fxDented).isClosed, "deform \(fxDented.volume-32000)")
precondition(abs(fxDented.bounds.high.z-23) < 0.05)
// Curvature: side facets of a Ø20 cylinder read ≈ 1/10; flat caps read 0.
let cvFaces = [Feature(shape:.circle,width:20,height:20,depth:30)].rebuild()
let cvNormals = SurfaceNormals(cvFaces)
let cvSide = cvFaces.filter { abs($0.normal.z) < 0.1 }.map { Curvature.of($0,normals:cvNormals) }
let cvCap = cvFaces.filter { abs($0.normal.z) > 0.9 }.map { Curvature.of($0,normals:cvNormals) }
precondition(!cvSide.isEmpty && cvSide.allSatisfy { abs($0-0.1) < 0.02 }, "curvature \(cvSide.prefix(4))")
precondition(cvCap.allSatisfy { $0 == 0 })
precondition(Curvature.color(0,tight:1) == V(0.22,0.38,0.85) && length(Curvature.color(2,tight:1)-V(0.9,0.22,0.2)) < 1e-5)
// Sketch Picture: validated and round-trips through JSON.
var spStep = Feature(); spStep.sketchOnly = true; spStep.sketch = Sketch([P(0,0),P(10,0),P(10,10)])
spStep.picture = SketchPicture(image:Data([0xFF,0xD8,0xFF]),center:P(5,5),width:120,opacity:0.4)
precondition(spStep.valid)
let spDecoded = try! JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(spStep))
precondition(spDecoded.picture == spStep.picture)
spStep.picture!.width = 0
precondition(!spStep.valid)
// Reference geometry: no solid, valid, survives JSON, draws lines.
var rgBlock = Feature(width:20,height:20,depth:10); rgBlock.uid = UUID()
var rgAxis = Feature(); rgAxis.refGeometry = .axis(origin:.zero,direction:V(0,0,1)); rgAxis.uid = UUID()
var rgPose = Placement(translation:V(5,0,0)); rgPose.move(by:.zero,degrees:V(0,0,90))
var rgCsys = Feature(); rgCsys.refGeometry = .coordinateSystem(rgPose); rgCsys.uid = UUID()
precondition(rgAxis.valid && rgCsys.valid && rgAxis.isReference)
precondition(abs([rgBlock,rgAxis,rgCsys].rebuild().volume-4000) < 0.01)
precondition(try! JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(rgCsys)).refGeometry == rgCsys.refGeometry)
precondition(RefGeometry.point(.zero).lines(size:30).count == 3 && !RefGeometry.axis(origin:.zero,direction:V(0,0,2)).valid)
// A sketch on the coordinate system's XY plane follows its rotation.
var rgSketch = Feature(plane:.top,center:P(10,0),width:4,height:4,depth:2); rgSketch.frame = rgPose
precondition(length(rgSketch.map(V(10,0,0))-V(5,10,0)) < 1e-4)
// Variable-radius fillet: one corner of a 40×40×30 block blends from R2 at
// the bottom to R8 at the top: removes (1−π/4)·30·∫(2+6t)²dt = (1−π/4)·840.
var vrBlock = Feature(width:40,height:40,depth:30)
vrBlock.treatment = EdgeTreatment(corners:[0:Finish(kind:.fillet,size:2,endSize:8)])
precondition(vrBlock.valid, "variable fillet valid")
let vrVolume = [vrBlock].rebuild().volume
precondition(abs((48000-vrVolume)-(1-Float.pi/4)*840) < 0.03*(1-Float.pi/4)*840, "variable fillet removed \(48000-vrVolume)")
precondition(!Finish(kind:.chamfer,size:2,endSize:3).valid)
// Reference axis → centerline: a Z axis through (30,0,0) lands in a
// Front-plane sketch as a vertical centerline at x = 30; revolving a
// 10×10 square centred at x = 10 about it sweeps radius 15…25 — volume π(25²−15²)·10.
let raSketchStep = Feature(plane:.front)
let raLine = raSketchStep.centerline(throughAxis:V(30,0,0),direction:V(0,0,1))!
precondition(abs(raLine.a.x-30) < 1e-3 && abs(raLine.b.x-30) < 1e-3, "axis line \(raLine)")
precondition(Feature(plane:.top).centerline(throughAxis:V(0,0,0),direction:V(0,0,1)) == nil)   // not in plane
var raRev = Feature(plane:.front); raRev.sketch = Sketch([P(5,-5),P(15,-5),P(15,5),P(5,5)])
raRev.sketch!.construction = [raLine]; raRev.revolveAxis = 0; raRev.revolution = 360
let raVolume = [raRev].rebuild().volume
precondition(abs(raVolume-Float.pi*(625-225)*10) < 0.02*Float.pi*4000, "axis revolve \(raVolume)")
// Full-round fillet: a 40×6×20 rib rounds its top across the 6 mm side:
// 40·6·17 + 40·π·9/2.
for (frW,frH) in [(Float(40),Float(6)),(6,40)] {
    var frRib = Feature(width:frW,height:frH,depth:20); frRib.fullRound = true; frRib.angle = 30
    precondition(frRib.valid)
    let frSolid = [frRib].rebuild()
    let frExpected = 40*6*17+40*Float.pi*9/2
    precondition(abs(frSolid.volume-frExpected) < 0.01*frExpected && IndexedMesh(frSolid).isClosed, "full round \(frSolid.volume) vs \(frExpected)")
    precondition(abs(frSolid.bounds.high.z-20) < 1e-3)
}
var frFlat = Feature(width:40,height:6,depth:2); frFlat.fullRound = true
precondition(!frFlat.valid)
// Grow: a 20×20×10 box grown by 1 is exactly 22×22×12.
let grBox = [Feature(width:20,height:20,depth:10)].rebuild().grown(by:1)
precondition(abs(grBox.volume-22*22*12) < 0.0005*5808 && abs(grBox.bounds.high.z-11) < 1e-4, "grown \(grBox.volume)")
// Indent: a 10×10 peg body sunk 4 mm into a 40×40×10 plate (top at z = 10),
// clearance 0.5 → the plate loses an 11×11×4.5 pocket; the peg stays.
var idPlate = Feature(width:40,height:40,depth:10); idPlate.uid = UUID()
let idPegID = UUID()
var idPeg = Feature(width:10,height:10,offset:6,depth:10); idPeg.uid = idPegID; idPeg.body = idPegID
var idOp = Feature(); idOp.boolean = BodyBoolean(operation:.subtract,tool:idPegID,keepTool:true,clearance:0.5)
let idResult = [idPlate,idPeg,idOp].rebuildBodies()
let idPlateVol = idResult.solids[.primarySolid]?.volume ?? 0
precondition(abs(idPlateVol-(16000-11*11*4.5)) < 0.5 && abs((idResult.solids[idPegID]?.volume ?? 0)-1000) < 0.01, "indent \(idPlateVol)")
// Thicken: the top face of a box thickened 3 mm → a 20×20×3 slab on top;
// a cylinder's side patch thickened 2 mm → a tube of radius 10…12, height 30.
let tkBox = [Feature(width:20,height:20,depth:10)].rebuild()
let tkTop = tkBox.indices.first { tkBox[$0].normal.z > 0.9 }!
let tkSlab = tkBox.smoothPatch(from:tkTop).thickened(by:3,id:0)!
precondition(abs(tkSlab.volume-1200) < 0.01 && IndexedMesh(tkSlab).isClosed && abs(tkSlab.bounds.high.z-13) < 1e-4, "slab \(tkSlab.volume)")
let tkCyl = [Feature(shape:.circle,width:20,height:20,depth:30)].rebuild()
let tkSide = tkCyl.indices.first { abs(tkCyl[$0].normal.z) < 0.1 }!
let tkPatch = tkCyl.smoothPatch(from:tkSide)
precondition(tkPatch.count == tkCyl.filter { abs($0.normal.z) < 0.1 }.count, "patch \(tkPatch.count)")
let tkTube = tkPatch.thickened(by:2,id:0)!
precondition(abs(tkTube.volume-Float.pi*(144-100)*30) < 0.03*Float.pi*44*30 && IndexedMesh(tkTube).isClosed, "tube \(tkTube.volume)")
precondition(abs(tkBox.smoothPatch(from:tkTop).thickened(by:-3,id:0)!.volume-1200) < 0.01)
// Reference points snap in Measure.
var msPoint = Feature(); msPoint.refGeometry = .point(V(7,8,9)); msPoint.uid = UUID()
precondition([msPoint].measureSnaps(names:{ _ in "Point1" }).contains { $0.point == V(7,8,9) && $0.label == "Point1" })
// Tap snapping: within the radius → nearest candidate, else the hit.
precondition(SnapPoint.snapped(V(9.6,0,0),to:[V(10,0,0),V(0,0,0)],radius:1) == (V(10,0,0),true))
precondition(SnapPoint.snapped(V(5,0,0),to:[V(10,0,0),V(0,0,0)],radius:1).snapped == false)
// Plane normal to a path: halfway along the L (30 + 20 = 50 → 25 along
// the first leg) on Top: origin (25,0,0), normal +X.
let pnPlane = smFeatureLPath()
func smFeatureLPath() -> Feature? {
    var f = Feature(plane:.top); f.sketchOnly = true; f.sketch = Sketch()
    f.sketch!.construction = [Sketch.Centerline(a:P(0,0),b:P(30,0)),Sketch.Centerline(a:P(30,0),b:P(30,20))]
    return f.planeNormalToPath(at:0.5)
}
precondition(pnPlane != nil && length(pnPlane!.origin-V(25,0,0)) < 1e-4 && length(pnPlane!.axis-V(1,0,0)) < 1e-4, "normal plane \(String(describing:pnPlane?.origin))")
// Reference-axis mate: a pin's Z axis concentric with a plate's axis at
// (20,15) puts the pin there.
var raPlateAxis = Feature(); raPlateAxis.refGeometry = .axis(origin:V(20,15,0),direction:V(0,0,1)); raPlateAxis.label = "Axis1"
var raPinAxis = Feature(); raPinAxis.refGeometry = .axis(origin:.zero,direction:V(0,0,1)); raPinAxis.label = "Axis1"
var raAssembly = Assembly(parts:[Component(name:"Plate",features:[Feature(width:60,height:60,depth:5),raPlateAxis],fixed:true),
                                 Component(name:"Pin",features:[Feature(shape:.circle,width:6,depth:20),raPinAxis])])
raAssembly.parts[1].placement.translation = V(-30,5,0)
let raMoving = raAssembly.parts[1].referenceDatums[0], raTarget = raAssembly.parts[0].referenceDatums[0]
precondition(raMoving.axis && raAssembly.constrain(1,to:0,by:Mate(kind:.concentric,moving:raMoving.datum,target:raTarget.datum)))
let raPose = raAssembly.poses()![1].translation
precondition(abs(raPose.x-20) < 1e-3 && abs(raPose.y-15) < 1e-3, "axis mate \(raPose)")
var raCsys = Feature(); raCsys.refGeometry = .coordinateSystem(Placement()); raCsys.label = "CS"
precondition(Component(name:"C",features:[raCsys]).referenceDatums.map(\.name) == ["CS XY","CS YZ","CS ZX"])
// Surfaces: an open L of centerlines (30 then 20) extruded 10 gives 2
// quads × 2 sides, area 500 per side; no solid. Thickened 2 mm → ≈ 1000.
var sfStep = Feature(); sfStep.sketch = Sketch()
sfStep.sketch!.construction = [Sketch.Centerline(a:P(0,0),b:P(30,0)),Sketch.Centerline(a:P(30,0),b:P(30,20))]
sfStep.surface = SurfaceSpec(kind:.extrude,amount:10); sfStep.uid = UUID()
precondition(sfStep.valid && sfStep.isReference && [sfStep].rebuild().isEmpty)
let sfFaces = [sfStep].surfaceFaces()
precondition(sfFaces.count == 4 && sfFaces.allSatisfy { $0.bodySlot == Face.surfaceSlot })
let sfSide = sfFaces.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
let sfArea = sfSide.reduce(Float(0)) { acc,f in acc+length(cross(f.points[1]-f.points[0],f.points[3]-f.points[0])) }
precondition(abs(sfArea-500) < 1e-3)
let sfThick = sfSide.thickened(by:2,id:0)!
precondition(abs(sfThick.volume-1000) < 0.05*1000 && IndexedMesh(sfThick).isClosed, "surface thicken \(sfThick.volume)")
var sfRev = sfStep; sfRev.surface = SurfaceSpec(kind:.revolve,amount:360)
sfRev.sketch!.construction = [Sketch.Centerline(a:P(10,0),b:P(10,30))]
precondition(sfRev.surfaceFaces(id:0).count == 2*48)
// Trim: the L surface trimmed at x = 10 (keep x ≥ 10) leaves 20×10 + 20×10.
var sfTrim = sfStep; sfTrim.surface!.trim = Datum(point:V(10,0,0),normal:V(1,0,0))
let sfTrimArea = [sfTrim].surfaceSets()[0].reduce(Float(0)) { acc,f in
    var a = V.zero; for j in 1..<(f.points.count-1) { a += cross(f.points[j]-f.points[0],f.points[j+1]-f.points[0]) }; return acc+length(a)/2 }
precondition(abs(sfTrimArea-400) < 1e-3, "trim \(sfTrimArea)")
// Trim by sketch: a flat 40×40 surface at z = 5, trimmed by a 20×20
// Top-plane sketch rectangle: inside keeps 400 mm², outside 1200 mm².
var tsTool = Feature(width:20,height:20); tsTool.sketchOnly = true; tsTool.uid = UUID()
var tsSurf = Feature(plane:.front); tsSurf.uid = UUID(); tsSurf.sketch = Sketch()
tsSurf.sketch!.construction = [Sketch.Centerline(a:P(-20,5),b:P(20,5))]
tsSurf.surface = SurfaceSpec(kind:.extrude,amount:40); tsSurf.offset = -20
precondition(tsTool.isSketch && tsSurf.valid)
func tsArea(_ fs:[Face]) -> Float { fs.reduce(0) { acc,f in var a = V.zero; for j in 1..<(f.points.count-1) { a += cross(f.points[j]-f.points[0],f.points[j+1]-f.points[0]) }; return acc+length(a)/2 } }
precondition(abs(tsArea([tsSurf].surfaceSets()[0])-1600) < 0.1)
tsSurf.surface!.trimSketch = tsTool.uid; tsSurf.surface!.keepInside = true
let tsIn = tsArea([tsTool,tsSurf].surfaceSets()[0])
tsSurf.surface!.keepInside = false
let tsOut = tsArea([tsTool,tsSurf].surfaceSets()[0])
precondition(abs(tsIn-400) < 0.01 && abs(tsOut-1200) < 0.01, "trim sketch \(tsIn) \(tsOut)")
// An off-grid circle (r = 7.3) trims to its polygon's exact area.
var tsCircle = Feature(shape:.circle,center:P(1.7,-2.2),width:14.6); tsCircle.sketchOnly = true; tsCircle.uid = UUID()
tsSurf.surface!.trimSketch = tsCircle.uid; tsSurf.surface!.keepInside = true
let tsPoly = tsCircle.outline, tsPolyArea = abs(tsPoly.indices.reduce(Float(0)) { $0+tsPoly[$1].x*tsPoly[($1+1)%tsPoly.count].y-tsPoly[($1+1)%tsPoly.count].x*tsPoly[$1].y })/2
let tsCircleArea = tsArea([tsCircle,tsSurf].surfaceSets()[0])
precondition(abs(tsCircleArea-tsPolyArea) < 0.01, "circle trim \(tsCircleArea) vs \(tsPolyArea)")
// Trim by surface: the 40×40 sheet cut by a vertical extruded surface
// along x = 0 keeps half; an L-shaped tool keeps 625 or 975 mm².
tsSurf.surface!.trimSketch = nil; tsSurf.surface!.keepInside = nil
var tbWall = Feature(); tbWall.uid = UUID(); tbWall.sketch = Sketch(); tbWall.offset = -10
tbWall.sketch!.construction = [Sketch.Centerline(a:P(0,-30),b:P(0,30))]
tbWall.surface = SurfaceSpec(kind:.extrude,amount:30)
tsSurf.surface!.trimSurface = tbWall.uid; tsSurf.surface!.keepLeft = true
let tbLeft = tsArea([tbWall,tsSurf].surfaceSets()[1])
tsSurf.surface!.keepLeft = false
let tbRight = tsArea([tbWall,tsSurf].surfaceSets()[1])
precondition(abs(tbLeft-800) < 0.01 && abs(tbRight-800) < 0.01, "surface trim \(tbLeft) \(tbRight)")
tbWall.sketch!.construction = [Sketch.Centerline(a:P(-30,-5),b:P(5,-5)),Sketch.Centerline(a:P(5,-5),b:P(5,30))]
let tbL1 = tsArea([tbWall,tsSurf].surfaceSets()[1])
tsSurf.surface!.keepLeft = true
let tbL2 = tsArea([tbWall,tsSurf].surfaceSets()[1])
precondition(abs(tbL1+tbL2-1600) < 0.01 && Swift.min(abs(tbL1-625),abs(tbL1-975)) < 0.01, "L trim \(tbL1) \(tbL2)")
// Trim by a revolved surface: a cylinder r = 10 about the world z axis
// (48 facets) cuts a 48-gon of area ½·48·100·sin(2π/48) from the sheet.
var tbCyl = Feature(plane:.front); tbCyl.uid = UUID(); tbCyl.sketch = Sketch()
tbCyl.sketch!.construction = [Sketch.Centerline(a:P(10,0),b:P(10,30))]
tbCyl.surface = SurfaceSpec(kind:.revolve,amount:360)
tsSurf.surface!.trimSurface = tbCyl.uid
tsSurf.surface!.keepLeft = true; let tbC1 = tsArea([tbCyl,tsSurf].surfaceSets()[1])
tsSurf.surface!.keepLeft = false; let tbC2 = tsArea([tbCyl,tsSurf].surfaceSets()[1])
let tbGon = 0.5*48*100*sin(2*Float.pi/48)
precondition(abs(tbC1+tbC2-1600) < 0.05 && Swift.min(abs(tbC1-tbGon),abs(tbC2-tbGon)) < 0.05, "revolve trim \(tbC1) \(tbC2) vs \(tbGon)")
tsSurf.surface!.trimSurface = nil
// Knit: a revolved tube side (r = 10, h = 30) capped into a solid ≈ π·100·30.
var knRev = Feature(); knRev.uid = UUID(); knRev.sketch = Sketch()
knRev.sketch!.construction = [Sketch.Centerline(a:P(10,0),b:P(10,30))]
knRev.surface = SurfaceSpec(kind:.revolve,amount:360)
let knSolid = Knit.solid([knRev].surfaceSets(),id:0)
precondition(knSolid != nil && abs(knSolid!.volume-Float.pi*3000) < 0.01*Float.pi*3000, "knit \(String(describing:knSolid?.volume))")
// An open L sheet has a non-flat boundary, so it can't be knitted.
precondition(Knit.solid([sfStep].surfaceSets(),id:0) == nil)
// Lofted surface: a 30 mm line at z = 0 to a 30 mm line 10 mm higher
// (offset plane) is a 30 × 10 strip.
var lfA = Feature(); lfA.sketchOnly = true; lfA.uid = UUID(); lfA.sketch = Sketch()
lfA.sketch!.construction = [Sketch.Centerline(a:P(0,0),b:P(30,0))]
var lfB = lfA; lfB.uid = UUID(); lfB.offset = 10
var lfS = lfA; lfS.sketchOnly = nil; lfS.uid = UUID(); lfS.surface = SurfaceSpec(kind:.loft,amount:0,to:lfB.uid)
precondition(lfS.valid)
let lfFaces = [lfA,lfB,lfS].surfaceFaces()
let lfArea = lfFaces.reduce(Float(0)) { $0+length(cross($1.points[1]-$1.points[0],$1.points[3]-$1.points[0])) }/2
precondition(abs(lfArea-300) < 0.01, "loft area \(lfArea)")
// Face fillet: base 40×40×10 with a 4-wide rib 30 tall; R3 between the
// base top and the rib side adds (r² − πr²/4)·40; rounding the base's
// outer top edge removes the same.
let ffBase = Feature(width:40,height:40,depth:10), ffRib = Feature(width:4,height:40,depth:30)
let ffVolume = [ffBase,ffRib].rebuild().volume
let ffArea:Float = 9-Float.pi*9/4
let ffTop = [V(-20,-20,10),V(20,-20,10),V(20,20,10),V(-20,20,10)], ffSide = [V(2,-20,10),V(2,20,10),V(2,20,30),V(2,-20,30)]
let ffAdd = FaceFillet.feature(face1:ffTop,pick1:V(10,0,10),normal1:V(0,0,1),face2:ffSide,pick2:V(2,0,20),normal2:V(1,0,0),radius:3)!
let ffAdded = [ffBase,ffRib,ffAdd].rebuild().volume-ffVolume
precondition(!ffAdd.cut && abs(ffAdded-ffArea*40) < 0.03*ffArea*40, "face fillet add \(ffAdded) vs \(ffArea*40)")
let ffOuter = [V(20,-20,0),V(20,20,0),V(20,20,10),V(20,-20,10)]
let ffCut = FaceFillet.feature(face1:ffTop,pick1:V(10,0,10),normal1:V(0,0,1),face2:ffOuter,pick2:V(20,0,5),normal2:V(1,0,0),radius:3)!
let ffRemoved = ffVolume-[ffBase,ffRib,ffCut].rebuild().volume
precondition(ffCut.cut && abs(ffRemoved-ffArea*40) < 0.05*ffArea*40 && IndexedMesh([ffBase,ffRib,ffCut].rebuild()).isClosed, "face fillet cut \(ffRemoved)")
var tkSheet = Feature(depth:10); tkSheet.sheet = SheetMetal(path:[P(0,0),P(30,0)],thickness:2,radius:2)
precondition(sfStep.treeKind == "Surface-Extruded" && tkSheet.treeKind == "Base-Flange")
// Face draft: the +x side of a 40×40×10 block drafted 5° about its
// bottom edge loses ½·h²·tan5°·40; the block stays closed.
var fdStep = Feature(); fdStep.faceDraft = FaceDraft(point:V(20,0,5),normal:V(1,0,0),pull:V(0,0,1),neutral:0,degrees:5)
precondition(fdStep.valid && fdStep.treeKind == "Draft")
let fdBlock = Feature(width:40,height:40,depth:10)
let fdLoss = [fdBlock].rebuild().volume-[fdBlock,fdStep].rebuild().volume
let fdExpected = 0.5*100*tan(5*Float.pi/180)*40
precondition(abs(fdLoss-fdExpected) < 0.01 && IndexedMesh([fdBlock,fdStep].rebuild()).isClosed, "draft \(fdLoss) vs \(fdExpected)")
// Multi-thickness shell: 40×30×20 box open at the end, walls 2 except the
// +x side at 5, floor 4 → volume = outer − inner cavity.
var msBox = Feature(width:40,height:30,depth:20)
msBox.shell = Shell(thickness:2,opening:.end,sides:[1:5],floor:4)
let msInner:Float = (40-2-5)*(30-4)*(20-4)
let msVolume = [msBox].rebuild().volume
precondition(abs(msVolume-(40*30*20-msInner)) < 0.01 && IndexedMesh([msBox].rebuild()).isClosed, "multi shell \(msVolume)")
// 3D sketch: a reference step; a 10×10 bar along its straight 3D segment
// (0,0,0)→(20,20,20) has volume 100·√1200.
var s3 = Feature(); s3.sketch3D = [V(0,0,0),V(20,20,20)]; s3.uid = UUID()
precondition(s3.valid && s3.isReference && s3.treeKind == "3DSketch" && [s3].rebuild().isEmpty)
let s3Bar = WeldProfile(kind:.bar,width:10,height:10,wall:0)
let s3Members = Weldment.members(points:s3.sketch3D!,plane:.top,offset:0,profile:s3Bar,label:"Bar")
let s3Volume = s3Members.rebuild().volume
precondition(abs(s3Volume-100*sqrt(1200)) < 0.01*100*sqrt(1200) && IndexedMesh(s3Members.rebuild()).isClosed, "3D member \(s3Volume)")
var s3Bad = Feature(); s3Bad.sketch3D = [V(0,0,0),V(0,0,0)]
precondition(!s3Bad.valid)
// Sweep along a 3D sketch: a Ø10 profile on the Front plane swept along a
// 50 mm diagonal 3D line has the same volume as the same profile extruded 50.
var s3Profile = Feature(shape:.circle,plane:.front,width:10)
s3Profile.depth = 50
let s3Straight = [s3Profile].rebuild().volume
s3Profile.sweepPath = s3Profile.sweepPath(along:[V(0,0,0),V(0,30,40)])
s3Profile.depth = 1
let s3Swept = [s3Profile].rebuild()
precondition(s3Profile.valid && abs(s3Swept.volume-s3Straight) < 0.01*s3Straight && IndexedMesh(s3Swept).isClosed, "3D sweep \(s3Swept.volume) vs \(s3Straight)")
precondition(Feature(shape:.circle,width:10).sweepPath(along:[V(0,0,0),V(0,0,0)]) == nil)
// Linked sweep: editing the 3D sketch re-routes the sweep on rebuild.
var lsPath = Feature(); lsPath.sketch3D = [V(0,0,0),V(0,0,30)]; lsPath.uid = UUID()
var lsSketch = Feature(shape:.circle,width:10); lsSketch.sketchOnly = true; lsSketch.uid = UUID()
var lsSweep = lsSketch; lsSweep.sketchOnly = nil; lsSweep.uid = UUID(); lsSweep.profile = lsSketch.uid; lsSweep.pathRef = lsPath.uid; lsSweep.depth = 1
lsSweep.sweepPath = lsSweep.sweepPath(along:lsPath.sketch3D!)
let lsShort = [lsPath,lsSketch,lsSweep].rebuild().volume
lsPath.sketch3D = [V(0,0,0),V(0,0,60)]
let lsLong = [lsPath,lsSketch,lsSweep].rebuild().volume
precondition(lsShort > 0 && abs(lsLong-2*lsShort) < 0.01*lsShort, "linked sweep \(lsShort) \(lsLong)")
lsSweep.pathRef = UUID()
precondition([lsPath,lsSketch,lsSweep].supported() == nil)
// 3D sketch fillet: the linked sweep follows the corner arc; too big a radius is refused.
var lfPath = Feature(); lfPath.sketch3D = [V(0,0,0),V(0,0,40),V(40,0,40)]; lfPath.uid = UUID()
var lfSketch = Feature(shape:.circle,width:6); lfSketch.sketchOnly = true; lfSketch.uid = UUID()
var lfSweep = lfSketch; lfSweep.sketchOnly = nil; lfSweep.uid = UUID(); lfSweep.profile = lfSketch.uid; lfSweep.pathRef = lfPath.uid; lfSweep.depth = 1
lfSweep.sweepPath = lfSweep.sweepPath(along:lfPath.sketch3D!)
let lfSharp = [lfPath,lfSketch,lfSweep].rebuild()
lfPath.sketch3DRadius = 10
precondition(lfPath.valid)
let lfRound = [lfPath,lfSketch,lfSweep].rebuild()
let s3fArea = lfSharp.volume/80
// Centreline length drops from 80 to 60 + 10·π/2.
precondition(abs(lfRound.volume-s3fArea*(60+5*Float.pi)) < 0.02*lfRound.volume && IndexedMesh(lfRound).isClosed, "3D fillet \(lfRound.volume) \(s3fArea*(60+5*Float.pi))")
lfPath.sketch3DRadius = 45
precondition(!lfPath.valid)
// 3D spline: passes through its points, a linked sweep along it is a closed
// solid longer than the polyline's sweep would be along the chord only.
let spPts = [V(0,0,0),V(0,0,30),V(30,0,40),V(40,20,60)]
let spCurve = Feature.spline3D(spPts)
precondition(spCurve.count == 37 && [0,12,24,36].map { length(spCurve[$0]-spPts[$0/12]) }.max()! < 1e-4)
var spPath = Feature(); spPath.sketch3D = spPts; spPath.sketch3DSpline = true; spPath.uid = UUID()
precondition(spPath.valid && spPath.sketch3DPath!.points.count == 37)
var spSketch = Feature(shape:.circle,width:4); spSketch.sketchOnly = true; spSketch.uid = UUID()
var spSweep = spSketch; spSweep.sketchOnly = nil; spSweep.uid = UUID(); spSweep.profile = spSketch.uid; spSweep.pathRef = spPath.uid; spSweep.depth = 1
spSweep.sweepPath = spSweep.sweepPath(along:spPts)
let spSolid = [spPath,spSketch,spSweep].rebuild()
precondition(IndexedMesh(spSolid).isClosed && spSolid.volume > 0, "spline sweep \(spSolid.volume)")
var spFlat = spSketch; spFlat.sketchOnly = nil; spFlat.depth = 10
let spArea = [spFlat].rebuild().volume/10
let spLength = zip(spCurve,spCurve.dropFirst()).reduce(Float(0)) { $0+length($1.1-$1.0) }
precondition(abs(spSolid.volume-spArea*spLength) < 0.02*spSolid.volume, "spline volume \(spSolid.volume) vs \(spArea*spLength)")
var spBad = spPath; spBad.sketch3DRadius = 5
precondition(!spBad.valid)
// 3D sketch dimensions: changing a line's length keeps directions and moves
// later points; a linked sweep follows.
var dmPath = Feature(); dmPath.sketch3D = [V(0,0,0),V(0,0,30),V(30,0,30)]; dmPath.uid = UUID()
precondition(dmPath.sketch3DLengths == [30,30])
let dmPts = dmPath.sketch3D(withLengths:[50,30])!
precondition(length(dmPts[1]-V(0,0,50)) < 1e-4 && length(dmPts[2]-V(30,0,50)) < 1e-4)
precondition(dmPath.sketch3D(withLengths:[50]) == nil && dmPath.sketch3D(withLengths:[0,30]) == nil)
var dmEq = Feature(); dmEq.variables = [Variable(name:"rise",expression:"45")]
dmPath.bindings = ["L1":"rise"]
var dmSketch = Feature(shape:.circle,width:4); dmSketch.sketchOnly = true; dmSketch.uid = UUID()
var dmSweep = dmSketch; dmSweep.sketchOnly = nil; dmSweep.uid = UUID(); dmSweep.profile = dmSketch.uid; dmSweep.pathRef = dmPath.uid; dmSweep.depth = 1
dmSweep.sweepPath = dmSweep.sweepPath(along:dmPath.sketch3D!)
let dmResolved = [dmEq,dmPath,dmSketch,dmSweep].supported()!.steps
precondition(length(dmResolved[1].sketch3D![2]-V(30,0,45)) < 1e-4 && length(dmResolved[3].sweepPath!.points.last!-V(30,0,45)) < 1e-3, "bound 3D \(dmResolved[1].sketch3D!)")
precondition(dmPath.valid && [dmEq,dmPath].rebuild().isEmpty)
// 3D sketch relations: Along Z turns line 1 upright (length kept), later
// points follow; a sketch breaking its relations is invalid.
let alPts = Feature.along([V(0,0,0),V(3,0,4),V(13,0,4)],["Z",""])
precondition(length(alPts[1]-V(0,0,5)) < 1e-4 && length(alPts[2]-V(10,0,5)) < 1e-4, "along \(alPts)")
var alSketch = Feature(); alSketch.sketch3D = [V(0,0,0),V(3,0,4),V(13,0,4)]; alSketch.sketch3DAlong = ["Z",""]
precondition(!alSketch.valid)
alSketch.sketch3D = alPts
precondition(alSketch.valid)
alSketch.bindings = ["L1":"8"]
precondition(length([alSketch].supported()!.steps[0].sketch3D![2]-V(10,0,8)) < 1e-4)
// 3D sketch angle dimensions: a right-angle corner opened to 120° keeps
// the second line's length and plane; "A1" drives it from equations.
var anPath = Feature(); anPath.sketch3D = [V(0,0,0),V(10,0,0),V(10,10,0),V(10,10,5)]
precondition(anPath.sketch3DAngles.map { ($0*1000).rounded()/1000 } == [90,90])
let anPts = anPath.sketch3D(corner:0,degrees:120)!
precondition(abs(anPath.sketch3DAngles[0]-90) < 1e-3)
var anAfter = anPath; anAfter.sketch3D = anPts
precondition(abs(anAfter.sketch3DAngles[0]-120) < 0.01 && abs(anAfter.sketch3DLengths[1]-10) < 1e-3 && abs(anAfter.sketch3DAngles[1]-90) < 0.01 && abs(anPts[2].z) < 1e-4, "angle \(anAfter.sketch3DAngles) \(anPts)")
precondition(anPath.sketch3D(corner:0,degrees:180) == nil && anPath.sketch3D(corner:2,degrees:90) == nil)
anPath.bindings = ["A2":"45"]
precondition(abs([anPath].supported()!.steps[0].sketch3DAngles[1]-45) < 0.01)
// Parallel relation: line 3 made parallel to line 1 (length kept).
let paPts = Feature.along([V(0,0,0),V(10,0,0),V(10,10,0),V(13,14,0)],["","","P1"])
precondition(length(paPts[3]-V(15,10,0)) < 1e-4, "parallel \(paPts)")
var paSketch = Feature(); paSketch.sketch3D = paPts; paSketch.sketch3DAlong = ["","","P1"]
precondition(paSketch.valid)
paSketch.sketch3DAlong = ["","","P3"]
precondition(!paSketch.valid)        // a line can't be parallel to itself
// Perpendicular relation: line 2 made perpendicular to line 1 turns the
// least (drops its part along line 1) and keeps its length 5.
let npPts = Feature.along([V(0,0,0),V(10,0,0),V(13,4,0)],["","N1"])
precondition(length(npPts[2]-V(10,5,0)) < 1e-4, "perpendicular \(npPts)")
var npSketch = Feature(); npSketch.sketch3D = npPts; npSketch.sketch3DAlong = ["","N1"]
precondition(npSketch.valid)
// Line 1 perpendicular to line 2, which is then turned Along Y: settles.
let npLater = Feature.along([V(0,0,0),V(10,0,0),V(13,4,3)],["N2","Y"])
let npL1 = normalize(npLater[1]-npLater[0]), npL2 = normalize(npLater[2]-npLater[1])
precondition(abs(dot(npL1,npL2)) < 1e-4 && abs(npL2.y-1) < 1e-4, "settle \(npLater)")
// Spline handles: an end direction straight up makes the curve arrive
// vertically; the start handle likewise; still passes through every point.
let shPts = [V(0,0,0),V(20,0,0),V(40,10,0)]
let shCurve = Feature.spline3D(shPts,start:V(0,1,0),end:V(0,0,1))
let shEnd = normalize(shCurve[shCurve.count-1]-shCurve[shCurve.count-2]), shStart = normalize(shCurve[1]-shCurve[0])
precondition(shEnd.z > 0.95 && shStart.y > 0.95 && length(shCurve[12]-shPts[1]) < 1e-4, "handles \(shStart) \(shEnd)")
var shSketch = Feature(); shSketch.sketch3D = shPts; shSketch.sketch3DSpline = true; shSketch.sketch3DHandles = [.zero,V(0,0,1)]
precondition(shSketch.valid && normalize(shSketch.sketch3DPath!.points.last!-shSketch.sketch3DPath!.points.dropLast().last!).z > 0.95)
var shLines = shSketch; shLines.sketch3DSpline = nil
precondition(!shLines.valid)     // handles only on a spline
// Model relations: line 1 normal to a face with normal (0,0,1) stands up
// keeping its length; "T" lays line 2 into that face's plane.
let mrPts = Feature.along([V(0,0,0),V(3,0,4),V(3,5,9)],[Feature.modelRelation("F",V(0,0,2)),Feature.modelRelation("T",V(0,0,1))])
precondition(length(mrPts[1]-V(0,0,5)) < 1e-4 && abs(mrPts[2].z-mrPts[1].z) < 1e-4 && abs(length(mrPts[2]-mrPts[1])-length(V(0,5,5))) < 1e-4, "model rel \(mrPts)")
precondition(Feature.along([V(0,0,0),V(1,1,0)],["E1,0,0"])[1].y == 0 && Feature.modelDirection("F0,0,0") == nil)
var mrF = Feature(); mrF.uid = UUID(); mrF.sketch3D = mrPts; mrF.sketch3DAlong = [Feature.modelRelation("F",V(0,0,1)),Feature.modelRelation("T",V(0,0,1))]
precondition(mrF.valid)
// On-face: point 3 kept on the plane z = 2 (point (0,0,2), normal +z).
var ofF = Feature(); ofF.uid = UUID(); ofF.sketch3DOnFace = [2:[0,0,2,0,0,1]]
ofF.sketch3D = ofF.related3D([V(0,0,0),V(10,0,0),V(10,10,7)])
precondition(abs(ofF.sketch3D![2].z-2) < 1e-4 && ofF.sketch3D![2].x == 10 && ofF.valid, "on face \(ofF.sketch3D!)")
ofF.sketch3D![2].z = 3; precondition(!ofF.valid)
// Inner-point spline handles: point 2 of 3 given direction +z makes the
// curve pass through it heading along +z; other points unchanged.
let ihPts = [V(0,0,0),V(10,0,0),V(20,0,0)]
let ihCurve = Feature.spline3D(ihPts,handles:[.zero,V(0,0,1),.zero])
let ihMid = ihCurve.firstIndex { length($0-ihPts[1]) < 1e-4 }!
precondition(normalize(ihCurve[ihMid+1]-ihCurve[ihMid]).z > 0.9 && length(ihCurve.last!-ihPts[2]) < 1e-4, "inner handle")
precondition(Feature.spreadHandles([V(1,0,0),V(0,1,0)],count:4)! == [V(1,0,0),.zero,.zero,V(0,1,0)])
var ihF = Feature(); ihF.sketch3D = ihPts; ihF.sketch3DSpline = true; ihF.uid = UUID(); ihF.sketch3DHandles = [.zero,V(0,0,1),.zero]
precondition(ihF.valid); ihF.sketch3DHandles = [.zero,.zero,.zero,.zero]; precondition(!ihF.valid)
// 3D arcs: a quarter circle of radius 10 through its midpoint; a sweep
// along it is the profile area × 5π.
let arQ = Feature.arc3D(V(10,0,0),V(10*sqrt(0.5),10*sqrt(0.5),0),V(0,10,0))!
let arLen = zip(arQ,arQ.dropFirst()).reduce(Float(0)) { $0+length($1.1-$1.0) }
precondition(abs(arLen-5*Float.pi) < 0.02 && arQ.allSatisfy { abs(length($0)-10) < 1e-3 }, "arc \(arLen)")
precondition(Feature.arc3D(V(0,0,0),V(1,0,0),V(2,0,0)) == nil)
var arPath = Feature(); arPath.sketch3D = [V(0,0,-10),V(10,0,0),V(10*sqrt(0.5),10*sqrt(0.5),0),V(0,10,0)]; arPath.uid = UUID()
precondition(!arPath.valid || arPath.sketch3DArcs == nil)
arPath.sketch3D = [V(10,0,-10),V(10,0,0),V(10*sqrt(0.5),10*sqrt(0.5),0),V(0,10,0)]; arPath.sketch3DArcs = [2]
precondition(arPath.valid && arPath.sketch3DPath!.points.count == 2+24, "arc path \(arPath.sketch3DPath!.points.count)")
arPath.sketch3DArcs = [3]
precondition(!arPath.valid)          // the last point can't be an arc's middle
// Three-point plane: (0,0,10),(10,0,10),(0,10,20) → normal ∝ (0,−1,1).
let tpPlane = Feature.planeThrough(V(0,0,10),V(10,0,10),V(0,10,20))!
precondition(length(tpPlane.axis-normalize(V(0,-1,1))) < 1e-4 && length(tpPlane.map(V(10,0,0))-V(10,0,10)) < 1e-4)
precondition(abs(dot(tpPlane.map(V(3,7,0))-V(0,10,20),tpPlane.axis)) < 1e-4)
precondition(Feature.planeThrough(V(0,0,0),V(1,1,1),V(2,2,2)) == nil)   // collinear
// Weldments: 20×20×2 square tube along an L (100 then 50) on Top: volume
// ≈ section area × centre-line length (mitred joint); cut list 2 items,
// 45° mitres at the joint.
let wdProfile = WeldProfile(kind:.squareTube,width:20,height:20,wall:2)
precondition(wdProfile.valid && !WeldProfile(kind:.squareTube,width:20,height:20,wall:11).valid)
let wdPath = [P(0,0),P(100,0),P(100,50)]
let wdSteps = Weldment.members(path:wdPath,plane:.top,offset:0,profile:wdProfile,label:"Member")
precondition(wdSteps.count == 2 && wdSteps.allSatisfy(\.valid), "weld steps valid")
let wdVolume = wdSteps.rebuild().volume
precondition(abs(wdVolume-(400-256)*150) < 0.02*144*150, "weldment volume \(wdVolume)")
let wdCut = Weldment.cutList(path:wdPath,profile:wdProfile)
precondition(wdCut.count == 2 && abs(wdCut[0].endAngle-45) < 0.01 && wdCut[0].startAngle == 0 && abs(wdCut[1].length-50) < 1e-4)
precondition(Weldment.csv(wdCut).contains("SQ 20 × 20 × 2"))
precondition(wdSteps.weldmentCutList == wdCut)
let wdPipe = Weldment.members(path:wdPath,plane:.top,offset:0,profile:WeldProfile(kind:.pipe,width:20,height:20,wall:2),label:"Pipe").rebuild().volume
precondition(abs(wdPipe-Float.pi*(100-64)*150) < 0.03*Float.pi*36*150, "pipe volume \(wdPipe)")
// End caps: a straight 100 mm run of 20×20×2 tube with 3 mm caps adds two
// 20×20×3 plates outside the ends; on the L run the caps stay flush.
let ecPath = [P(0,0),P(100,0)]
let ecSteps = Weldment.members(path:ecPath,plane:.top,offset:0,profile:wdProfile,label:"Tube")+Weldment.endCaps(path:ecPath,plane:.top,offset:0,profile:wdProfile,thickness:3)
precondition(ecSteps.count == 4 && ecSteps.allSatisfy(\.valid))
let ecSolid = ecSteps.rebuild()
precondition(abs(ecSolid.volume-(14400+2400)) < 0.01*16800 && abs(ecSolid.bounds.low.x+3) < 1e-3 && abs(ecSolid.bounds.high.x-103) < 1e-3, "caps \(ecSolid.volume) \(ecSolid.bounds)")
let ecL = (wdSteps+Weldment.endCaps(path:wdPath,plane:.top,offset:0,profile:wdProfile,thickness:3)).rebuild()
precondition(abs(ecL.volume-wdVolume-2400) < 0.01*ecL.volume && abs(ecL.bounds.high.y-53) < 1e-3, "L caps \(ecL.volume-wdVolume) \(ecL.bounds)")
// Gussets: the L run's corner gets one 30 mm, 5 mm thick triangle
// (area 450) — adds ≈ 2250 mm³.
let gsSteps = Weldment.gussets(path:wdPath,plane:.top,offset:0,profile:wdProfile,size:30,thickness:5)
precondition(gsSteps.count == 1 && gsSteps[0].valid)
let gsVolume = (wdSteps+gsSteps).rebuild().volume
precondition(abs(gsVolume-wdVolume-2250) < 0.03*2250, "gusset \(gsVolume-wdVolume)")
precondition(Weldment.gussets(path:[P(0,0),P(50,0),P(100,0)],plane:.top,offset:0,profile:wdProfile,size:30,thickness:5).isEmpty)
// Trim between runs: a T joint — the stem (50,0)→(50,60) lands on a
// 20 mm tube along X, so it is trimmed to start at y = 10 (length 50).
let tmTop = Weldment.trimmed(path:[P(50,0),P(50,60)],against:[(path:[P(0,0),P(100,0)],half:10)])
precondition(tmTop.start && !tmTop.end && length(tmTop.path[0]-P(50,10)) < 1e-4, "trim \(tmTop)")
let tmBase = Weldment.members(path:[P(0,0),P(100,0)],plane:.top,offset:0,profile:wdProfile,label:"A")
let tmStem = Weldment.members(path:tmTop.path,plane:.top,offset:0,profile:wdProfile,label:"B",trimStart:true)
let tmVolume = (tmBase+tmStem).rebuild().volume
precondition(abs(tmVolume-144*150) < 0.02*144*150, "T volume \(tmVolume)")   // walls intact: 100 + 50 of tube
precondition((tmBase+tmStem).weldmentCutList.map(\.length) == [100,50])
// Extend: a stem drawn from y = 20 (10 mm short of the face) grows to it;
// one 40 mm short is left alone.
let tmShort = Weldment.trimmed(path:[P(50,20),P(50,60)],against:[(path:[P(0,0),P(100,0)],half:10)])
precondition(tmShort.start && length(tmShort.path[0]-P(50,10)) < 1e-4, "extend \(tmShort)")
precondition(!Weldment.trimmed(path:[P(50,50),P(50,90)],against:[(path:[P(0,0),P(100,0)],half:10)]).start)
// Across planes: a post sketched on Front from (50,0) up to (50,60) lands
// on a Top-plane beam along X; it's trimmed to start on the beam's top (z = 10).
for pl in Plane.allCases { precondition(length(pl.unmap(pl.map(V(1,2,3)))-V(1,2,3)) < 1e-6) }
let x3Beam = Weldment.members(path:[P(0,0),P(100,0)],plane:.top,offset:0,profile:wdProfile,label:"Beam")
let x3Post = Weldment.trimmed3D(path:[P(50,0),P(50,60)].map { Plane.front.map(V($0.x,$0.y,0)) },against:x3Beam.compactMap(Weldment.box))
precondition(x3Post.start && length(x3Post.path[0]-V(50,0,10)) < 1e-4, "3D trim \(x3Post)")
let x3Short = Weldment.trimmed3D(path:[V(50,0,25),V(50,0,60)],against:x3Beam.compactMap(Weldment.box))
precondition(x3Short.start && length(x3Short.path[0]-V(50,0,10)) < 1e-4, "3D extend \(x3Short)")
// Approaching at 45° trims back along the member's own direction.
let tmAngled = Weldment.trimmed(path:[P(50,0),P(90,40)],against:[(path:[P(0,0),P(100,0)],half:10)])
precondition(tmAngled.start && abs(tmAngled.path[0].y-10) < 1e-4)
// Sheet metal: an L (30 then 20) in 2 mm sheet, inside radius 2, K 0.44,
// 10 wide: flat length 27 + 17 + π/2·(2+0.88); volume ≈ t·w·mid-length.
let smPath = { () -> [P] in var sk = Sketch(); sk.construction = [Sketch.Centerline(a:P(30,0),b:P(30,20)),Sketch.Centerline(a:P(0,0),b:P(30,0))]; return sk.chainedPath! }()
precondition(smPath.count == 3)
let smSpec = SheetMetal(path:smPath,thickness:2,radius:2,kFactor:0.44)
precondition(smSpec.valid)
precondition(abs(smSpec.flatLength-(44+Float.pi/2*2.88)) < 1e-3, "flat \(smSpec.flatLength)")
var smFeature = Feature(depth:10); smFeature.sketch = Sketch(smSpec.outline!)
let smVolume = [smFeature].rebuild().volume
precondition(abs(smVolume-2*10*(44+Float.pi/2*3)) < 0.01*smVolume, "sheet volume \(smVolume)")
precondition(String(decoding:smSpec.flatDXF(width:10),as:UTF8.self).components(separatedBy:"\nBEND\n").count == 2)
precondition(!SheetMetal(path:[P(0,0),P(3,0),P(3,3)],thickness:2,radius:5).valid)   // no room for the bend
// Flatten: the flat solid is flatLength × t × width.
var smFlat = smSpec; smFlat.flattened = true
var smFlatFeature = Feature(depth:10); smFlatFeature.sketch = Sketch(smFlat.outline!)
precondition(smFlat.valid && abs([smFlatFeature].rebuild().volume-smSpec.flatLength*2*10) < 0.01, "flat solid")
// Side-edge flange: 8 mm up from the top edge of the L's first leg adds
// roughly t × straight × (8 − t) beyond the sheet (27 mm straight).
let smSide = smSpec.sideFlange(leg:0,height:8,top:true,side:1,width:10,plane:.top,offset:0)!
let smSideVolume = [smFeature,smSide].rebuild().volume-smVolume
precondition(smSideVolume > 0.8*2*27*6 && smSideVolume < 1.3*2*27*8, "side flange \(smSideVolume)")
precondition(IndexedMesh([smFeature,smSide].rebuild()).isClosed)
var smTabbed = smSpec; smTabbed.sideTabs = [.init(leg:0,height:8,top:true)]
let smTabDXF = String(decoding:smTabbed.flatDXF(width:10),as:UTF8.self)
precondition(smTabDXF.components(separatedBy:"\nBEND\n").count == 3 && smTabDXF.components(separatedBy:"\nOUTLINE\n").count == 8)
precondition(abs(smSpec.sideTabLength(8)-(Float.pi/2*2.88+8-8)) < 1e-4)
precondition(smSpec.sideFlange(leg:5,height:8,top:true,side:1,width:10,plane:.top,offset:0) == nil)
// Flat cuts: a 4×4 square on the first straight removes 4·4·t of sheet,
// folded or flat; one straddling a bend is rejected.
var smCut = smFeature; smCut.sheet = smSpec; smCut.sheet!.flatCuts = [[P(5,3),P(9,3),P(9,7),P(5,7)]]
let smCutLoss = smVolume-[smCut].rebuild().volume
precondition(abs(smCutLoss-16*2) < 0.5 && IndexedMesh([smCut].rebuild()).isClosed, "flat cut \(smCutLoss)")
var smCutFlat = smCut; smCutFlat.sheet!.flattened = true; smCutFlat.sketch = Sketch(smSpec.flatOutline!)
smCutFlat.sheet!.flatCuts = nil; let smFlatVolume = [smCutFlat].rebuild().volume
smCutFlat.sheet!.flatCuts = smCut.sheet!.flatCuts
precondition(abs(smFlatVolume-[smCutFlat].rebuild().volume-32) < 0.5)
precondition(smSpec.straight(holding:[P(25,1),P(35,1),P(30,5)]) == nil)
// A cut straddling the bend (flat x 25…35) removes ≈ 10·4·t folded too.
precondition(length(smSpec.folded(at:smSpec.straightRanges[0].upperBound)!.point-smSpec.folded(at:smSpec.straightRanges[0].upperBound+0.0001)!.point) < 0.01)
let smBendEnd = smSpec.folded(at:smSpec.straightRanges[1].lowerBound)!.point, smLeg2 = smSpec.folded(at:smSpec.straightRanges[1].lowerBound+0.001)!.point
precondition(length(smBendEnd-smLeg2) < 0.01, "bend continuity")
var smBendCut = smCut; smBendCut.sheet!.flatCuts = [[P(25,3),P(35,3),P(35,7),P(25,7)]]
let smBendLoss = smVolume-[smBendCut].rebuild().volume
precondition(abs(smBendLoss-80) < 8 && IndexedMesh([smBendCut].rebuild()).isClosed, "bend cut \(smBendLoss)")
// Flattening hides side flanges and lays their tabs on the blank:
// tab area · t is added to the flat blank.
var sfParent = smFeature; sfParent.uid = UUID(); sfParent.sheet = smSpec
sfParent.sheet!.sideTabs = [.init(leg:0,height:8,top:true)]
var sfFlange = smSpec.sideFlange(leg:0,height:8,top:true,side:1,width:10,plane:.top,offset:0)!; sfFlange.sheetParent = sfParent.uid
var sfFlat = sfParent; sfFlat.sheet!.flattened = true; sfFlat.sketch = Sketch(smSpec.flatOutline!)
var sfFlatPlain = sfFlat; sfFlatPlain.sheet!.sideTabs = nil
let sfTabGain = [sfFlat,sfFlange].rebuild().volume-[sfFlatPlain].rebuild().volume
let sfTabExpected = smSpec.sideTabLength(8)*(smSpec.straightRanges[0].upperBound-smSpec.straightRanges[0].lowerBound)*2
precondition(abs(sfTabGain-sfTabExpected) < 0.02*sfTabExpected+0.5 && IndexedMesh([sfFlat,sfFlange].rebuild()).isClosed, "flat tab \(sfTabGain) vs \(sfTabExpected)")
// Edge flange: a 15 mm leg bent 90° at the end of the L makes a U-channel
// lip; the flat length is three straights plus two bends.
let smFlanged = smSpec.addingFlange(atEnd:true,degrees:90,length:15)!
precondition(smFlanged.path.count == 4 && length(smFlanged.path[3]-P(15,20)) < 1e-3, "flange end \(smFlanged.path)")
precondition(abs(smFlanged.flatLength-(27+14+12+2*Float.pi/2*2.88)) < 1e-3, "flanged flat \(smFlanged.flatLength)")
precondition(length(smSpec.addingFlange(atEnd:false,degrees:90,length:10)!.path[0]-P(0,10)) < 1e-4)   // same side as the L's turn
precondition(smSpec.addingFlange(atEnd:true,degrees:170,length:15) == nil)
// Hem: a 10 mm closed-ish hem (inside radius 0.5) inside the L's end adds
// π(0.5 + 0.88) + 10 to the flat length and roughly t·w·(π·1.5 + 10) of material.
var smHemmed = smSpec; smHemmed.hems = [.init(atEnd:true,length:10,radius:0.5,side:1)]
precondition(smHemmed.valid && smHemmed.outline != nil)
precondition(abs(smHemmed.flatLength-(smSpec.flatLength+Float.pi*1.38+10)) < 1e-3)
var smHemFeature = Feature(depth:10); smHemFeature.sketch = Sketch(smHemmed.outline!)
let smHemVolume = [smHemFeature].rebuild().volume
precondition(abs(smHemVolume-smVolume-2*10*(Float.pi*1.5+10)) < 0.03*smHemVolume, "hem volume \(smHemVolume-smVolume)")
precondition(String(decoding:smHemmed.flatDXF(width:10),as:UTF8.self).components(separatedBy:"\nBEND\n").count == 3)
// Cuts in a hem: a 4×4 cut on the hem's returning leg removes 4·4·t from
// the hem only; one on the sheet under the hem leaves the hem whole; a cut
// across the hem's turn also works and stays closed.
var hcFeature = smHemFeature; hcFeature.sheet = smHemmed
let hcBase = [hcFeature].rebuild().volume
let hcEnd = smHemmed.hemRange(smHemmed.hems![0])!, hcA = smHemmed.hemAllowance(smHemmed.hems![0])
precondition(length(smHemmed.folded(at:hcEnd.lowerBound+hcA+0.001)!.point-smHemmed.folded(at:hcEnd.lowerBound+hcA-0.001)!.point) < 0.01, "hem continuity")
let hcLegX = hcEnd.lowerBound+hcA+3
hcFeature.sheet!.flatCuts = [[P(hcLegX,3),P(hcLegX+4,3),P(hcLegX+4,7),P(hcLegX,7)]]
let hcLegLoss = hcBase-[hcFeature].rebuild().volume
precondition(abs(hcLegLoss-32) < 1 && IndexedMesh([hcFeature].rebuild()).isClosed, "hem leg cut \(hcLegLoss)")
hcFeature.sheet!.flatCuts = [[P(hcEnd.lowerBound-8,3),P(hcEnd.lowerBound-4,3),P(hcEnd.lowerBound-4,7),P(hcEnd.lowerBound-8,7)]]
let hcUnderLoss = hcBase-[hcFeature].rebuild().volume
precondition(abs(hcUnderLoss-32) < 1, "cut under hem \(hcUnderLoss)")
hcFeature.sheet!.flatCuts = [[P(hcEnd.lowerBound+0.5,3),P(hcEnd.lowerBound+hcA-0.5,3),P(hcEnd.lowerBound+hcA-0.5,7),P(hcEnd.lowerBound+0.5,7)]]
// The same cut on a sheet that starts its own body (uid == body) still cuts.
var hcBody = hcFeature; let hcBodyID = UUID(); hcBody.uid = hcBodyID; hcBody.body = hcBodyID
hcBody.sheet!.flatCuts = [[P(hcLegX,3),P(hcLegX+4,3),P(hcLegX+4,7),P(hcLegX,7)]]
precondition(abs(hcBase-[hcBody].rebuild().volume-32) < 1, "hem cut in a body \(hcBase-[hcBody].rebuild().volume)")
// A side flange fused after a flat cut doesn't refill it: the cut removes
// the same material with or without the flange.
var hcFlParent = smFeature; let hcFlID = UUID(); hcFlParent.uid = hcFlID; hcFlParent.body = hcFlID; hcFlParent.sheet = smSpec
var hcFl = smSpec.sideFlange(leg:0,height:8,top:true,side:1,width:10,plane:.top,offset:0)!; hcFl.body = hcFlID; hcFl.sheetParent = hcFlID
let hcFlBase = [hcFlParent,hcFl].rebuild().volume
hcFlParent.sheet!.flatCuts = [[P(25,3),P(35,3),P(35,7),P(25,7)]]
var hcNoFl = hcFlParent
let hcNoFlLoss = [smFeature].rebuild().volume-[hcNoFl].rebuild().volume
precondition(abs((hcFlBase-[hcFlParent,hcFl].rebuild().volume)-hcNoFlLoss) < 0.5, "flange refills cut \(hcFlBase-[hcFlParent,hcFl].rebuild().volume) vs \(hcNoFlLoss)")
let hcTurnLoss = hcBase-[hcFeature].rebuild().volume
precondition(hcTurnLoss > 0.8*4*2*(hcA-1) && hcTurnLoss < 1.3*4*2*(hcA-1) && IndexedMesh([hcFeature].rebuild()).isClosed, "hem turn cut \(hcTurnLoss)")
var smTwoHems = smHemmed; smTwoHems.hems!.append(.init(atEnd:true,length:5,radius:0.5))
precondition(!smTwoHems.valid)
// Curve-driven: an L of centerlines (0,0)→(30,0)→(30,30) with 7 copies
// spaces them 10 apart along the path, ending at the corner's far end.
var cdSketch = Feature(); cdSketch.sketchOnly = true; cdSketch.sketch = Sketch()
cdSketch.sketch!.construction = [Sketch.Centerline(a:P(30,0),b:P(30,30)),Sketch.Centerline(a:P(0,0),b:P(30,0))]
let cdPts = cdSketch.curveTargets(count:7)
precondition(cdPts.count == 7 && cdPts.contains { length($0-P(30,0)) < 1e-3 }, "curve \(cdPts)")
precondition(Set([cdPts.first!,cdPts.last!].map { [$0.x.rounded(),$0.y.rounded()] }) == Set([[0,0],[30,30]]))
precondition(zip(cdPts,cdPts.dropFirst()).allSatisfy { abs(abs($1.x-$0.x)+abs($1.y-$0.y)-10) < 1e-3 })
var cdLoop = Feature(); cdLoop.sketchOnly = true; cdLoop.sketch = Sketch([P(0,0),P(40,0),P(40,40),P(0,40)])
precondition(cdLoop.curveTargets(count:8).count == 8 && length(cdLoop.curveTargets(count:8)[2]-P(40,0)) < 1e-3)
// Dome: a Ø20 × 5 cylinder with a 10 mm dome (a hemisphere over the
// circle) adds ≈ 2/3 π r³; a square dome peaks at its centre.
var domeCyl = Feature(shape:.circle,width:20,depth:5); domeCyl.dome = 10
precondition(domeCyl.valid && domeCyl.name.count > 0)
let domeVol = [domeCyl].rebuild().volume, domeCylVol = [Feature(shape:.circle,width:20,depth:5)].rebuild().volume
precondition(abs((domeVol-domeCylVol)-2/3*Float.pi*1000) < 0.04*2/3*Float.pi*1000, "dome \(domeVol-domeCylVol)")
var domeSq = Feature(width:20,height:20,depth:5); domeSq.dome = 4
let domeTop = [domeSq].rebuild().flatMap(\.points).map(\.z).max() ?? 0
precondition(abs(domeTop-9) < 0.05, "dome peak \(domeTop)")
var domeBad = domeSq; domeBad.cut = true
precondition(!domeBad.valid)
// Sketch text: "MW" gives two closed letter outlines; "O" gives an outer
// loop and a hole; a 2 mm extrusion of "O" removes the counter.
let txtMW = SketchText.loops("MW",height:10)
precondition(txtMW.count == 2, "MW loops \(txtMW.count)")
let txtO = SketchText.loops("O",height:10)
precondition(txtO.count == 2, "O loops \(txtO.count)")
let txtOrdered = txtO.sorted { abs($0.signedArea) > abs($1.signedArea) }
var txtFeature = Feature(depth:2); txtFeature.sketch = txtOrdered[0]; txtFeature.contours = [txtOrdered[1]]
precondition(txtFeature.valid)
let txtVolume = Double([txtFeature].rebuild().volume)
let txtArea = abs(txtOrdered[0].signedArea)-abs(txtOrdered[1].signedArea)
precondition(abs(txtVolume-txtArea*2) < 0.02*txtArea*2, "text volume \(txtVolume) vs \(txtArea*2)")
precondition(SketchText.loops("",height:10).isEmpty)
// Fully-defined status: a free square has 8 DOF; fixing a corner,
// making edges horizontal/vertical and dimensioning two leaves 0; one
// more dimension is over-defined.
var fdSquare = Sketch([P(0,0),P(10,0),P(10,10),P(0,10)])
precondition(fdSquare.definition == .under(8) && fdSquare.definition.prefix == "(-) ")
fdSquare.edges[0].fixed = P(0,0)
fdSquare.edges[0].axis = .horizontal; fdSquare.edges[1].axis = .vertical; fdSquare.edges[2].axis = .horizontal; fdSquare.edges[3].axis = .vertical
fdSquare.edges[0].distance = 10; fdSquare.edges[1].distance = 10
precondition(fdSquare.definition == .full, "\(fdSquare.definition)")
fdSquare.edges[2].distance = 10
precondition(fdSquare.definition == .over(1) && fdSquare.definition.prefix == "(+) ")
// Sketch-driven and fill patterns: a Ø4 hole copied to three sketch
// points removes four holes; a fill inside a 40×40 square at pitch 10
// with margin 4 gives a 3×3 grid centred on the square.
var sdPlate = Feature(width:60,height:60,depth:5)
var sdHole = Feature(shape:.circle,center:P(0,0),width:4,offset:-1,depth:7,cut:true)
var sdSketch = Feature(); sdSketch.sketchOnly = true
sdSketch.sketch = Sketch([P(-20,-20),P(20,-20),P(20,20),P(-20,20)])
precondition(sdSketch.isSketch)
let sdTargets = sdSketch.patternTargets
precondition(sdTargets.count == 4)
sdHole.editPattern { $0.points = Array(sdTargets.prefix(3)) }
precondition(sdHole.valid && sdHole.patternTitle.hasPrefix("Sketch-driven"))
let sdVolume = [sdPlate,sdHole].rebuild().volume
let sdHoleArea = Feature(shape:.circle,width:4).outline.enumerated().reduce(Float(0)) { acc,e in let o = Feature(shape:.circle,width:4).outline; let b = o[(e.offset+1)%o.count]; return acc+(e.element.x*b.y-b.x*e.element.y)/2 }
precondition(abs(sdVolume-(18000-4*sdHoleArea*5)) < 1, "sketch pattern \(sdVolume)")
let sdFill = sdSketch.fillTargets(pitch:10,margin:4,stagger:false)
precondition(sdFill.count == 9, "fill \(sdFill.count)")
precondition(sdSketch.fillTargets(pitch:10,margin:4,stagger:true).count >= 7)
var sdBad = sdHole; sdBad.editPattern { $0.points = [P(.nan,0)] }
precondition(!sdBad.valid)
// Guide curve: two 20×20 squares 20 apart with a guide bulging to a
// half-width of 15 at mid-height grow; ends stay 20 wide.
var gLoft = Feature(width:20,height:20)
gLoft.loft = [LoftSection(Feature(width:20,height:20,offset:20))]
let gPlain = [gLoft].rebuild().volume
gLoft.guide = [P(10,0),P(15,10),P(10,20)]
precondition(gLoft.valid)
let gFaces = [gLoft].rebuild(), gVolume = gFaces.volume
precondition(gVolume > gPlain*1.2 && gVolume < gPlain*1.5, "guide \(gVolume) vs \(gPlain)")
let gMid = gFaces.flatMap(\.points).filter { abs($0.z-10) < 0.01 }.map { abs($0.x) }.max() ?? 0
precondition(abs(gMid-15) < 0.01, "guide mid width \(gMid)")
precondition(gFaces.flatMap(\.points).filter { abs($0.z) < 0.01 }.allSatisfy { abs($0.x) <= 10.001 })
var gTwo = gLoft; gTwo.guideY = [P(10,0),P(5,10),P(10,20)]
precondition(gTwo.valid)
let gTwoFaces = [gTwo].rebuild()
let gTwoMid = gTwoFaces.flatMap(\.points).filter { abs($0.z-10) < 0.01 }
precondition(abs((gTwoMid.map { abs($0.x) }.max() ?? 0)-15) < 0.01 && abs((gTwoMid.map { abs($0.y) }.max() ?? 0)-5) < 0.01, "two guides")
var gBad = gLoft; gBad.guide = [P(10,0)]
precondition(!gBad.valid)
var gNoLoft = Feature(); gNoLoft.guide = [P(10,0),P(10,5)]
precondition(!gNoLoft.valid)
// Wrap: a 10×4 label raised 1 mm around a 20 mm radius drum is a
// 0.5 rad annular sector (volume 41); sunk 1 mm into a real drum it
// removes 39.
var wrapBoss = Feature(width:10,height:4,depth:1); wrapBoss.wrap = 20; wrapBoss.offset = 20
precondition(wrapBoss.valid)
let wrapVolume = [wrapBoss].rebuild().volume
precondition(abs(wrapVolume-41) < 0.6, "wrap boss \(wrapVolume)")
let wrapTop = [wrapBoss].rebuild().flatMap(\.points).map { $0.z }.max()!
precondition(abs(wrapTop-21) < 0.05, "wrap top \(wrapTop)")
let drum = Feature(shape:.circle,plane:.front,width:40,depth:40)
var deboss = Feature(center:P(0,-20),width:10,height:4,offset:20,depth:-1,cut:true); deboss.wrap = 20
precondition(deboss.valid)
let drumVolume = [drum].rebuild().volume, debossed = [drum,deboss].rebuild().volume
precondition(abs(drumVolume-debossed-39) < 1.5, "deboss removed \(drumVolume-debossed)")
// A square label added onto the drum: caps and walls must split the same
// way or the bent solid has gaps (it used to break the union).
var wrapSquare = Feature(center:P(0,-20),width:8,height:8,offset:20,depth:1); wrapSquare.wrap = 20
let wrapSquareAdded = [drum,wrapSquare].rebuild().volume-drumVolume
precondition(abs(wrapSquareAdded-65.5) < 2, "square wrap added \(wrapSquareAdded)")
var wrapTooWide = wrapBoss; wrapTooWide.width = 200
precondition(!wrapTooWide.valid)
var wrapTooDeep = wrapBoss; wrapTooDeep.depth = 25
precondition(!wrapTooDeep.valid)
precondition(try! JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(wrapBoss)).wrap == 20)
// GD&T annotations: validity rules and PDF output.
typealias Note = Drawing.Annotation
precondition(Note(kind:.datum,view:.front,value:"A").valid)
precondition(!Note(kind:.datum,view:.front,value:"a").valid && !Note(kind:.datum,view:.front,value:"AB").valid)
precondition(Note(kind:.flatness,view:.front,value:"0.05").valid)
precondition(!Note(kind:.perpendicularity,view:.front,value:"0.1").valid)   // needs a datum
precondition(Note(kind:.position,view:.top,value:"0.2",datums:["A","B","C"]).valid)
precondition(!Note(kind:.position,view:.top,value:"0.2",datums:["A","B","C","D"]).valid)
precondition(!Note(kind:.flatness,view:.front,value:"-1").valid)
precondition(Note(kind:.finish,view:.front,value:"1.6").valid && !Note(kind:.finish,view:.front,value:"x").valid)
var gdtSheet = secSheet
gdtSheet.annotations = [Note(kind:.datum,view:.front,value:"A"),Note(kind:.position,view:.top,value:"0.2",datums:["A"]),Note(kind:.note,view:.front,value:"Break sharp edges")]
precondition(try! gdtSheet.pdf().count > (try! secSheet.pdf().count))
var leadered = gdtSheet; leadered.annotations[1].anchor = P(0,0)
precondition(leadered.annotations[1].valid && (try! leadered.pdf().count) > (try! gdtSheet.pdf().count))
var badAnchor = leadered.annotations[1]; badAnchor.anchor = P(.nan,0)
precondition(!badAnchor.valid)
precondition(try! JSONDecoder().decode([Note].self,from:JSONEncoder().encode(gdtSheet.annotations)) == gdtSheet.annotations)
// Trim / Extend centerlines: a cross of two centerlines inside a square.
var teSketch = Sketch([P(-10,-10),P(10,-10),P(10,10),P(-10,10)])
teSketch.construction = [Sketch.Centerline(a:P(-5,0),b:P(5,0)),Sketch.Centerline(a:P(0,-5),b:P(0,5))]
let teExtended = teSketch.extendingCenterline(0,near:P(6,0))!
precondition(abs(teExtended.construction![0].b.x-10) < 1e-4 && teExtended.construction![0].a.x == -5)
let teBoth = teExtended.extendingCenterline(0,near:P(-6,0))!
precondition(abs(teBoth.construction![0].a.x+10) < 1e-4)
precondition(teBoth.extendingCenterline(0,near:P(11,0)) == nil)   // nothing further
let teTrimmed = teSketch.trimmingCenterline(0,near:P(3,0))!
precondition(teTrimmed.construction!.count == 2 && abs(teTrimmed.construction![0].b.x) < 1e-4)
let teSplit = teBoth.trimmingCenterline(1,near:P(0,0.5))!   // vertical: cut between y=0 and its end
precondition(teSplit.construction!.count == 2)
var teLone = Sketch(); teLone.construction = [Sketch.Centerline(a:P(0,0),b:P(5,0)),Sketch.Centerline(a:P(20,0),b:P(20,5))]
precondition(teLone.trimmingCenterline(0,near:P(1,0))!.construction!.count == 1)
precondition(teLone.nearestCenterline(to:P(2,0.3),within:1) == 0 && teLone.nearestCenterline(to:P(10,9),within:1) == nil)
// Width mate: a 10 mm tab centred in a 30 mm wide slot (two walls).
var slotBase = Component(name:"Slot",features:[Feature(center:P(-20,0),width:10,height:40,depth:20),Feature(center:P(20,0),width:10,height:40,depth:20)],fixed:true)
slotBase.features[1].uid = UUID(); slotBase.features[0].uid = UUID()
var tab = Component(name:"Tab",features:[Feature(width:10,height:10,depth:10)])
tab.placement.translation = V(4,0,30)
let slotWall = Datum(point:V(-15,0,10),normal:V(1,0,0))
let slotMid = slotBase.midplane(from:slotWall)!
precondition(abs(slotMid.point.x) < 1e-4, "slot mid \(slotMid.point)")
let tabFace = Datum(point:V(5,0,5),normal:V(1,0,0))
let tabMid = tab.midplane(from:tabFace)!
precondition(abs(tabMid.point.x) < 1e-4)
var widthAssy = Assembly(parts:[slotBase,tab])
precondition(widthAssy.constrain(1,to:0,by:Mate(kind:.width,moving:tabMid,target:slotMid)))
precondition(abs(widthAssy.poses()![1].translation.x) < 0.01, "width \(widthAssy.poses()![1].translation)")
precondition(tab.midplane(from:Datum(point:V(0,0,10),normal:V(0,0,1)))!.point.z == 5)
// The slot wall's material side: midway through the left block (x = -20).
precondition(abs(slotBase.midplane(from:slotWall,facing:false)!.point.x+20) < 1e-4)
precondition(tab.midplane(from:tabFace,facing:true) == nil)
// Spline edges: a square whose top edge becomes a Catmull-Rom spline
// through a bulge point; samples pass through it, the area grows, and
// relations on the spline edge are refused.
let splSquare = Sketch([P(-10,-10),P(10,-10),P(10,10),P(-10,10)])
let splined = splSquare.splined(2,bulge:0.2)!
let bulgePoint = splined.edges[2].spline![0]
precondition(abs(bulgePoint.y-14) < 1e-4 && abs(bulgePoint.x) < 1e-4, "bulge \(bulgePoint)")
precondition(splined.valid && splined.segment(2)!.contains { length($0-bulgePoint) < 1e-4 })
precondition(splined.signedArea > splSquare.signedArea+40 && splined.signedArea < splSquare.signedArea+80, "spline area \(splined.signedArea)")
var splineRelation = splined; splineRelation.edges[2].axis = .horizontal
precondition(!splineRelation.valid)
let twoPoint = splined.addingSplinePoint(2)!
precondition(twoPoint.edges[2].spline!.count == 2 && twoPoint.valid)
precondition(splined.reflected(acrossX:true)!.edges[2].spline![0].y < -13)
let splineOut = splined.offsetLoop(1)!
let splinePerimeter = zip(splined.sampled!,splined.sampled!.dropFirst()+[splined.sampled![0]]).reduce(Double(0)) { $0 + Double(length($1.1-$1.0)) }
precondition(abs(splineOut.signedArea-splined.signedArea-splinePerimeter) < 0.05*splinePerimeter, "spline offset \(splineOut.signedArea-splined.signedArea) vs \(splinePerimeter)")
precondition(splineOut.edges[2].spline![0].y > bulgePoint.y+0.99)
precondition(splined.offsetLoop(-1)!.signedArea < splined.signedArea)
precondition(splined.offsetLoop(-12) == nil)
precondition(try! JSONDecoder().decode(Sketch.self,from:JSONEncoder().encode(splined)) == splined)
var splineBoss = Feature(depth:5); splineBoss.sketch = splined
precondition(splineBoss.valid)
precondition(String(decoding:splineBoss.profileDXF(),as:UTF8.self).components(separatedBy:"VERTEX").count-1 == 3+20)
let splineVolume = [splineBoss].rebuild().volume
precondition(abs(Double(splineVolume)-splined.signedArea*5) < 0.02*Double(splineVolume), "spline extrude \(splineVolume)")
// Design table CSV round trip and errors.
let dtVars = [Variable(name:"plate",expression:"40"),Variable(name:"thick",expression:"plate/8")]
let dtConfigs = [Configuration(name:"Large",values:["plate":"60"],suppressed:[UUID()]),Configuration(name:"Thin, short",values:["thick":"2"])]
let dtText = DesignTable.csv(dtConfigs,variables:dtVars)
precondition(dtText.hasPrefix("Configuration,plate,thick\nDefault,40,plate/8\nLarge,60,\n\"Thin, short\",,2\n"), dtText)
let dtBack = try! DesignTable.parse(dtText,variables:dtVars,existing:dtConfigs)
precondition(dtBack == dtConfigs, "round trip \(dtBack)")
let dtExcel = try! DesignTable.parse("Configuration;plate\r\nSmall;20\r\n",variables:dtVars)
precondition(dtExcel.count == 1 && dtExcel[0].values == ["plate":"20"])
do { _ = try DesignTable.parse("Configuration,width\nA,3\n",variables:dtVars); preconditionFailure() } catch { precondition(error as? DesignTable.Problem == .unknownVariable("width")) }
do { _ = try DesignTable.parse("Configuration,plate\nA,3\nA,4\n",variables:dtVars); preconditionFailure() } catch { precondition(error as? DesignTable.Problem == .duplicate("A")) }
do { _ = try DesignTable.parse("Configuration,plate\nA,oops(\n",variables:dtVars); preconditionFailure() } catch { precondition(error as? DesignTable.Problem == .invalidValue("A")) }
// Mesh import: MeshWorks' own STEP and STL exports read back with the
// same volume; an imported body takes a cut; curved STEP is refused.
let importSource = [Feature(width:30,height:20,depth:10),Feature(shape:.circle,center:P(5,0),width:8,offset:-1,depth:20,cut:true)].rebuild()
let importVolume = importSource.volume
let fromStep = try! MeshImport.step(String(decoding:importSource.step(),as:UTF8.self))
var importedStep = Feature(); importedStep.mesh = fromStep; importedStep.uid = UUID()
precondition(importedStep.valid)
let stepVolume = [importedStep].rebuild().volume
precondition(abs(stepVolume-importVolume) < 0.01*importVolume, "step import \(stepVolume) vs \(importVolume)")
let fromSTL = try! MeshImport.stl(importSource.stl())
precondition(abs(fromSTL.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }-importVolume) < 0.01*importVolume)
var importCut = Feature(shape:.circle,center:P(-8,0),width:6,offset:-1,depth:20,cut:true); importCut.uid = UUID()
let importAfterCut = [importedStep,importCut].rebuild().volume
precondition(abs(importAfterCut-(importVolume-Float.pi*9*10)) < 0.02*importVolume, "cut imported \(importAfterCut)")
let asciiSTL = "solid t\n" + Feature(width:2,height:2,depth:2).solid(0).flatMap { f -> [String] in
    (1..<(f.points.count-1)).map { k in "facet normal 0 0 0\nouter loop\n" + [f.points[0],f.points[k],f.points[k+1]].map { "vertex \($0.x) \($0.y) \($0.z)\n" }.joined() + "endloop\nendfacet\n" }
}.joined() + "endsolid t\n"
let asciiTris = try! MeshImport.stl(Data(asciiSTL.utf8))
precondition(abs(asciiTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }-8) < 0.001)
do { _ = try MeshImport.stl(Data(asciiSTL.utf8).prefix(asciiSTL.utf8.count/2)); preconditionFailure() } catch { precondition(error as? MeshImport.Problem == .notClosed) }
let curvedSTEP = "ISO-10303-21;\nDATA;\n#1=CURVE_BOUNDED_SURFACE('',#2,5.);\n#3=ADVANCED_FACE('',(#4),#1,.T.);\n#4=FACE_OUTER_BOUND('',#5,.T.);\nENDSEC;\n"
do { _ = try MeshImport.step(curvedSTEP); preconditionFailure() } catch { if case .curvedSurfaces = error as? MeshImport.Problem {} else { preconditionFailure("\(error)") } }
do { _ = try MeshImport.step("hello"); preconditionFailure() } catch { precondition(error as? MeshImport.Problem == .notSTEP) }
// STEP with cylinders: a Ø10×10 rod (two circle edges, a seamless
// cylinder face) and a 30×20×10 plate with a Ø8 hole (planar faces with
// an inner bound, inward cylinder) read as closed solids.
func cylStep(plate:Bool) -> String {
    var lines = ["ISO-10303-21;","DATA;"], n = 100
    func add(_ s:String) -> Int { n += 1; lines.append("#\(n)=\(s);"); return n }
    let zdir = add("DIRECTION('',(0.,0.,1.))"), xdir = add("DIRECTION('',(1.,0.,0.))")
    func pt(_ x:Float,_ y:Float,_ z:Float) -> Int { add("CARTESIAN_POINT('',(\(x),\(y),\(z)))") }
    func vtx(_ p:Int) -> Int { add("VERTEX_POINT('',#\(p))") }
    func place(_ z:Float) -> Int { add("AXIS2_PLACEMENT_3D('',#\(pt(0,0,z)),#\(zdir),#\(xdir))") }
    let r:Float = plate ? 4 : 5
    // Circles at z = 0 and z = 10, each a closed edge starting at (r,0).
    var circle = [Int]()
    for z in [Float(0),10] {
        let v = vtx(pt(r,0,z))
        let c = add("CIRCLE('',#\(place(z)),\(r))")
        circle.append(add("EDGE_CURVE('',#\(v),#\(v),#\(c),.T.)"))
    }
    func loopOf(_ edges:[(Int,Bool)]) -> Int { add("EDGE_LOOP('',(\(edges.map { "#"+String(add("ORIENTED_EDGE('',*,*,#\($0.0),\($0.1 ? ".T." : ".F."))")) }.joined(separator:","))))") }
    var faces = [Int]()
    let cyl = add("CYLINDRICAL_SURFACE('',#\(place(0)),\(r))")
    faces.append(add("ADVANCED_FACE('',(#\(add("FACE_OUTER_BOUND('',#\(loopOf([(circle[0],true)])),.T.)")),#\(add("FACE_BOUND('',#\(loopOf([(circle[1],true)])),.T.)"))),#\(cyl),\(plate ? ".F." : ".T."))"))
    if !plate {
        for (k,z) in [Float(0),10].enumerated() {
            let pl = add("PLANE('',#\(place(z)))")
            faces.append(add("ADVANCED_FACE('',(#\(add("FACE_OUTER_BOUND('',#\(loopOf([(circle[k],true)])),.T.)"))),#\(pl),\(k == 0 ? ".F." : ".T."))"))
        }
    } else {
        // Rectangle corners and line edges at both heights.
        let corners:[(Float,Float)] = [(-15,-10),(15,-10),(15,10),(-15,10)]
        var vs = [[Int]]()
        for z in [Float(0),10] { vs.append(corners.map { vtx(pt($0.0,$0.1,z)) }) }
        func line(_ a:Int,_ b:Int) -> Int { add("EDGE_CURVE('',#\(a),#\(b),#\(add("LINE('',#1,#2)")),.T.)") }
        var bottom = [Int](), top = [Int](), up = [Int]()
        for i in 0..<4 { bottom.append(line(vs[0][i],vs[0][(i+1)%4])); top.append(line(vs[1][i],vs[1][(i+1)%4])); up.append(line(vs[0][i],vs[1][i])) }
        for (k,z) in [Float(0),10].enumerated() {
            let pl = add("PLANE('',#\(place(z)))")
            let outer = loopOf((k == 0 ? bottom : top).map { ($0,true) })
            faces.append(add("ADVANCED_FACE('',(#\(add("FACE_OUTER_BOUND('',#\(outer),.T.)")),#\(add("FACE_BOUND('',#\(loopOf([(circle[k],true)])),.T.)"))),#\(pl),\(k == 0 ? ".F." : ".T."))"))
        }
        for i in 0..<4 {
            let pl = add("PLANE('',#\(place(0)))")
            faces.append(add("FACE('',(#\(add("FACE_OUTER_BOUND('',#\(loopOf([(bottom[i],true),(up[(i+1)%4],true),(top[i],false),(up[i],false)])),.T.)"))))"))
            _ = pl
        }
    }
    _ = faces
    lines += ["#1=CARTESIAN_POINT('',(0.,0.,0.));","#2=VECTOR('',#\(xdir),1.);","ENDSEC;","END-ISO-10303-21;"]
    return lines.joined(separator:"\n")
}
let rodTris = try! MeshImport.step(cylStep(plate:false))
let rodVolume = rodTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(rodVolume-Float.pi*250) < 0.01*Float.pi*250, "rod \(rodVolume)")
let plateTris = try! MeshImport.step(cylStep(plate:true))
let plateVolume = plateTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(plateVolume-(6000-Float.pi*160)) < 0.01*6000, "plate \(plateVolume)")
// Cone frustum (r 5 → 3 over 10) and a hemisphere (r 5) on a flat disc.
func revStep(cone:Bool,band:Bool = false) -> String {
    var lines = ["ISO-10303-21;","DATA;"], n = 100
    func add(_ s:String) -> Int { n += 1; lines.append("#\(n)=\(s);"); return n }
    let zdir = add("DIRECTION('',(0.,0.,1.))"), xdir = add("DIRECTION('',(1.,0.,0.))")
    func pt(_ x:Float,_ y:Float,_ z:Float) -> Int { add("CARTESIAN_POINT('',(\(x),\(y),\(z)))") }
    func place(_ z:Float) -> Int { add("AXIS2_PLACEMENT_3D('',#\(pt(0,0,z)),#\(zdir),#\(xdir))") }
    func circleEdge(_ r:Float,_ z:Float) -> Int {
        let v = add("VERTEX_POINT('',#\(pt(r,0,z)))")
        return add("EDGE_CURVE('',#\(v),#\(v),#\(add("CIRCLE('',#\(place(z)),\(r))")),.T.)")
    }
    func loopOf(_ e:Int,_ fwd:Bool) -> Int { add("EDGE_LOOP('',(#\(add("ORIENTED_EDGE('',*,*,#\(e),\(fwd ? ".T." : ".F."))"))))") }
    func face(_ bounds:[Int],_ surf:Int,_ sense:Bool) { _ = add("ADVANCED_FACE('',(\(bounds.enumerated().map { "#"+String(add("\($0.offset == 0 ? "FACE_OUTER_BOUND" : "FACE_BOUND")('',#\($0.element),.T.)")) }.joined(separator:","))),#\(surf),\(sense ? ".T." : ".F."))") }
    let bottom = circleEdge(5,0)
    face([loopOf(bottom,true)],add("PLANE('',#\(place(0)))"),false)
    if cone {
        let top = circleEdge(3,10)
        face([loopOf(top,true)],add("PLANE('',#\(place(10)))"),true)
        // Semi-angle: radius shrinks 2 over 10 → atan(0.2), negative (narrowing).
        face([loopOf(bottom,true),loopOf(top,true)],add("CONICAL_SURFACE('',#\(place(0)),5.,\(-atan(Float(0.2))))"),true)
    } else if band {
        let top = circleEdge(4,3)
        face([loopOf(top,true)],add("PLANE('',#\(place(3)))"),true)
        face([loopOf(bottom,true),loopOf(top,false)],add("SPHERICAL_SURFACE('',#\(place(0)),5.)"),true)
    } else {
        face([loopOf(bottom,true)],add("SPHERICAL_SURFACE('',#\(place(0)),5.)"),true)
    }
    lines += ["ENDSEC;","END-ISO-10303-21;"]
    return lines.joined(separator:"\n")
}
let coneTris = try! MeshImport.step(revStep(cone:true))
let coneVolume = coneTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(coneVolume-Float.pi*10/3*(25+15+9)) < 0.015*Float.pi*10/3*49, "cone \(coneVolume)")
let domeTris = try! MeshImport.step(revStep(cone:false))
let domeVolume = domeTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(domeVolume-Float.pi*2/3*125) < 0.06*Float.pi*2/3*125, "dome \(domeVolume)")
let zoneTris = try! MeshImport.step(revStep(cone:false,band:true))
let zoneVolume = zoneTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
precondition(abs(zoneVolume-66*Float.pi) < 0.03*66*Float.pi, "zone \(zoneVolume)")
// Spline top: a 10 mm box whose top bulges as a quadratic B-spline (peak
// 12 along x), with spline top edges, in plain and rational complex form.
func splineStep(complex:Bool,extruded:Bool = false,offset:Bool = false) -> String {
    var lines = ["ISO-10303-21;","DATA;"], n = 100
    func add(_ s:String) -> Int { n += 1; lines.append("#\(n)=\(s);"); return n }
    func pt(_ x:Float,_ y:Float,_ z:Float) -> Int { add("CARTESIAN_POINT('',(\(x),\(y),\(z)))") }
    func dir(_ x:Float,_ y:Float,_ z:Float) -> Int { add("DIRECTION('',(\(x),\(y),\(z)))") }
    func plane(_ o:(Float,Float,Float),_ nrm:(Float,Float,Float)) -> Int {
        let ref = abs(nrm.0) > 0.5 ? dir(0,1,0) : dir(1,0,0)
        return add("PLANE('',#\(add("AXIS2_PLACEMENT_3D('',#\(pt(o.0,o.1,o.2)),#\(dir(nrm.0,nrm.1,nrm.2)),#\(ref))")))")
    }
    let corners:[(Float,Float)] = [(0,0),(10,0),(10,10),(0,10)]
    let B = corners.map { add("VERTEX_POINT('',#\(pt($0.0,$0.1,0)))") }, T = corners.map { add("VERTEX_POINT('',#\(pt($0.0,$0.1,10)))") }
    func line(_ a:Int,_ b:Int) -> Int { add("EDGE_CURVE('',#\(a),#\(b),#\(add("LINE('',#1,#2)")),.T.)") }
    func splineEdge(_ y:Float,_ a:Int,_ b:Int) -> Int {
        let cps = [pt(0,y,10),pt(5,y,14),pt(10,y,10)].map { "#\($0)" }.joined(separator:",")
        let curve = complex
            ? add("(BOUNDED_CURVE() B_SPLINE_CURVE(2,(\(cps)),.UNSPECIFIED.,.F.,.F.) B_SPLINE_CURVE_WITH_KNOTS((3,3),(0.,1.),.UNSPECIFIED.) CURVE() GEOMETRIC_REPRESENTATION_ITEM() RATIONAL_B_SPLINE_CURVE((1.,1.,1.)) REPRESENTATION_ITEM(''))")
            : add("B_SPLINE_CURVE_WITH_KNOTS('',2,(\(cps)),.UNSPECIFIED.,.F.,.F.,(3,3),(0.,1.),.UNSPECIFIED.)")
        let wrapped = add("SURFACE_CURVE('',#\(curve),(#1),.CURVE_3D.)")
        return add("EDGE_CURVE('',#\(a),#\(b),#\(wrapped),.T.)")
    }
    let b = (0..<4).map { line(B[$0],B[($0+1)%4]) }, v = (0..<4).map { line(B[$0],T[$0]) }
    let t0 = splineEdge(0,T[0],T[1]), t1 = line(T[1],T[2]), t2 = splineEdge(10,T[3],T[2]), t3 = line(T[3],T[0])
    func loopOf(_ es:[(Int,Bool)]) -> Int { add("EDGE_LOOP('',(\(es.map { "#"+String(add("ORIENTED_EDGE('',*,*,#\($0.0),\($0.1 ? ".T." : ".F."))")) }.joined(separator:","))))") }
    func face(_ es:[(Int,Bool)],_ surf:Int) { _ = add("ADVANCED_FACE('',(#\(add("FACE_OUTER_BOUND('',#\(loopOf(es)),.T.)"))),#\(surf),.T.)") }
    face([(b[0],true),(b[1],true),(b[2],true),(b[3],true)],plane((0,0,0),(0,0,-1)))
    face([(b[0],true),(v[1],true),(t0,false),(v[0],false)],plane((0,0,0),(0,-1,0)))
    face([(b[1],true),(v[2],true),(t1,false),(v[1],false)],plane((10,0,0),(1,0,0)))
    face([(b[2],true),(v[3],true),(t2,true),(v[2],false)],plane((0,10,0),(0,1,0)))
    face([(b[3],true),(v[0],true),(t3,false),(v[3],false)],plane((0,0,0),(-1,0,0)))
    let grid = [[pt(0,0,10),pt(0,10,10)],[pt(5,0,14),pt(5,10,14)],[pt(10,0,10),pt(10,10,10)]].map { "(" + $0.map { "#\($0)" }.joined(separator:",") + ")" }.joined(separator:",")
    let profile = add("B_SPLINE_CURVE_WITH_KNOTS('',2,(#\(pt(0,0,10)),#\(pt(5,0,14)),#\(pt(10,0,10))),.UNSPECIFIED.,.F.,.F.,(3,3),(0.,1.),.UNSPECIFIED.)")
    // Offset: the same extrusion 2 mm below, offset 2 mm up (normal +z side).
    let lowered = add("B_SPLINE_CURVE_WITH_KNOTS('',2,(#\(pt(0,0,8)),#\(pt(5,0,12)),#\(pt(10,0,8))),.UNSPECIFIED.,.F.,.F.,(3,3),(0.,1.),.UNSPECIFIED.)")
    let top = offset ? add("OFFSET_SURFACE('',#\(add("SURFACE_OF_LINEAR_EXTRUSION('',#\(lowered),#\(add("VECTOR('',#\(dir(0,1,0)),10.)")))")),2.,.F.)") : extruded ? add("SURFACE_OF_LINEAR_EXTRUSION('',#\(profile),#\(add("VECTOR('',#\(dir(0,1,0)),10.)")))") : complex
        ? add("(BOUNDED_SURFACE() B_SPLINE_SURFACE(2,1,(\(grid)),.UNSPECIFIED.,.F.,.F.,.F.) B_SPLINE_SURFACE_WITH_KNOTS((3,3),(2,2),(0.,1.),(0.,1.),.UNSPECIFIED.) GEOMETRIC_REPRESENTATION_ITEM() RATIONAL_B_SPLINE_SURFACE(((1.,1.),(1.,1.),(1.,1.))) REPRESENTATION_ITEM('') SURFACE())")
        : add("B_SPLINE_SURFACE_WITH_KNOTS('',2,1,(\(grid)),.UNSPECIFIED.,.F.,.F.,.F.,(3,3),(2,2),(0.,1.),(0.,1.),.UNSPECIFIED.)")
    face([(t0,true),(t1,true),(t2,false),(t3,true)],top)
    lines += ["#1=CARTESIAN_POINT('',(0.,0.,0.));","#2=VECTOR('',#\(dir(1,0,0)),1.);","ENDSEC;","END-ISO-10303-21;"]
    return lines.joined(separator:"\n")
}
for (complex,extruded,offset) in [(false,false,false),(true,false,false),(false,true,false),(false,false,true)] {
    let sTris = try! MeshImport.step(splineStep(complex:complex,extruded:extruded,offset:offset))
    let sVol = sTris.reduce(Float(0)) { $0 + dot($1[0],cross($1[1],$1[2]))/6 }
    // Offset: a normal offset of the curve isn't a vertical shift, so allow more.
    precondition(abs(sVol-(1000+400/3)) < (offset ? 0.025 : 0.01)*1133, "spline box \(complex) \(sVol)")
}
// Open sketches: centerlines only. Valid as a sketch step and for a rib;
// an extrude from one is invalid; the rib builds with no closed loop.
var openSk = Sketch()
openSk.construction = [Sketch.Centerline(a:P(-15,0),b:P(15,0))]
precondition(openSk.isOpen && openSk.valid && openSk.triangles == nil)
var openStep = Feature(plane:.top); openStep.sketch = openSk; openStep.sketchOnly = true; openStep.uid = UUID()
precondition(openStep.valid)
var openBoss = Feature(depth:5); openBoss.profile = openStep.uid; openBoss.uid = UUID()
precondition([openStep,openBoss].supported() == nil || ![openStep,openBoss].supported()!.steps[1].valid)
var openRib = Feature(depth:6); openRib.profile = openStep.uid; openRib.uid = UUID(); openRib.rib = 2
let openRibVolume = [openStep,openRib].rebuild().volume
precondition(abs(openRibVolume-30*2*6) < 0.5, "open rib \(openRibVolume)")
var zeroLine = Sketch(); zeroLine.construction = [Sketch.Centerline(a:P(1,1),b:P(1,1))]
precondition(!zeroLine.valid)
precondition(try! JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(openStep)).sketch!.isOpen)
// Sample designs: each rebuilds to the volume its dimensions give.
for (sample,expected) in zip(SampleDesigns.all,[Float(27207),12780,29999]) {
    precondition(sample.steps.allSatisfy(\.valid), "\(sample.name) valid")
    let built = sample.steps.rebuildBodies()
    precondition(built.errors.isEmpty, "\(sample.name) \(built.errors)")
    let v = built.faces.volume
    print(sample.name,v)
    precondition(abs(v-expected)/expected < 0.02, "\(sample.name) volume \(v)")
}
precondition(abs(SampleDesigns.stand.steps.supported()!.steps[4].depth-(-35)) < 1e-3, "pillar up to next")
let sampleDir = FileManager.default.temporaryDirectory.appendingPathComponent("MeshWorksSamples-\(UUID())")
try! FileManager.default.createDirectory(at:sampleDir,withIntermediateDirectories:true)
let sampleURLs = try! SampleDesigns.install(in:ProjectStore(directory:sampleDir))
precondition(sampleURLs.count == 3 && (try! readPart(at:sampleURLs[1])).count == 3)
precondition(DocumentUnits.load(for:sampleURLs[0]).system == .mmgs)
try? FileManager.default.removeItem(at:sampleDir)
// Up to next: a boss sketched at z = 30 extruded down stops on the nextPlate
// top at z = 10, not the floor; with nothing ahead it is unsupported.
var nextPlate = Feature(shape:.rectangle,plane:.top,center:P(0,0),width:40,height:40,offset:0,depth:10)
nextPlate.uid = UUID()
var nextBoss = Feature(shape:.circle,plane:.top,center:P(5,5),width:6,offset:30,depth:-3)
nextBoss.endCondition = .upToNext
precondition(nextBoss.valid)
let nextSteps = [nextPlate,nextBoss].supported()!.steps
precondition(abs(nextSteps[1].depth-(-20)) < 1e-3, "up to next \(nextSteps[1].depth)")
var noNext = nextBoss; noNext.depth = 3
precondition([nextPlate,noNext].supported() == nil)
var missesPlate = nextBoss; missesPlate.center = P(60,60)
precondition([nextPlate,missesPlate].supported() == nil)
// Resolution is idempotent: resolving the resolved steps again gives the same depth.
precondition(abs(nextSteps.supported()!.steps[1].depth-(-20)) < 1e-3)
// Direction 2 up to next: a pillar sketched at z = 30 between a floor
// plate (top z = 10) and a roof plate (bottom z = 50) fills both gaps.
var roof = Feature(shape:.rectangle,plane:.top,width:40,height:40,offset:50,depth:6)
roof.uid = UUID()
var dirTwoNext = Feature(shape:.circle,plane:.top,center:P(5,5),width:6,offset:30,depth:3)
dirTwoNext.endCondition = .upToNext; dirTwoNext.depth2 = 1; dirTwoNext.endCondition2 = .upToNext
precondition(dirTwoNext.valid)
let dirTwoNextSteps = [nextPlate,roof,dirTwoNext].supported()!.steps
precondition(abs(dirTwoNextSteps[2].depth-20) < 1e-3 && abs(dirTwoNextSteps[2].depth2!-20) < 1e-3, "both \(dirTwoNextSteps[2].depth) \(dirTwoNextSteps[2].depth2!)")
precondition(abs(dirTwoNextSteps[2].startZ-10) < 1e-3 && abs(dirTwoNextSteps[2].endZ-50) < 1e-3)
var noSecond = dirTwoNext; noSecond.depth2 = nil
precondition(!noSecond.valid)
var badSecond = dirTwoNext; badSecond.endCondition2 = .through
precondition(!badSecond.valid)
// Revolve about a centerline: a 2×4 rectangle 3 mm right of a vertical
// centerline at x = 10 makes a tube with radii 3 and 5 around that line.
var ringSketch = Sketch([P(13,0),P(15,0),P(15,4),P(13,4)])
ringSketch.construction = [Sketch.Centerline(a:P(10,-5),b:P(10,5))]
var ring = Feature(width:4,height:4,depth:10); ring.sketch = ringSketch; ring.revolution = 360; ring.revolveAxis = 0
precondition(ring.valid, "centerline revolve valid")
let ringPoints = ring.solid(0).flatMap(\.points)
let ringRadii = ringPoints.map { simd_length(SIMD2<Float>($0.x-10,$0.z)) }
precondition(abs(ringRadii.min()!-3) < 0.01 && abs(ringRadii.max()!-5) < 0.01, "radii \(ringRadii.min()!) \(ringRadii.max()!)")
let ringVolume = ring.solid(0).volume
precondition(abs(ringVolume - Float.pi*(25-9)*4) < 2.5, "ring volume \(ringVolume)")
// Straddling the centerline is invalid; a missing centerline is invalid.
var straddle = ring; straddle.sketch!.construction = [Sketch.Centerline(a:P(14,-5),b:P(14,5))]
precondition(!straddle.valid)
var missing = ring; missing.revolveAxis = 3
precondition(!missing.valid)
// A diagonal centerline through the origin keeps the volume (Pappus).
var tilted = Sketch([P(1,0),P(3,0),P(3,4),P(1,4)].map { p in P(0.8,-0.6)*p.x+P(0.6,0.8)*p.y })
tilted.construction = [Sketch.Centerline(a:P(0,0),b:P(0.6,0.8))]
var tiltedRing = Feature(width:4,height:4,depth:10); tiltedRing.sketch = tilted; tiltedRing.revolution = 360; tiltedRing.revolveAxis = 0
precondition(tiltedRing.valid, "tilted valid")
let tiltedVolume = tiltedRing.solid(0).volume
precondition(abs(tiltedVolume - 2*Float.pi*2*8) < 2.5, "tilted volume \(tiltedVolume)")
// Display/Delete Relations.
var related = Sketch([P(0,0),P(10,0),P(10,5),P(0,5)])
related.edges[0].axis = .horizontal; related.edges[0].distance = 10; related.edges[0].fixed = P(0,0)
related.edges[2].equalTo = 0; related.edges[1].alignment = .init(index:3,perpendicular:false); related.edges[1].angle = 90
let relationKinds = related.relationList.map(\.kind)
precondition(relationKinds == [.horizontal,.length,.fixed,.angle,.parallel,.equal], "\(relationKinds)")
precondition(related.relationList[1].text == "Line1 = 10.000 mm")
let lessRelated = related.removing(related.relationList[0])
precondition(lessRelated.edges[0].axis == .free && lessRelated.edges[0].distance == 10 && lessRelated.points == related.points)
precondition(related.removingAllRelations().relationList.isEmpty && related.removingAllRelations().points == related.points)
// Centerlines: construction geometry and reflection across any line.
var centered = Sketch([P(1,1),P(5,1),P(5,3),P(1,3)])
centered.construction = [Sketch.Centerline(a:P(0,0),b:P(0,10))]
let reflectedY = centered.reflected(across:centered.construction![0])!
precondition(reflectedY.points.map { $0.x }.allSatisfy { $0 <= -1+1e-5 } && reflectedY.construction == centered.construction)
let diagonalLine = Sketch.Centerline(a:P(0,0),b:P(1,1))
let reflectedD = centered.reflected(across:diagonalLine)!
precondition(length(reflectedD.points[1]-P(1,5)) < 1e-4, "diagonal mirror \(reflectedD.points[1])")
var sharp = Sketch([P(0,0),P(4,0),P(4,2)]); sharp.edges[0].axis = .horizontal; sharp.edges[1].angle = 90
precondition(sharp.valid, "sharp valid")
let sharpR = sharp.reflected(across:diagonalLine)!
precondition(sharpR.edges[0].axis == .free && abs(sharpR.edges[1].angle!-0) < 1e-3, "\(sharpR.edges[1])")
precondition(centered.reflected(across:Sketch.Centerline(a:P(0,0),b:P(0,0))) == nil)
let encodedCenter = try! JSONDecoder().decode(Sketch.self,from:JSONEncoder().encode(centered))
precondition(encodedCenter == centered)
var centerStep = Feature(width:4,height:4,depth:2); centerStep.sketch = centered; centerStep.sketchOnly = true; centerStep.uid = UUID()
precondition(centerStep.valid)
let centerSnaps = [centerStep].measureSnaps { _ in "" }
precondition(centerSnaps.contains { length($0.point-V(0,5,0)) < 1e-4 && $0.kind == .midpoint }, "centerline snap")
// Document units: systems, formatting, rounding, parsing, storage.
var units = DocumentUnits()
precondition(units.length(12.345) == "12.35 mm" && units.dual(25.4) == "1.000 in" && units.volume(1000) == "1000.00 mm³")
units.apply(.ips)
precondition(units.length == .inches && units.mass == .pounds && units.length(25.4) == "1.000 in" && units.dual(25.4) == "25.400 mm")
precondition(abs(units.parseLength("2")!-50.8) < 1e-9 && abs(units.parseLength("10 mm")!-10) < 1e-9 && units.parseLength("x") == nil)
units.apply(.cgs)
precondition(units.length(12.5) == "1.250 cm" && units.area(100) == "1.000 cm²" && units.volume(1000) == "1.000 cm³")
units.apply(.mks)
precondition(units.length(1500) == "1.5000 m" && units.mass(2500) == "2.500 kg")
units.length = .millimeters; units.settle()
precondition(units.system == .custom)
units.mass = .grams; units.settle()
precondition(units.system == .mmgs)
var rounding = DocumentUnits(); rounding.lengthDecimals = 0
rounding.rounding = .halfAwayFromZero; precondition(rounding.length(2.5, symbol:false) == "3" && rounding.length(-2.5, symbol:false) == "-3")
rounding.rounding = .halfTowardZero; precondition(rounding.length(2.5, symbol:false) == "2" && rounding.length(2.6, symbol:false) == "3")
rounding.rounding = .halfEven; precondition(rounding.length(2.5, symbol:false) == "2" && rounding.length(3.5, symbol:false) == "4")
rounding.rounding = .truncate; precondition(rounding.length(2.99, symbol:false) == "2")
var degrees = DocumentUnits(); degrees.angle = .radians
precondition(degrees.angle(180) == "3.14 rad" && abs(degrees.angleFromDisplay(Double.pi)-180) < 1e-9)
let unitsDir = FileManager.default.temporaryDirectory.appendingPathComponent("MeshWorksUnits-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at:unitsDir,withIntermediateDirectories:true)
let unitStore = ProjectStore(directory:unitsDir)
var ips = DocumentUnits(); ips.apply(.ips)
let unitPart = try! unitStore.create(.part,named:"Bracket",units:ips)
precondition(DocumentUnits.load(for:unitPart) == ips && (try! unitStore.entries()).count == 1, "units sidecar not listed")
let renamedPart = try! unitStore.rename(unitStore.entries()[0],to:"Bracket B")
precondition(DocumentUnits.load(for:renamedPart) == ips)
let copiedPart = try! unitStore.duplicate(unitStore.entries()[0])
precondition(DocumentUnits.load(for:copiedPart) == ips && (try! unitStore.entries()).count == 2)
for entry in try! unitStore.entries() { try! unitStore.remove(entry) }
precondition((try! FileManager.default.contentsOfDirectory(atPath:unitsDir.path)).isEmpty, "units files removed")
// Extrude end conditions: up to vertex / surface, offset from surface, direction 2.
var upBase = Feature(width:20,height:20,depth:10); upBase.uid = UUID()
var toVertex = Feature(shape:.circle,plane:.top,width:6,offset:10,depth:5)
toVertex.endCondition = .upToVertex; toVertex.upTo = .init(point:V(3,3,25))
precondition(toVertex.valid)
precondition(abs([upBase,toVertex].rebuild().bounds.high.z-25) < 1e-3, "up to vertex")
var toSurface = Feature(shape:.circle,plane:.top,center:P(30,0),width:6,offset:30,depth:5)
toSurface.endCondition = .upToSurface; toSurface.upTo = .init(face:FaceLink(parent:upBase.uid!,instance:0,surface:.end))
let surfaceSteps = [upBase,toSurface].supported()!.steps
precondition(abs(surfaceSteps[1].depth+20) < 1e-3, "up to surface \(surfaceSteps[1].depth)")
var tallerBase = [upBase,toSurface]; tallerBase[0].depth = 16
precondition(abs((tallerBase.supported()?.steps[1].depth ?? 0)+14) < 1e-3, "surface follows")
var offsetSurface = toSurface; offsetSurface.endCondition = .offsetFromSurface; offsetSurface.upTo?.distance = 2
precondition(abs(([upBase,offsetSurface].supported()?.steps[1].depth ?? 0)+18) < 1e-3, "offset from surface")
var missingTarget = toSurface; missingTarget.upTo = nil
precondition(!missingTarget.valid)
var twoWay = Feature(width:10,height:10,depth:10); twoWay.depth2 = 4
precondition(twoWay.valid)
let twoWayBounds = [twoWay].rebuild().bounds
precondition(abs(twoWayBounds.low.z+4) < 1e-3 && abs(twoWayBounds.high.z-10) < 1e-3, "direction 2")
var twoWayDown = twoWay; twoWayDown.depth = -10
precondition(abs([twoWayDown].rebuild().bounds.high.z-4) < 1e-3, "direction 2 reversed")
var badTwoWay = twoWay; badTwoWay.endCondition = .symmetric
precondition(!badTwoWay.valid)
// Linked planes: an offset plane on a plane follows its parent.
var parentPlane = Feature(plane:.top); parentPlane.planeOnly = true; parentPlane.uid = UUID(); parentPlane.offset = 10
var childPlane = Feature(plane:.top); childPlane.planeOnly = true; childPlane.uid = UUID(); childPlane.planeRef = parentPlane.uid; childPlane.planeDistance = 5
precondition(childPlane.valid)
var chainedBoss = Feature(width:10,height:10,depth:4); chainedBoss.planeRef = childPlane.uid
var chained = [parentPlane,childPlane,chainedBoss]
precondition(abs((chained.supported()?.steps[1].offset ?? 0)-15) < 1e-5)
precondition(abs(chained.rebuild().bounds.low.z-15) < 1e-3, "chained z")
chained[0].offset = 30
precondition(abs(chained.rebuild().bounds.low.z-35) < 1e-3, "chained follow")
let rechained = chained.supported()!.steps
precondition(abs((rechained.supported()?.steps[1].offset ?? 0)-35) < 1e-5, "resolution is idempotent")
// Linked angle plane: 90° about the parent's X hinge stands upright through
// the parent; moving the parent moves it (the angle and hinge stay).
var anglePlane = parentPlane.angledPlane(degrees:90,hinge:0,aboutY:false)!
anglePlane.planeRef = parentPlane.uid; anglePlane.planeDistance = 0; anglePlane.planeAngle = [90,0,0]
precondition(anglePlane.valid)
var apSteps = [parentPlane,anglePlane]
let ap1 = apSteps.supported()!.steps[1]
precondition(abs(ap1.axis.z) < 1e-4 && abs(ap1.map(.zero).z-10) < 1e-3, "angle plane \(ap1.axis) \(ap1.map(.zero))")
apSteps[0].offset = 30
let ap2 = apSteps.supported()!.steps[1]
precondition(abs(ap2.axis.z) < 1e-4 && abs(ap2.map(.zero).z-30) < 1e-3 && length(ap2.axis-ap1.axis) < 1e-4, "angle follow \(ap2.map(.zero))")
var badAngle = anglePlane; badAngle.planeRef = nil; badAngle.planeDistance = nil
precondition(!badAngle.valid)
var loopPlane = childPlane; loopPlane.support = FaceLink(parent:UUID(),instance:0,surface:.end)
precondition(!loopPlane.valid)
var orphan = chained; orphan.remove(at:0)
precondition(orphan.supported() == nil, "missing parent rejected")
// Measure: snap points, results and moving sketches to a distance.
func near(_ snaps:[SnapPoint],_ p:V,_ kind:SnapPoint.Kind) -> SnapPoint? { snaps.first { length($0.point-p) < 0.01 && $0.kind == kind } }
let plateSnaps = platePart.measureSnaps { "S\($0)" }
for corner in [V(-30,-20,0),V(30,20,8)] { precondition(near(plateSnaps,corner,.corner)?.owner == 0, "corner \(corner)") }
precondition(near(plateSnaps,V(0,-20,0),.midpoint)?.owner == 0 && near(plateSnaps,V(30,0,8),.midpoint) != nil)
precondition(near(plateSnaps,V(-15,0,0),.center)?.owner == 0 && near(plateSnaps,V(15,0,8),.center) != nil)
precondition(near(plateSnaps,V(-10,0,0),.corner) != nil && near(plateSnaps,V(0,0,0),.origin) != nil)
let looseSnaps = [plateSketch].measureSnaps { _ in "" }
precondition(near(looseSnaps,V(30,-20,0),.corner) != nil && near(looseSnaps,V(30,-20,8),.corner) == nil)
let pa = MeasurePick(kind:.point(.corner),point:V(0,0,0),label:"a"), pb = MeasurePick(kind:.point(.center),point:V(3,4,12),label:"b")
let pm = Measurement(pa,pb)
precondition(abs(pm.distance-13) < 1e-5 && pm.showDelta && pm.to-pm.from == V(3,4,12))
let fa = MeasurePick(kind:.face,point:V(0,0,8),normal:V(0,0,1),label:"f")
precondition(abs(Measurement(fa,pb).distance-4) < 1e-5)
let moved = platePart.moving(0,by:V(5,-2,0))!
var shiftedPlate = platePart
shiftedPlate[0] = moved
let shiftedFaces = shiftedPlate.rebuild()
precondition(abs(shiftedFaces.bounds.low.x+25) < 0.001 && abs(shiftedFaces.bounds.low.y+22) < 0.001)
precondition(near(shiftedPlate.measureSnaps { _ in "" },V(-10,-2,0),.center) != nil, "contour moved")
precondition(planePart.moving(1,by:V(0,0,3)) == nil && planePart.moving(1,by:V(4,0,0)) != nil)
precondition(platePart.moving(1,by:V(1,0,0)) == nil)
var boundSketch = plateSketch
boundSketch.bindings = ["x":"0"]
precondition([boundSketch].moving(0,by:V(1,0,0)) == nil && [boundSketch].moving(0,by:V(0,1,0)) != nil)
let boxCorners = [Feature(width:10,height:10,depth:10)].rebuild().boundaries(merge:true).map { RulerSegment(a:$0.0,b:$0.1) }.cornerSnaps()
precondition(boxCorners.filter { $0.kind == .corner }.count == 8 && boxCorners.filter { $0.kind == .midpoint }.count == 12, "box \(boxCorners.count)")
let cylinderCorners = [Feature(shape:.circle,width:10,depth:10)].rebuild().boundaries(merge:true).map { RulerSegment(a:$0.0,b:$0.1) }.cornerSnaps()
precondition(cylinderCorners.isEmpty, "cylinder facets \(cylinderCorners.count)")
let exampleFaces = example.rebuild()
let indexed = IndexedMesh(exampleFaces)
precondition(indexed.isClosed && indexed.vertices.count < exampleFaces.reduce(0) { $0 + $1.points.count })
var indexedVolume: Double = 0
for t in indexed.triangles {
    let a = SIMD3<Double>(indexed.vertices[Int(t.x)]), b = SIMD3<Double>(indexed.vertices[Int(t.y)]), c = SIMD3<Double>(indexed.vertices[Int(t.z)])
    indexedVolume += dot(a,cross(b,c))/6
}
precondition(abs(Float(indexedVolume)-exampleFaces.volume) < 0.5)
let objText = String(decoding:exampleFaces.obj(name:"Plate"),as:UTF8.self)
precondition(objText.components(separatedBy:"\nv ").count-1 == indexed.vertices.count && objText.components(separatedBy:"\nf ").count-1 == indexed.triangles.count)
precondition(StoredZip.crc32(Data("123456789".utf8)) == 0xCBF43926)
let package = exampleFaces.threeMF(name:"Plate <A>")
precondition(package.prefix(4) == Data([0x50,0x4b,0x03,0x04]) && String(decoding:package,as:UTF8.self).contains("Plate &lt;A&gt;"))
try package.write(to:URL(fileURLWithPath:"/tmp/MeshWorksCheck.3mf"))
// Custom properties: set/replace/remove case-insensitively, title line,
// sidecar round trip (an empty set removes the file).
var cpProps = CustomProperties()
cpProps.set("Description","Mounting plate"); cpProps.set("partno","MP-100"); cpProps.set("PartNo","MP-101")
precondition(cpProps.entries.count == 2 && cpProps["PARTNO"] == "MP-101" && cpProps.titleLine == "MP-101 – Mounting plate" && cpProps.valid)
cpProps.set("Description","  "); precondition(cpProps.entries.count == 1 && cpProps.titleLine == "MP-101")
let cpURL = FileManager.default.temporaryDirectory.appendingPathComponent("cp-\(UUID().uuidString).meshworks")
try! cpProps.save(for:cpURL)
precondition(CustomProperties.load(for:cpURL) == cpProps)
try! CustomProperties().save(for:cpURL)
precondition(!FileManager.default.fileExists(atPath:CustomProperties.url(for:cpURL).path))
// Library feature (after linkedPart is defined): the sketch + boss saved,
// then inserted twice into another part. Each copy has its own ids, the
// link between its steps survives, and editing one copy's sketch leaves
// the other alone.
let libSaved = LibraryFeature.extract(linkedPart,indices:[0,1])!
let libCopyA = LibraryFeature.instance(libSaved)!, libCopyB = LibraryFeature.instance(libSaved)!
precondition(libCopyA[0].uid != libSaved[0].uid && libCopyA[0].uid != libCopyB[0].uid && libCopyA[1].profile == libCopyA[0].uid && libCopyB[1].profile == libCopyB[0].uid)
var libHost = [Feature(width:100,height:100,offset:-10,depth:10)]+libCopyA+libCopyB
let libBase = libHost.rebuild().volume
precondition(abs(libBase-(100000+4000)) < 1, "two copies overlap: \(libBase)")
libHost[1].width = 60
let libEdited = libHost.rebuild().volume
precondition(abs(libEdited-(100000+6000)) < 1, "first copy widened: \(libEdited)")
// A boss without its sketch can't be saved on its own.
precondition(LibraryFeature.extract(linkedPart,indices:[1]) == nil)
// A jogged sheet feature rebuilds: volume ≈ thickness × flat length × width.
var jgFeature = Feature(depth:10); jgFeature.sheet = jgJog; jgFeature.sketch = Sketch(jgJog.outline!)
precondition(jgFeature.valid)
let jgVolume = [jgFeature].rebuild().volume
precondition(abs(jgVolume-2*jgJog.flatLength*10) < 0.02*jgVolume, "jog volume \(jgVolume) vs \(2*jgJog.flatLength*10)")
print("All checks passed")
