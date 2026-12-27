import CoreSystemInterfaces
import Domain
import Foundation
import Observation

/// The Browser access button and sheet: opening the page for others, what
/// they can see, and who is on it.
@Observable
public final class BrowserAccessViewModel {
    private let gate: any BrowserAccessGate
    private let haptics: any HapticsGate
    private let defaults: UserDefaults
    private let usage: (any UsageGate)?
    public var hostName: String

    static let autoStartKey = "ft.browserAccessOnStartup"
    static let scopeKey = "ft.browserAccessShowsHistory"

    private(set) var isSheetOpen = false
    /// Shows what to try when the page doesn't open.
    var showsHelp = false

    /// Opens the page as soon as the app does. Off by default.
    var startsWithApp: Bool {
        didSet {
            defaults.set(startsWithApp, forKey: Self.autoStartKey)
            // What the sheet shows now, not a choice made some other day.
            saveScope()
            updateStaysOn()
        }
    }

    /// "All history" lasts until sharing stops, so nobody who scans the code
    /// days later sees more than intended. Only a page that opens with the app
    /// remembers the choice.
    public var scope: BrowserPageScope {
        get { gate.scope }
        set {
            haptics.light()
            gate.scope = newValue
            saveScope()
        }
    }

    private func saveScope() { defaults.set(gate.scope == .allHistory, forKey: Self.scopeKey) }

    public init(gate: any BrowserAccessGate, hostName: String, haptics: any HapticsGate, defaults: UserDefaults, usage: (any UsageGate)? = nil) {
        self.gate = gate
        self.hostName = hostName
        self.haptics = haptics
        self.defaults = defaults
        self.usage = usage
        startsWithApp = defaults.bool(forKey: Self.autoStartKey)
        // A page that is already on (the profile was just edited) keeps its scope.
        if gate.status.isOff {
            gate.scope = startsWithApp && defaults.bool(forKey: Self.scopeKey) ? .allHistory : .sharedOnly
        }
        updateStaysOn()
    }

    public var status: BrowserAccessStatus { gate.status }
    public var isOn: Bool { !gate.status.isOff }
    public var visitors: [BrowserVisitor] { gate.visitors }

    /// Files a visitor is sending, for the same toast a device's transfer shows.
    var receivingProgress: ReceivingProgress? {
        gate.upload.map {
            ReceivingProgress(id: "browser", senderName: $0.senderName, receivedCount: $0.receivedCount, totalCount: $0.totalCount)
        }
    }

    // MARK: - Actions

    public func start(events: any BrowserAccessEvents) {
        gate.events = events
        if startsWithApp { gate.turnOn() }
    }

    /// Opening the sheet is the request to share, so the page opens with it.
    public func openSheet() {
        haptics.light()
        showsHelp = false
        if !isSheetOpen { usage?.count(.browserPageOpened) }
        isSheetOpen = true
        updateStaysOn()
        if gate.status.isOff, !startsWithApp { gate.scope = .sharedOnly }
        gate.turnOn()
    }

    func closeSheet() {
        isSheetOpen = false
        updateStaysOn()
    }

    func stopSharing() {
        haptics.light()
        closeSheet()
        gate.turnOff()
    }

    public func retry() {
        gate.turnOff()
        gate.turnOn()
    }

    public func remove(_ visitor: BrowserVisitor) {
        haptics.light()
        gate.remove(visitor)
    }

    public func yieldName(_ name: String) { gate.yieldName(name) }
    func networkChanged() { gate.refreshAddress() }

    private func updateStaysOn() { gate.staysOnUnused = isSheetOpen || startsWithApp }
}
