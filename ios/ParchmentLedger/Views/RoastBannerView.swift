// MARK: - Live Scrolling Roast Banner
//
// Compact parchment-ink ticker bar anchored beneath the top header for 2-4 scrolling cycles
// (default 3) when Roast Mode fires, avoiding heavy modals or layout shifts.

import SwiftUI

struct RoastBannerView: View {
    let banner: ActiveRoastBanner
    let onDismiss: () -> Void

    @State private var textWidth: CGFloat = 0
    @State private var trackWidth: CGFloat = 0
    @State private var offsetX: CGFloat = 0
    @State private var isReady: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "flame.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(LedgerColor.warmTerracotta)
                .padding(.leading, 10)

            Rectangle()
                .fill(LedgerColor.parchmentLight.opacity(0.22))
                .frame(width: 1, height: 14)

            // Keep the unwrapped scrolling Text inside `.overlay` (never a direct child of
            // ZStack/HStack) so `.fixedSize(horizontal: true)` cannot leak its full text width
            // up to the banner or root VStack/TabView.
            Color.clear
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    if abs(newWidth - trackWidth) > 0.5 {
                        trackWidth = newWidth
                    }
                }
                .overlay(alignment: .leading) {
                    Text(banner.text)
                        .font(LedgerFont.sansSm(semibold: true))
                        .tracking(0.6)
                        .foregroundStyle(LedgerColor.parchmentLight)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.width
                        } action: { newWidth in
                            if abs(newWidth - textWidth) > 0.5 {
                                textWidth = newWidth
                            }
                        }
                        .offset(x: offsetX)
                        .opacity(isReady ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .clipped()

            Button {
                LedgerHaptics.light()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(LedgerColor.parchmentLight.opacity(0.76))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .accessibilityLabel("Dismiss banner")
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: 34)
        .background(LedgerColor.inkPrimary)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LedgerColor.warmTerracotta.opacity(0.5), lineWidth: 1.0)
        )
        .shadow(color: LedgerColor.inkPrimary.opacity(0.16), radius: 6, x: 0, y: 2)
        .contentShape(Rectangle())
        .onTapGesture {
            LedgerHaptics.light()
            onDismiss()
        }
        .task(id: "\(banner.id.uuidString)_\(Int(textWidth))_\(Int(trackWidth))") {
            await runMarquee()
        }
    }

    @MainActor
    private func runMarquee() async {
        guard textWidth > 1, trackWidth > 1 else { return }

        let totalCycles = max(2, min(4, banner.cycles))
        let startX = trackWidth + 14
        let endX = -(textWidth + 14)
        let travel = startX - endX
        let duration = max(3.5, Double(travel) / 56.0)

        for _ in 0..<totalCycles {
            guard !Task.isCancelled else { return }

            var resetTx = Transaction()
            resetTx.disablesAnimations = true
            withTransaction(resetTx) {
                offsetX = startX
                isReady = true
            }

            try? await Task.sleep(nanoseconds: 50_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.linear(duration: duration)) {
                offsetX = endX
            }

            try? await Task.sleep(nanoseconds: UInt64((duration + 0.12) * 1_000_000_000))
        }
        guard !Task.isCancelled else { return }
        onDismiss()
    }
}
