import CoreImage.CIFilterBuiltins
import SwiftUI

enum SyncMacColors {
  static let skyTop = Color(red: 0.804, green: 0.902, blue: 0.941)
  static let skyMist = Color(red: 0.918, green: 0.957, blue: 0.949)
  static let deepPine = Color(red: 0.157, green: 0.235, blue: 0.243)
  static let deepPineCard = Color(red: 0.196, green: 0.290, blue: 0.298)
  static let sheetWhite = Color(red: 0.965, green: 0.973, blue: 0.969)
  static let pureWhite = Color.white

  static let mintPrimary = Color(red: 0.518, green: 0.765, blue: 0.545)
  static let mintDark = Color(red: 0.310, green: 0.557, blue: 0.341)
  static let pastelSky = Color(red: 0.635, green: 0.812, blue: 0.863)
  static let pastelSage = Color(red: 0.608, green: 0.788, blue: 0.616)
  static let pastelCoral = Color(red: 0.933, green: 0.608, blue: 0.549)
  static let amberSoft = Color(red: 0.961, green: 0.620, blue: 0.043)
  static let amberBg = Color(red: 1.0, green: 0.957, blue: 0.898)
  static let roseSoft = Color(red: 0.882, green: 0.114, blue: 0.282)

  static let inkDark = Color(red: 0.114, green: 0.180, blue: 0.188)
  static let inkSecondary = Color(red: 0.376, green: 0.455, blue: 0.463)
  static let linkTeal = Color(red: 0.129, green: 0.404, blue: 0.471)
  static let borderLight = Color(red: 0.886, green: 0.910, blue: 0.906)
}

struct MacScenicHeaderHero: View {
  let eyebrow: String
  let headline: String
  let activeDot: Bool
  let onToggleQr: () -> Void

  var body: some View {
    ZStack(alignment: .top) {
      Canvas { ctx, size in
        let w = size.width
        let h = size.height

        // Sky gradient
        let skyRect = CGRect(x: 0, y: 0, width: w, height: h * 0.72)
        ctx.fill(
          Path(skyRect),
          with: .linearGradient(
            Gradient(colors: [
              SyncMacColors.skyTop,
              SyncMacColors.skyMist,
              Color(red: 0.835, green: 0.882, blue: 0.851),
            ]),
            startPoint: .zero,
            endPoint: CGPoint(x: 0, y: h * 0.72)
          )
        )

        // Warm sun
        let sunR = w * 0.068
        let sunCenter = CGPoint(x: w * 0.58, y: h * 0.42)
        ctx.fill(
          Path(ellipseIn: CGRect(x: sunCenter.x - sunR, y: sunCenter.y - sunR, width: sunR * 2, height: sunR * 2)),
          with: .color(Color(red: 0.992, green: 0.984, blue: 0.957).opacity(0.88))
        )

        // Distant ochre mountain ridge
        var backMountain = Path()
        backMountain.move(to: CGPoint(x: 0, y: h * 0.68))
        backMountain.addLine(to: CGPoint(x: w * 0.18, y: h * 0.50))
        backMountain.addLine(to: CGPoint(x: w * 0.36, y: h * 0.60))
        backMountain.addLine(to: CGPoint(x: w * 0.52, y: h * 0.46))
        backMountain.addLine(to: CGPoint(x: w * 0.73, y: h * 0.37))
        backMountain.addLine(to: CGPoint(x: w * 0.91, y: h * 0.53))
        backMountain.addLine(to: CGPoint(x: w, y: h * 0.49))
        backMountain.addLine(to: CGPoint(x: w, y: h))
        backMountain.addLine(to: CGPoint(x: 0, y: h))
        backMountain.closeSubpath()
        ctx.fill(backMountain, with: .color(Color(red: 0.710, green: 0.663, blue: 0.549)))

        // Mid sage ridge
        var midRidge = Path()
        midRidge.move(to: CGPoint(x: 0, y: h * 0.63))
        midRidge.addLine(to: CGPoint(x: w * 0.16, y: h * 0.56))
        midRidge.addLine(to: CGPoint(x: w * 0.37, y: h * 0.68))
        midRidge.addLine(to: CGPoint(x: w * 0.65, y: h * 0.61))
        midRidge.addLine(to: CGPoint(x: w * 0.87, y: h * 0.55))
        midRidge.addLine(to: CGPoint(x: w, y: h * 0.60))
        midRidge.addLine(to: CGPoint(x: w, y: h))
        midRidge.addLine(to: CGPoint(x: 0, y: h))
        midRidge.closeSubpath()
        ctx.fill(midRidge, with: .color(Color(red: 0.490, green: 0.576, blue: 0.518)))

        // Lake band
        ctx.fill(
          Path(CGRect(x: 0, y: h * 0.72, width: w, height: h * 0.13)),
          with: .color(Color(red: 0.686, green: 0.769, blue: 0.737))
        )
        ctx.fill(
          Path(ellipseIn: CGRect(x: w * 0.35, y: h * 0.745, width: w * 0.42, height: h * 0.04)),
          with: .color(Color(red: 0.855, green: 0.902, blue: 0.878))
        )

        // Foreground deep pine bank
        var fg = Path()
        fg.move(to: CGPoint(x: 0, y: h * 0.79))
        fg.addQuadCurve(to: CGPoint(x: w * 0.56, y: h * 0.81), control: CGPoint(x: w * 0.28, y: h * 0.85))
        fg.addQuadCurve(to: CGPoint(x: w, y: h * 0.84), control: CGPoint(x: w * 0.82, y: h * 0.78))
        fg.addLine(to: CGPoint(x: w, y: h))
        fg.addLine(to: CGPoint(x: 0, y: h))
        fg.closeSubpath()
        ctx.fill(fg, with: .color(SyncMacColors.deepPine))

        // Pine trees
        let treeXs: [CGFloat] = [0.05, 0.11, 0.17, 0.23, 0.84, 0.90, 0.96]
        let treeHs: [CGFloat] = [0.28, 0.36, 0.25, 0.20, 0.20, 0.28, 0.23]
        for idx in treeXs.indices {
          let cx = w * treeXs[idx]
          let th = h * treeHs[idx]
          let baseY = h * 0.87
          let hw = w * 0.038
          var tree = Path()
          tree.move(to: CGPoint(x: cx, y: baseY - th))
          tree.addLine(to: CGPoint(x: cx + hw, y: baseY))
          tree.addLine(to: CGPoint(x: cx - hw, y: baseY))
          tree.closeSubpath()
          ctx.fill(tree, with: .color(Color(red: 0.129, green: 0.200, blue: 0.208)))
        }
      }
      .frame(height: 195)

      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 3) {
          Text(eyebrow.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.1)
            .foregroundColor(SyncMacColors.inkSecondary)
          Text(headline)
            .font(.system(size: 28, weight: .bold, design: .serif))
            .foregroundColor(SyncMacColors.inkDark)
        }
        Spacer()
        Button(action: onToggleQr) {
          ZStack(alignment: .topTrailing) {
            Circle()
              .fill(SyncMacColors.deepPine.opacity(0.62))
              .frame(width: 40, height: 40)
              .overlay(
                Image(systemName: "qrcode")
                  .font(.system(size: 17, weight: .semibold))
                  .foregroundColor(.white)
              )
            if activeDot {
              Circle()
                .fill(SyncMacColors.pastelCoral)
                .frame(width: 9, height: 9)
                .offset(x: -2, y: 2)
            }
          }
        }
        .buttonStyle(.plain)
        .help("Show / Hide Join QR Code")
      }
      .padding(.horizontal, 22)
      .padding(.top, 18)
    }
  }
}

