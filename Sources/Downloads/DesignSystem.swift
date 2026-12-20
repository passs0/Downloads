import SwiftUI

// MARK: - macOS 26+ Liquid Glass with Native Fallbacks

extension View {
    /// Applies a native Liquid Glass surface on macOS 26+ and a subtle translucent
    /// material with a hairline border on macOS 14–15.
    @ViewBuilder
    func adaptiveGlassSurface<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if interactive {
                self.glassEffect(.regular.interactive(), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
                )
        }
    }

    /// Applies the prominent Liquid Glass button style on macOS 26+ and falls back
    /// to bordered prominent on macOS 14–15.
    @ViewBuilder
    func adaptiveProminentButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    /// Applies the secondary Liquid Glass button style on macOS 26+ and falls back
    /// to bordered on macOS 14–15.
    @ViewBuilder
    func adaptiveSecondaryButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    /// Grouped card container for inspector sections matching macOS System Settings / Finder style.
    func inspectorCard(padding: CGFloat = 12) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.55),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.38), lineWidth: 0.6)
            )
    }
}

/// Small, consistently sized capability tag that aligns cleanly in trailing columns.
struct CapabilityTag: View {
    let capability: ResumabilityCapability
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 3.5) {
            Circle()
                .fill(capability.badgeColor)
                .frame(width: 5.5, height: 5.5)
            Text(capability.shortLabel)
                .font(.system(size: compact ? 10 : 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(capability.badgeColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(capability.badgeColor.opacity(0.11), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(capability.badgeColor.opacity(0.18), lineWidth: 0.5)
        )
        .help(capability.detailedDescription)
    }
}

/// Subtle semantic status pill used in the inspector hero header.
struct StatusPill: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(color.opacity(0.2), lineWidth: 0.5)
            )
    }
}
