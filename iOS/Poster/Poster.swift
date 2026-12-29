import ExtensionFoundation
import ExtensionKit
import MacDynPaperKit
import PosterKit
import UIKit

/// The wallpaper on the lock and home screen.
///
/// This target looks badly configured, but must stay so: never optimized, Swift 5, and with search paths of
/// its own. POSTERKIT.md §3 says why.
///
/// It sleeps whenever it can, and nothing wakes it: it looks for the due image when the screen goes on,
/// when an app closes, and at every start. While the iPhone is locked, nothing changes. iOS then shows
/// its own still image of the poster and ends the poster itself as soon as the screen goes on, because
/// only Apple's wallpapers may draw there (POSTERKIT.md §8).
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

    func renderer(_ renderer: PRRenderer, didInitializeWithEnvironment environment: Any) {
        let now = Surroundings(environment, renderer: renderer)
        last = now
        let choice = Choice.Tracker(environment)
        self.choice = choice
        let presenter = WallpaperPresenter(view: .fill(renderer.backgroundView), wallpaper: choice.id)
        self.presenter = presenter
        let isLive = !now.isSnapshot && !now.isPreview
        presenter.refresh(isLive ? .started : .snapshot, dimmed: now.isDimmed, note: now.details)
        if isLive, !now.isDimmed { settle() }
    }

    /// During a transition this comes with every frame, so it only reacts to the edges.
    func renderer(_ renderer: PRRenderer, didUpdateEnvironment environment: Any, withTransition transition: Any?) {
        let now = Surroundings(environment, renderer: renderer), before = last ?? now
        last = now
        guard let presenter, !now.isSnapshot else { return }

        // The instance on screen stays the same when the editor saves another choice.
        if choice?.update(environment) == true {
            presenter.wallpaperID = choice?.id
            return presenter.refresh(.chosen, dimmed: now.isDimmed)
        }
        if now.isDimmed && !before.isDimmed || now.isCovered && !before.isCovered { presenter.finishFade() }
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
        if before.isCovered {
            presenter.refresh(.uncovered, dimmed: false)
        } else if let due = presenter.nextAttempt, due <= Date() {
            presenter.refresh(.overdue, dimmed: false, fading: true)
        } else {
            return
        }
        giveSignOfLife()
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
            if refreshing { presenter?.refresh(.screenOn, dimmed: false, fading: !last.isCovered) }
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
