// MARK: - Live Scrolling Roast Banner
//
// Compact parchment-ink ticker bar anchored beneath the top header for 2-4 scrolling cycles
// (default 3) when Roast Mode fires, avoiding heavy modals or layout shifts.

import SwiftUI

private struct RoastTextWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct RoastTrackWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct RoastBannerView: View {
    let banner: ActiveRoastBanner
    let onDismiss: () -> Void

    @State private var textWidth: CGFloat = 0
    @State private var trackWidth: CGFloat = 0
    @State private var offsetX: CGFloat = 0
    @State private var animTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "flame.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(LedgerColor.warmTerracotta)
                .padding(.leading, 10)

            Rectangle()
                .fill(LedgerColor.parchmentLight.opacity(0.22))
                .frame(width: 1, height: 14)

            ZStack(alignment: .leading) {
                Color.clear
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .preference(key: RoastTrackWidthKey.self, value: geo.size.width)
                        }
                    )

                Text(banner.text)
                    .font(LedgerFont.sansSm(semibold: true))
                    .tracking(0.6)
                    .foregroundStyle(LedgerColor.parchmentLight)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .preference(key: RoastTextWidthKey.self, value: geo.size.width)
                        }
                    )
                    .offset(x: offsetX)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .clipped()

            Button {
                LedgerHaptics.light()
                animTask?.cancel()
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
            animTask?.cancel()
            onDismiss()
        }
        .onPreferenceChange(RoastTextWidthKey.self) { val in
            if abs(val - textWidth) > 0.5 {
                textWidth = val
            }
        }
        .onPreferenceChange(RoastTrackWidthKey.self) { val in
            if abs(val - trackWidth) > 0.5 {
                trackWidth = val
            }
        }
        .task(id: "\(banner.id.uuidString)_\(Int(textWidth))_\(Int(trackWidth))") {
            startMarqueeIfReady()
        }
        .onDisappear {
            animTask?.cancel()
        }
    }

    private func startMarqueeIfReady() {
        animTask?.cancel()
        guard textWidth > 1, trackWidth > 1 else { return }

        let totalCycles = max(2, min(4, banner.cycles))
        let startX = trackWidth + 14
        let endX = -(textWidth + 14)
        let travel = startX - endX
        let duration = max(3.5, Double(travel) / 56.0)

        animTask = Task { @MainActor in
            for _ in 0..<totalCycles {
                guard !Task.isCancelled else { return }

                var resetTx = Transaction()
                resetTx.disablesAnimations = true
                withTransaction(resetTx) {
                    offsetX = startX
                }

                try? await Task.sleep(nanoseconds: 40_000_000)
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
}
