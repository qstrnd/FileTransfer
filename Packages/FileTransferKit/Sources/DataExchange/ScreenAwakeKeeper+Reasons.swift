import CoreSystem

nonisolated extension ScreenAwakeKeeper.Reason {
    public static let transfer = Self("transfer")
    public static let connection = Self("connection")
    public static let browserPage = Self("browserPage")
}
