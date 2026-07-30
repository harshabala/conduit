import AppKit

@MainActor
final class SparkleManager: ObservableObject {
    static let shared = SparkleManager()
    
    @Published var updateCheckInterval: TimeInterval = 86400
    @Published var autoDownloadUpdates: Bool = true
    @Published var includePrereleases: Bool = false
    @Published var lastUpdateCheck: Date?
    
    enum CheckInterval: String, CaseIterable {
        case hourly = "Hourly"
        case daily = "Daily"
        case weekly = "Weekly"
        case manual = "Manual"
        
        var timeInterval: TimeInterval {
            switch self {
            case .hourly: return 3600
            case .daily: return 86400
            case .weekly: return 604800
            case .manual: return 0
            }
        }
        
        init(timeInterval: TimeInterval) {
            switch timeInterval {
            case 3600: self = .hourly
            case 86400: self = .daily
            case 604800: self = .weekly
            default: self = .manual
            }
        }
    }
    
    var currentCheckInterval: CheckInterval {
        get { CheckInterval(timeInterval: updateCheckInterval) }
        set { updateCheckInterval = newValue.timeInterval }
    }
    
    private init() {
        loadSettings()
    }
    
    func checkForUpdates() {
        lastUpdateCheck = Date()
        saveSettings()
    }
    
    func saveSettings() {
        UserDefaults.standard.set(autoDownloadUpdates, forKey: "SparkleAutoDownload")
        UserDefaults.standard.set(includePrereleases, forKey: "SparklePrereleases")
        UserDefaults.standard.set(updateCheckInterval, forKey: "SparkleUpdateInterval")
    }
    
    private func loadSettings() {
        autoDownloadUpdates = UserDefaults.standard.object(forKey: "SparkleAutoDownload") as? Bool ?? true
        includePrereleases = UserDefaults.standard.bool(forKey: "SparklePrereleases")
        updateCheckInterval = UserDefaults.standard.double(forKey: "SparkleUpdateInterval")
        if updateCheckInterval == 0 {
            updateCheckInterval = 86400
        }
    }
}