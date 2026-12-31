import AppKit
import SwiftUI

/// One vector master for the product, the illustrated guides and the web.
/// Render as a template so the mark also follows the system's dark appearance.
struct PaneFlowWordmark: View {
  let width: CGFloat
  private static let mark: NSImage? = {
    guard let url = Bundle.main.url(forResource: "Wordmark", withExtension: "svg"),
      let image = NSImage(contentsOf: url)
    else { return nil }
    image.isTemplate = true
    return image
  }()
  var body: some View {
    Group {
      if let mark = Self.mark {
        Image(nsImage: mark).renderingMode(.template).resizable().interpolation(.high)
      } else {
        Text("PANEFLOW").font(.system(size: width / 7.6, weight: .heavy, design: .rounded))
          .lineLimit(1).minimumScaleFactor(0.7)
      }
    }.frame(width: width, height: width * 80 / 713).foregroundStyle(.primary)
      .accessibilityLabel("PaneFlow")
  }
}
