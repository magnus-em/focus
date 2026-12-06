import AppIntents
import AVFoundation
import FocusCore
import UIKit

/// For Shortcuts personal automations ("When YouTube is opened → Log App"):
/// tells the Mac's activity log which app is in front on this device, along
/// with live audio/lock metadata so the Mac's anti-inflation gate rejects
/// pocket/locked ghosts and keeps genuine media sessions.
struct LogAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Log App"
    static var description = IntentDescription("Record that an app was opened or closed on this device, for Focus's activity log on the Mac.")
    static var openAppWhenRun = false

    enum Event: String, AppEnum {
        case opened, closed
        static var typeDisplayRepresentation: TypeDisplayRepresentation = "Event"
        static var caseDisplayRepresentations: [Event: DisplayRepresentation] = [.opened: "Opened", .closed: "Closed"]
    }

    @Parameter(title: "App") var app: String
    @Parameter(title: "Event", default: .opened) var event: Event

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$app) \(\.$event)") }

    func perform() async throws -> some IntentResult {
        let device = await UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let name = app.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .result() }
        let unlocked = await UIApplication.shared.isProtectedDataAvailable
        let audio = AVAudioSession.sharedInstance().isOtherAudioPlaying
        try? await DeviceActivityCloud.save(DeviceActivity(
            kind: event == .opened ? .open : .close,
            device: device,
            app: name,
            date: Date(),
            metadata: [
                "audio": audio ? "1" : "0",
                "locked": unlocked ? "0" : "1",
            ]
        ))
        return .result()
    }
}

/// Coarse 5-bucket silent automation shortcut ("When any Social app is opened → Log Bucket Social")
/// so you only need 5 silent iOS automations instead of one per app.
struct LogActivityBucketIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Activity Bucket"
    static var description = IntentDescription("Log opening or closing a grouped app bucket (Social, Video, Messaging, Reading, AI) to Focus on the Mac.")
    static var openAppWhenRun = false

    enum Bucket: String, AppEnum {
        case social = "Social"
        case video = "Video"
        case messaging = "Messaging"
        case reading = "Reading"
        case ai = "AI"

        static var typeDisplayRepresentation: TypeDisplayRepresentation = "Bucket"
        static var caseDisplayRepresentations: [Bucket: DisplayRepresentation] = [
            .social: "Social / Feeds",
            .video: "Video (YouTube)",
            .messaging: "Messaging",
            .reading: "Reading / Notes",
            .ai: "AI Chats",
        ]

        var defaultCategory: String {
            switch self {
            case .social, .video: return "Leisure"
            case .messaging: return "Social"
            case .reading: return "Reading"
            case .ai: return "AI"
            }
        }
    }

    @Parameter(title: "Bucket") var bucket: Bucket
    @Parameter(title: "Event", default: .opened) var event: LogAppIntent.Event

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$bucket) \(\.$event)") }

    func perform() async throws -> some IntentResult {
        let device = await UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let unlocked = await UIApplication.shared.isProtectedDataAvailable
        let audio = AVAudioSession.sharedInstance().isOtherAudioPlaying
        try? await DeviceActivityCloud.save(DeviceActivity(
            kind: event == .opened ? .open : .close,
            device: device,
            app: bucket.rawValue,
            date: Date(),
            category: bucket.defaultCategory,
            metadata: [
                "audio": audio ? "1" : "0",
                "locked": unlocked ? "0" : "1",
                "bucket": bucket.rawValue,
            ]
        ))
        return .result()
    }
}
