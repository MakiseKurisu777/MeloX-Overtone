import AppIntents
import Foundation

nonisolated enum TransportAction: String, AppEnum {
    case previous, back, play, pause, forward, next
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "播放操作"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .previous: "上一首", .back: "后退 15 秒", .play: "播放",
        .pause: "暂停", .forward: "前进 15 秒", .next: "下一首"
    ]
}

// AudioPlaybackIntent is executed in the app process. Only that process owns a player.
@MainActor
enum ClariaTransport {
    static var execute: ((TransportAction) async -> Void)?
}

struct ControlClariaIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "控制 Claria 播放"
    static var isDiscoverable: Bool { false }
    @Parameter(title: "播放操作") var action: TransportAction
    init() {}
    init(_ action: TransportAction) { self.action = action }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let execute = ClariaTransport.execute else { throw CocoaError(.featureUnsupported) }
        await execute(action)
        return .result()
    }
}
