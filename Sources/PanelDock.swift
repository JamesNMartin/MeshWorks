import UIKit

/// Floating/docked placement for a tool panel on iPad, like SolidWorks'
/// detachable FeatureManager and PropertyManager. Drag the grab bar to
/// float the panel over the model; drop it near the left or right edge to
/// dock it there. Placement is remembered per panel.
final class PanelDock {
    enum Side: String { case left, right, floating }
    private(set) var side: Side
    private(set) var origin: CGPoint
    private let key: String
    /// Set while a drag is moving the panel, so layout leaves it alone.
    private(set) var dragging = false
    private var start = CGPoint.zero
    weak var panel: UIView?
    private weak var handle: UIView?
    /// Docking only makes sense with room beside the model (iPad).
    var enabled = true { didSet { grip.isHidden = !enabled; handle?.isUserInteractionEnabled = enabled } }
    var bounds: (() -> CGRect)?
    var changed: (() -> Void)?
    let grip = UIView()

    init(key: String, default side: Side = .left) {
        self.key = "MeshWorksPanel."+key
        let d = UserDefaults.standard
        self.side = d.string(forKey: self.key+".side").flatMap(Side.init) ?? side
        origin = CGPoint(x: d.double(forKey: self.key+".x"), y: d.double(forKey: self.key+".y"))
        grip.backgroundColor = UIColor.tertiaryLabel
        grip.layer.cornerRadius = 2.5
        grip.isUserInteractionEnabled = false
        grip.accessibilityLabel = "Drag to float or dock"
    }

    /// Install the grab bar and drag gesture on `handle` (usually the
    /// panel's header area).
    func attach(panel: UIView, handle: UIView) {
        self.panel = panel
        panel.addSubview(grip)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.maximumNumberOfTouches = 1
        handle.addGestureRecognizer(pan)
        handle.isUserInteractionEnabled = enabled
        self.handle = handle
    }
    func layoutGrip() {
        guard let panel else { return }
        grip.frame = CGRect(x: panel.bounds.midX-18, y: 5, width: 36, height: 5)
        panel.bringSubviewToFront(grip)
    }

    /// The panel frame for this placement. Docked panels fill the height of
    /// `safe`; floating ones keep their size and stay on screen.
    func frame(in safe: CGRect, width: CGFloat, height: CGFloat, fill: Bool = true) -> CGRect {
        let docked = fill ? safe.height-12 : min(height, safe.height-12)
        switch side {
        case .left: return CGRect(x: safe.minX+7, y: safe.minY+6, width: width, height: docked)
        case .right: return CGRect(x: safe.maxX-7-width, y: safe.minY+6, width: width, height: docked)
        case .floating:
            let h = min(height, safe.height-12)
            let x = min(max(origin.x, safe.minX+4), safe.maxX-width-4)
            let y = min(max(origin.y, safe.minY+4), safe.maxY-h-4)
            return CGRect(x: x, y: y, width: width, height: h)
        }
    }
    /// Room a docked panel takes from the model on each side.
    func insets(width: CGFloat) -> (lead: CGFloat, trail: CGFloat) {
        switch side {
        case .left: (width+14, 0)
        case .right: (0, width+14)
        case .floating: (0, 0)
        }
    }

    /// Where a panel dropped at `frame` lands: within 60 pt of an edge docks.
    static func settle(_ frame: CGRect, in safe: CGRect) -> Side {
        if frame.minX < safe.minX+60 { return .left }
        if frame.maxX > safe.maxX-60 { return .right }
        return .floating
    }
    func place(_ side: Side, origin: CGPoint) {
        self.side = side
        self.origin = origin
        let d = UserDefaults.standard
        d.set(side.rawValue, forKey: key+".side")
        d.set(Double(origin.x), forKey: key+".x")
        d.set(Double(origin.y), forKey: key+".y")
    }

    @objc private func drag(_ g: UIPanGestureRecognizer) {
        guard let panel, let host = panel.superview, let safe = bounds?() else { return }
        switch g.state {
        case .began:
            dragging = true
            start = panel.frame.origin
            // Lift a docked panel to a floating size so it reads as detached.
            if side != .floating {
                let h = min(panel.frame.height, 520)
                panel.frame.size.height = h
            }
            UIView.animate(withDuration: 0.15) { panel.transform = CGAffineTransform(scaleX: 1.02, y: 1.02); panel.layer.shadowOpacity = 0.25 }
        case .changed:
            let t = g.translation(in: host)
            panel.frame.origin = CGPoint(x: start.x+t.x, y: start.y+t.y)
        default:
            dragging = false
            let landed = Self.settle(panel.frame, in: safe)
            place(landed, origin: panel.frame.origin)
            UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                panel.transform = .identity
                panel.layer.shadowOpacity = 0.13
                self.changed?()
                host.layoutIfNeeded()
            }
        }
    }
}

extension PanelDock {
    /// One placement for every Boss/Cut-Extrude PropertyManager.
    static let property = PanelDock(key: "property")
}
