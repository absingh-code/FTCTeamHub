import SwiftUI

struct WildCircuitsLaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.065, blue: 0.10).ignoresSafeArea()
            RadialGradient(colors: [Color(red: 0.12, green: 0.30, blue: 0.36), .clear], center: .center, startRadius: 15, endRadius: 280).ignoresSafeArea()
            VStack(spacing: 20) {
                ZStack {
                    Circle().strokeBorder(.white.opacity(0.08), lineWidth: 1).frame(width: 194, height: 194)
                    Circle().strokeBorder(.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [2, 8])).frame(width: 174, height: 174)
                    Circle().trim(from: 0, to: revealed ? 0.82 : 0.04)
                        .stroke(Color.mint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 174, height: 174).rotationEffect(.degrees(-90))
                    Image("TeamHubMark").resizable().scaledToFit().frame(width: 126, height: 126)
                        .clipShape(RoundedRectangle(cornerRadius: 28))
                        .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.15)) }
                        .scaleEffect(revealed ? 1 : 0.88)
                }
                VStack(spacing: 8) {
                    Text("WILD CIRCUITS").font(.system(.title2, design: .rounded).weight(.heavy)).tracking(3)
                    Text("TEAM HUB").font(.caption.weight(.semibold)).tracking(5).foregroundStyle(.mint)
                    Text("FTC / 36611").font(.caption2.monospaced()).foregroundStyle(.white.opacity(0.65))
                }.opacity(revealed ? 1 : 0)
            }.foregroundStyle(.white).padding(24)
        }
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 1.15)) { revealed = true } }
    }
}
