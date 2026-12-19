//
// PirateFin for iOS. The PirateFin look on the system parts every screen shares: navigation bars, the tab bar,
// lists and grouped lists (settings, sign in, search), switches and pickers. SwiftUI views on top use PFColor.
//

import SwiftUI
import UIKit

enum PFAppearance {

    static func apply() {
        let background = UIColor(PFColor.background)
        let surface = UIColor(PFColor.surface)
        let red = UIColor(PFColor.red)

        // Navigation bars: the page's own dark grey, white titles.
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = background
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().tintColor = .white

        // Tab bar: near black; the chosen tab white, the others grey (like the TV and web).
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(red: 13 / 255, green: 13 / 255, blue: 13 / 255, alpha: 0.96)
        tab.shadowColor = UIColor(white: 0.15, alpha: 1)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.iconColor = UIColor(PFColor.muted)
            item.normal.titleTextAttributes = [.foregroundColor: UIColor(PFColor.muted)]
            item.selected.iconColor = .white
            item.selected.titleTextAttributes = [.foregroundColor: UIColor.white]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        // Lists: PirateFin's background behind, its surface grey for rows.
        UITableView.appearance().backgroundColor = background
        UICollectionView.appearance().backgroundColor = background
        UITableViewCell.appearance().backgroundColor = surface

        UISwitch.appearance().onTintColor = red
        UISegmentedControl.appearance().selectedSegmentTintColor = UIColor(PFColor.raised)
        UIRefreshControl.appearance().tintColor = .white
    }
}
