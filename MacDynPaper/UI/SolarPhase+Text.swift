import MacDynPaperKit
import SwiftUI

/// Names of a phase for the image list and the preview.
extension SolarPhase {
    var bandText: String {
        switch band {
        case .night: String(localized: "Night")
        case .twilight: String(localized: "Twilight")
        case .day: String(localized: "Day")
        }
    }

    var halfText: String {
        switch level {
        case 90: String(localized: "Sun at its highest")
        case -90: String(localized: "Sun at its lowest")
        default: half == .rising ? String(localized: "Sun rising") : String(localized: "Sun setting")
        }
    }
}
