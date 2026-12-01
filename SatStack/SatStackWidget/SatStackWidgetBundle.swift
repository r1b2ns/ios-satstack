import WidgetKit
import SwiftUI

@main
struct SatStackWidgetBundle: WidgetBundle {
    var body: some Widget {
        SatStackLiveActivity()
        #if WALLET_ENABLED
        WalletSyncLiveActivity()
        #endif
        SatStackWidgetGreedAndFear()
        SatStackWidgetTransactionFee()
        SatStackWidgetBlockHeight()
        SatStackWidgetNextHalving()
        SatStackWidgetFiatPrice()
    }
}
