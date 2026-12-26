/// Reads a channel's name as a person types it.
public enum ChannelName {
    /// The name to send to the server, or `nil` when what was typed cannot
    /// name a channel.
    ///
    /// The space around it is dropped, the wide `＃` of a Japanese keyboard
    /// is read as `#`, and a name typed without its sign gets a `#`. A name
    /// cannot hold a space, a comma or a control character: sent as typed,
    /// those would name several channels or end the command.
    public static func normalized(_ typed: String) -> String? {
        var name = typed.trimmed
        if name.hasPrefix("＃") {
            name = "#" + name.dropFirst()
        }
        guard !name.isEmpty else { return nil }
        if !MessageRouter.isChannel(name) {
            name = "#" + name
        }
        guard name.count > 1 else { return nil }
        let refused = name.unicodeScalars.contains { scalar in
            scalar == "," || scalar.properties.isWhitespace
                || scalar.properties.generalCategory == .control
        }
        return refused ? nil : name
    }
}
