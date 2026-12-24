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

    /// Clean borderless grouped surface for inspector sections.
    func inspectorCard(padding: CGFloat = 12) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
    }
}

/// Quiet, scannable capability indicator that aligns cleanly in trailing columns.
struct CapabilityTag: View {
    let capability: ResumabilityCapability
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(capability.badgeColor)
                .frame(width: 5.5, height: 5.5)
            Text(capability.shortLabel)
                .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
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
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(color.opacity(0.11), in: Capsule())
    }
}
