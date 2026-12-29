import UIKit

/// A still image, and optionally a few lines about it.
///
/// iOS suspends the poster a few seconds after the last event but goes on drawing its layers. So the
/// only animation here is finite and carries its end with it: the layer has the new image at once,
/// and a cross-fade from the old one runs on top (POSTERKIT.md §5).
final class WallpaperView: UIView {
    static let fadeDuration: CFTimeInterval = 2.5

    private let picture = CALayer()
    private let details = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        picture.contentsGravity = .resizeAspectFill
        layer.addSublayer(picture)
        details.numberOfLines = 0
        details.textAlignment = .center
        details.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        details.textColor = .white
        details.shadowColor = .black
        details.shadowOffset = CGSize(width: 0, height: 1)
        details.isHidden = true
        addSubview(details)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        withoutActions {
            picture.frame = bounds
            details.frame = CGRect(x: 24, y: bounds.height * 0.5, width: max(0, bounds.width - 48), height: 120)
        }
    }

    func show(_ image: CGImage, fading: Bool) {
        withoutActions {
            let old = picture.presentation()?.contents ?? picture.contents
            picture.removeAnimation(forKey: "fade")
            picture.contents = image
            guard fading, let old else { return }
            let fade = CABasicAnimation(keyPath: "contents")
            fade.fromValue = old
            fade.toValue = image
            fade.duration = Self.fadeDuration
            fade.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            picture.add(fade, forKey: "fade")
        }
    }

    /// Jumps to the end of a running cross-fade.
    func finishFade() { picture.removeAnimation(forKey: "fade") }

    func show(details text: String?) {
        details.text = text
        details.isHidden = text == nil
    }

    /// Animating is allowed neither with Reduce Motion nor in Low Power Mode.
    static var mayFade: Bool { !UIAccessibility.isReduceMotionEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// Fills `view` with a new wallpaper view.
    static func fill(_ view: UIView) -> WallpaperView {
        view.subviews.filter { $0 is WallpaperView }.forEach { $0.removeFromSuperview() }
        let wallpaper = WallpaperView(frame: view.bounds)
        wallpaper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(wallpaper)
        return wallpaper
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
