/// A text the app shows.
public enum TextKey: CaseIterable, Sendable {
    // Connecting.
    case server
    case port
    case useTLS
    case serverPassword
    case serverPasswordPrompt
    case nickname
    case channel
    case channelPrompt
    case textEncoding
    case sendEncoding
    case receiveEncoding
    case textEncodingNote
    case connect
    case disconnect
    case connecting
    // A conversation.
    case message
    case commandPrompt
    // Settings.
    case settingsGeneral
    case settingsAppearance
    case language
    case languageSystem
    case languageEnglish
    case languageJapanese
    case languageNote
    case appearance
    case appearanceSystem
    case appearanceLight
    case appearanceDark
    case theme
    case themeSystem
    case themePaper
    case themeOcean
    case themeForest
    case themeSakura
    case font
    case fontSystemMonospaced
    case fontSystem
    case fontSize
    case lineSpacing
    case preview
    case sampleMessage
    case sampleReply
    case sampleEvent
    case sampleError
    case resetToDefaults
}

/// The app's texts in one language.
///
/// They are kept in code and not in the system's string tables, so that
/// the language can change while the app runs, a missing text is found
/// when compiling, and the package needs no resources.
public struct Strings: Equatable, Sendable {
    public let language: Language

    public init(language: Language) {
        self.language = language
    }

    public func callAsFunction(_ key: TextKey) -> String {
        switch language {
        case .english: Self.english(key)
        case .japanese: Self.japanese(key)
        }
    }

    /// What the field to type into shows while it is empty.
    public func messagePrompt(for name: String) -> String {
        switch language {
        case .english: "Message \(name), or /command"
        case .japanese: "\(name) へのメッセージ、または /コマンド"
        }
    }

    /// Why a connection ended.
    public func disconnected(reason: String) -> String {
        switch language {
        case .english: "Disconnected: \(reason)"
        case .japanese: "切断しました：\(reason)"
        }
    }

    /// A size in points.
    public func points(_ value: Double) -> String {
        let number = value == value.rounded() && abs(value) < 1e9
            ? String(Int(value))
            : String(value)
        switch language {
        case .english: return "\(number) pt"
        case .japanese: return "\(number) ポイント"
        }
    }

    public func name(of theme: ThemeID) -> String {
        switch theme {
        case .system: self(.themeSystem)
        case .paper: self(.themePaper)
        case .ocean: self(.themeOcean)
        case .forest: self(.themeForest)
        case .sakura: self(.themeSakura)
        }
    }

    public func name(of appearance: Appearance) -> String {
        switch appearance {
        case .system: self(.appearanceSystem)
        case .light: self(.appearanceLight)
        case .dark: self(.appearanceDark)
        }
    }

    public func name(of choice: LanguageChoice) -> String {
        switch choice {
        case .system: self(.languageSystem)
        case .english: self(.languageEnglish)
        case .japanese: self(.languageJapanese)
        }
    }

    private static func english(_ key: TextKey) -> String {
        switch key {
        case .server: "Server"
        case .port: "Port"
        case .useTLS: "Use TLS"
        case .serverPassword: "Server password"
        case .serverPasswordPrompt: "optional; for ZNC, user:password"
        case .nickname: "Nickname"
        case .channel: "Channel"
        case .channelPrompt: "#channel (optional)"
        case .textEncoding: "Text encoding"
        case .sendEncoding: "Send text as"
        case .receiveEncoding: "Read other text as"
        case .textEncodingNote:
            "Received text that is valid UTF-8 is always read as UTF-8. "
                + "Japanese networks often use ISO-2022-JP."
        case .connect: "Connect"
        case .disconnect: "Disconnect"
        case .connecting: "Connecting…"
        case .message: "Message"
        case .commandPrompt: "/command, such as /join #channel"
        case .settingsGeneral: "General"
        case .settingsAppearance: "Appearance"
        case .language: "Language"
        case .languageSystem: "Same as macOS"
        case .languageEnglish: "English"
        case .languageJapanese: "日本語"
        case .languageNote:
            "The menu bar and other parts drawn by macOS follow the language of macOS."
        case .appearance: "Appearance"
        case .appearanceSystem: "Same as macOS"
        case .appearanceLight: "Light"
        case .appearanceDark: "Dark"
        case .theme: "Theme"
        case .themeSystem: "macOS colours"
        case .themePaper: "Paper"
        case .themeOcean: "Ocean"
        case .themeForest: "Forest"
        case .themeSakura: "Sakura"
        case .font: "Font"
        case .fontSystemMonospaced: "System, fixed width"
        case .fontSystem: "System"
        case .fontSize: "Size"
        case .lineSpacing: "Line spacing"
        case .preview: "Preview"
        case .sampleMessage: "<alice> Hello! こんにちは、世界"
        case .sampleReply: "<bob> The quick brown fox jumps over the lazy dog. 0123456789"
        case .sampleEvent: "carol has joined #squircle"
        case .sampleError: "Could not send the message"
        case .resetToDefaults: "Reset to Defaults"
        }
    }

    private static func japanese(_ key: TextKey) -> String {
        switch key {
        case .server: "サーバー"
        case .port: "ポート"
        case .useTLS: "TLS を使う"
        case .serverPassword: "サーバーパスワード"
        case .serverPasswordPrompt: "省略可。ZNC では user:password"
        case .nickname: "ニックネーム"
        case .channel: "チャンネル"
        case .channelPrompt: "#channel（省略可）"
        case .textEncoding: "文字コード"
        case .sendEncoding: "送信する文字コード"
        case .receiveEncoding: "UTF-8 以外の受信を読む文字コード"
        case .textEncodingNote:
            "UTF-8 として正しい受信は、常に UTF-8 として読みます。"
                + "日本のネットワークでは ISO-2022-JP がよく使われます。"
        case .connect: "接続"
        case .disconnect: "切断"
        case .connecting: "接続中…"
        case .message: "メッセージ"
        case .commandPrompt: "/コマンド（例：/join #channel）"
        case .settingsGeneral: "一般"
        case .settingsAppearance: "表示"
        case .language: "言語"
        case .languageSystem: "macOS と同じ"
        case .languageEnglish: "English"
        case .languageJapanese: "日本語"
        case .languageNote:
            "メニューバーなど macOS が描く部分は、macOS の言語に従います。"
        case .appearance: "外観"
        case .appearanceSystem: "macOS と同じ"
        case .appearanceLight: "ライト"
        case .appearanceDark: "ダーク"
        case .theme: "テーマ"
        case .themeSystem: "macOS の色"
        case .themePaper: "紙"
        case .themeOcean: "海"
        case .themeForest: "森"
        case .themeSakura: "桜"
        case .font: "フォント"
        case .fontSystemMonospaced: "システム（等幅）"
        case .fontSystem: "システム"
        case .fontSize: "サイズ"
        case .lineSpacing: "行間"
        case .preview: "プレビュー"
        case .sampleMessage: "<alice> こんにちは、世界！ Hello"
        case .sampleReply: "<bob> いろはにほへと ちりぬるを The quick brown fox. 0123456789"
        case .sampleEvent: "carol が #squircle に参加しました"
        case .sampleError: "メッセージを送信できませんでした"
        case .resetToDefaults: "初期設定に戻す"
        }
    }
}
