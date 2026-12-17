# MeshWorks

Native UIKit and Metal part editor for iPhone and iPad. Open MeshWorks.xcodeproj in Xcode and choose a physical iOS device. The checked-in project can be regenerated with XcodeGen from project.yml. The app targets iOS 17 and later.

## Projects

MeshWorks now opens to Projects. Choose New Part, name it, then enter an empty modeling workspace and start a sketch on Top, Front, Right or a model face. New Assembly creates an empty assembly. Recent part and assembly files appear in the list, and Import from Files copies a document into the app. Tap the part name or choose Projects in its menu to return to this screen. Swipe a project to delete it.

On the first launch of this project view, the app removes older `.meshworks` and `.mwassembly` files from its Documents folder as authorized for this transition. Other files stay in place. The cleanup runs only once.

## Design a part from a prompt (on-device AI)

On the Projects screen, **AI** opens a prompt sheet: describe a part in plain words ("a 60 × 40 × 8 mm aluminium mounting plate with four M4 corner holes and a 20 mm centre bore"). Apple's on-device model (iOS 26 or later, with Apple Intelligence turned on) drafts it; nothing leaves the device. The sheet lists what it drafted (base, bosses, cuts and holes, with sizes and copies), any repairs it made, and the volume. Tap **Create** to save it as a new part. Base sizes written in the prompt ("60 × 40 × 5 mm", "80 mm across and 8 mm thick", inches or cm) always override what the model drafted, so a stated size can't come out shrunk; sizes followed by a feature word ("6 mm diameter holes") are left to that feature.

The result is built from ordinary linked sketches and features, named after what they are, so you edit it like anything you modelled by hand. Before building, MeshWorks checks the draft: sizes you stated in the prompt win over the model's guesses, a duplicated base or a cut that would erase the part is dropped, round parts drawn square are made round, and holes you mentioned but the model left out (corner holes, a bore, a bolt circle, a slot) are added with sensible defaults; each such repair is listed under ⚠︎.

Features can also go on the base's front, back, left or right face (a cross-drilled hole, a side boss): they're sketched on the Front or Right plane at that face and cut inward or stand outward, and are kept on their face. Limits: the model plans a base block plus up to eight bosses, cuts and holes, **Edit with AI** (a Design Tree row in an open part) adds prompt-drafted holes, pockets, slots and bosses to the part you have open, on its top or a side, positioned from the centre of its footprint; they land at the end of the tree as ordinary features, and one Undo removes them. And a **turned part** (shaft, pin, spacer, bushing) is drafted as diameter sections from the bottom up and built as one revolve standing on Z, with top-face features such as a centre bore cut into its top; and you can't yet ask it to change an existing part. It sometimes gets the overall size wrong, so check the listed volume and sizes before tapping Create. If the device doesn't support Apple Intelligence, it's turned off, or the model is still downloading, the sheet says so.

## Design tree and sketches

The design tree is pinned on the left on iPad (wide layouts) and opens from the clock button on iPhone. It lists the Top, Front and Right planes, then the history with CAD-style names (Boss-Extrude 1, Cut-Extrude 2, Revolve 1, Hole 1…). Sketches are independent history steps: they hold a profile and create no geometry.

- Tap a plane in the tree to start a line and arc sketch on it, or a quick profile. The finished sketch is saved as its own step.
- In the extrude stage after a quick profile, **Save as sketch** keeps the profile as a sketch step instead of a feature.
- From a sketch's menu, create an extruded boss or cut, or a revolved boss or cut. The feature stays linked: it takes its profile, plane and placement from the sketch on every rebuild, so **Edit sketch** updates every feature built from it.
- A sketch used by a feature is shown under that feature. Unused sketches appear as blue wireframes in the view.
- Hiding a sketch also turns off the features built from it. Deleting a used sketch leaves each linked feature with a copy of its last profile; **Detach from sketch** does the same for one feature.
- Rectangles, circles, slots and hexagons become editable lines and arcs the first time they are opened in the sketch editor. **Edit dimensions on model** keeps them parametric.
- While a feature is linked, its profile dimensions and position are edited in the sketch; the feature edits only its extent.

- A sketch can hold several closed contours. Use **Add contour** in the sketch's menu (existing loops appear as references). Loops inside an odd number of other loops become holes and loops inside those become islands, so one sketch makes a plate with holes in a single extrude. Cuts work the same way: an island inside a cut contour leaves material.
- Contours should not cross each other. Contours are not available on lofts, sweeps, shells, holes, drafts or edge-treated features.

- **Material and Origin rows**: like the SolidWorks FeatureManager, the tree starts with **Material** (the assigned material name, Mixed, or <not specified>; tap to open Mass properties and assign one), then the three origin planes and **Origin** (tap for Isometric, Normal to a plane, or Zoom to fit).
- **Reference planes**: choose **Offset plane…** on an origin plane, or select a model face and use **Selected face → Plane on face…** in the tree. Planes appear as orange squares and as tree steps. Sketches and quick profiles started from a plane stay linked to it, so **Edit offset…** moves them and everything built on them. A plane on a face follows that face when upstream features change. **Offset plane from this…** on a reference plane makes a linked child plane, like SolidWorks: the tree shows "From Plane N", its offset is the distance from that parent, and moving the parent moves the child and everything sketched on it. Deleting a parent keeps its children where they are.

- **Custom properties**: ⋯ → **Custom Properties…** keeps named values with the part, like SolidWorks' File → Properties → Custom. + offers the standard names (Description, PartNo, Revision, Material, Finish, Vendor, DrawnBy, CheckedBy, Project, Weight) or any other name; tap a row to edit, swipe to delete. They're stored beside the part file and move with rename, duplicate and delete. Drawings show PartNo and Description in the title block, and Revision in REV.
- **Equations**: tap **Equations** in the tree to define global variables such as `thickness = 8` or `wall = thickness/4`. Expressions support + − × ÷ ^, parentheses, sin/cos/tan (degrees), asin/acos/atan, sqrt, abs, min, max, round, floor, ceil and pi; each variable may use the ones above it. To bind a dimension, type `=expression` in its value field (for example `=thickness*2` for depth). Bindable: width/diameter, height, depth, offset, X, Y, angle, revolve sweep, shell wall, draft, pattern copies and pitch. Bound features show ƒ in the tree, and changing a variable updates them all. Typing a plain number removes the binding. A bound dimension's handle can't be dragged; trying shows which equation drives it. A change that would break a binding is refused.

Older parts with inline profiles open unchanged.

## Bodies, holes and inspection

Use Tools → New body to start an independent solid. Open Bodies in the part menu to isolate one, add or cut material, export an individual STL or show all bodies. Tools → Combine bodies offers union, subtraction and intersection. Check the target and tool before subtracting. Keep the tool if you need it for another operation. Separate bodies contribute independently to volume and section area, so overlapping material counts twice until you unite them.

Choose Hole on face after tapping a supported flat face, or Hole on plane from Tools. Move the center grip and tap a dimension for an exact value. Switch from a plain hole to a counterbore for a flat seat or a countersink for a conical seat. Set the head diameter and either the seat depth or the included angle. Through holes extend the pilot in the drilling direction.

