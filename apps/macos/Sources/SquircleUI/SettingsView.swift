import AppKit
import SquircleNotifications
import SquircleSettings
import SwiftUI

/// The settings window: what holds for the whole app.
public struct SettingsView: View {
    @Environment(SettingsModel.self) private var settings

    public init() {}

    public var body: some View {
        let strings = settings.strings
        TabView {
            GeneralSettings()
                .tabItem { Label(strings(.settingsGeneral), systemImage: "gearshape") }
            AppearanceSettings()
                .tabItem { Label(strings(.settingsAppearance), systemImage: "paintpalette") }
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @Environment(SettingsModel.self) private var settings

    var body: some View {
        let strings = settings.strings
        Form {
            Section {
                Picker(strings(.language), selection: language) {
                    ForEach(LanguageChoice.allCases, id: \.self) { choice in
                        Text(strings.name(of: choice)).tag(choice)
                    }
                }
            } footer: {
                Text(strings(.languageNote))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Picker(strings(.notifications), selection: notifications) {
                    ForEach(NotificationScope.allCases, id: \.self) { scope in
                        Text(strings.name(of: scope)).tag(scope)
                    }
                }
            } footer: {
                Text(strings(
                    SystemNotifications.isAvailable ? .notificationsNote : .notificationsUnavailable
                ))
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            KeywordsSection()
            ResetRow()
        }
        .formStyle(.grouped)
    }

    private var notifications: Binding<NotificationScope> {
        let model = settings
        return Binding(
            get: { model.settings.notifications },
            set: { value in model.update { $0.notifications = value } }
        )
    }

    private var language: Binding<LanguageChoice> {
        let model = settings
        return Binding(
            get: { model.settings.language },
            set: { value in model.update { $0.language = value } }
        )
    }
}

/// The words the user wants to be told about: the list, and a field to
/// add one.
private struct KeywordsSection: View {
    @Environment(SettingsModel.self) private var settings
    @State private var draft = ""

    var body: some View {
        let strings = settings.strings
        Section {
            ForEach(settings.settings.keywords, id: \.self) { keyword in
                HStack {
                    Text(verbatim: keyword)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    Button {
                        remove(keyword)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(strings(.removeKeyword))
                    .accessibilityLabel(strings(.removeKeyword))
                }
            }
            HStack {
                TextField(strings(.keywords), text: $draft, prompt: Text(strings(.keywordPrompt)))
                    .labelsHidden()
                    .onSubmit(add)
                Button(strings(.add), action: add)
                    .disabled(!canAdd)
            }
        } header: {
            Text(strings(.keywords))
        } footer: {
            Text(strings(.keywordsNote))
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Whether adding what is typed would change the list: not when it is
    /// empty or already there.
    private var canAdd: Bool {
        var changed = settings.settings
        changed.keywords.append(draft)
        return changed.normalized().keywords != settings.settings.keywords
    }

    private func add() {
        guard canAdd else { return }
        let word = draft
        settings.update { $0.keywords.append(word) }
        draft = ""
    }

    private func remove(_ keyword: String) {
        settings.update { $0.keywords.removeAll { $0 == keyword } }
    }
}

private struct AppearanceSettings: View {
    @Environment(SettingsModel.self) private var settings
    @Environment(\.colorScheme) private var scheme

    /// The installed font families. Read once: the list is long.
    @State private var families: [String] = NSFontManager.shared.availableFontFamilies

    var body: some View {
        let strings = settings.strings
        let current = settings.settings
        Form {
            Section {
                Picker(strings(.appearance), selection: appearance) {
                    ForEach(Appearance.allCases, id: \.self) { choice in
                        Text(strings.name(of: choice)).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                Picker(strings(.theme), selection: theme) {
                    ForEach(ThemeID.allCases, id: \.self) { choice in
                        Text(strings.name(of: choice)).tag(choice)
                    }
                }
            }
            Section {
                Picker(strings(.font), selection: font) {
                    Text(strings(.fontSystemMonospaced)).tag(FontFamily.systemMonospaced)
                    Text(strings(.fontSystem)).tag(FontFamily.system)
                    Divider()
                    ForEach(namedFonts, id: \.self) { name in
                        Text(name).tag(FontFamily.named(name))
                    }
                }
                Stepper(
                    "\(strings(.fontSize)): \(strings.points(current.chatFontSize))",
                    value: fontSize,
                    in: AppSettings.fontSizeRange,
                    step: 1
                )
                Stepper(
                    "\(strings(.lineSpacing)): \(strings.points(current.lineSpacing))",
                    value: lineSpacing,
                    in: AppSettings.lineSpacingRange,
                    step: 1
                )
            }
            Section(strings(.preview)) {
                SamplePage(settings: current, strings: strings, scheme: scheme)
                    .listRowInsets(EdgeInsets())
            }
            ResetRow()
        }
        .formStyle(.grouped)
    }

    /// The installed families, and the chosen one even when it is not
    /// installed (any more), so that the picker can still show it.
    private var namedFonts: [String] {
        if case .named(let name) = settings.settings.chatFont, !families.contains(name) {
            return [name] + families
        }
        return families
    }

    private var appearance: Binding<Appearance> {
        let model = settings
        return Binding(
            get: { model.settings.appearance },
            set: { value in model.update { $0.appearance = value } }
        )
    }

    private var theme: Binding<ThemeID> {
        let model = settings
        return Binding(
            get: { model.settings.theme },
            set: { value in model.update { $0.theme = value } }
        )
    }

    private var font: Binding<FontFamily> {
        let model = settings
        return Binding(
            get: { model.settings.chatFont },
            set: { value in model.update { $0.chatFont = value } }
        )
    }

    private var fontSize: Binding<Double> {
        let model = settings
        return Binding(
            get: { model.settings.chatFontSize },
            set: { value in model.update { $0.chatFontSize = value } }
        )
    }

    private var lineSpacing: Binding<Double> {
        let model = settings
        return Binding(
            get: { model.settings.lineSpacing },
            set: { value in model.update { $0.lineSpacing = value } }
        )
    }
}

/// A few lines drawn as a conversation would be.
private struct SamplePage: View {
    let settings: AppSettings
    let strings: Strings
    let scheme: ColorScheme

    var body: some View {
        let colors = ThemeColors(theme: settings.theme, scheme: scheme)
        VStack(alignment: .leading, spacing: settings.lineSpacing) {
            line(.sampleEvent, colors.secondaryText)
            line(.sampleMessage, colors.text)
            line(.sampleReply, colors.text)
            line(.sampleError, colors.error)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if let background = colors.background {
                background
            } else {
                Color(nsColor: .textBackgroundColor)
            }
        }
    }

    private func line(_ key: TextKey, _ color: Color) -> some View {
        Text(strings(key))
            .font(settings.chatSwiftUIFont)
            .lineSpacing(settings.lineSpacing)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ResetRow: View {
    @Environment(SettingsModel.self) private var settings

    var body: some View {
        Section {
            HStack {
                Spacer()
                Button(settings.strings(.resetToDefaults)) { settings.reset() }
                    .disabled(settings.settings == AppSettings())
            }
        }
    }
}
