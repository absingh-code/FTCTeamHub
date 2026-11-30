import SwiftUI

struct WildCircuitsLaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        ZStack {
            Color(red: 0.045, green: 0.065, blue: 0.12).ignoresSafeArea()
            RadialGradient(colors: [Color.indigo.opacity(0.65), .clear], center: .center, startRadius: 20, endRadius: 340).ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1).frame(width: 156, height: 156)
                    Circle().trim(from: 0, to: 0.72).stroke(Color.yellow.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 156, height: 156).rotationEffect(.degrees(revealed ? 40 : -120))
                    Image("TeamHubMark").resizable().scaledToFit().frame(width: 110, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 25)).scaleEffect(revealed ? 1 : 0.86)
                }
                Text("WILD CIRCUITS").font(.system(.title2, design: .rounded).weight(.heavy)).tracking(3)
                Text("TEAM HUB  /  36611").font(.caption.monospaced().weight(.semibold)).tracking(2).foregroundStyle(.yellow)
            }.foregroundStyle(.white).opacity(revealed ? 1 : 0.35)
        }
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.65)) { revealed = true } }
    }
}
