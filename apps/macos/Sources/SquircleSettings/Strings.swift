import Foundation

/// A text the app shows.
public enum TextKey: CaseIterable, Sendable {
    // Connecting.
    case server
    case port
    case useTLS
    case serverPassword
    case serverPasswordPrompt
    case nickname
    case optional
    case serverName
    case otherNicknames
    case otherNicknamesPrompt
    case loginName
    case realName
    case channels
    case channelsPrompt
    case connectAtLaunch
    case reconnectAutomatically
    case savedPasswordPrompt
    case removeSavedPassword
    case passwordNote
    case addServer
    case editServer
    case deleteServer
    case deleteServerNote
    case sendPasswordAnyway
    case doNotConnect
    case passwordWithoutTlsNote
    case doNotSend
    case typedPasswordNote
    case save
    case cancel
    case delete
    case noServers
    case noServersNote
    case chooseServer
    case notConnected
    case waitingToReconnect
    case textEncoding
    case sendEncoding
    case receiveEncoding
    case textEncodingNote
    case connect
    case disconnect
    case connecting
    // Channels in the list.
    case addChannel
    case addChannelNote
    case add
    case leaveChannel
    case closeConversation
    // A conversation.
    case message
    case commandPrompt
    // What is said on the other pages.
    case otherChannels
    case otherChannelsEmpty
    case otherChannelsClear
    case otherChannelsShow
    case otherChannelsHide
    // The list of who is in a channel
    case members
    case membersShow
    case membersHide
    case membersNotJoined
    // Commands given by menus and forms.
    case commands
    case menuServer
    case menuChannel
    case menuPeople
    case commandAction
    case commandMessage
    case commandMessageNote
    case commandQuery
    case commandNotice
    case commandWhois
    case commandWhoisNote
    case commandTopic
    case commandTopicNote
    case commandInvite
    case commandKick
    case commandMode
    case commandModeNote
    case commandPart
    case commandPartNote
    case commandJoin
    case commandJoinNote
    case commandNick
    case commandAway
    case commandBack
    case commandQuit
    case commandRaw
    case commandRawNote
    case commandRun
    case commandTooLong
    case rank
    case rankGiveOperator
    case rankTakeOperator
    case rankGiveVoice
    case rankTakeVoice
    case fieldRecipient
    case fieldPerson
    case fieldChannel
    case fieldModeTarget
    case fieldNewNick
    case fieldText
    case fieldTopic
    case fieldReason
    case fieldModes
    case fieldLine
    case fieldKey
    // Settings.
    case settingsGeneral
    case settingsAppearance
    case language
    case languageSystem
    case languageEnglish
    case languageJapanese
    case languageNote
    case notifications
    case notificationsAll
    case notificationsMentionsAndPrivate
    case notificationsOff
    case notificationsNote
    case notificationsUnavailable
    case keywords
    case keywordPrompt
    case keywordsNote
    case removeKeyword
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

    /// The name of a day, as written between the lines of two days:
    /// `Sunday, December 27, 2026` or `2026年12月27日日曜日`.
    public func dayHeading(for time: Date, calendar: Calendar = .current) -> String {
        time.formatted(Date.FormatStyle(
            date: .complete, time: .omitted,
            locale: locale, calendar: calendar, timeZone: calendar.timeZone
        ))
    }

    /// The day and the time to the second, for when the hours and minutes
    /// beside a line are not enough.
    public func fullTime(for time: Date, calendar: Calendar = .current) -> String {
        time.formatted(Date.FormatStyle(
            date: .complete, time: .standard,
            locale: locale, calendar: calendar, timeZone: calendar.timeZone
        ))
    }

    /// How dates are written in this language.
    private var locale: Locale {
        switch language {
        case .english: Locale(identifier: "en_US")
        case .japanese: Locale(identifier: "ja_JP")
        }
    }

    /// Why a connection ended.
    public func disconnected(reason: String) -> String {
        switch language {
        case .english: "Disconnected: \(reason)"
        case .japanese: "切断しました：\(reason)"
        }
    }

