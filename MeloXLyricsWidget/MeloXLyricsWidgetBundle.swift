import SwiftUI
import WidgetKit

@main
struct MeloXLyricsWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClariaPlayingWidget()
        ClariaQueueWidget()
        ClariaOfflineWidget()
        ClariaQuickWidget()
        LyricsLiveActivityWidget()
        DownloadActivityWidget()
    }
}
