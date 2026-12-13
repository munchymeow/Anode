import SwiftUI

/// A small label for a board or a topic category.
struct TopicTag: View {
    let title: String
    var tone: Color = Palette.accent

    var body: some View {
        Text(title)
            .font(AnodeFont.metadata.weight(.medium))
            .foregroundStyle(tone)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(tone.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.badge))
            .lineLimit(1)
            .fixedSize()
    }
}

/// A short status label such as the owner mark or a role.
struct UserBadge: View {
    let title: String
    var tone: Color = Palette.accent

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tone)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: Radius.badge).stroke(tone.opacity(0.55), lineWidth: 0.75))
            .lineLimit(1)
            .fixedSize()
    }
}

/// An icon with a count, used for views, replies and reactions.
struct CountLabel: View {
    let systemImage: String
    let value: Int64?
    var tone: Color = Palette.secondaryText

    var body: some View {
        if let value {
            HStack(spacing: 3) {
                Image(systemName: systemImage).imageScale(.small)
                Text(CountFormat.short(value)).monospacedDigit()
            }
            .font(AnodeFont.metadata)
            .foregroundStyle(tone)
            .accessibilityElement(children: .combine)
        }
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack {
            Text(title).font(AnodeFont.sectionTitle).foregroundStyle(Palette.secondaryText)
            Spacer()
            if let trailing { Text(trailing).font(AnodeFont.metadata).foregroundStyle(Palette.tertiaryText) }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

struct EmptyState: View {
    let title: String
    let systemImage: String
    var message: String?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message { Text(message) }
        }
    }
}

struct LoadingState: View {
    var title = "正在加载"

    var body: some View {
        HStack(spacing: Space.xs) {
            ProgressView()
            Text(title).font(AnodeFont.secondary).foregroundStyle(Palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.l)
        .accessibilityElement(children: .combine)
    }
}

struct ErrorState: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(AnodeFont.secondary)
                .foregroundStyle(Palette.text)
            if let retry {
                Button("重试", systemImage: "arrow.clockwise", action: retry)
                    .font(AnodeFont.secondary)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.xs)
    }
}

/// A chip used in horizontal filter strips.
struct ChoiceChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(AnodeFont.secondary.weight(selected ? .semibold : .regular))
                .padding(.horizontal, Space.s)
                .padding(.vertical, 6)
                .foregroundStyle(selected ? Palette.onAccent : Palette.text)
                .background(selected ? Palette.accent : Palette.secondaryBackground, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
