import SwiftUI

struct EqualizerView: View {
    let isAnimating: Bool
    @State private var phase = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(Color.accentColor)
                    .frame(
                        width: 3,
                        height: phase
                            ? [7, 17, 11, 15][index]
                            : [15, 8, 17, 6][index]
                    )
            }
        }
        .onAppear {
            guard isAnimating else { return }
            withAnimation(
                .easeInOut(duration: 0.42)
                    .repeatForever(autoreverses: true)
            ) {
                phase.toggle()
            }
        }
    }
}