    /// The name of the rank a symbol beside a nickname stands for, or
    /// `nil` for no symbol and for one that only some server knows.
    public func rankName(_ symbol: String) -> String? {
        switch (symbol, language) {
        case ("~", .english): "Owner"
        case ("~", .japanese): "オーナー"
        case ("&", .english): "Administrator"
        case ("&", .japanese): "管理者"
        case ("@", .english): "Operator"
        case ("@", .japanese): "オペレーター（なると）"
        case ("%", .english): "Half operator"
        case ("%", .japanese): "ハーフオペレーター"
        case ("+", .english): "Voice"
        case ("+", .japanese): "発言権"
        default: nil
        }
    }

    /// How many of the people in a channel run it.
    public func operators(count: Int) -> String {
        switch language {
        case .english: count == 1 ? "1 operator" : "\(count) operators"
        case .japanese: "オペレーター（なると）\(count) 人"
        }
    }

    /// Asks whether to delete a saved server.
    public func deleteConfirmation(name: String) -> String {
        switch language {
        case .english: "Delete the server “\(name)”?"
        case .japanese: "サーバー「\(name)」を削除しますか？"
        }
    }

    /// Asks whether to send a server's password without encryption.
    public func passwordWithoutTlsQuestion(name: String) -> String {
        switch language {
        case .english: "Send the password for “\(name)” without encryption?"
        case .japanese: "「\(name)」のパスワードを暗号化なしで送りますか？"
        }
    }

    /// A server could not be saved.
    public func notSaved(reason: String) -> String {
        switch language {
        case .english: "Could not save: \(reason)"
        case .japanese: "保存できませんでした：\(reason)"
        }
    }

    /// The heading of the form that adds a channel to a server.
    public func addChannelTitle(server: String) -> String {
        switch language {
        case .english: "Add a channel to “\(server)”"
        case .japanese: "「\(server)」にチャンネルを追加"
        }
    }

    /// A channel was added or removed on screen, and the server's saved
    /// channels could not be changed to match.
    public func channelNotSaved(reason: String) -> String {
        switch language {
        case .english: "The server’s saved channels could not be updated: \(reason)"
        case .japanese: "サーバーに保存するチャンネルを更新できませんでした：\(reason)"
        }
    }

