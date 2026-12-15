# MeshWorks

Native UIKit and Metal part editor for iPhone and iPad. Open MeshWorks.xcodeproj in Xcode and choose a physical iOS device. The checked-in project can be regenerated with XcodeGen from project.yml. The app targets iOS 17 and later.

## Projects

MeshWorks now opens to Projects. Choose New Part, name it, then enter an empty modeling workspace and start a sketch on Top, Front, Right or a model face. New Assembly creates an empty assembly. Recent part and assembly files appear in the list, and Import from Files copies a document into the app. Tap the part name or choose Projects in its menu to return to this screen. Swipe a project to delete it.

On the first launch of this project view, the app removes older `.meshworks` and `.mwassembly` files from its Documents folder as authorized for this transition. Other files stay in place. The cleanup runs only once.

## Bodies, holes and inspection

Use Tools → New body to start an independent solid. Open Bodies in the part menu to isolate one, add or cut material, export an individual STL or show all bodies. Tools → Combine bodies offers union, subtraction and intersection. Check the target and tool before subtracting. Keep the tool if you need it for another operation. Separate bodies contribute independently to volume and section area, so overlapping material counts twice until you unite them.

Choose Hole on face after tapping a supported flat face, or Hole on plane from Tools. Move the center grip and tap a dimension for an exact value. Switch from a plain hole to a counterbore for a flat seat or a countersink for a conical seat. Set the head diameter and either the seat depth or the included angle. Through holes extend the pilot in the drilling direction.

