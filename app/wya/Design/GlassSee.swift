import SwiftUI
import UIKit

/// CLEAR GLASS THAT STAYS LIGHT: Apple's clear Liquid Glass, except with Reduce Transparency or Increase Contrast on (the
/// same dark tint under both, 3 Dec), where iOS draws clear
/// glass as a dark solid tint (the whole Regions list, the card's buttons and book, the water and the head's circles went
/// slate blue with the black words unreadable, 3 Dec); there the regular glass, which iOS draws light and solid. Read
/// each time a view draws, so a change in Settings shows at the next redraw.
extension Glass {
    @MainActor static var see: Glass { UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled ? .regular : .clear }
}
