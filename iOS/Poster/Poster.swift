import ExtensionFoundation
import ExtensionKit
import MacDynPaperKit
import PosterKit
import RenderPause
import UIKit

/// The wallpaper on the lock and home screen.
///
/// This target looks badly configured, but must stay so: never optimized, Swift 5, and with search paths of
/// its own. POSTERKIT.md §3 says why.
///
/// It sleeps whenever it can, and nothing wakes it: it looks for the due image when the screen goes on,
/// when an app closes, and at every start. If the next change comes while somebody is looking, it is on the
/// screen already and appears by itself (``WallpaperView``).
///
/// While the iPhone is locked, nothing changes. iOS then shows its own still image of the poster and ends
/// the poster itself as soon as the screen goes on, because only Apple's wallpapers may draw there
/// (POSTERKIT.md §8). So the poster asks for a new still image whenever that one is old.
///
/// `nextWakeDate` would wake it for every change, but does harm: iOS then throws away its still images and
/// only takes a new one of what is visible. From the home screen or in the dark there is none for the lock
/// screen afterwards, and the locked iPhone shows a plain colour.
final class Renderer: NSObject, PRRenderingDelegate {
    private var presenter: WallpaperPresenter?
    private var last: Surroundings?
    private var choice: Choice.Tracker?
    /// The screen just went on, or the poster just started.
    private var isSettling = false
    private weak var renderer: PRRenderer?
    private var stillRequest: Timer?
    /// The image on the still image for the lock screen, as far as this instance knows.
    private var stillNumber: Int?

    func renderer(_ renderer: PRRenderer, didInitializeWithEnvironment environment: Any) {
        let now = Surroundings(environment, renderer: renderer)
        last = now
        self.renderer = renderer
        let choice = Choice.Tracker(environment)
        self.choice = choice
        let presenter = WallpaperPresenter(view: .fill(renderer.backgroundView), wallpaper: choice.id)
        self.presenter = presenter
        let isLive = !now.isSnapshot && !now.isPreview
        presenter.refresh(isLive ? .started : .snapshot, dimmed: now.isDimmed, note: now.details)
        if isLive, !now.isDimmed {
            settle()
            hurryStill()
        }
    }

    /// During a transition this comes with every frame, so it only reacts to the edges.
    func renderer(_ renderer: PRRenderer, didUpdateEnvironment environment: Any, withTransition transition: Any?) {
        let now = Surroundings(environment, renderer: renderer), before = last ?? now
        last = now
        guard let presenter, !now.isSnapshot else { return }

        // The instance on screen stays the same when the editor saves another choice.
        if choice?.update(environment) == true {
            presenter.wallpaperID = choice?.id
            return refresh(.chosen, dimmed: now.isDimmed)
        }
        if now.isDimmed && !before.isDimmed || now.isCovered && !before.isCovered { presenter.finish() }
        if now.isDimmed {
            if !before.isDimmed { presenter.note(.screenOff, dimmed: true, note: now.details) }
            return
        }
        if before.isDimmed {
            presenter.note(.screenOn, dimmed: false)
            return settle(refreshing: true)
        }
        if now.isCovered {
            if !before.isCovered { presenter.note(.covered, dimmed: false) }
            return
        }
        guard !isSettling else { return }
        if now.isLockScreen, !before.isLockScreen { requestStillIfOld() }
        if before.isCovered {
            refresh(.uncovered)
        } else if let due = presenter.nextAttempt, due <= Date() {
            refresh(.overdue, fading: true)
        } else {
            return
        }
        giveSignOfLife()
    }

    /// Shows the due image and prepares for the next one.
    private func refresh(_ kind: PosterEvent.Kind, dimmed: Bool = false, fading: Bool = false) {
        guard let presenter else { return }
        if presenter.refresh(kind, dimmed: dimmed, fading: fading) {
            requestStill(after: fading ? WallpaperView.fadeDuration : 0)
        } else {
            requestStillIfOld()
        }
        if !dimmed { presenter.prepareNext() }
    }

    /// iOS only takes the one for the lock screen while that is visible, unlocked and at rest for about a second.
    /// If it was too short last time, this is the next chance.
    private func requestStillIfOld() {
        if let last, last.isLockScreen, stillNumber != presenter?.shownNumber { requestStill(after: 0) }
    }

    /// Asks iOS for new still images. It keeps the old ones until it has them (POSTERKIT.md §8).
    private func requestStill(after delay: TimeInterval, note: String? = nil) {
        stillRequest?.invalidate()
        stillRequest = .scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, let renderer, let last, !last.isDimmed, renderer.responds(to: #selector(PRRenderer.noteContentSignificantlyChanged)) else { return }
            renderer.noteContentSignificantlyChanged()
            presenter?.note(.stillRequested, note: [note, last.details].compactMap { $0 }.joined(separator: ", "))
        }
    }