struct MacMedallionCard<Extra: View>: View {
  let iconName: String
  let title: String
  let bodyText: String
  let actionLabel: String
  let medallionColor: Color
  let action: () -> Void
  @ViewBuilder let extra: () -> Extra

  var body: some View {
    Button(action: action) {
      ZStack(alignment: .trailing) {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
          .fill(SyncMacColors.pureWhite)
          .shadow(color: Color.black.opacity(0.10), radius: 8, x: 0, y: 3)

        // Curved coral/mint decorative medallion matching Android card
        Canvas { ctx, size in
          let center = CGPoint(x: size.width * 0.92, y: size.height * 0.5)
          let r1 = size.height * 0.55
          ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - r1, y: center.y - r1, width: r1 * 2, height: r1 * 2)),
            with: .color(medallionColor)
          )
          let r2 = size.height * 0.36
          ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - r2, y: center.y - r2, width: r2 * 2, height: r2 * 2)),
            with: .color(Color.white.opacity(0.35))
          )
          let r3 = size.height * 0.27
          ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - r3, y: center.y - r3, width: r3 * 2, height: r3 * 2)),
            with: .color(medallionColor)
          )
        }
        .frame(width: 84)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 9) {
            Circle()
              .fill(medallionColor.opacity(0.18))
              .frame(width: 28, height: 28)
              .overlay(
                Image(systemName: iconName)
                  .font(.system(size: 13, weight: .bold))
                  .foregroundColor(medallionColor)
              )
            Text(title)
              .font(.system(size: 18, weight: .bold, design: .serif))
              .foregroundColor(SyncMacColors.inkDark)
          }

          Text(bodyText)
            .font(.system(size: 12.5))
            .foregroundColor(SyncMacColors.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)

          extra()

          Text(actionLabel)
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(SyncMacColors.linkTeal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 18)
        .padding(.trailing, 74)
        .padding(.vertical, 16)
      }
    }
    .buttonStyle(.plain)
  }
}

struct MacPastelTile: View {
  let title: String
  let subtitle: String
  let iconName: String
  let containerColor: Color
  let iconTint: Color
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .fill(Color.white.opacity(0.92))
          .frame(width: 54, height: 54)
          .overlay(
            Image(systemName: iconName)
              .font(.system(size: 22, weight: .semibold))
              .foregroundColor(iconTint)
          )
        VStack(spacing: 2) {
          Text(title)
            .font(.system(size: 14.5, weight: .bold, design: .serif))
            .foregroundColor(.white)
          Text(subtitle)
            .font(.system(size: 11))
            .foregroundColor(Color.white.opacity(0.9))
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: 128)
      .background(
        RoundedRectangle(cornerRadius: 22, style: .continuous)
          .fill(containerColor)
      )
    }
    .buttonStyle(.plain)
  }
}

struct QrCodeView: View {
  let payload: String
  private let context = CIContext()
  private let filter = CIFilter.qrCodeGenerator()

  var body: some View {
    if let img = renderQr(text: payload) {
      Image(nsImage: img)
        .interpolation(.none)
        .resizable()
        .scaledToFit()
        .frame(width: 148, height: 148)
        .padding(10)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
  }

  private func renderQr(text: String) -> NSImage? {
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: cgImage, size: NSSize(width: 180, height: 180))
  }
}
