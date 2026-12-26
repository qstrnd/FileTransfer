import SwiftUI
import WidgetKit

@main
struct TransferWidgetBundle: WidgetBundle {
    var body: some Widget {
        SendWidget()
        ClipboardControl()
        LatestPhotoControl()
        BrowserControl()
        TransferLiveActivity()
    }
}
