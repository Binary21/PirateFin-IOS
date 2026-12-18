//
// PirateFin for iOS. The bottom tabs: Home, Search, Remote.
//

import SwiftUI

extension TabItem {

    static var pirateFinHome: TabItem {
        TabItem(id: "piratefin-home", title: "Home", systemImage: "house.fill") {
            PFHomeView()
        }
    }

    static var pirateFinRemote: TabItem {
        TabItem(id: "piratefin-remote", title: "Remote", systemImage: "appletvremote.gen4.fill") {
            PFRemotePlaceholderView()
        }
    }
}
