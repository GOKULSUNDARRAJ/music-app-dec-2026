//
//  CarPlaySceneDelegate.swift
//  Runner
//
//  Created by Braintree Infotech on 15/07/26.
//

import UIKit
import CarPlay
import Flutter

@objc(CarPlaySceneDelegate)
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {

    private var interfaceController: CPInterfaceController?
    
    private var homeTemplate: CPListTemplate?
    private var searchTabTemplate: CPListTemplate?
    private var tabBarTemplate: CPTabBarTemplate?

    private var activeSearchQuery: String = ""
    private var activeSearchSongs: [[String: Any]] = []
    private var activeSearchPlaylists: [[String: Any]] = []

    private func findFlutterViewController() -> FlutterViewController? {
        for scene in UIApplication.shared.connectedScenes {
            if let windowScene = scene as? UIWindowScene {
                for window in windowScene.windows {
                    if let rootVC = window.rootViewController as? FlutterViewController {
                        return rootVC
                    }
                    if let rootVC = window.rootViewController {
                        for child in rootVC.children {
                            if let flutterVC = child as? FlutterViewController {
                                return flutterVC
                            }
                        }
                    }
                }
            }
        }
        return nil
    }

    private var methodChannel: FlutterMethodChannel? {
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate,
           let channel = appDelegate.carplayChannel {
            return channel
        }
        
        if let controller = findFlutterViewController() {
            print("🚗 CARPLAY: DYNAMICALLY FOUND FLUTTER VIEW CONTROLLER")
            let channel = FlutterMethodChannel(
                name: "com.saalai.salaimusicapp/carplay",
                binaryMessenger: controller.binaryMessenger
            )
            if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
                appDelegate.carplayChannel = channel
            }
            return channel
        }
        
        print("❌ CARPLAY: COULD NOT LOCATE FLUTTER VIEW CONTROLLER")
        return nil
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        print("🚗 CARPLAY DID CONNECT")
        self.interfaceController = interfaceController

        // Create Home Template
        homeTemplate = CPListTemplate(title: "Home", sections: [])
        homeTemplate?.tabTitle = "Home"
        homeTemplate?.tabImage = UIImage(systemName: "house.fill")

        // Create Search Tab Template (which lists search history & suggestions)
        searchTabTemplate = CPListTemplate(title: "Search", sections: [])
        searchTabTemplate?.tabTitle = "Search"
        searchTabTemplate?.tabImage = UIImage(systemName: "magnifyingglass")

        // Create Tab Bar
        if let home = homeTemplate, let searchTab = searchTabTemplate {
            tabBarTemplate = CPTabBarTemplate(templates: [home, searchTab])
            interfaceController.setRootTemplate(tabBarTemplate!, animated: false) { success, error in
                print("🚗 ROOT TEMPLATE SUCCESS: \(success)")
                if let error = error {
                    print("❌ ROOT TEMPLATE ERROR: \(error)")
                }
            }
        }

        // Listen for callbacks from Flutter
        setupMethodChannelListener()
        
        // Reset Now Playing buttons to default (no custom shuffle/repeat buttons)
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([])
        
        // Load data
        loadHomeData()
        loadRecentSearches()
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController
    ) {
        print("🚗 CARPLAY DID DISCONNECT")
        self.interfaceController = nil
    }

    private func setupMethodChannelListener() {
        methodChannel?.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
            if call.method == "reloadCarPlay" {
                self?.loadHomeData()
                self?.loadRecentSearches()
                result(true)
            } else if call.method == "updateActiveSearch" {
                if let args = call.arguments as? [String: Any] {
                    self?.activeSearchQuery = args["query"] as? String ?? ""
                    self?.activeSearchSongs = args["songs"] as? [[String: Any]] ?? []
                    self?.activeSearchPlaylists = args["playlists"] as? [[String: Any]] ?? []
                    
                    print("🚗 CARPLAY: RECEIVED ACTIVE SEARCH UPDATE: \(self?.activeSearchQuery ?? "")")
                    self?.loadRecentSearches()
                }
                result(true)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }

    private func loadHomeData() {
        print("🚗 FETCHING HOME DATA")
        methodChannel?.invokeMethod("getHomeData", arguments: nil) { [weak self] result in
            guard let self = self else { return }
            
            if let error = result as? FlutterError {
                print("❌ ERROR fetching home data: \(error.message ?? "")")
                return
            }
            
            guard let data = result as? [String: Any],
                  let sectionsData = data["sections"] as? [[String: Any]] else {
                print("❌ Invalid data received for Home Screen")
                return
            }
            
            print("🚗 CARPLAY: LOADED DYNAMIC HOME SECTIONS: \(sectionsData.count)")

            var sections: [CPListSection] = []
            
            for sectionDict in sectionsData {
                let sectionTitle = sectionDict["title"] as? String ?? "Playlists"
                let itemsData = sectionDict["items"] as? [[String: Any]] ?? []
                
                var items: [CPListItem] = []
                for itemDict in itemsData {
                    let itemTitle = itemDict["title"] as? String ?? "Playlist"
                    let subtitle = itemDict["subtitle"] as? String ?? ""
                    let playlistId = itemDict["playlistId"] as? String ?? ""
                    
                    let item = CPListItem(text: itemTitle, detailText: subtitle, image: UIImage(systemName: "music.note.list"))
                    item.accessoryType = .disclosureIndicator
                    item.handler = { [weak self] item, completion in
                        guard let self = self else { completion(); return }
                        if playlistId.isEmpty {
                            let songId = itemDict["songId"] as? String ?? ""
                            self.playSong(songId: songId)
                        } else {
                            self.openPlaylist(playlistId: playlistId, title: itemTitle)
                        }
                        completion()
                    }
                    items.append(item)
                }
                
                if !items.isEmpty {
                    sections.append(CPListSection(items: items, header: sectionTitle, sectionIndexTitle: nil))
                }
            }
            
            DispatchQueue.main.async {
                self.homeTemplate?.updateSections(sections)
            }
        }
    }

    private func loadRecentSearches() {
        print("🚗 FETCHING RECENT SEARCHES")
        methodChannel?.invokeMethod("getRecentSearches", arguments: nil) { [weak self] result in
            guard let self = self else { return }
            
            var sections: [CPListSection] = []
            
            // 1. Active Live Search results from phone (if user is currently typing)
            if !self.activeSearchQuery.isEmpty {
                var searchItems: [CPListItem] = []
                
                // Add matching playlists first
                for p in self.activeSearchPlaylists {
                    let title = p["title"] as? String ?? "Playlist"
                    let playlistId = p["playlistId"] as? String ?? ""
                    let item = CPListItem(text: title, detailText: "Playlist", image: UIImage(systemName: "music.note.list"))
                    item.accessoryType = .disclosureIndicator
                    item.handler = { [weak self] item, completion in
                        guard let self = self else { completion(); return }
                        self.openPlaylist(playlistId: playlistId, title: title)
                        completion()
                    }
                    searchItems.append(item)
                }
                
                // Add matching songs next
                for song in self.activeSearchSongs {
                    let title = song["title"] as? String ?? "Unknown Title"
                    let subtitle = song["subtitle"] as? String ?? ""
                    let songId = song["songId"] as? String ?? ""
                    let item = CPListItem(text: title, detailText: subtitle, image: UIImage(systemName: "music.note"))
                    item.handler = { [weak self] item, completion in
                        guard let self = self else { completion(); return }
                        self.playSong(songId: songId, playlistId: self.activeSearchQuery)
                        completion()
                    }
                    searchItems.append(item)
                }
                
                if !searchItems.isEmpty {
                    sections.append(CPListSection(items: searchItems, header: "Results for \"\(self.activeSearchQuery)\"", sectionIndexTitle: nil))
                } else {
                    let emptyItem = CPListItem(text: "No results found", detailText: nil, image: nil)
                    sections.append(CPListSection(items: [emptyItem], header: "Results for \"\(self.activeSearchQuery)\"", sectionIndexTitle: nil))
                }
            }
            
            // 2. Recent Searches
            let queries = result as? [String] ?? []
            print("🚗 CARPLAY: LOADED RECENT SEARCHES: \(queries.count)")

            var recentItems: [CPListItem] = []
            if !queries.isEmpty {
                for query in queries {
                    let item = CPListItem(text: query, detailText: "Recent Search", image: UIImage(systemName: "history"))
                    item.handler = { [weak self] item, completion in
                        guard let self = self else { completion(); return }
                        self.performSearch(query: query)
                        completion()
                    }
                    recentItems.append(item)
                }
            } else {
                let emptyItem = CPListItem(text: "No recent searches", detailText: "Use iPhone to search", image: nil)
                recentItems.append(emptyItem)
            }
            
            sections.append(CPListSection(items: recentItems, header: "Recent Searches", sectionIndexTitle: nil))
            
            DispatchQueue.main.async {
                self.searchTabTemplate?.updateSections(sections)
            }
        }
    }

    private func performSearch(query: String) {
        let resultsTemplate = CPListTemplate(title: "Results: \"\(query)\"", sections: [])
        
        DispatchQueue.main.async {
            self.interfaceController?.pushTemplate(resultsTemplate, animated: true, completion: nil)
        }
        
        methodChannel?.invokeMethod("search", arguments: ["query": query]) { [weak self] result in
            guard let self = self else { return }
            
            guard let list = result as? [[String: Any]] else {
                return
            }
            
            let items = list.map { dict -> CPListItem in
                let title = dict["title"] as? String ?? "Unknown"
                let subtitle = dict["subtitle"] as? String ?? ""
                let songId = dict["songId"] as? String ?? ""
                let isPlaylist = dict["isPlaylist"] as? Bool ?? false
                
                if isPlaylist {
                    let item = CPListItem(text: title, detailText: "Playlist", image: UIImage(systemName: "music.note.list"))
                    item.accessoryType = .disclosureIndicator
                    item.handler = { [weak self] item, completion in
                        self?.openPlaylist(playlistId: songId, title: title)
                        completion()
                    }
                    return item
                } else {
                    let item = CPListItem(text: title, detailText: subtitle, image: UIImage(systemName: "music.note"))
                    item.handler = { [weak self] item, completion in
                        self?.playSong(songId: songId, playlistId: query)
                        completion()
                    }
                    return item
                }
            }
            
            DispatchQueue.main.async {
                resultsTemplate.updateSections([CPListSection(items: items)])
            }
        }
    }

    private func openPlaylist(playlistId: String, title: String) {
        let playlistSongsTemplate = CPListTemplate(title: title, sections: [])
        
        DispatchQueue.main.async {
            self.interfaceController?.pushTemplate(playlistSongsTemplate, animated: true, completion: nil)
        }
        
        methodChannel?.invokeMethod("getPlaylistSongs", arguments: ["playlistId": playlistId]) { [weak self] result in
            guard let self = self else { return }
            
            guard let songs = result as? [[String: Any]] else {
                return
            }
            
            let items = songs.map { song -> CPListItem in
                let sTitle = song["title"] as? String ?? "Unknown Title"
                let sSubtitle = song["subtitle"] as? String ?? ""
                let songId = song["songId"] as? String ?? ""
                let item = CPListItem(text: sTitle, detailText: sSubtitle, image: UIImage(systemName: "music.note"))
                item.handler = { [weak self] item, completion in
                    self?.playSong(songId: songId, playlistId: playlistId)
                    completion()
                }
                return item
            }
            
            DispatchQueue.main.async {
                playlistSongsTemplate.updateSections([CPListSection(items: items)])
            }
        }
    }

    private func playSong(songId: String, playlistId: String? = nil) {
        methodChannel?.invokeMethod("playSong", arguments: [
            "songId": songId,
            "playlistId": playlistId as Any
        ])
    }
}
