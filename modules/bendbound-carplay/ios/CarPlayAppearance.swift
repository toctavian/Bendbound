import UIKit

// Supplied by src/theme.ts; legacy cached libraries retain Bendbound defaults.
struct CarPlayAppearance: Equatable {
  let values: [String: String]
  init(_ values: [String: String]?) { self.values = values ?? [:] }
  var surface: UIColor { color("charcoal", fallback: 0x17181b) }
  var canvas: UIColor { color("canvas", fallback: 0x111214) }
  var muted: UIColor { color("muted", fallback: 0x9b9ea4) }
  var action: UIColor { color("action", fallback: 0x149ed0) }
  private func color(_ key: String, fallback: UInt32) -> UIColor {
    let hex = values[key] ?? ""
    let number = hex.count == 7 && hex.first == "#" ? UInt32(hex.dropFirst(), radix: 16) ?? fallback : fallback
    return UIColor(red: CGFloat((number >> 16) & 255) / 255, green: CGFloat((number >> 8) & 255) / 255, blue: CGFloat(number & 255) / 255, alpha: 1)
  }
  @MainActor func routeThumbnail(_ route: CarPlayRoute, color: UIColor) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { _ in
      canvas.setFill(); UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 64, height: 64), cornerRadius: 12).fill()
      let latitude = route.route[0].latitude * .pi / 180
      let points = route.route.map { CGPoint(x: $0.longitude * cos(latitude), y: -$0.latitude) }
      let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
      let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
      let scale = 44 / max(maxX - minX, maxY - minY, 0.000001)
      let path = UIBezierPath()
      for (i, p) in points.enumerated() {
        let point = CGPoint(x: 32 + (p.x - (minX + maxX) / 2) * scale, y: 32 + (p.y - (minY + maxY) / 2) * scale)
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
      }
      path.lineCapStyle = .round; path.lineJoinStyle = .round
      UIColor.white.setStroke(); path.lineWidth = 5; path.stroke()
      color.setStroke(); path.lineWidth = 3; path.stroke()
    }
  }
  @MainActor func marker(text: String?, symbol: String?, fill: UIColor, size: CGFloat) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
      let circle = UIBezierPath(ovalIn: CGRect(x: 1.5, y: 1.5, width: size - 3, height: size - 3))
      fill.setFill(); circle.fill(); UIColor.white.setStroke(); circle.lineWidth = 3; circle.stroke()
      if let symbol, let image = UIImage(systemName: symbol)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
        image.draw(in: CGRect(x: size * 0.28, y: size * 0.28, width: size * 0.44, height: size * 0.44))
      } else if let text {
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size * 0.38, weight: .heavy), .foregroundColor: UIColor.white]
        let measured = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: CGPoint(x: (size - measured.width) / 2, y: (size - measured.height) / 2), withAttributes: attributes)
      }
    }
  }
}
