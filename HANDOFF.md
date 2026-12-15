# MeshWorks handoff

Updated December 14, 2026. This document is for the next developer continuing the app. Read `README.md` for the detailed feature guide and limitations.

## Goal and constraints

Build a capable SolidWorks and Shapr3D style CAD app for iPhone and iPad. The user wants fast Pencil sketching and editing directly on the model, with compact controls that leave the part visible. Use UIKit for the UI and Metal for GPU rendering. Do not introduce SwiftUI. Support the iPhone Duo Pencil as far as the hardware exposes its gestures. Avoid simulators because the Mac has limited storage and RAM. Build, install, and debug on the user's physical iPhone. The user wants to make the Git commit and push themselves.

## Current state

The app is a native iOS 17+ UIKit and Metal project generated from `project.yml` with XcodeGen. `Sources/` is the application source, `Tests/main.swift` contains host-side geometry checks, `Examples/` contains sample DXF input, and `output/pdf/Plate-A4.pdf` is a sample drawing referenced by the README.

The latest change adds a **Projects** landing screen before modeling. A user can create a named, blank Part or Assembly, reopen recent documents, import a supported document from Files, or swipe to delete a project. Opening a new part starts with no sample geometry. The part title and its menu lead back to Projects. `Sources/Projects.swift` handles document listing, naming, creation, import, and deletion. `Sources/ProjectBrowser.swift` is the UIKit screen. The scene root is a navigation controller with that browser.

On the first launch of this Projects view, `MeshWorksProjectsReset` triggers a one-time removal of existing `.meshworks` and `.mwassembly` files from the app's Documents directory, as the user authorized. Other files are untouched. Do not repeat this cleanup on subsequent launches or broaden its scope. Check the current flag and code before changing migration behavior.

The previous change added **Measure → Face → Set**. Tapping two parallel planar faces from different regular features measures their gap. Set moves the second feature along the first face normal to reach a typed distance, preserving the gap direction. Measurements can show mm or inches and can be copied. Vertex and Edge measurement modes are read only. See `Sources/RulerTool.swift` and `Sources/Support.swift`; the README describes the supported features and rejection cases.

Substantial functionality already exists: editable feature history; direct on-model dimensions; Pencil sketching and quick profiles; sketch line, arc, constraints, offset, reflect, scale, fillet and chamfer; extrude, cut, revolve, draft, loft, sweep, shell, holes and cosmetic metric threads; feature patterns and mirrors; multi-body Boolean operations; section views; measurement and mass properties; assembly components, mates, patterns and interference checks; technical drawing PDF and DXF, hole schedule CSV, DXF sketch import, and STL export. Treat each as a scoped implementation, not full SolidWorks parity. Read the relevant README section and code before extending a tool.

## Architecture map

- `Sources/App.swift`, `Sources/ProjectBrowser.swift`, `Sources/Projects.swift`: app start and project documents.
- `Sources/Workspace.swift`, `Sources/Viewport.swift`, `Sources/ModelEdit.swift`: part workspace, Metal view, direct feature editing.
- `Sources/Model.swift`, `Sources/Sketch.swift`, `Sources/Edges.swift`, `Sources/Support.swift`, `Sources/Bodies.swift`, `Sources/Rails.swift`: feature data, sketches, geometry and body operations.
- `Sources/SketchEditor.swift`, `Sources/EdgeEditor.swift`, `Sources/RailEditor.swift`, `Sources/PlaneEditor.swift`, `Sources/BodyTools.swift`: focused editors and tools.
- `Sources/RulerTool.swift`, `Sources/MassInspector.swift`, `Sources/SectionView.swift`: inspection tools.
- `Sources/Assembly.swift`, `Sources/AssemblyEditor.swift`: assembly data and UI.
- `Sources/Drawing.swift`, `Sources/Projection.swift`, `Sources/DrawingEditor.swift`, `Sources/HoleSchedule.swift`, `Sources/DXF.swift`, `Sources/DXFEditor.swift`: drawings and interchange.

## Build and verify

Use a physical device only. The connected iPhone's last known UDID was `00008160-000A42C036900036`; check that it is still attached. Bundle ID is `io.littlefoundry.MeshWorks`, signing team `9XZ4F4T9QB`. Keep Xcode builds at two jobs and reuse `/private/tmp/MeshWorksBuild` to limit resource usage. When adding a source file, run `xcodegen generate`; `project.yml` includes all of `Sources/`.

Run the pure Swift checks on the Mac without a simulator:

```sh
swiftc -module-cache-path /tmp/MeshWorksModules Sources/Projects.swift Sources/HoleSchedule.swift Sources/DXF.swift Sources/Section.swift Sources/Bodies.swift Sources/Support.swift Sources/Rails.swift Sources/Drawing.swift Sources/Projection.swift Sources/Assembly.swift Sources/Edges.swift Sources/Sketch.swift Sources/Model.swift Tests/main.swift -o /tmp/MeshWorksCheck
/tmp/MeshWorksCheck
```

Build, install, and launch on the iPhone:

```sh
xcodegen generate
xcodebuild -project MeshWorks.xcodeproj -scheme MeshWorks -configuration Debug -destination 'platform=iOS,id=00008160-000A42C036900036' -derivedDataPath /private/tmp/MeshWorksBuild -jobs 2 -allowProvisioningUpdates build > /private/tmp/MeshWorksBuild.log 2>&1
rg 'error:|BUILD ' /private/tmp/MeshWorksBuild.log | tail -10
xcrun devicectl device install app --device 00008160-000A42C036900036 /private/tmp/MeshWorksBuild/Build/Products/Debug-iphoneos/MeshWorks.app
xcrun devicectl device process launch --device 00008160-000A42C036900036 --terminate-existing io.littlefoundry.MeshWorks
```

As of this handoff, the host checks passed, the signed device build succeeded, and the app installed and launched after the Projects change. A `devicectl device capture screenshot` attempt timed out with a CoreDeviceService initialization error, so the Projects UI has **not** been visually verified. Launch success alone does not prove the screen's layout or flows. There has been no physical iPad verification and Pencil behavior depends on the attached hardware.

## Git state

The repository is initialized on `main`, with `origin` set to `https://github.com/JamesNMartin/MeshWorks.git`. There are no commits and files are untracked. `.gitignore` excludes local Xcode state, derived data, temporary output, and IPA files. Keep the sample PDF in `output/pdf/` because README links to it. The user will review, commit, and push; leave those steps to them.

## Suggested next work

1. Verify the Projects landing screen on the iPhone by opening the app, creating a blank Part, sketching a feature, returning to Projects, and reopening it. Confirm the one-time migration only removed the permitted file types. If screenshots remain unavailable, use direct device observation or log focused diagnostics.
2. Check the Measure Face Set interaction on two suitable features and confirm the moved face, undo, save, and reopen behavior.
3. Continue replacing large modal tool panels with compact on-model controls. The user has specifically asked for more room around the part, a right-side control rail below the status ring with centered buttons, and the view cube kept in its existing position. Some editors still use large panels.
4. Advance CAD coverage in small, verifiable steps. The current geometry uses floating-point polygon Boolean operations and segmented curves; near-coincident or complex operations can produce mesh artifacts. Cosmetic threads do not create helical geometry. There is no native SolidWorks or STEP import/export. Avoid claiming full feature or manufacturing parity.

Keep tests targeted to geometry or persistence behavior that can regress. Use the signed iPhone build for UI changes and do not run a simulator.