The on-model hole type menu also offers metric coarse tapped-hole presets from M3 to M10. A preset sets the pilot diameter and saves the thread callout in the editable feature, CSV hole schedule and drawing PDF. Drag or tap the on-model Tap depth label to set a separate thread depth, or choose Tap full bore. Editing the pilot diameter clears the callout. These are cosmetic threads: the solid contains the pilot bore without helical thread geometry. Tap drill choices follow the [Allied Machine metric chart](https://www.alliedmachine.com/getmedia/344b089b-9a91-47c6-9807-5a711c6b3fad/tdc-iso-metric.pdf); confirm a production drill against the chosen tap and material.

Choose Draft in the extrusion options to taper a blind or mid-plane extrusion. A positive angle narrows the end and a negative angle widens it. Reduce the angle or depth if the profile collapses.

View → Section view cuts the display without adding a history step. Select Top, Front or Right and move the slider or tap its value for an exact offset. Flip the visible side or look straight at the section. The shaded cross section shows the material included in the area readout. Share exports the visible section contours as DXF line segments. Close to restore the original view.

## Documents and units

The start screen lists parts and assemblies as cards with their type, date and unit system. Filter by All, Parts or Assemblies, or search by name. Long-press a card to Open, Rename, Duplicate, edit Document Properties or Delete. **New** opens a New Document sheet like SolidWorks: choose Part or Assembly, name it, and pick its units (MMGS, CGS, MKS or IPS, or Document Properties… for full control). Drawings are made from a part with Export → Drawing. **Open** imports a file from Files. The gear sets the default units for new documents.

**Document Properties – Units** follows the SolidWorks Units page. It covers the unit system, length unit and decimals, dual dimension length and decimals, and angle unit and decimals. Mass/section properties cover length, mass unit and decimals, and per-unit volume. There are four decimal rounding methods. Open it from the workspace **⋯** menu, from Evaluate → Units, or from a document card. Geometry is always stored in millimetres. Units only change how values are shown and typed. Dimension labels, the Boss-Extrude panel, the model volume line, Measure and Mass properties use the document's units. Measure's unit button switches to the dual dimension unit. When typing a length, add a symbol such as "10 mm" or "2 in" to enter another unit. Drawings use them too: dimensions, hole and fillet callouts, the bolt circle, the hole schedule and the title block's UNITS box. The sketch editor does too: the length badge, status lines and the Length, Radius, Chord, Fillet, Setback and Offset fields show and take the document unit (type "40 mm" to override). Assemblies use their own units file: Move, Distance and Limit mates, slot travel, roller radius, pattern pitches and centres, the position readout and interference volumes. DXF exports (profiles, drawing views, sections) are written in the document unit with a matching $INSUNITS, and a DXF without units imports in the document unit. Equation-bound lengths use the unit the part had when you bound them ("=thick*0.1" in an inch part is 0.1 × thick inches); angles stay in degrees. The radians setting applies only where angles are shown through the units settings. Units are saved beside the part as "Name.meshworks.units", so a shared .meshworks file opens in the receiver's default units.

## Floating and docked panels

On iPad (and other screens wider than 740 pt), the **Design Tree** and the **Boss-Extrude / Cut-Extrude property panel** can be undocked, like SolidWorks' FeatureManager and PropertyManager. Drag the Design Tree by its title bar, or the property panel by the grab bar on its top edge. Drop a panel anywhere over the model to float it there; drop it within about 60 pt of the left or right edge to dock it on that side. A docked panel takes a column and the toolbar, view controls and model move aside; a floating one leaves the model the full width. Each panel remembers where you left it. On narrow iPhone screens the panels stay where they always were.

The **Fillet & Chamfer** (Edges) editor and the plane placement editor now open full screen, so dragging the model inside them orbits it instead of swiping the window closed.

## Convert Entities

Tap a flat face of the model, then **More → Convert Entities (face → sketch)**. Like SolidWorks' Convert Entities, the face's outer edge and every hole in it (bores, slots, the footprint of a boss standing on it) become a new sketch on that face, named **Converted Sketch** in the Design Tree. Extrude it, cut with it, or edit it like any other sketch. Curved edges come across as short straight segments.

## Sample designs

On first launch the project browser adds three sample parts (MMGS units) that show how a part is built. Open any of them and read the Design Tree from top to bottom:

- **Sample – Mounting Bracket**: a Base Sketch extruded into a filleted aluminum plate, a Boss Sketch extruded into a boss, a Through All bore, and a 2 × 2 pattern of mounting holes.
- **Sample – Flanged Bushing**: an L-shaped Profile Sketch on the Front plane with a centerline, revolved 360° about that centerline, then a six-hole bolt circle cut through the flange. Material: brass.
- **Sample – Desk Stand**: a filleted base, a reference plane 40 mm up (Top Plate Plane), a Pillar Sketch on that plane extruded **Up To Next** so it stops on the base, a Top Plate Sketch on the same plane, and a cable slot cut. Material: PLA.

Each sketch is its own tree item and can be edited on its own; the features built from it update. To add the samples again later, use the gear menu in the project browser → **Add sample designs**. Existing documents are never overwritten (a numbered copy is made instead).

## Up To Next

The Direction 1 end condition **Up to next** (in the extrude ⋯ menu and the property panel) stops the extrusion at the first face of an earlier solid that the extrude axis meets through the profile center. The depth follows when that solid changes. Reverse Direction picks the other side. If nothing lies ahead, the app says so and leaves the feature unchanged.

**Direction 2** has its own end condition: **Blind** (type a D2 depth) or **Up to next** (stop at the first earlier solid face behind the sketch). Choose it from the Direction 2 pulldown in the property panel, or **Direction 2 up to next** in the extrude ⋯ menu on iPhone. Both directions can be Up to next at once, which fills the gap between two existing solids.


## Up To Body

The **Up to body** end condition (Direction 1 menu in the ⋯ menu and the property panel) stops an extrusion at the first face of one body you choose, ignoring nearer bodies in the way. The menu lists the bodies that exist before the feature by their Design Tree names (Main body, Body 1, …). The depth follows when that body changes; if the body isn't ahead of the sketch center, the app says so.

## Drawing section view (A-A)

In the drawing editor, **Options → Broken-out section (front view)…** cuts a square window into the Front view: set its centre and size (% of the view) and how deep it cuts in from the front (mm). Material behind the window shows as visible lines and the cut floor is hatched. It's remembered per drawing; **Remove** brings back the plain view. The window is square (SolidWorks lets you draw any closed outline).

In the drawing editor, **Options → Break view (shorten a long part)…** takes out the part between two points along its length (% from the left) in the Top and Front views and closes the gap with zig-zag break lines. Overall, automatic and picked dimensions that span the break still show the full length. Dimensions you pick while a break is on are placed on the shortened view, so add them after setting the break; removing the break leaves them where they were placed.

In the drawing editor, **Options → Auxiliary view (square to an angled face)** lists the part's angled flat faces (largest first, with their tilt) and replaces the isometric view with the part seen square onto the one you pick, so that face shows at true size. It exports to PDF and DXF like the other views and is remembered per drawing; choose **Off** to bring back the isometric.

In the drawing editor, **Options → Section view A-A** replaces the isometric view with the part cut at its front mid-plane: the near half is removed, cut faces are hatched at 45°, and the top view shows the A-A cutting-plane line with arrows. The section exports to PDF and to its own DXF (with hatching). The choice is remembered per drawing.

## IGES solids

**Open** in the project browser also accepts **IGES solids** (.igs / .iges with a solid body, entity 186, as SolidWorks writes when "IGES solid/surface: Manifold Solid (type 186)" is chosen). Faces may be flat, cylindrical, conical, spherical, toroidal or NURBS; edges may be lines, arcs or NURBS curves. **Trimmed-surface IGES** (type 144, the default "trimmed surfaces" export in most CAD apps) is read too when the surfaces close up into a solid: each surface is bounded by its trim loops' model-space curves (lines, arcs, splines, composite curves), and faces whose normals point the wrong way are turned to agree. Trim curves given only in the surface's parameter space are read too, on planes, cylinders, cones, spheres, tori and spline (NURBS) surfaces. A STEP or IGES model whose faces don't close up (an open surface set) opens as an **imported surface body** instead of being refused: it shows two-sided like other surfaces, adds no solid, and its tree menu offers Knit (to close it when only flat openings remain), Hide and Delete.

## IGES profiles

**⋯ → File → Import DXF or IGES profile…** also opens `.igs`/`.iges` files. MeshWorks reads the IGES lines and circular arcs that lie in one XY plane and hands them to the same profile importer as DXF (choose contours, units, depth). IGES surfaces and solids aren't read yet; skipped entities are counted.

## Trimming the outline

Draw a centerline across the profile, choose **⋯ → Trim**, then tap the part of the outline on the far side of the centerline: that part is cut away and the outline closes along the centerline. Arcs and splines on the trimmed outline become straight segments, and their relations are cleared.

## IGES export

**⋯ → Export & Share → IGES edges (wireframe)** (and the Evaluate tab's Export menu) writes the model's edges as IGES lines in millimetres, in the standard fixed-column format most CAD/CAM software reads. It's a wireframe, not surfaces or solids; use STEP for a solid.

## Configuring a plain dimension

With a configuration active (⋯ → Configurations), choose **Configure dimension…** on a feature (More → Modify) or a sketch (its Design Tree menu), pick width, height/diameter or depth, and type the value. Only that configuration uses it; Default and other configurations keep their own value, so no equation variable is needed. A linked feature offers depth only (its size comes from the sketch, so configure the sketch).

## Boundary

Select a loft with at least three sections and choose **More → Modify → Boundary (smooth blend)**. The surface then flows smoothly through every section instead of running straight from one to the next (a 20 / 30 / 20 mm stack bulges into a barrel). Choose **Straight loft** to go back.

## Drawing auto-dimensions

In a drawing's options, **Auto dimensions (holes, slots, steps)** adds baseline dimensions in the top, front and right views from each view's lower-left corner to every distinct centre X and Y of the holes and straight slots seen end-on in that view, stacked outward, plus each slot's overall length and width (not in detail views), and in the front and right views the height of every step level (each visible horizontal edge at least 5% of the view wide) from the bottom, stacked on the right, and for each patterned round hole seen end-on a pitch dimension between its first two copies (a repeated pitch is shown once), and for extrudes seen end-on a leader note per distinct corner fillet or chamfer (e.g. "4X R3", "2 × 45°"); fillets/chamfers on an extrude's top or bottom edges get a note in the side views, at that cap's outer corner; profile corners that aren't square (hexagons, angled sketch corners) get an angle arc with its value, grouped ("6X 120°"); a drafted extrude seen from the side gets its draft angle between the axis and the tapered side ("5° draft"). A face draft seen from the side gets the same kind of note at the drafted face's base. A revolve (full or partial) seen side-on (its axis in the view) gets the angle of each sloped profile edge to the axis on its right-hand silhouette ("30°"), grouped like corners. Round cut holes seen end-on get a hole callout with their count, diameter and depth ("4X Ø6 THRU", "Ø10 ↧ 2"; THRU when the hole leaves the part), merged across features of the same size; Hole Wizard holes read like SolidWorks ("Ø6.6 THRU ⌴ Ø11 ↧ 6.4", "⌵ Ø12 × 90°", "M6x1 ↧ 10 (Ø5 ↧ 12)"). Circular patterns seen end-on get the angle between neighbouring copies about the pattern centre ("6X 60°") and the bolt-circle diameter ("Ø40 B.C."); their holes are located by the bolt circle's centre rather than one by one. The **Angle** tool dimensions the angle between any two visible edges you tap in one view (stored with the drawing; **Clear added dimensions** removes them).

## Multi-thickness shell

After shelling an extrusion, **More → Modify → Shell thickness per side…** sets each outline side's wall (named +X, −X, +Y, −Y by the way it faces) and the closed bottom separately. Outlines with up to 8 sides.

## 3D Sketch

From the Origin row: **3D Sketch (points)…** takes typed "x, y, z" points; or tap points on the model and add each with **Selected face → Reference from tap → Add point to 3D sketch**, then **3D Sketch from tapped points** (snaps to corners and edge midpoints). The 3D sketch appears in the Design Tree and as lines in the model; its menu offers **Structural member along it…** (any profile, butting against existing members), **Edit points…**, rename, hide and delete. A sketch's **Create feature → Swept boss/cut along 3D sketch** (or the 3D sketch's **Sweep a sketch along it**) sweeps the sketch's profile along it: the path is moved to start at the profile, which turns to face along the first line. The sweep stays linked: editing the 3D sketch's points re-routes it (a 3D sketch with a sweep can't be deleted until the sweep is). **Make a spline through the points** turns the lines into a smooth 3D spline (**Spline handles (tangent directions)…** sets the direction it takes through any of its points, ends included, with an optional fourth number for the handle's **strength** (0.1–10; larger carries the direction further, like SolidWorks' handle weighting); blank = free) (sweeps and new members follow it; switch back with **Make lines**). **Sketch fillet (corner arcs)…** rounds every corner with one radius; linked sweeps and new structural members follow the arcs. **Dimensions (lengths and angles)…** sets each line's length (directions stay; later points move along) and the angle at each corner (the rest of the sketch turns about that corner in the plane of its two lines); `=expression` drives any of them from the Equations. **Relations → Line n → Along X / Y / Z** keeps a line on a model axis, **Parallel to line m** keeps it parallel to another line of the sketch, and **Perpendicular to line m** turns it the least amount to be perpendicular to one (its length kept; later points follow), and stays applied through point and dimension edits. **3-point arcs → Arc through point n** curves the path through that point on a circular arc from the point before to the point after (SolidWorks' 3-point arc). **Relations → Line n → To the model** makes a line **Normal to tapped face**, **In plane of tapped face**, or **Parallel to tapped edge** (tap the model first). Like SolidWorks, these relations follow the model: the feature you tapped is remembered, and when it changes (taller, turned, moved) the sketch re-finds the most similar face or edge of that feature near where you tapped and updates the line. Relations made on a feature that comes after the 3D sketch in the tree, or made before this update, keep the direction they had. **Point relations → Point n → On tapped face** keeps a point on the tapped face through later edits: on its plane and inside its edges (a point moved off the face is pulled back to the nearest edge). **Free** removes it. It follows the face too: when the tapped feature changes, the point moves to the face's new plane and edges.

## Draft

Tap a flat side wall and choose **Draft this face…** from the Selected face row, enter an angle and pick the pull direction (X, Y or Z). The face tilts about its edge at the start of the pull (the neutral plane), positive inward. Neighbouring faces stretch to follow; this is exact for box-like walls, and only flat faces work.

## Face fillet

Tap a flat face and choose **Face fillet: first face** from the Selected face row, then tap a second flat face (a wall meeting it, even across a gap) and choose **Face fillet to this face…**. A concave corner (like a rib on a base) gets material added; a convex edge is rounded off. It runs along the line where the two faces' planes meet, over the length both faces cover. A flat face and a **full cylinder square to it** work too (a boss standing on a plate, a pin's top, a hole through a plate): the fillet runs all the way round, added at a concave base and rounded off at a convex rim. A partial cylinder (a slot's round end, a half-round boss) gets the fillet only over the arc it covers. A **cone** square to the face (a drafted boss, a countersink) works the same way. A cylinder **tilted** up to about 75° from square works too (a leaning pin, an angled hole): the fillet is built round the oval curve where they meet. Tilted cones (a leaning tapered pin, an angled countersink) work the same way. **Two cylinders** meeting (a branch on a pipe, a pin into a tube) work too: tap one side, then the other; the thinner one is the branch and the fillet follows the saddle curve where they meet. Same-size cylinders crossing each other aren't supported.

## Surfaces

Draw a curve as connected **centerlines**, then use that sketch's **Create feature → Surface: extrude path…** or **Surface: revolve path…** (about the sketch's vertical axis). The result is a zero-thickness surface body, shown in the model and listed in the Design Tree, but not counted as solid or exported. Tap it and use **Thicken face into new body…** to turn it into a solid. **Surface: loft to path** blends between this sketch's path and another sketch's path (both resampled evenly by length); it follows edits to either sketch. **Knit visible surfaces into solid** (on any surface's menu) joins the visible surfaces edge to edge, caps flat openings (such as a revolved profile's ends) and makes a new solid body, hiding the surfaces. **Trim by plane** cuts a surface at the Top, Front or Right plane (with an offset) and keeps one side; **Remove trim** restores it. **Trim by sketch outline** projects a closed sketch along its normal and keeps the surface inside or outside it (the trimmed edge follows the sketch exactly). **Trim by surface** cuts with an extruded surface (treated as extending forever along its extrusion) and keeps the left or right side of its path. A revolved or lofted surface can also be the tool (keep its front or back side); it cuts along its own facets, so a cylinder cuts a 48-sided outline.

## Thicken

Tap a face, then in the Design Tree's **Selected face** row choose **Thicken face into new body…** and enter a thickness (negative goes into the part). The face, together with any faces smoothly joined to it (for example the whole round side of a cylinder), becomes a new solid body of that thickness. Use Combine bodies to merge or subtract it. The new body is a fixed shape: it doesn't update if the original feature changes.

## Indent

In **Combine bodies**, open **Bodies ▾ → Indent (subtract with clearance)…** and enter a clearance: the tool body is grown outward by that amount and subtracted from the target, and the tool is kept, so the target gets a pocket with an even gap around the tool. Enter 0 to go back to a plain combine. The growth is exact for flat-faced tools and approximate on curved ones.

## Full-round fillets

On a plain rectangle extrusion, **More → Modify → Full-round fillet (end face)** rounds the far end face into a half-cylinder across the narrow side, tangent to both long side faces, like a rib with a rounded top. The short end faces stay flat. Choose it again to remove it.

## Variable-radius fillets

On a feature with corner fillets (the vertical edges of an extrusion), **More → Modify → Variable-radius corner fillets…** sets a start and an end radius; every filleted corner edge blends smoothly between them along the extrusion. Equal values return to a constant radius. It can't be combined with fillets on the top or bottom rim yet.

## Reference geometry

The Design Tree's **Origin** row has **Reference Geometry → Axis…** (through two points), **Point…** and **Coordinate System…** (origin plus rotations about X, Y, Z). They're steps in the tree, drawn in orange with the reference planes, and can be renamed, hidden or deleted. A coordinate system's menu has **Sketch on its XY plane**. A sketch's menu has **Convert reference axis to centerline**, which copies an axis lying in the sketch plane into the sketch as a centerline, so you can revolve about it. You can also tap the model and use the **Selected face** row's **Reference from tap** menu: **Point here**, **Axis normal to face here**, or **Plane through 3 tapped points** (tap, choose it, repeat three times). Taps snap to a nearby corner, edge midpoint or sketch point. Measure snaps to reference points and to axis and coordinate-system origins. Picking two round holes/pins also offers **Slot (slide along a direction)…**: the first part's axis stays parallel to the second's and may slide ± half the travel along X, Y or Z of the second part. **Cam mate to** (a cam part, then the follower's slide direction, world ±X/±Y/±Z): a flat-faced or **roller** follower (radius asked, plus an **offset** that runs the roller's line to the side of the cam's axis) slides so it stays on the cam's outline as the cam spins about its first reference axis (or its own Z). **Ride on one feature's faces** limits the cam to the faces one feature made (one lobe of a camshaft), and **Remove cam mate** names the feature and offset; run a motion study on the cam to see it. **Motion study: spin 360°** (on a free component's menu) animates it turning once about X, Y or Z over three seconds, with geared components following, then returns to the saved positions. A free (unmated) component's menu has **Gear mate to**: it then spins with the chosen component at the given ratio (opposite direction for a positive ratio), each about its first reference axis or its own Z axis; moving the driver turns it. In an assembly, a component whose part has reference axes or coordinate systems gets **Mate reference geometry**: pick another component's axis (Concentric) or coordinate-system plane (Coincident or Parallel).

## Sketch pictures

While editing a sketch, **⋯ → Sketch Picture…** places a photo (picked from your library) on the sketch plane, shown translucent under the sketch for tracing. **Picture size and position…** sets its width in mm (height follows the image), centre and opacity; **Remove picture** takes it off. The picture is saved with the sketch step (downscaled to 1600 px JPEG) and isn't copied into features made from the sketch. It's only shown in the sketch editor, not in the 3D view.

## Flex

**Features → More → Flex (twist, taper, bend)…** adds a step that deforms the body built by the steps before it along a model axis (X, Y or Z): **Twist** turns one end by the given degrees, **Taper** scales the far end to a percentage of the near end, **Bend** curls the body through an arc of the given degrees. Because it's a history step, editing earlier sketches still flows through; select it and use **Edit flex…** to change it. Faces are refined into small triangles so the deformation is smooth, so later features that need flat faces should come before it. **Features → More → Point deform…** pushes or pulls the surface around a point (typed x, y, z; defaults to the top centre) within a radius, with a smooth falloff, along X, Y or Z.

## Planes at an angle

Any default plane or reference plane's menu in the Design Tree has **Plane at angle…**: enter an angle and a hinge offset, then choose whether the hinge line runs along that plane's X or Y axis. The new reference plane passes through the hinge line, and you can sketch on it, offset from it or angle from it again. Made from a reference plane, it stays linked like an offset plane: moving the parent moves it, keeping its angle and hinge (one made from Top, Front or Right is fixed, as those never move). A sketch of connected centerlines also offers **Plane normal to centerline path…**: a plane at a given % along the path, facing along it (handy for sweep profiles). **Plane through 3 points…** (on any default plane's menu) takes three model points as x, y, z; the first is the plane's origin and its X axis points to the second.

## Weldments

Draw a frame's centre lines as connected **centerlines**, then choose that sketch's **Create feature → Structural member (weldment)…**, pick square tube, rectangular tube, round pipe, flat bar or round bar, and enter its size. The profile is swept along the path with mitred corners (tubes are hollow). Select a member and use **More → Modify → Weldment cut list (CSV)** for every member's centre-line length and end mitre angles, **End caps…** to close both ends of the run with plates of a given thickness, or **Gussets…** to add a triangular plate inside every corner (leg length and thickness). Each sketch makes one continuous member run; for branching frames use one sketch per run. A new run whose end lands on an existing member (sketched on any of Top, Front or Right) is trimmed back to that member's face (a butt joint), and an end that stops up to 25 mm short of one is extended to it; its bore stops short of the other tube, and the cut list shows the trimmed length.

## Sheet metal

Draw the sheet's profile as connected **centerlines** (the middle of the sheet), then in the Design Tree choose that sketch's **Create feature → Sheet metal base flange…** and enter thickness, inside bend radius, width and K-factor. Every corner becomes a bend of that radius. Select the flange and use **More → Modify → Flat pattern DXF** to export the unfolded blank (outline plus bend centre lines, length from the K-factor bend allowance), or **Sheet metal parameters…** to change the values. **Edge flange…** adds a bent leg at the start or end of the sheet (length and 1–150° angle; negative bends the other way), and the flat pattern grows to match. **Hem…** folds the start or end back 180° (length, inside radius, left or right), counted in the flat pattern with its own bend line. **Flatten (show flat pattern)** shows the unfolded blank in the model, laid along the first leg; **Fold** returns to the formed shape. **Side flange…** bends a flange up from the top or bottom side edge of one leg (with the sheet's radius and thickness); it's a separate step that the flat pattern DXF includes as a tab with its own bend line, and **Flatten** hides the bent flange and shows it as a flat tab on the blank. **Cut on flat pattern…** places a round hole or rectangular cut by its position on the flat blank; it's cut through the sheet whether shown folded or flat and appears in the flat pattern DXF. Cuts may cross bends and hems (wrapped around a bend in ≈7.5° steps and around a hem's tight turn in a few wider steps, so the cut's walls there are slightly faceted); a cut under a hem doesn't touch the hem layer folded over it. Side flanges are cut too where a flat cut reaches them.

## Draft analysis and zebra stripes

**⋯ → Evaluate → Draft analysis…** asks for a minimum draft angle and a pull direction, then colours the model: **green** faces release toward the pull with at least that angle, **red** faces face away from it by at least that angle, and **yellow** faces are steeper than the angle and need draft before moulding. **Zebra stripes** paints black-and-white bands that follow the surface's shading normals, so kinks and breaks in smoothness between faces show up as jumps in the stripes. **Curvature map** colours each face from blue (flat) through green and yellow to red (radius about 1% of the model's size or tighter). **Clear analysis** returns to normal colours.

## Dome

Select a plain upward extrusion and choose **More → Modify → Dome…**, then enter the height. Its top rises smoothly from the outline to that height at the point farthest from the edges (a circle gives a hemisphere-like cap). **Remove dome** flattens it again. Domes can't be combined with draft, shell, thin walls, fillets on that feature, or profiles with holes.

## Text sketches

Tap a flat face (or stay on the current plane) and choose **Text sketch…** from the sketch tools, type up to 40 characters, set the letter height and pick Bold, Regular or Monospace. The letters become a sketch in the Design Tree (counters such as the middle of an O are holes); extrude it to emboss or cut it to engrave. Curves are flattened to short segments.

## Sketch definition status

Like SolidWorks, every closed sketch reports whether it is **under defined** (the Design Tree shows `(-)` before it, and the sketch editor says how many degrees of freedom are left), **fully defined** (no prefix, "fully defined") or **over defined** (`(+)`). Each point has two degrees of freedom; horizontal/vertical, length, angle, equal, parallel/perpendicular and arc radius remove one each, tangent arcs two more, and a fixed point two. Fix a point to tie the sketch to the origin before it can be fully defined. The count doesn't detect constraints that duplicate each other.

## Sketch-driven and fill patterns

**Table driven pattern (typed X, Y)…** (feature menu, next to Pattern at sketch points) puts a copy at each typed offset from the feature on its sketch plane, rows separated by `;` (for example `20, 0; 0, 15; 20, 15`), like SolidWorks' Table Driven Pattern.

Select a feature (a hole, boss, pocket…) and choose **More → Modify → Pattern at sketch points…**, then pick a sketch: a copy goes to each centerline endpoint in it (or, with no centerlines, each corner). **Fill pattern inside sketch…** instead fills a closed sketch with copies on a square or staggered grid at the spacing you enter, keeping a margin from its edge. The original feature stays where it is, so place it on a grid point or sketch point. **Pattern along curve…** spaces a number of instances evenly along a sketch's connected centerlines (or around a closed outline), starting at the path's start, so put the feature there. **Remove sketch pattern** undoes any of these. Up to 109 copies.

## Loft guide curves

Draw a sketch on the **Front** plane containing only centerlines that trace the loft's side (horizontal distance from the centre = half-width, vertical = height). Then select the loft and choose **More → Modify → Width guide from sketch…**. Between the sections, the loft follows that outline across its width; the sections themselves stay as drawn. A second sketch on the **Right** plane used with **Depth guide from sketch…** shapes the depth the same way. **Remove width/depth guide** undoes either. Works with straight lofts and Boundary.

**Delete face (and fill)** (Selected face row): removes the tapped face, every facet of it, and closes each opening it leaves with a flat patch, like SolidWorks Delete Face → Delete and Fill. Deleting a hole's wall fills the hole back in. Openings that aren't flat (a fillet's edges) are refused. It's a history step; delete it from the tree to bring the face back.

**Mounting boss**: on a circle extrusion (a boss), choose **Mounting boss (hole and gussets)…** from its feature menu. Set the centre hole's diameter and depth (0 for none) and the gussets: how many (up to 12, spaced evenly round the foot), their length out from the boss, height up it and thickness. **Edit mounting boss…** changes them; changing the boss's own diameter or height still works as usual.

**Snap hook**: tap a face and choose **Snap hook here…** from the Selected face row. Set the beam's height, thickness and width, the hook's depth and height, and turn the hook to face the right way. The catch face is flat and the lead-in slopes back to the tip. **Edit snap hook…** changes it.

**Intersection curve**: tap a face and choose **Intersection curve at this face's plane** (Selected face row). Each loop where that plane cuts the model, just inside the face, becomes a 3D sketch (up to four, longest first), ready to sweep along or measure. **Projected curve onto the model (3D sketch)** on a sketch row projects the sketch's outline (or open centerline path) along its normal onto the faces under it and saves the result as a 3D sketch; all of it must land on the model. Both are copies: they don't follow later model or sketch edits.

**Planar surface**: a closed sketch's **Planar surface (fill this sketch)** makes a flat surface body over its region (holes kept), like SolidWorks Planar Surface. It's a copy, so later sketch edits don't change it.

**Ruled surface**: on a 3D sketch, **Ruled surface along it…** adds a ribbon of the given width along the curve, square to it and to the chosen X, Y or Z direction, or leaning a taper angle from that direction (0° stands straight along it). Like the filled surface it becomes a surface body that isn't linked to later sketch edits.

**Filled surface**: on a closed 3D sketch (it ends on its first point), choose **Filled surface (patch inside it)**. A smooth surface spans the outline, meeting it exactly and curving as little as it can between the edges. It works on outlines that can be seen whole from their middle (no C shapes). It becomes a surface body: knit it with others or thicken it like other surfaces. It is a copy, so editing the 3D sketch afterwards doesn't move it.

**Appearance**: a feature's row in the tree has **Appearance → This feature** (colours the faces that feature made) and **Appearance → Whole body** (colours every feature of its body), each with twelve presets (red … copper) and **Default colour**. Colours are saved with the part. They show in the model view, in USDZ exports and View in AR (each colour becomes its own mesh and material), and in 3MF exports as base materials that slicers display. STL, OBJ, STEP, IGES and drawings stay uncoloured.

**Decals**: tap a face, then Selected face → **Decal (picture on this face)…**, pick a photo and give its width. The picture lies flat on the face at the tap, upright, and is saved inside the part (scaled to at most 1024 px). It shows in the Design Tree as a Decal row, where you can Resize, Rotate 90°, Hide or Delete it. It is trimmed to the flat face it sits on, so holes, slots and edges cut it. USDZ exports (and View in AR) include decals as textured surfaces. Limits: it doesn't wrap round curved faces or onto neighbouring faces, and other exports (STL, 3MF, STEP, OBJ) and drawings leave it out.

**Parting line** (mold tools): ⋯ → Evaluate → **Parting line…**, then pick the direction the mold opens. The line runs where faces that release up the pull meet the rest, and is added to the tree as 3D sketch curves (up to 4 loops, longest first). The model switches to draft analysis for that pull, and a message says whether the line is flat and what share of the surface is square to the pull (needs draft).

**Tooling split** (mold tools): ⋯ → Evaluate → **Tooling split (core and cavity)…**, with a margin and whether the mold opens up or down. It adds three steps: a **Mold block** round the main body (its own body), **Mold cavity (part removed)** (a Combine subtract that keeps the part), and **Tooling split**, which cuts the block at the flat parting line into a core body and a cavity body. The parting line must be flat and square to Z; draft the walls first so it sits on one edge. Parting surfaces for stepped parting lines are not built.

**Advanced hole** (SolidWorks Advanced Hole): a drilled circle cut's menu has **Advanced hole (near and far side)…**. List elements from each face inward, separated by commas: `11x5` counterbore Ø11 × 5 deep, `12v90` countersink Ø12 at 90° (down to the next element or the bore), `9-7x4` taper Ø9 → Ø7 over 4. Works on blind and through holes; the far-side elements sit on the far face of a through hole. The drawing callout lists the stack, e.g. `⌴ Ø11 ↧ 5 Ø6 THRU FAR SIDE ⌵ Ø12 → Ø6 ↧ 3`.

**Sketched bend and Jog** (sheet metal): a sheet metal feature's ⋯ menu has **Sketched bend…** (bend the sheet at a distance along it, by an angle; everything after turns) and **Jog…** (two opposite bends so the rest steps sideways by an offset and carries on parallel). The distance is measured along the sheet from its start and must land on a flat part with room for the bend radius. Flat pattern, bend allowance and DXF follow the new bends.

**Drawing BOM table and balloons**: an assembly's Export → Drawing puts a bill of materials table (Item, Part name, Qty; identical parts grouped, as in the CSV) in the sheet's top-right corner and a numbered balloon with a leader on each item in the isometric view. More than 8 rows continue on BOM sheets. Turn either off from the drawing's options menu.

**Sensors** (SolidWorks Sensor): Evaluate → **Sensor** watches the part's mass, volume, surface area or overall size in X, Y or Z, with a limit and "alert when above/below". Each sensor is a row in the Design Tree that shows the live value (⚠ when past the limit, ✓ otherwise) and updates on every rebuild; it says so once when it starts alerting. Mass needs a material on every body. Edit or delete it from its row's ⋯ menu.

**Partial ellipse**: in the sketch editor, a straight edge's menu has **Convert to partial ellipse…**. Give how far the curve bulges from the edge (negative bulges inward) and how much of the ellipse it covers (20–320°; 180° is a half ellipse with the edge as an axis). The ellipse's axes run along and across the edge. It's a spline through 19 points on the true ellipse (within about 0.5% of it), so it can be reshaped like any spline. Ellipses tilted to the edge aren't built.

**Ellipse**: the Sketch tab has an **Ellipse** profile next to Rectangle, Circle, Slot and Hexagon; its width and height are the two axes, and it extrudes, cuts and revolves like the others (switch any profile feature to it from the feature's shape menu).

**Move face (push/pull)**: tap a flat face and choose **Move face (push/pull)…** on the Selected face row: it moves out (positive) or in (negative) along its normal and the walls around it follow, like Shapr3D push/pull or SolidWorks Move Face → Offset. Holes through the face stay. **Replace face** moves a face onto the plane of a parallel face: tap the face, choose **Replace face: move this face…**, tap the other face and choose **Replace face: onto this face's plane**. Both are history steps. Only flat faces move, and walls that meet the face at an angle don't tilt to follow.

**Mate faces between bodies** (like SolidWorks mates in Move/Copy Body): tap **Mate** on the Features tab, then the face to move and the face to mate it to and pick the mate type. Or use the sidebar: tap a face, choose **Mate: move this face's body…** from the Selected face row (curved faces such as a hole wall get their own row), then tap the other face and choose **Mate to this face…**. Two flat faces offer Coincident, Distance, Parallel, Perpendicular and Angle (type the distance or angle in the field); two round faces offer Concentric; a round face then a flat face offers Tangent (a pin lying on a plate). The first body turns and slides the least it can, and each mate is a "Mate ·" step in the tree you can delete. Mate twice to fully place a part: Concentric (bore over hole) then Coincident (bottom on top) seats a boss on a plate. If both faces are on the same body (a boss extruded onto a plate), the mate moves the feature that made the first face instead, or its sketch, and features sketched on its faces go with it. That doesn't work for a feature attached to a face or plane; make it its own body with New body. Mates are applied once, not solved together: a later mate can undo an earlier one if they conflict.

**Save bodies as parts** (Export menu): in a part with two or more solid bodies, each body is saved as its own part in Projects ("Part - Body 1", "Part - Body 2", …). Each saved part holds that body as an imported solid, so it doesn't keep the original history.

**Library features**: on a sketch's row, **Save as library feature…** saves the sketch and every feature built from it under a name. In any part, **Features → More → Insert library feature…** adds a copy at the end of the tree with its own sketch, so each copy edits independently. Links to faces or planes outside the saved set are dropped, so the copy sits on its sketch's own plane; edit that sketch to place it.

**Insert part**: **Features → More → Insert part…** lists your other parts; the one you pick is copied in as a new body (its current solid; later changes to that part don't follow). Place it with **Move/Copy body** and join it with a Boolean.

**Mirror, pattern and delete bodies**: **Features → More → Mirror body…** (across a plane square to X, Y or Z), **Pattern body (linear)…** (count and spacing along X, Y or Z), **Pattern body (circular)…** (count and angle about X, Y or Z through the origin), **Scale body…** (one factor, or X, Y, Z factors, about the body's centre or the origin) and **Delete body** act on the isolated body, or the main body when none is isolated. Mirror and pattern ask **Merge** (join the copies to the body) or **New body** (keep them as a separate body). Each is a history step; delete the step to undo it.

**Split body**: **Features → More → Split body by plane…** (square to X, Y or Z at a distance) or **Split body at this face's plane** on the Selected face row cuts the main or isolated body into two bodies. The part in front of the plane becomes a new body; combine them again with a Boolean. If the plane misses the body you get a message instead.

**Move/Copy body** (Features → More): moves the main body, or the isolated body, by X, Y, Z after turning it about a model axis through a point. **Copy** keeps the original and adds the moved copy as a new body (combine them with a Boolean if you want one solid). It is a history step: features after it build on the moved body, and **Edit move/copy…** changes it.

**Helix and spiral** (SolidWorks Insert → Curve → Helix and Spiral): **Origin → Helix/Spiral (about Z)…**, or **Helix from this circle…** on a sketch that is one circle (it takes the circle's centre, radius and plane). Enter radius, pitch, turns and taper, then choose counter-clockwise, clockwise or a flat spiral (the pitch is then the growth per turn). The helix is a 3D sketch in the tree: **Sweep a sketch along it** with a small circle makes a spring or coil, and **Edit helix…** changes it later; the sweep follows. Editing its points turns it into a plain 3D sketch.

**Dragging 3D spline handles**: on a 3D sketch that is a spline, choose **Drag spline handles in the view** from its tree row. An orange dot appears at the end of each point's tangent handle; drag it to change the direction and the strength (its distance from the point, 0.1–10× the neighbouring span). The drag moves in the screen plane, so turn the view to move a handle another way. Choose **Stop dragging spline handles** when done. The typed **Spline handles…** dialog still works.

**Direction 2 curves** (SolidWorks Boundary Direction 2): any 3D sketch earlier in the tree can guide a loft through **More → Modify → Direction 2 curve (3D sketch)** (up to four). Between the end sections, the side of the loft nearest where the curve starts is pulled onto the curve at each height, fading out over a quarter of the way round; the end sections stay as drawn, so start and end the curve on them. Sections with few points (a square) bend only at their corners; circles and splines follow smoothly. **Remove Direction 2 curves** undoes it.

## Wrap

From a sketch in the Design Tree choose **Create feature → Wrap onto cylinder…**, enter the cylinder's radius and a height, then **Emboss** (raised) or **Deboss** (cut in). The sketch is bent around a cylinder whose axis runs along the sketch's vertical direction and touches the sketch plane along its vertical axis, so put the sketch plane on top of the cylinder. Sketch width becomes distance around the cylinder; it must fit within half the circumference, and the height must be less than the radius. **Cones**: fill in the optional half-angle (up to 60°; positive widens toward the sketch's +Y) and the radius is the cone's radius under the sketch origin; the sketch's vertical runs up the slant line with true lengths, emboss and deboss stand along the cone's normal, and the circumference limit is taken at the narrow end. **Spheres**: type S in that field; the sphere (of the given radius) touches the sketch plane at the sketch origin, and distances from the origin become arc lengths over the sphere, so the sketch must stay within a quarter circumference of the origin. Scribe works on cones and spheres too.

## Moving the section cut and detail circle

- **Options → Section cut position…** sets where Section A-A cuts, as a percentage of the part's depth from the front (1–99).
- **Options → Detail circle position and size…** places circle B by percentage across and up the front view, with a radius of 5–50 % of the view; leave the fields empty to go back to automatic placement.

Both are remembered with the drawing.

## GD&T and notes on drawings

**Options → Add GD&T or note** lists datum features, the form, orientation, location and runout tolerances (flatness, perpendicularity, position and so on), surface finish (Ra) and free-text notes. Pick one and the view it belongs to, then type the value (and datums where needed). They appear as feature control frames, datum symbols, finish marks or text under that view's label, are saved with the drawing, and go into the PDF. **Remove GD&T and notes** clears them. After adding one, tap what it refers to in that view to draw a leader to it (it snaps to the nearest corner or hole centre); tap the margin to skip. Invalid entries (lowercase datums, a position tolerance with no datum, more than three datums) are refused with a message.

## Drawing detail view (B)

**Options → Detail view B, 2 : 1** puts a magnified circle of the front view in the isometric slot (it and Section A-A take turns). MeshWorks centres it on the busiest inner detail (holes, steps, hidden edges) rather than the outer outline, draws circle **B** on the front view, and exports it to PDF and DXF.

## Trim and Extend centerlines

In the sketch editor's **⋯** menu, **Trim centerlines** and **Extend centerlines** switch on a tap mode (tick shows it's on; choose it again to stop).
- **Trim**: tap a piece of a centerline; the piece between its crossings with other centerlines or the outline is removed (a middle piece splits the line in two, a line with no crossings is deleted).
- **Extend**: tap near a centerline's end; it grows to the next centerline or outline edge it would meet.

## Splines

In the sketch editor, select a straight edge and choose **⋯ → Convert to spline**. The edge becomes a smooth curve through an orange handle; drag the handle to shape it, use **Add spline point** for more handles (up to 20), or **Make straight** to undo. Spline edges extrude, revolve, mirror, pattern and export to DXF like any edge, but take no dimensions or relations, and **Offset outline** works on outlines of lines and splines (not yet when arcs and splines are mixed).

**Scribe and Split Line**: the Wrap dialog has a third choice, **Scribe (lines only)**, which draws the sketch onto the cylinder as lines without adding or removing material. **Split line (scribe on sketch plane)** in a sketch's Create feature menu does the same on the sketch's flat plane or linked face. **Split line · projected onto model faces** projects the sketch along its normal (both ways, nearest face wins) onto whatever lies under it, so it scribes onto curved and freeform faces too (lofts, boundaries, imported bodies), like SolidWorks' Projection split line; parts of the sketch that miss the model are left out. **Emboss/deboss projected onto model faces…** raises or sinks the sketch the same way, standing along each face's normal, on any face including freeform ones; all of the outline must land on the model. Scribe lines show with the model's edges, appear in drawing views (dashed where hidden), and follow the sketch when it changes.

**Construction toggle** (sketch ⋯ menu): **Outline → construction** turns an outline into centerlines (arcs and splines become runs of short centerlines along the curve, so turning them back gives straight segments) (for a rib, thin feature or sweep path); **Centerline loop → outline** turns centerlines that join into a closed loop back into the profile, leaving other centerlines as construction. **Selected edge → construction** does it for one edge, straight or curved, (tap a point to select the edge after it): that edge becomes a grey reference-only line and the rest opens into a path, like making one line "For construction" in SolidWorks. In an open sketch, **Construction (reference only)** toggles any single centerline: grey lines are skipped by thin features, ribs and sweep paths but can still be a revolve axis or mirror line.

**Thin features from open sketches** (SolidWorks open contour): if a sketch holds only centerlines joined end to end, **Extruded boss**, **Extruded cut**, **Revolved boss** and **Revolved cut** make a 2 mm wall along the path instead of refusing (tree names Thin-Extrude, Thin Cut-Extrude, Thin-Revolve, Thin Cut-Revolve). The revolve turns about the sketch's vertical axis, or about a centerline that isn't part of the path (picked automatically when the path alone can't revolve, or from the panel's Axis of Revolution); that centerline is left out of the wall. The path must stay on one side of the axis. The panel shows the wall thickness. An open sketch is also a **sweep path**: on a profile sketch, **Swept boss/cut along a path** lists 3D sketches and open 2D sketches, and the sweep stays linked, so editing the path sketch reshapes it.

**Sketch tool column** (like Shapr3D): a labelled column on the left of the sketch editor holds **Line, Arc, Rectangle, Circle, Freehand and Centerline**; on narrow screens it shows icons only. **Rectangle** drags corner to corner and **Circle** drags from the center to the rim, with the width and height (or radius) shown live beside the shape. Release and the shape becomes the outline (horizontal/vertical relations on the rectangle; centerlines kept; Undo restores the old outline), with its first edge selected so you can tap its dimension.

**Calculator keypad**: tapping a dimension (sketch edges, on-model feature labels, property panel fields) opens a calculator keypad instead of the plain number pad: digits, + − × ÷, parentheses, ±, a unit key (mm/in), = to work the expression out in place, and ABC for the system keyboard (for `=name` bindings). Any typed length or number accepts arithmetic, such as `40/2+5` or `2×(5−1) in`.

**Freehand** (sketch ⋯ menu or tool column, like Shapr3D's Pencil sketching): draw a closed shape with the Pencil or a finger. On release it's fitted: sharp turns (over ~55°) become corners, nearly straight runs become lines, and curved runs become splines that stay within about 2 screen points of your stroke. The result replaces the sketch's outline (centerlines kept; Undo brings the old one back), and its spline handles can then be dragged as usual. A stroke that doesn't end near its start or crosses itself is refused.

## Open sketches

A sketch can hold only centerlines (no closed shape). It's valid on its own and can drive a **Rib**; extrudes and cuts still need a closed profile.

## UI pass (December 2026)

- The command ribbon scrolls sideways when its buttons don't fit (folded iPhone Duo, narrow windows) instead of squashing, and toolbars no longer pick up extra margins from the Duo's status column.
- The ⋯ menu is grouped: **Projects**, **File ▸** (New, Open, Save as, Import DXF), **Export & Share ▸**, then Bodies / Configurations / Assemblies, then Document Properties.
- A feature's **More** menu is grouped: selected-face tools, **Modify ▸**, **Inspect ▸**, then Rename / Suppress / Delete (shown in red).
- The project browser header switches to icon-only buttons below 760 pt and drops the subtitle on the narrowest screens; its buttons are never squashed.
- Document cards show a shaded isometric preview of each part (rendered once per edit, cached).

## Importing STL and STEP

**Open** in the project browser now also accepts **STL** (binary or text) and **faceted STEP** (.step / .stp), such as MeshWorks' own STEP export or a mesh saved as STEP from another app. Each file becomes a new part whose first Design Tree item is the **Imported body**. You can cut, add bosses, measure and export on top of it.

STEP solids from other CAD apps also open when their faces are flat, **cylindrical, conical, spherical, toroidal or B-spline/NURBS** (holes, bosses, countersinks, chamfers, domes, fillets, lofts and sweeps): circular, elliptical and spline edges are sampled finely and faces may have holes. Extruded, revolved and offset surfaces work too; other surface types are refused with an explanation; export those as STL instead. Imported surfaces must form a closed solid.

## Limit distance and Tangent mates

- **Width**: pick a side face of the moving part (a tab) and a wall of the other (a slot), then choose *Width*. MeshWorks finds each face's opposite wall (across the gap for a slot, the back of the material for a tab) and centres the two mid-planes. When a picked face has walls on both sides, **Width (other walls)** uses the other pair instead.

- **Limit distance**: pick two flat faces, type the minimum and maximum (for example `5 20`) and choose *Limit distance*. The faces stay facing each other and the gap is held within that range; a part already inside the range stays where it is.
- **Tangent**: pick the cylindrical wall of the moving part first, then a flat face. The cylinder's axis lies parallel to the face, one radius above it, so the cylinder rests on it.

## Perpendicular and Angle mates

When mating two flat faces in an assembly, the mate dialog now also offers **Perpendicular** and **Angle**. For an angle, type the degrees (0–180) in the field first. These mates set orientation only; add a Coincident or Distance mate to fix position.

## Configurations

Like SolidWorks' ConfigurationManager, **⋯ → Configurations** keeps named variants of a part:
- **Add configuration…** names a new variant and switches to it.
- **Set variable values for …** overrides any global variable from Equations for that variant, for example plate = 60 in "Large". An empty field means the Default value.
- With a feature selected, **Suppress … in …** switches it off in the active configuration only.
- **Show** switches between Default and the configurations. The model rebuilds each time. Features suppressed by the active configuration are dimmed in the Design Tree and marked "Suppressed in …".

Configurations are saved in the part file with the Equations.

**Design tables:** **Export design table (CSV)…** shares a spreadsheet with one row per configuration and one column per global variable; the Default row shows the base values. Edit it in Numbers or Excel, then **Import design table…** to create or update configurations from it. Empty cells keep the Default value, and suppression choices are kept for configurations that already exist. Comma- or semicolon-separated files both work.

## Mirror copy and Linear Sketch Pattern

Long-press a sketch in the Design Tree → **Sketch tools**:
- **Mirror copy across centerline** keeps the shape and adds its mirror image (SolidWorks Mirror Entities). The sketch's own ⋯ → Mirror still flips the shape in place.
- **Linear sketch pattern…** adds copies in columns and rows at the spacing you enter.
- **Circular sketch pattern…** adds copies around the sketch origin: enter the number of instances and the total angle (360 spreads them evenly).

The copies are extra loops of the same sketch, so one extrude makes them all. Copies that would touch the original or each other are refused.

## Rib

Draw the rib path as one or more **centerlines** in a sketch (joined end to end), then long-press the sketch in the Design Tree → **Rib (along centerlines)**. The path is thickened (3 mm to start; change **Thickness** in the property panel) and extruded normal to the sketch plane. It starts as **Up to next**, so the rib runs until it meets the part. **Draft** (panel checkbox or the feature menu) tapers it like SolidWorks: the thickness holds at the sketch plane and the wall widens toward the part (up to 45°). The panel's direction menu switches to **Parallel to sketch**: the wall grows **Reach** mm from the centerlines within the sketch plane (negative for the other side) with the thickness split about the plane. Sketches currently need a closed profile too; the rib ignores it.

## Thin Feature

Turn on **Thin Feature** in the extrude property panel to make a wall of thickness **T1** that follows the profile inward: a box outline becomes a rectangular tube, a circle becomes a pipe. It works for bosses and cuts and for sketch profiles. If the wall is too thick for the profile, the change is refused. Parts saved with the older thin boss (a shell open at both ends) still open and edit.

## Design Tree button and the iPhone Duo

The Design Tree opens from the **Tree** button (list icon) next to undo and redo. With the tree open on a narrow screen, the command ribbon moves to its own row, or hides until the tree closes if even that row is too narrow. The project browser shows icon-only buttons on narrow screens such as the folded Duo in portrait.
## iPhone Duo

The unfolded iPhone Duo is an editing device: the Design Tree docks beside the model and the Boss/Cut-Extrude property panel docks too. When the command ribbon does not fit beside the document header (for example with the tree docked on the unfolded Duo), it moves to its own row under the header, and the view cube and view buttons move down one row so nothing is squashed or hidden behind the status corner. Section hairlines in the property panel follow the screen's own scale.

## Display/Delete Relations

With a closed outline in the line and arc sketch editor, choose **⋯ → Display/Delete Relations…** (the count is shown in the menu). It lists every relation in the sketch, as SolidWorks does: horizontal, vertical, length, radius, fixed point, angle, equal, parallel, perpendicular and tangent, each with the edges it involves (Line1, Arc3, …). Tap a relation to select its edge in the sketch. Swipe to delete one, or use **Delete All**. Deleting a relation leaves the geometry where it is; it is just no longer held. Each deletion can be undone.

## Centerlines

In the line and arc sketch editor, choose **⋯ → Centerline** and drag from start to end to add construction lines. They are drawn as orange dashes and never become part of the profile. Ends snap to sketch points, other centerline ends and the origin. Choose Centerline again to stop. With a closed outline, **⋯ → Mirror across centerline** reflects the outline across any centerline, including diagonal ones. Fixed points and angle dimensions are reflected too. Horizontal and vertical relations are kept only when the centerline is itself horizontal or vertical. **Revolve about a centerline**: like SolidWorks' Axis of Revolution, a revolve from a sketch that has centerlines uses the first one automatically. While the revolve is open, **Axis of revolution** in its menu picks another centerline or goes back to the sketch's vertical axis. The profile must stay on one side of the axis. **Delete centerlines** removes them all, and Undo covers each step. Centerlines are saved with the sketch, drawn dashed on visible unused sketches in the model, and Measure snaps to their ends and midpoints.

## Command tabs

With nothing selected, the command bar works like the SolidWorks CommandManager. On iPad it is a ribbon across the top, with **Features**, **Sketch** and **Evaluate** tabs underneath. On iPhone it stays at the bottom, with the tabs just above it.

- **Features**: Extrude, Revolve, Sweep, Loft, Cut, Rev Cut, Hole, and More (New body, Combine bodies).
- **Sketch**: Sketch (a new sketch step on the current plane), quick Rectangle, Circle, Slot and Hexagon profiles, Plane (an offset plane from an origin plane), and More (line and arc sketch, DXF import).
- **Evaluate**: Measure, Mass properties, Section view, Equations and Export.

Selecting a face or feature still shows that selection's own commands instead.

## Extrude end conditions

On iPad, editing a plain boss or cut opens a docked **Boss-Extrude** or **Cut-Extrude** panel on the left, laid out like the SolidWorks PropertyManager. It has From, Direction 1 (reverse button, end condition, D1 depth and Draft), Direction 2 (checkbox and D2), Thin Feature (checkbox and T1) and Selected Contours, with ✓ and ✗ to apply or cancel (the floating bar then drops its own ✕/✓). Typed values apply when you leave the field. Lofts and sweeps get a **Loft / Boundary / Sweep** panel with an Operation choice (Boss / Base or Cut, so **Boundary-Cut**, Cut-Loft and Cut-Sweep are one tap), the profiles' heights, guide curves (width X and depth Y, usable together on a Boundary) and the smooth-blend switch; Booleans get a **Combine** panel (operation, tool body, keep tool, indent clearance). Revolves get a **Revolve / Cut-Revolve** panel: Axis of Revolution (sketch vertical axis or any centerline), Direction 1 angle with **Reverse direction**, and Selected Contours. Holes get a **Hole Specification** panel like the Hole Wizard: Hole Type (Hole, Counterbore, Countersink, or a tapped metric size), Hole Specifications (bore Ø, counterbore Ø and depth or countersink Ø and angle, tap depth), End Condition (Blind with depth, or Through all) and the live callout. On iPhone the same options are in the feature's options menu. **Direction 1** offers Blind, Mid plane and Through all (cuts only). It also offers three SolidWorks-style targets. **Up to vertex…** asks you to tap near a model corner or sketch point; the extrusion ends level with it. **Up to surface…** asks you to tap a flat face of an earlier extrude, and **Offset from surface…** stops a set distance before that face. The face stays linked, so if the target feature changes the depth follows. The depth is measured at the profile center and the end stays flat: a slanted target face does not slant the end. Faces of revolved, lofted, swept or Boolean features cannot be targets yet. **Direction 2…** adds a blind depth on the other side of the sketch plane. **Thin feature…** turns the profile into a wall of the given thickness, open at both ends. The tree subtitle shows the end condition, such as "Up to surface (20.0 mm) + 4.0 mm". Up to body, Up to next and a separate Direction 2 end condition are not available yet.

## Measure and mass properties

Choose Tools → Measure, or select a face and use More → Measure. Measure works like desktop CAD: there are no modes, and each tap snaps to the nearest target within about 22 points. Snap points are drawn on the model: blue squares are corners, green triangles are midpoints, red dots are arc and circle centers, and orange dots are the origin and reference plane origins. Snap points come from every sketch, including unused sketches, and from feature profiles at both ends of each extrusion. Model corners and midpoints of straight model edges are also included. Facets on curved surfaces are not snap points. When no snap point is near, the tap picks a straight edge and then a face. Hide the markers with the scope button.

Two picks show the result and its endpoints. Point to point gives the distance and signed ΔX, ΔY and ΔZ. Point to edge uses the closest point on the edge. Edge to edge gives the minimum gap. Point or edge to face gives the normal distance. Two parallel faces give their spacing, and other faces give the angle between them. Tap a third time to start a new pair. Switch between millimetres and inches with the unit button. Tap the readout to copy it.

To set a distance between sketches, pick a point on the reference first, then a point on the sketch or feature to move. Tap Set…, type the value in the displayed units, and choose Distance, ΔX, ΔY or ΔZ. A point on a feature built from a sketch moves the sketch, so every feature that uses it follows. The move is one undoable edit. Sketches on a reference plane or face move only within that plane; edit the plane offset to move along its normal. A dimension bound to an equation cannot be moved this way. Change it in Equations instead. Revolved, lofted, swept and Boolean steps cannot be moved with Set.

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

Edits automatically save to the active .meshworks file in the app's Documents folder. Opening a file outside that folder creates a local copy. Save As starts a new copy. Export produces binary STL with coordinates in mm. STL does not contain a unit declaration. Export also offers 3MF (declares millimetres; preferred by most slicers), OBJ and **USDZ** (millimetres, Z up, flat-shaded grey; opens in AR Quick Look, Reality Composer and Blender). **View in AR** opens the part in AR Quick Look at real size so you can place it in the room. Both weld shared vertices and split edges at Boolean T-junctions, so the mesh is watertight. Curved faces stay segmented as they are on screen. STEP solid writes an AP214 boundary representation in mm that other CAD apps open as a solid body. Every face is planar, so curved surfaces arrive faceted rather than as true cylinders or arcs.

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

Inspect offers an exploded view and pairwise interference checks for visible parts. Red components indicate approximate overlapping volumes above 0.001 mm³. Use Pairs to isolate a report. Results depend on the polygon mesh. Collapse or Done returns to the assembly. Export shares the editable assembly, a CSV parts list grouped by identical feature data (including hidden parts), or an STL or 3MF of visible components.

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
