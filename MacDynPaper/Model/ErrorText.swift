import Foundation
import MacDynPaperKit

/// Localized, user-facing texts for engine errors.
enum ErrorText {
    static func describe(_ error: Error) -> String {
        switch error {
        case Importer.ImportError.noDynamicMetadata:
            return String(localized: "This file is not a dynamic wallpaper. Create a new empty wallpaper and add the images instead.")
        case Importer.ImportError.indexOutOfRange:
            return String(localized: "The metadata of this file refers to images that do not exist.")
        case Importer.ImportError.tooFewImages, WallpaperUpdater.UpdateError.tooFewImages:
            return String(localized: "A dynamic wallpaper needs at least two images.")
        case HEICReader.ReadError.cannotOpen(let url):
            return String(localized: "“\(url.lastPathComponent)” cannot be read as an image.")
        case ProjectBundle.BundleError.unreadable(let name):
            return String(localized: "“\(name)” is damaged or was exported by a newer version of MacDynPaper.")
        case ProjectStore.StoreError.unreadableImage(let name):
            return String(localized: "“\(name)” cannot be read as an image.")
        case WallpaperUpdater.UpdateError.unsupportedDay:
            return String(localized: "The sun’s path at this location is too flat today. The wallpaper stays unchanged.")
        case WallpaperUpdater.UpdateError.notBuilt:
            return String(localized: "The wallpaper has not been built yet.")
        case PhaseRules.EditError.tooClose:
            return String(localized: "Another image already appears within 5 minutes of this time.")
        case PhaseRules.EditError.outsideDay:
            return String(localized: "This time is not part of today’s solar day.")
        case PhaseRules.EditError.unsupportedDay:
            return String(localized: "The sun’s path at this location is too flat today. The wallpaper stays unchanged.")
        default:
            return error.localizedDescription
        }
    }
}
