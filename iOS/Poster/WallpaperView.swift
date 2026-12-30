import UIKit

/// A still image, and optionally a few lines about it.
///
/// iOS suspends the poster a few seconds after the last event but goes on drawing its layers. So the
/// only animation here is finite and carries its end with it: the new image is there at once, and
/// fades in on top of the old one (POSTERKIT.md §5). For the same reason the next image can be put on
/// top in advance, with a fade that only begins when the image is due.
final class WallpaperView: UIView {
    static let fadeDuration: CFTimeInterval = 2.5

    private var page: Page?
    private var upcoming: Page?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows `image`, or if `nil` only the text.
    func show(_ image: CGImage?, details: String?, fading: Bool) {
        discardNext()
        turn(to: add(image, details), fading: fading)
    }

    func show(details text: String?) { page?.show(details: text) }

    /// Fades to `image` after `delay`, even if the process sleeps by then.
    func prepare(_ image: CGImage, details: String?, in delay: TimeInterval, fading: Bool) {
        discardNext()
        let page = add(image, details)
        page.fadeIn(after: delay, duration: fading ? Self.fadeDuration : 0.01)
        upcoming = page
    }

    /// The prepared image is due and becomes the current one.
    func turnToNext() {
        guard let upcoming else { return }
        self.upcoming = nil
        turn(to: upcoming, fading: nil)
    }

    func discardNext() {
        upcoming?.removeFromSuperview()
        upcoming = nil
    }

    /// Jumps to the end of a running fade.
    func finishFade() {
        page?.layer.removeAnimation(forKey: "fade")
        removeOldPages()
    }

    private func add(_ image: CGImage?, _ details: String?) -> Page {
        let page = Page(frame: bounds, image: image)
        page.show(details: details)
        addSubview(page)
        return page
    }

    /// `fading` is `nil` if the page already has its fade.
    private func turn(to page: Page, fading: Bool?) {
        let isFirst = self.page == nil
        self.page = page
        if fading == true, !isFirst { page.fadeIn(after: 0, duration: Self.fadeDuration) }
        if fading == false || isFirst { removeOldPages() }
    }

    /// Those under a fading page stay until ``finishFade()`` or the next image, as the process may sleep when the fade ends.
    private func removeOldPages() {
        subviews.filter { $0 !== page && $0 !== upcoming }.forEach { $0.removeFromSuperview() }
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
}

private final class Page: UIView {
    private let details = UILabel()

    init(frame: CGRect, image: CGImage?) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        layer.contents = image
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        details.numberOfLines = 0
        details.textAlignment = .center
        details.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        details.textColor = .white
        details.shadowColor = .black
        details.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(details)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        details.frame = CGRect(x: 24, y: bounds.height * 0.5, width: max(0, bounds.width - 48), height: 120)
    }

    func show(details text: String?) {
        details.text = text
        details.isHidden = text == nil
    }

    /// Stays invisible until then.
    func fadeIn(after delay: TimeInterval, duration: CFTimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        fade.duration = duration
        fade.fillMode = .backwards
        fade.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        layer.add(fade, forKey: "fade")
    }
}
