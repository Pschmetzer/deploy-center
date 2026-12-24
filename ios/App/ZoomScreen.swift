// Deploy Center for iPhone — the picture of the Mac screen (RemoteScreenView.swift): two fingers zoom and move it, one finger
// taps and drags on the Mac. UIKit, because it keeps the two apart and gives a touch in the picture's own coordinates, so
// the zoom and the position are already counted in.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct ZoomScreen: UIViewRepresentable {
    let image: UIImage
    /// Where the finger went down and where it lifted, as fractions of the picture (a tap: both the same).
    let touched: (CGPoint, CGPoint) -> Void

    func makeUIView(context: Context) -> Box { Box(frame: .zero) }
    func updateUIView(_ box: Box, context: Context) { box.picture.image = image; box.touched = touched }

    /// A drag that knows where the finger went down (the pan itself only starts after some movement).
    final class Drag: UIPanGestureRecognizer {
        private(set) var down = CGPoint.zero
        /// A second finger came: a zoom (even when the first one already moved), so nothing is dragged on the Mac.
        private(set) var zoomed = false
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if numberOfTouches == 0, let t = touches.first { down = t.location(in: view) }
            if let view, (event.touches(for: view)?.count ?? 0) > 1 { zoomed = true }
            super.touchesBegan(touches, with: event)
        }
        override func reset() { super.reset(); zoomed = false }
    }

    final class Box: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()
        var touched: (CGPoint, CGPoint) -> Void = { _, _ in }

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self; maximumZoomScale = 5; contentInsetAdjustmentBehavior = .never
            panGestureRecognizer.minimumNumberOfTouches = 2    // one finger belongs to the Mac
            picture.contentMode = .scaleAspectFit; picture.isUserInteractionEnabled = true
            picture.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
            let drag = Drag(target: self, action: #selector(dragged))
            drag.maximumNumberOfTouches = 1
            picture.addGestureRecognizer(drag)
            addSubview(picture)
        }
        required init?(coder: NSCoder) { return nil }

        /// A new size (rotation, keyboard) lays the picture out again and keeps the zoom.
        override func layoutSubviews() {
            super.layoutSubviews()
            guard picture.bounds.size != bounds.size else { return }
            let zoom = zoomScale
            zoomScale = 1
            picture.frame = CGRect(origin: .zero, size: bounds.size); contentSize = bounds.size
            zoomScale = zoom
        }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc private func tapped(_ g: UITapGestureRecognizer) {
            guard let p = fraction(g.location(in: picture)) else { return }
            touched(p, p)
        }
        @objc private func dragged(_ g: UIPanGestureRecognizer) {
            guard g.state == .ended, let g = g as? Drag, !g.zoomed, let a = fraction(g.down), let b = fraction(g.location(in: picture)) else { return }
            touched(a, b)
        }
        private func fraction(_ p: CGPoint) -> CGPoint? {
            guard let size = picture.image?.size else { return nil }
            let fit = RemoteScreenView.fit(size, in: picture.bounds.size)
            guard fit.width > 0, fit.height > 0 else { return nil }
            return CGPoint(x: min(1, max(0, (p.x - fit.minX) / fit.width)), y: min(1, max(0, (p.y - fit.minY) / fit.height)))
        }
    }
}