The on-model hole type menu also offers metric coarse tapped-hole presets from M3 to M10. A preset sets the pilot diameter and saves the thread callout in the editable feature, CSV hole schedule and drawing PDF. Drag or tap the on-model Tap depth label to set a separate thread depth, or choose Tap full bore. Editing the pilot diameter clears the callout. These are cosmetic threads: the solid contains the pilot bore without helical thread geometry. Tap drill choices follow the [Allied Machine metric chart](https://www.alliedmachine.com/getmedia/344b089b-9a91-47c6-9807-5a711c6b3fad/tdc-iso-metric.pdf); confirm a production drill against the chosen tap and material.

Choose Draft in the extrusion options to taper a blind or mid-plane extrusion. A positive angle narrows the end and a negative angle widens it. Reduce the angle or depth if the profile collapses.

View → Section view cuts the display without adding a history step. Select Top, Front or Right and move the slider or tap its value for an exact offset. Flip the visible side or look straight at the section. The shaded cross section shows the material included in the area readout. Share exports the visible section contours as DXF line segments. Close to restore the original view.

## Measure and mass properties

Choose Tools → Measure, or select a face and use More → Measure. Vertex gives the distance and signed XYZ change between two snapped endpoints. Edge shows a straight edge length, then the minimum distance between two finite segments and their smaller angle. Face compares the planes at the two taps and gives perpendicular spacing for parallel planes. Results use the displayed mesh, so a tap on a curved surface measures a local facet. Rotate to reveal a hidden target. Tap a third time to start a new pair. Switch between millimetres and inches with the unit button. Tap the readout to copy it.

To set a gap, choose Face in Measure and tap two parallel planar faces from different features. Tap Set, enter the target distance in the displayed units, and the second feature moves along the first face normal. The previous gap direction is preserved. This creates one undoable feature edit and updates linked downstream sketches. It supports regular extrusions and cuts; revolved, lofted, swept and Boolean-only steps remain read-only in this control. An input that breaks the part's face links is rejected.

Open Tools → Mass properties and tap a body or use the body menu. Choose a nominal material or type the actual density in g/cm³. With All bodies selected, changing the material applies to every visible body. The checkmark saves the assignments with the part and supports Undo. Close with × to discard changes. The marker shows the center of mass when all selected bodies have densities, otherwise it shows the center of volume. Stock gives model-axis bounding dimensions. Inertia reports moments about axes through the center of mass, parallel to the model axes. Share exports the current selection to CSV, including per-body rows and a total for multiple bodies.

These estimates assume uniform density within each body. Overlapping solids contribute independently, including internal surfaces. A Boolean result uses its target body's material. Assignments are saved on the originating solid feature. Removing that feature also removes its material.

## Editing a part

If a document contains only cuts, the workspace explains why the viewport is empty and offers Add base. That action inserts an editable 60 × 40 × 10 mm boss before the cuts, so the cuts can remove material. Undo restores the original feature list.

Tap the clock icon to show History. It docks on the right in wide windows and opens below the model in portrait on narrow screens. Tap a step or a face to highlight it and expand its dimensions. Selected filters the list. The step menu offers editing, renaming, zoom, duplication, reordering, suppression and deletion. Editing an early step rebuilds the following features. Dimensions use millimetres. Start offset is measured from the selected origin plane. A negative depth reverses the extrusion.

## On-model editing

Tap a face and choose Edit, or start a Boss, Cut or Revolve. Drag the dimension labels along their guide directions. Tap a label to type an exact value in the top bar, then confirm the number. Use the blue checkmark to commit the feature as one undo step. The X cancels the current entry or preview. The whole part rebuilds in the background while you edit.

Open Size to switch to Move for X, Y, offset and angle, or choose a pattern for copies and spacing or arc. The ellipsis menu offers profile shape, extrusion or revolution, direction, end conditions and Fit. The Boss/Cut button toggles material and reverses extrusion direction. Loft and Sweep replace the Boss/Cut button with a section or point picker and put the material operation under the ellipsis.

Choose Angled sketch plane from the plane menu to set a custom origin and rotation. Sketching on supported extrusion faces links the sketch to the parent so later edits can move the sketch with its face. Detach a linked step in History before removing its parent. Other picked facets can use a fixed plane.

## Quick Pencil workflow

In the modeling view, drag Pencil directly on a flat face. Starting on empty space uses the current reference plane. Drag opposite corners of a rectangle or drag from a circle center. A closed Pencil stroke can also be recognized as a circle, axis-aligned rectangle or simplified line sketch. Check the preview before applying, particularly for irregular shapes. These recognition shortcuts apply in the modeling view.

Double-tap a supported Pencil to switch between circle and rectangle. In a draft, double-tap switches between adding and cutting. On a Pencil that supports squeeze, squeeze to enter Sketch, toggle Boss/Cut in Sketch or apply a pending preview. Actual gesture availability depends on the hardware.

With a finger, select a flat face and tap Sketch, or choose Shapes from the main tool palette. Drag the blue depth label, then choose the checkmark. Drag the background with a finger to orbit, use two fingers to pan, and pinch to zoom. Drag the view cube to orbit or tap its face to align the view. View toggles the grid and 1 mm snap.

Edits automatically save to the active .meshworks file in the app's Documents folder. Opening a file outside that folder creates a local copy. Save As starts a new copy. Export produces binary STL with coordinates in mm. STL does not contain a unit declaration.

## DXF profiles

Export → Hole schedule · CSV lists active circular cuts and hole features. It includes every enabled pattern copy, mirrored instance, center in world millimetres, drilling direction, bore and head sizes, seat or cone details, thread callout, and blind depth. Through holes have a blank depth. The list reflects feature parameters and can include a cut that does not intersect a solid, so check the model before manufacturing.

Choose Shapes → Import DXF profile or use the part menu. Try [Three-hole plate](Examples/Three-hole-plate.dxf). Start a sketch on a flat face first to use that plane. Choose the file units and use File origin to switch to a centered import. Centering uses the source line endpoints and circle bounds. Changing units, centering or layers resets the selection to the largest available loop.

Tap a contour to toggle it, or choose Select all. A single profile opens in the feature editor. For multiple profiles, tap Preview to see a new independent body. Blue regions add material and orange regions remove it. Nested loops alternate between holes and islands. Change the signed extrusion depth or reverse it before adding the body. Its features can be edited individually in History. Undo removes the import in one step.

Read support covers planar text DXF model-space LINE, ARC, CIRCLE, LWPOLYLINE and classic 2D POLYLINE entities. Edges join within 0.001 mm on the same layer. Closed contours may include signed arc bulges. Check the skipped count before accepting. Unsupported entities, open or branched chains and invalid profiles are skipped. Explode blocks into planar geometry first. Intersecting contours must be imported separately. Limits include 4 MiB per file, 512 sampled vertices per polyline contour and 36 contours with 2400 total sampled vertices per new body.

Select a feature and choose More → Export sketch DXF to share its driving profile in millimetres. This exports one base profile with circle and arc geometry. Patterns, cuts applied later, dimensions and constraints stay in the editable part. Use drawing or section export for projected linework.

## Verification

Run the geometry checks on macOS without an iOS runtime.

    swiftc Sources/Projects.swift Sources/HoleSchedule.swift Sources/DXF.swift Sources/Section.swift Sources/Bodies.swift Sources/Support.swift Sources/Rails.swift Sources/Drawing.swift Sources/Projection.swift Sources/Assembly.swift Sources/Edges.swift Sources/Sketch.swift Sources/Model.swift Tests/main.swift -o /tmp/MeshWorksCheck
    /tmp/MeshWorksCheck

The current model uses floating-point polygon Boolean operations. Circular profiles are approximated with 48 segments. Volumes reflect this approximation. Complex or nearly coincident cuts can produce artifacts. Check mesh integrity before fabrication. Rebuilding many instances can take time. Geometry runs on a serial worker. Input pauses briefly during the final rebuild. Editable files contain the ordered feature parameters, not native SolidWorks data.

## Feature patterns

Select a feature and choose More → Pattern, or use its History menu. In a live feature preview, open Size and choose Linear, Grid or Circular pattern. Copies includes the original and specifies the column count for grids. Tap a value to type or drag its label. Direction rotates the grid in the sketch plane. Row pitch and Pitch control the perpendicular row and column steps. Signed values reverse the corresponding direction.

Use the pattern type menu to fit the view, stagger alternate rows by half a pitch or switch to Fixed total span. Span and Row span measure from the first to last center along the corresponding direction. Changing the count redistributes copies between the endpoints. Limits are 12 positions per direction and 36 grid cells before mirroring. Choose Linear to reduce a grid to one row.

Tap a copy's outline or center to skip it. Tap the orange cross to bring it back. The original remains active. A sketch linked to a patterned face keeps its row and column when counts change. Detach the sketch or remove the dependency before skipping its supporting cell. Mirroring repeats the enabled cells. The pattern menu can restore all skipped copies or remove the pattern.

## Revolves and circular patterns

Choose Tools → Revolve or change Extrude to Revolve in a feature editor. The preview includes the other features in the part. Use a positive or negative sweep up to 360°. The profile must stay on one side of the sketch Y axis and may touch it. For a flange centered on world Z, choose Front and set the rectangle center X to half the width. Set Center Y to half the height for a base at Z = 0.

For a bolt circle, choose a circular Cut on Top. Position the first hole with Move. Choose Circular pattern, set Copies and use a 360° arc. Drag the orange center grip or enter Center X and Center Y in sketch coordinates. Keep orientation moves each copy around the center without rotating its profile. Partial arcs include both endpoints. A full circle omits a duplicate at the starting point. Change the sign of the arc to reverse the direction.

## Shell

Select a solid extrusion and choose More → Shell, or choose Shell from the ellipsis while editing a boss. Drag Wall or tap it for exact millimetres. The opening menu offers Start, End, Both and Closed. Start and End follow the signed extrusion direction. Both makes a tube and Closed creates an enclosed cavity. Remove shell restores the original solid. Select the blue checkmark to apply.

Shell offsets the profile inward and leaves the outer dimensions unchanged. Sketches on a flat inner floor track changes in thickness. Detach those steps in History before removing their supporting floor. It operates on the selected extrusion before combining with other features. It supports corner treatments where the inset still fits, but requires clear start and end rims. Wall sizes that collapse an edge or require splitting the profile are rejected. This tool does not hollow a complete multi-feature body.

## Mirror

Select a feature and use More → Mirror, or choose Mirror from the Size menu while editing. Choose Top, Front or Right, or tap a face to use its plane. Drag the Plane label along the plane normal or tap for an exact signed distance from the origin. The orange line joins the original profile center to its reflection. The blue rectangle marks the plane. Choose Remove mirror from the plane menu to revert to the source.

Mirror is stored on the feature. All its linear or circular pattern instances reflect with it, including cuts and edge treatments. You can attach a new sketch to a supported mirrored extrusion face. The picked mirror plane is fixed in world space. Moving the face used to pick it later does not move the mirror plane. Picking a curved surface uses the plane of the selected polygon.

## Line and arc sketches

Choose Shapes → Line & arc sketch. Tap with Pencil or a finger to place points. For a three-point arc, choose Arc, tap the endpoint and then tap or drag through a point on the curve. With an empty sketch, place the start first. Tap the orange start point or Close to complete the loop. A single arc and its chord can also form a closed profile.

Drag with Pencil to draw the first segment. Start each new stroke at the last endpoint. Release near the first point to close a loop. Nearly horizontal and vertical strokes snap to the axis and retain that constraint. Use the ellipsis menu to disable inference or Pencil chaining. Drag with a finger to reposition the last endpoint while chaining is enabled.

On a closed loop, select a straight edge and tap the link icon. Choose Equal length, Parallel or Perpendicular and tap the reference edge. Equal length replaces a locked length on the selected edge. Parallel and Perpendicular replace its previous direction. Use the same menu to release a link, fix the starting point in sketch coordinates or enter an angle counterclockwise from local X. A square marks a fixed point. Conflicting edits are rejected. New constraints and point moves can be undone.

Use the ellipsis menu to offset or reflect a closed outline in place. Positive offsets expand the profile and negative offsets shrink it. An offset must preserve the loop topology, arc branches and existing constraints. Reflection uses the sketch X or Y axis. Release fixed points that would have to move. These commands edit the sketch directly and Undo restores its prior shape.

Scale outline in the same menu uniformly resizes a closed sketch around the outline center. Type a factor and inspect the live preview before applying it. Driven lengths and arc radii scale with the geometry; horizontal, vertical, angle, equality and tangency relations remain. A fixed point that would move blocks the scale. Undo restores the previous outline.

Select an edge and drag its orange diamond to bend it. Arc converts a selected straight edge to an arc. Line straightens an arc. Tap R to enter the radius or L to set a line length. The Chord button sets the straight distance between arc endpoints. Horizontal and Vertical constrain that same chord. Unlock in the dimension bar releases a length. Undo and Redo operate on the current sketch. The ellipsis menu contains Fit, snapping and point deletion.

For a tangent sketch fillet, tap a vertex where two lines meet, then open the ellipsis and choose Fillet start corner. Enter the radius. Both adjacent lines must be long enough and free of locked lengths. The arc stays tangent as you change its radius. Release tangency in the ellipsis menu to edit it as a regular arc. Chamfer start corner trims both lines by the same setback. The resulting chamfer is editable as a straight edge.

Confirm with the checkmark to preview the feature. In Size mode, select a segment on the highlighted sketch outline of an extrusion, revolve or loft section. Drag or tap R, L or ∠ to edit the profile on the part. Angles appear on straight edges with free direction or a numeric angle. For linked lengths, select the reference edge. Use the ellipsis menu to release a dimension or direction, or fix an endpoint. To add or remove vertices and change constraints, choose Edit sketch and dimensions. The feature angle and X/Y shifts apply after solving the sketch.

The editable file retains arc radii, direction and major/minor sweep. The mesh uses short straight segments, as with circular profiles. Crossings and dimensions that would force an arc diameter below its chord are rejected. The Sweep path editor still uses straight segments and bend radii.

## Direct depth changes

Tap the flat start or end face of an extrusion. Drag the blue dimension in the arrow direction to increase depth or tap it to type an exact value. The wire outline previews the feature before combining it with the rest of the part. All pattern instances share the edit. For a blind extrusion the opposite end stays fixed. Mid plane changes both sides equally. Through all cuts automatically span the existing part in both directions and have no depth handle.

## Fillets and chamfers

Select a face or a feature in the tree and choose Edges. Tap the original outline in the preview to select corners or a rim. Orange lines show the active selection. Drag to orbit, pinch to zoom, and use Fit to recenter. Choose Fillet for a radius or Chamfer for equal setback distances. Use Sharp to remove a treatment from the active selection, or Clear all to reset the feature. Done commits the edits together as one undo step.

These operations shape the extrusion before Boolean combination. Changes repeat across all its pattern instances. Corners are available for rectangles, hexagons and custom line sketches. Start and end rims follow the signed extrusion direction. Through-all cuts only offer corners. Edges created by intersections with other features and revolved solids are not independently editable. Fillets use polygonal arcs.

For common finishes, select a feature and choose More → Quick edge finish, or open Edit → Feature options → On-model fillet & chamfer. Choose all corners or a rim, then drag its dimension label on the model or tap it for an exact size. The Edges editor remains available for selecting individual corners and mixing finishes.

## Assemblies

Use the ellipsis menu → Assemblies → New assembly. The current part is the fixed base when it contains geometry. Insert local parts or browse Files. Assemblies automatically save in Documents as .mwassembly files containing copies of the inserted feature trees. Editing a source part later does not update these copies. Use the Assemblies menu to reopen a file or import a copy.

Tap a component or select it from Parts. Move takes relative translations in millimetres and rotations in degrees about the part origin. For a mated component the input coordinates are relative to its parent. More includes Fix, Float, Hide, Duplicate and Remove. The first part is fixed by default. Undo and redo apply to assembly edits in this session.

More → Linear component pattern copies the selected component along an X, Y, Z pitch in assembly coordinates. The count includes the original and is limited to 12 to keep the assembly responsive. Copies of a mated component start from its current world position as free components, so each can be moved or mated independently. The copies appear in the bill of materials and can be undone together.

More → Circular component pattern places copies around a Top, Front or Right assembly axis. Choose Rotate copies to turn each part with the arc, or Keep orientation to preserve its pose. Set a signed arc and center in assembly millimetres. Full circles omit a duplicate at the starting position; partial arcs include both endpoints. Copies are free components and the count includes the original, with a maximum of 12.

Choose Mate and tap the moving face first, then the target face. Coincident and Distance oppose the normals of the selected planes. Parallel preserves the nearest normal direction. Select two straight cylindrical walls on circular extrusions or cuts for Concentric. Other curved faces act as flat facets. Multiple mates to one parent are supported. A child follows the parent when it moves. Cycles, conflicting constraints and multiple parents are rejected. Remove individual mates from More.

Inspect offers an exploded view and pairwise interference checks for visible parts. Red components indicate approximate overlapping volumes above 0.001 mm³. Use Pairs to isolate a report. Results depend on the polygon mesh. Collapse or Done returns to the assembly. Export shares the editable assembly, a CSV parts list grouped by identical feature data (including hidden parts), or an STL of visible components as separate shells.

## Technical drawings

Choose Export → Drawing in a part or assembly. The preview shows third-angle top, front, right and isometric projections. Pinch to zoom. The sliders menu changes paper size, precision, hidden lines, center marks, overall dimensions and the title block. Use actual size when printing a scaled sheet.

Parts with active circular cuts add a hole schedule after the drawing sheet. It lists each active pattern and mirror instance with world position, axis, bore, head, seat, thread callout and depth in millimetres. The table continues onto more pages when needed. Toggle Hole schedule in the sliders menu to include or omit it from the PDF. Drawing dimensions and diameter leaders are placed on the first page.

Distance snaps two taps to projected endpoints or recognized circle centers in the same orthographic view. Tap a third time to place the dimension line. Diameter works for recognized circular part profiles. Tap a visible rim and then tap outside it to place a leader. Use Undo to remove the last change. Sheet settings and annotations stay locally on this device for the same model name and geometry. Geometry changes start a new sheet. Review label positions after changing paper size.

Share a vector PDF or a selected view as line-based DXF. The DXF contains unscaled drawing coordinates in millimetres on VISIBLE and HIDDEN layers. It omits the title block and annotations. Curves are segmented, and closely spaced or overlapping model surfaces may produce small projection artifacts. Assembly sheets include visible components and support distance dimensions. Automatic diameter recognition currently uses the part feature tree.

The sample [A4 drawing](output/pdf/Plate-A4.pdf) uses the original mounting plate. To regenerate sample sheets, set MESHWORKS_DRAWING_DIR to an existing directory when running the geometry test executable.

## Lofts and sweeps

Choose Tools → Loft or Sweep in the main palette, or draw a profile and choose More tools from the ellipsis before applying its extrusion. A preview can add material or remove it with Cut. Tap an outline or path segment to select it. The top picker lets you select, insert, append or delete sections and points. Drag the orange center to reposition the selection. Drag the background to orbit and pinch to zoom. Confirm to save one history step.

**Loft** joins two or more profiles on parallel planes. Drag Offset or tap to set the exact section elevation. Keep the offsets in increasing or decreasing order. Add section extends the last spacing. Change each section's shape, dimensions, X/Y center and angle independently, or use the ellipsis → Draw a new section to sketch a closed outline. The selected outline is orange. Other sections are blue. Center dragging keeps the section on its plane. Mixed profiles use a triangulated transition. Check large twists and concave transitions for self-intersection.

**Sweep** carries one profile along a path. Choose Draw path in the point picker. This opens a side view with the first point at the profile origin. Tap to add points with Pencil or touch, then drag to adjust them. Horizontal travel is local X and vertical travel is the selected plane's normal. Done replaces the path. Edit individual X/Y/Z coordinates for out-of-plane bends. Drag the selected point in the most face-on local plane. The Bend dimension controls the common radius across the path. A zero radius produces mitered joints. Set a positive radius to round bends. Short segments, reversals and local profile foldovers are rejected. Keep distant portions of the sweep from crossing each other.
