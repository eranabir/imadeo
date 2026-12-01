import SwiftUI

/** Triplogy's Settings/Account composition, using Imadeo's shared theme roles. */
struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 16, content: content).padding(12) }
            .imadeoPage().controlSize(.regular).scrollDismissesKeyboard(.interactively)
            .toolbarBackground(.automatic, for: .navigationBar)
    }
}
struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(Color(uiColor: LibraryTheme.text)).accessibilityAddTraits(.isHeader)
            content()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: LibraryTheme.surface), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusMd))
            .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusMd).strokeBorder(Color(uiColor: LibraryTheme.border), lineWidth: 1).allowsHitTesting(false) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("settings-card-" + title)
    }
}
struct SettingsLabel: View {
    let title: String
    let symbol: String
    var body: some View { HStack(spacing: 6) {
        Image(systemName: symbol).font(.system(size: 16)).frame(width: 16, height: 16).accessibilityHidden(true)
        Text(title)
    }.foregroundStyle(Color(uiColor: LibraryTheme.text)) }
}
struct SettingsNavigation<Destination: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var destination: () -> Destination
    var body: some View {
        NavigationLink(destination: destination) { HStack(spacing: 8) {
            SettingsLabel(title: title, symbol: symbol); Spacer(minLength: 8)
            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(uiColor: LibraryTheme.muted)).accessibilityHidden(true)
        }.frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(title)
    }
}
struct SettingsToggle: View {
    let title: String
    let symbol: String
    @Binding var value: Bool
    var body: some View { Toggle(isOn: $value) { SettingsLabel(title: title, symbol: symbol) }.frame(minHeight: 44) }
}
struct SettingsActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).multilineTextAlignment(.center)
            .foregroundStyle(Color(uiColor: configuration.role == .destructive ? LibraryTheme.danger : LibraryTheme.text))
            .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 48)
            .background(Color(uiColor: configuration.isPressed ? LibraryTheme.raised : LibraryTheme.bg), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusMd))
            .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusMd).strokeBorder(Color(uiColor: LibraryTheme.border), lineWidth: 1) }
    }
}