    /// Right after the start, the iPhone may just have been unlocked. Then every moment counts: with the swipe to
    /// the home screen, the chance for the still image is gone. So this asks as soon as it is clear that iOS
    /// lets the poster live, and as soon as iOS is ready to take the image.
    private func hurryStill() {
        let start = Date()
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            let time = Date().timeIntervalSince(start)
            guard let self, let renderer, let last, last.isLockScreen, !last.isDimmed, time < 1 else { return timer.invalidate() }
            guard time >= 0.25, IDPEndRenderPause(renderer) else { return }
            timer.invalidate()
            requestStill(after: 0, note: "pause ended after \(Int(time * 1000)) ms")
        }
    }

    /// If the iPhone is locked, iOS ends the poster within a tenth of a second. What must not be cut short,
    /// or might flash up before iOS shows its still image, waits until that is over.
    private func settle(refreshing: Bool = false) {
        guard !isSettling else { return }
        isSettling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            isSettling = false
            guard let last, !last.isDimmed else { return }
            if refreshing {
                refresh(.screenOn, fading: !last.isCovered)
            } else {
                // Unless it was quicker.
                if stillRequest == nil { requestStillIfOld() }
                presenter?.prepareNext()
            }
            giveSignOfLife()
        }
    }

    private func giveSignOfLife() {
        guard let presenter else { return }
        // iOS calls the delegate on the main thread.
        MainActor.assumeIsolated { SignOfLife.give(presenter) }
    }

    @objc(renderer:failedToSnapshotWithError:handle:)
    func snapshotFailed(_ renderer: PRRenderer, error: Any, handle: Any) {
        presenter?.note(.snapshotFailed, error: "\(error)")
    }

    @objc(renderer:completedSnapshotForHandle:)
    func snapshotDone(_ renderer: PRRenderer, handle: Any) {
        if let last, last.isLockScreen, !last.isDimmed { stillNumber = presenter?.shownNumber }
        // Tells which image iOS now keeps, and for which screen.
        presenter?.note(.snapshotDone, note: last?.details)
    }

    func rendererDidInvalidate(_ renderer: PRRenderer) {
        guard let presenter else { return }
        presenter.note(.ended)
        // Changes nothing for still images: they never gave a sign of life.
        MainActor.assumeIsolated { SignOfLife.end(presenter) }
    }
}

/// The editor of iOS. Every wallpaper is a look: swipe sideways to choose. iOS asks for the looks
/// whenever the editor opens, so it always offers what is in the app.
final class Editor: NSObject, PREditingDelegate {
    private var presenters: [String: WallpaperPresenter] = [:]
    private var chosen: UUID?
    private var lookCount = 1
    /// iOS asks for the views of all looks at once. An image needs about 14 MB, and iOS ends an
    /// extension that needs too much, so with more wallpapers than this the images get coarser.
    private static let fullSizeLooks = 4.0

    func editor(_ editor: PREditor, didInitializeWithEnvironment environment: Any) { chosen = Choice.load(from: environment) }
    func editor(_ editor: PREditor, didUpdateEnvironment environment: Any, withTransition transition: Any?) {}

    func looks(for editor: PREditor) -> [PREditingLook] {
        let looks = PosterStore.shared()?.wallpapers().map {
            PREditingLook(identifier: $0.project.id.uuidString, displayName: $0.project.name)
        } ?? []
        lookCount = max(looks.count, 1)
        // Never none: iOS expects at least one.
        return looks.isEmpty ? [PREditingLook(identifier: "none", displayName: "iDynPaper")] : looks
    }

    @objc(initialLookIdentifierForEditor:)
    func initialLookIdentifier(for editor: PREditor) -> String? {
        guard let store = PosterStore.shared(), let settings = try? store.loadSettings() else { return nil }
        return (try? store.wallpaper(chosen: chosen, settings))?.project.id.uuidString
    }

    func editor(_ editor: PREditor, populateViews views: Any, for look: PREditingLook) {
        let object = views as? NSObject
        let view = object?.responds(to: NSSelectorFromString("backgroundView")) == true
            ? object?.value(forKey: "backgroundView") as? UIView
            : (views as? [AnyHashable: UIView])?.values.first
        guard let view, look.responds(to: NSSelectorFromString("identifier")),
              let id = look.value(forKey: "identifier") as? String else { return }
        let presenter = WallpaperPresenter(view: .fill(view), wallpaper: UUID(uuidString: id),
                                           scale: min(1, (Self.fullSizeLooks / Double(lookCount)).squareRoot()))
        presenter.refresh(.editor, dimmed: false)
        presenters[id] = presenter
    }

    func editor(_ editor: PREditor, finalizeWithCompletion completion: @escaping () -> Void) {
        presenters.values.first?.note(.editor, note: "chosen: " + Choice.save(from: editor))
        completion()
    }

    func editorDidInvalidate(_ editor: PREditor) { presenters = [:] }
}

final class Updater: NSObject, PRUpdatingDelegate {
    func update(_ descriptors: [PRPosterDescriptor], with info: PRUpdatingSessionInfo?,
                completion: @escaping ([PRPosterDescriptor]?, (any Error)?) -> Void) { completion(descriptors, nil) }
    func updateConfiguration(_ configuration: Any, with info: PRUpdatingSessionInfo?,
                             completion: @escaping (Any?, (any Error)?) -> Void) { completion(configuration, nil) }
}

@main struct Poster: _AppExtension {
    init() {
        WallpaperPresenter.noteProcess(BootIdentifier.repair())
        SignOfLife.register()
    }

    var body: PRProviderConfiguration<[_AnySceneConfiguration]> {
        PRProviderConfiguration(updatingDelegate: Updater()) {
            [_AnySceneConfiguration(erasing: PRRenderingConfiguration { Renderer() }),
             _AnySceneConfiguration(erasing: PREditingConfiguration { Editor() })]
        }
    }
}