    /// A server was saved and its password was not.
    public func passwordNotSaved(reason: String) -> String {
        switch language {
        case .english: "The server was saved, but its password was not: \(reason)"
        case .japanese: "サーバーは保存しましたが、パスワードは保存できませんでした：\(reason)"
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

    public func name(of scope: NotificationScope) -> String {
        switch scope {
        case .all: self(.notificationsAll)
        case .mentionsAndPrivate: self(.notificationsMentionsAndPrivate)
        case .off: self(.notificationsOff)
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
        case .optional: "optional"
        case .serverName: "Name"
        case .otherNicknames: "Other nicknames"
        case .otherNicknamesPrompt: "tried in turn when the nickname is taken"
        case .loginName: "Login name"
        case .realName: "Real name"
        case .channels: "Channels"
        case .channelsPrompt: "#one #two, joined when connected"
        case .connectAtLaunch: "Connect when Squircle starts"
        case .reconnectAutomatically: "Reconnect when the connection is lost"
        case .savedPasswordPrompt: "saved; type a new one to replace it"
        case .removeSavedPassword: "Remove the saved password"
        case .passwordNote: "The password is kept in your keychain, not with the other settings."
        case .addServer: "Add Server…"
        case .editServer: "Edit Server…"
        case .deleteServer: "Delete Server…"
        case .deleteServerNote: "Its saved password and what was said on its pages go with it."
        case .sendPasswordAnyway: "Send the Password"
        case .doNotConnect: "Don’t Connect"
        case .doNotSend: "Don’t Send"
        case .typedPasswordNote:
            "What you typed seems to hold a password. The connection to this server is not encrypted, so anybody on the way can read it. Squircle asks each time."
        case .passwordWithoutTlsNote:
            "This server is set up without TLS, so the connection is not encrypted and anybody on the way can read the password. Once you agree, Squircle does not ask again for this server."
        case .save: "Save"
        case .cancel: "Cancel"
        case .delete: "Delete"
        case .noServers: "No servers yet"
        case .noServersNote: "Add a server to connect to."
        case .chooseServer: "Choose a server on the left"
        case .notConnected: "not connected"
        case .waitingToReconnect: "waiting to reconnect"
        case .textEncoding: "Text encoding"
        case .sendEncoding: "Send text as"
        case .receiveEncoding: "Read other text as"
        case .textEncodingNote:
            "Received text that is valid UTF-8 is always read as UTF-8. "
                + "Japanese networks often use ISO-2022-JP."
        case .connect: "Connect"
        case .disconnect: "Disconnect"
        case .connecting: "Connecting…"
        case .addChannel: "Add Channel…"
        case .addChannelNote:
            "Joined now if the server is connected, and each time it connects. "
                + "A name typed without # gets one."
        case .add: "Add"
        case .leaveChannel: "Leave and Remove Channel"
        case .closeConversation: "Close Conversation"
        case .message: "Message"
        case .commandPrompt: "/command, such as /join #channel"
        case .otherChannels: "Other Channels"
        case .otherChannelsEmpty: "What is said in the channels you are not reading appears here."
        case .otherChannelsClear: "Clear"
        case .otherChannelsShow: "Show what is said in other channels"
        case .otherChannelsHide: "Hide"
        case .members: "Users"
        case .membersShow: "Show who is in the channel"
        case .membersHide: "Hide who is in the channel"
        case .membersNotJoined: "You are not in this channel."
        case .commands: "Commands"
        case .menuServer: "Server"
        case .menuChannel: "Channel"
        case .menuPeople: "Conversation"
        case .commandAction: "Say as an Action"
        case .commandMessage: "Send Without Opening a Page"
        case .commandMessageNote: "What you send is not shown on any page."
        case .commandQuery: "Open Conversation"
        case .commandNotice: "Send a Notice"
        case .commandWhois: "Look Up a User"
        case .commandWhoisNote: "The answer appears on the server’s page."
        case .commandTopic: "Change Topic"
        case .commandTopicNote: "Leave the topic empty to remove it."
        case .commandInvite: "Invite to Channel"
        case .commandKick: "Remove From Channel"
        case .commandMode: "Change Modes"
        case .commandModeNote:
            "For a channel, or for yourself with your own nickname. Leave the modes empty to ask what they are now; the answer appears on the server’s page."
        case .commandPart: "Leave With a Reason"
        case .commandPartNote: "The page stays in the list."
        case .commandJoin: "Join Without Saving"
        case .commandJoinNote: "Joined now and not saved. A channel with a key can be joined here."
        case .commandNick: "Change Nickname"
        case .commandAway: "Set Away"
        case .commandBack: "I’m Back"
        case .commandQuit: "Disconnect With a Reason"
        case .commandRaw: "Send a Raw Command"
        case .commandRawNote:
            "Sent to the server exactly as written. The answer appears on the server’s page."
        case .commandRun: "Run"
        case .commandTooLong: "The text is too long to send. Please shorten it."
        case .rank: "Rank"
        case .rankGiveOperator: "Give Operator"
        case .rankTakeOperator: "Take Operator"
        case .rankGiveVoice: "Give Voice"
        case .rankTakeVoice: "Take Voice"
        case .fieldRecipient: "To"
        case .fieldPerson: "Nickname"
        case .fieldChannel: "Channel"
        case .fieldModeTarget: "Channel or nickname"
        case .fieldNewNick: "New nickname"
        case .fieldText: "Text"
        case .fieldTopic: "Topic"
        case .fieldReason: "Reason"
        case .fieldModes: "Modes"
        case .fieldLine: "Command"
        case .fieldKey: "Key"
        case .settingsGeneral: "General"
        case .settingsAppearance: "Appearance"
        case .language: "Language"
        case .languageSystem: "Same as macOS"
        case .languageEnglish: "English"
        case .languageJapanese: "日本語"
        case .languageNote:
            "The menu bar and other parts drawn by macOS follow the language of macOS."
        case .notifications: "Notify about"
        case .notificationsAll: "All messages"
        case .notificationsMentionsAndPrivate: "Mentions and private messages"
        case .notificationsOff: "Nothing"
        case .notificationsNote:
            "Notifications appear while Squircle is not the frontmost app. "
                + "Mentions and private messages also play a sound. How they are shown "
                + "is set in System Settings, under Notifications."
        case .notificationsUnavailable:
            "Notifications need the app bundle (Squircle.app). "
                + "Started with swift run, Squircle cannot send them."
        case .keywords: "Keywords"
        case .keywordPrompt: "A word to be told about"
        case .keywordsNote:
            "A message from somebody else that contains a keyword shows a notification "
                + "and plays a sound, also while Squircle is the frontmost app and whatever "
                + "is chosen above. Upper and lower case are treated as the same."
        case .removeKeyword: "Remove this keyword"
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
        case .optional: "省略可"
        case .serverName: "名前"
        case .otherNicknames: "予備のニックネーム"
        case .otherNicknamesPrompt: "ニックネームが使われているときに順に試します"
        case .loginName: "ログイン名"
        case .realName: "実名の欄"
        case .channels: "チャンネル"
        case .channelsPrompt: "#one #two（接続したら参加します）"
        case .connectAtLaunch: "Squircle の起動時に接続する"
        case .reconnectAutomatically: "接続が切れたら自動的に再接続する"
        case .savedPasswordPrompt: "保存済み。変更するときだけ入力"
        case .removeSavedPassword: "保存したパスワードを削除する"
        case .passwordNote: "パスワードは、ほかの設定とは別に、キーチェーンに保存します。"
        case .addServer: "サーバーを追加…"
        case .editServer: "サーバーを編集…"
        case .deleteServer: "サーバーを削除…"
        case .deleteServerNote: "保存したパスワードと、このサーバーのページの内容も消えます。"
        case .sendPasswordAnyway: "パスワードを送る"
        case .doNotConnect: "接続しない"
        case .doNotSend: "送らない"
        case .typedPasswordNote:
            "入力した内容に、パスワードが含まれているようです。このサーバーとの通信は暗号化されないため、途中の誰でも読めます。この確認は毎回出します。"
        case .passwordWithoutTlsNote:
            "このサーバーは TLS を使わない設定なので、通信は暗号化されず、途中の誰でもパスワードを読めます。一度了承すると、このサーバーについては次から確認しません。"
        case .save: "保存"
        case .cancel: "キャンセル"
        case .delete: "削除"
        case .noServers: "サーバーがまだありません"
        case .noServersNote: "接続するサーバーを追加してください。"
        case .chooseServer: "左の一覧からサーバーを選んでください"
        case .notConnected: "未接続"
        case .waitingToReconnect: "再接続を待っています"
        case .textEncoding: "文字コード"
        case .sendEncoding: "送信する文字コード"
        case .receiveEncoding: "UTF-8 以外の受信を読む文字コード"
        case .textEncodingNote:
            "UTF-8 として正しい受信は、常に UTF-8 として読みます。"
                + "日本のネットワークでは ISO-2022-JP がよく使われます。"
        case .connect: "接続"
        case .disconnect: "切断"
        case .connecting: "接続中…"
        case .addChannel: "チャンネルを追加…"
        case .addChannelNote:
            "接続中ならすぐに参加し、次回からは接続のたびに参加します。"
                + "# を付けずに入力した名前には # を補います。"
        case .add: "追加"
        case .leaveChannel: "退出して一覧から削除"
        case .closeConversation: "会話を閉じる"
        case .message: "メッセージ"
        case .commandPrompt: "/コマンド（例：/join #channel）"
        case .otherChannels: "ほかのチャンネル"
        case .otherChannelsEmpty: "いま読んでいないチャンネルの発言が、ここに表示されます。"
        case .otherChannelsClear: "消去"
        case .otherChannelsShow: "ほかのチャンネルの発言を表示"
        case .otherChannelsHide: "隠す"
        case .members: "ユーザー"
        case .membersShow: "チャンネルにいるユーザーを表示"
        case .membersHide: "チャンネルにいるユーザーを隠す"
        case .membersNotJoined: "このチャンネルには入っていません。"
        case .commands: "コマンド"
        case .menuServer: "サーバー"
        case .menuChannel: "チャンネル"
        case .menuPeople: "会話"
        case .commandAction: "動作として発言"
        case .commandMessage: "ページを開かずに送る"
        case .commandMessageNote: "送った文は、どのページにも表示しません。"
        case .commandQuery: "会話を開く"
        case .commandNotice: "お知らせ（NOTICE）を送る"
        case .commandWhois: "ユーザーの情報を調べる"
        case .commandWhoisNote: "結果は、サーバーのページに表示されます。"
        case .commandTopic: "トピックを変更"
        case .commandTopicNote: "空にすると、トピックを消します。"
        case .commandInvite: "チャンネルに招待"
        case .commandKick: "チャンネルから外す"
        case .commandMode: "モードを変更"
        case .commandModeNote: "対象はチャンネルか、自分のニックネームです。モードを空にすると今の設定を尋ね、結果はサーバーのページに表示されます。"
        case .commandPart: "理由を付けて退出"
        case .commandPartNote: "ページは一覧に残ります。"
        case .commandJoin: "保存せずに参加"
        case .commandJoinNote: "今回だけ参加し、サーバーの設定には保存しません。キーの要るチャンネルにも入れます。"
        case .commandNick: "ニックネームを変更"
        case .commandAway: "離席にする"
        case .commandBack: "離席を取り消す"
        case .commandQuit: "理由を付けて切断"
        case .commandRaw: "コマンドを直接送る"
        case .commandRawNote: "書いたとおりにサーバーへ送ります。結果は、サーバーのページに表示されます。"
        case .commandRun: "実行"
        case .commandTooLong: "文が長すぎて送れません。短くしてください。"
        case .rank: "権限"
        case .rankGiveOperator: "オペレーター（なると）にする"
        case .rankTakeOperator: "オペレーター（なると）を外す"
        case .rankGiveVoice: "発言権を与える"
        case .rankTakeVoice: "発言権を外す"
        case .fieldRecipient: "宛先"
        case .fieldPerson: "ニックネーム"
        case .fieldChannel: "チャンネル"
        case .fieldModeTarget: "チャンネルか自分の名前"
        case .fieldNewNick: "新しいニックネーム"
        case .fieldText: "文"
        case .fieldTopic: "トピック"
        case .fieldReason: "理由"
        case .fieldModes: "モード"
        case .fieldLine: "コマンド"
        case .fieldKey: "キー"
        case .settingsGeneral: "一般"
        case .settingsAppearance: "表示"
        case .language: "言語"
        case .languageSystem: "macOS と同じ"
        case .languageEnglish: "English"
        case .languageJapanese: "日本語"
        case .languageNote:
            "メニューバーなど macOS が描く部分は、macOS の言語に従います。"
        case .notifications: "通知する内容"
        case .notificationsAll: "すべてのメッセージ"
        case .notificationsMentionsAndPrivate: "自分宛ての発言と個人メッセージ"
        case .notificationsOff: "通知しない"
        case .notificationsNote:
            "Squircle が最前面にないときに通知します。自分宛ての発言と個人メッセージでは"
                + "音も鳴らします。表示のしかたは、システム設定の「通知」で変えられます。"
        case .notificationsUnavailable:
            "通知にはアプリのバンドル（Squircle.app）が必要です。"
                + "swift run で起動した Squircle は通知を出せません。"
        case .keywords: "キーワード"
        case .keywordPrompt: "知らせてほしい言葉"
        case .keywordsNote:
            "ほかの人の発言にキーワードが含まれていると、通知を表示して音を鳴らします。"
                + "Squircle が最前面にあるときも、上の設定で通知しないを選んでいるときも知らせます。"
                + "大文字と小文字、全角と半角は区別しません。"
        case .removeKeyword: "このキーワードを削除"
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
