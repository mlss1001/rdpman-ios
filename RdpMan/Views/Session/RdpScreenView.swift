import SwiftUI
import UIKit

/// 显示远程桌面画面并处理触控：
/// - 直接触摸模式：单指点按 = 左键，拖动 = 移动，双指拖动 = 滚轮，两指轻点/长按 = 右键。
/// - 触控板模式：单指拖动移动指针，轻点 = 左键，两指拖动 = 滚轮，两指轻点 = 右键。
struct RdpScreenView: UIViewRepresentable {
    @ObservedObject var model: SessionViewModel
    var touchpadMode: Bool

    func makeUIView(context: Context) -> RdpTouchView {
        let view = RdpTouchView()
        view.backgroundColor = .black
        view.isMultipleTouchEnabled = true
        view.layer.contentsGravity = .resizeAspect
        view.layer.magnificationFilter = .linear
        view.layer.minificationFilter = .linear
        view.layer.backgroundColor = UIColor.black.cgColor
        view.onPointerMove = { [weak model] x, y in
            model?.pointerMove(x: x, y: y)
        }
        view.onButton = { [weak model] x, y, button, down in
            model?.pointerButton(x: x, y: y, button: button, down: down)
        }
        view.onClick = { [weak model] x, y, button in
            model?.click(at: x, y: y, button: button)
        }
        view.onWheel = { [weak model] x, y, delta in
            model?.pointerWheel(x: x, y: y, delta: delta)
        }
        return view
    }

    func updateUIView(_ uiView: RdpTouchView, context: Context) {
        uiView.touchpadMode = touchpadMode
        let w = max(model.remoteWidth, 1)
        let h = max(model.remoteHeight, 1)
        if Int(uiView.remoteSize.width) != w || Int(uiView.remoteSize.height) != h {
            uiView.remoteSize = CGSize(width: w, height: h)
        }
        uiView.layer.contents = model.image
    }
}

final class RdpTouchView: UIView {
    var onPointerMove: ((Int, Int) -> Void)?
    var onButton: ((Int, Int, RdpMouseButton, Bool) -> Void)?
    var onClick: ((Int, Int, RdpMouseButton) -> Void)?
    var onWheel: ((Int, Int, Int) -> Void)?

    var touchpadMode = false
    var remoteSize = CGSize(width: 1280, height: 720) {
        didSet {
            if cursor.x >= remoteSize.width || cursor.y >= remoteSize.height || cursor == .zero {
                cursor = defaultCursor()
            }
        }
    }

    private var cursor = CGPoint(x: 640, y: 360)
    private var trackingTouch: UITouch?
    private var lastLocation: CGPoint = .zero
    private var movedDistance: CGFloat = 0
    private var leftDown = false
    private var scrollAccum: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupGestures()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupGestures()
    }

    private func setupGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        addGestureRecognizer(pan)

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.cancelsTouchesInView = false
        addGestureRecognizer(twoFingerTap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        longPress.numberOfTouchesRequired = 1
        addGestureRecognizer(longPress)
    }

    private var defaultCursor: CGPoint {
        CGPoint(x: remoteSize.width / 2, y: remoteSize.height / 2)
    }

    private func remotePoint(_ p: CGPoint) -> (Int, Int) {
        let rw = max(remoteSize.width, 1)
        let rh = max(remoteSize.height, 1)
        guard bounds.width > 0, bounds.height > 0 else { return (0, 0) }
        let scale = min(bounds.width / rw, bounds.height / rh)
        guard scale > 0 else { return (0, 0) }
        let drawW = rw * scale
        let drawH = rh * scale
        let ox = (bounds.width - drawW) / 2
        let oy = (bounds.height - drawH) / 2
        let x = (p.x - ox) / scale
        let y = (p.y - oy) / scale
        return (Int(min(max(x, 0), rw - 1)), Int(min(max(y, 0), rh - 1)))
    }

    private func clampCursor(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: min(max(x, 0), max(remoteSize.width - 1, 0)),
                y: min(max(y, 0), max(remoteSize.height - 1, 0)))
    }

    private func releaseLeftIfNeeded() {
        guard leftDown else { return }
        leftDown = false
        trackingTouch = nil
        onButton?(Int(cursor.x), Int(cursor.y), .left, false)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let total = event?.allTouches?.count ?? touches.count
        if total > 1 {
            releaseLeftIfNeeded()
            return
        }
        guard let touch = touches.first else { return }
        trackingTouch = touch
        let loc = touch.location(in: self)
        lastLocation = loc
        movedDistance = 0
        if touchpadMode {
            return
        }
        let p = remotePoint(loc)
        cursor = CGPoint(x: p.0, y: p.1)
        onPointerMove?(p.0, p.1)
        leftDown = true
        onButton?(p.0, p.1, .left, true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackingTouch, touches.contains(touch) else { return }
        let loc = touch.location(in: self)
        if touchpadMode {
            let dx = loc.x - lastLocation.x
            let dy = loc.y - lastLocation.y
            lastLocation = loc
            movedDistance += abs(dx) + abs(dy)
            let next = clampCursor(cursor.x + dx * 1.6, cursor.y + dy * 1.6)
            if next != cursor {
                cursor = next
                onPointerMove?(Int(cursor.x), Int(cursor.y))
            }
        } else {
            movedDistance += abs(loc.x - lastLocation.x) + abs(loc.y - lastLocation.y)
            lastLocation = loc
            let p = remotePoint(loc)
            cursor = CGPoint(x: p.0, y: p.1)
            onPointerMove?(p.0, p.1)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackingTouch, touches.contains(touch) else { return }
        trackingTouch = nil
        if touchpadMode {
            if movedDistance < 6 {
                onClick?(Int(cursor.x), Int(cursor.y), .left)
            }
        } else if leftDown {
            leftDown = false
            onButton?(Int(cursor.x), Int(cursor.y), .left, false)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        releaseLeftIfNeeded()
    }

    @objc private func handleScroll(_ g: UIPanGestureRecognizer) {
        let pos: (Int, Int)
        if touchpadMode {
            pos = (Int(cursor.x), Int(cursor.y))
        } else {
            pos = remotePoint(g.location(in: self))
        }
        switch g.state {
        case .began:
            scrollAccum = 0
            if !touchpadMode { releaseLeftIfNeeded() }
        case .changed:
            let tr = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            scrollAccum += tr.y
            while scrollAccum >= 18 {
                scrollAccum -= 18
                onWheel?(pos.0, pos.1, -120)
            }
            while scrollAccum <= -18 {
                scrollAccum += 18
                onWheel?(pos.0, pos.1, 120)
            }
        default:
            scrollAccum = 0
        }
    }

    @objc private func handleTwoFingerTap(_ g: UITapGestureRecognizer) {
        if g.state != .ended { return }
        let pos: (Int, Int) = touchpadMode ? (Int(cursor.x), Int(cursor.y)) : remotePoint(g.location(in: self))
        onClick?(pos.0, pos.1, .right)
    }

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        if g.state != .began { return }
        if !touchpadMode { releaseLeftIfNeeded() }
        let pos: (Int, Int) = touchpadMode ? (Int(cursor.x), Int(cursor.y)) : remotePoint(g.location(in: self))
        onClick?(pos.0, pos.1, .right)
    }
}
