//
//  CarPlaySceneDelegate.swift
//  Runner
//

import UIKit
import CarPlay
import Flutter

@objc(CarPlaySceneDelegate)
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPInterfaceControllerDelegate {

    private var interfaceController: CPInterfaceController?
    private weak var registeredChannel: FlutterMethodChannel?

    private var homeTemplate: CPListTemplate?
    private var recentsTemplate: CPListTemplate?
    private var browseTemplate: CPListTemplate?
    private var libraryTemplate: CPListTemplate?
    private var tabBarTemplate: CPTabBarTemplate?

    private var activeSearchQuery: String = ""
    private var activeSearchSongs: [[String: Any]] = []
    private var activeSearchPlaylists: [[String: Any]] = []

    private var cachedHomeSections: [[String: Any]] = []
    private var cachedRecentSearches: [String] = []

    private let imageCache = NSCache<NSString, UIImage>()

    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    // MARK: - Flutter Channel Discovery & Cold-Boot Retry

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

    @discardableResult
    private func ensureMethodChannel() -> FlutterMethodChannel? {
        var resolved: FlutterMethodChannel?

        if let appDelegate = UIApplication.shared.delegate as? AppDelegate,
           let channel = appDelegate.carplayChannel {
            resolved = channel
        } else if let controller = findFlutterViewController() {
            let channel = FlutterMethodChannel(
                name: "com.saalai.salaimusicapp/carplay",
                binaryMessenger: controller.binaryMessenger
            )
            if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
                appDelegate.carplayChannel = channel
            }
            resolved = channel
        }

        if let channel = resolved, registeredChannel !== channel {
            registeredChannel = channel
            setupMethodChannelListener(on: channel)
        }

        return resolved
    }

    private func invokeFlutter(
        method: String,
        arguments: Any? = nil,
        retriesLeft: Int = 5,
        completion: @escaping (Any?) -> Void
    ) {
        guard let channel = ensureMethodChannel() else {
            if retriesLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    self?.invokeFlutter(
                        method: method,
                        arguments: arguments,
                        retriesLeft: retriesLeft - 1,
                        completion: completion
                    )
                }
            } else {
                completion(nil)
            }
            return
        }

        channel.invokeMethod(method, arguments: arguments) { [weak self] result in
            if (result as AnyObject) === (FlutterMethodNotImplemented as AnyObject), retriesLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self?.invokeFlutter(
                        method: method,
                        arguments: arguments,
                        retriesLeft: retriesLeft - 1,
                        completion: completion
                    )
                }
                return
            }
            completion(result)
        }
    }

    // MARK: - Scene Lifecycle

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
        imageCache.countLimit = 250

        let home = CPListTemplate(title: "Home", sections: [])
        home.tabTitle = "Home"
        home.tabImage = UIImage(systemName: "house.fill")
        homeTemplate = home

        let recents = CPListTemplate(title: "Recents", sections: [])
        recents.tabTitle = "Recents"
        recents.tabImage = UIImage(systemName: "clock")
        recentsTemplate = recents

        let browse = CPListTemplate(title: "Browse", sections: [])
        browse.tabTitle = "Browse"
        browse.tabImage = UIImage(systemName: "square.grid.2x2")
        browseTemplate = browse

        let library = CPListTemplate(title: "Library", sections: [])
        library.tabTitle = "Library"
        library.tabImage = UIImage(systemName: "books.vertical")
        libraryTemplate = library

        let allTabs: [CPTemplate] = [home, recents, browse, library]
        let allowedTabs = Array(allTabs.prefix(max(1, CPTabBarTemplate.maximumTabCount)))
        let tabBar = CPTabBarTemplate(templates: allowedTabs)
        tabBarTemplate = tabBar

        interfaceController.delegate = self
        interfaceController.setRootTemplate(tabBar, animated: false) { _, error in
            if let error = error {
                print("CARPLAY ROOT TEMPLATE ERROR: \(error)")
            }
        }

        ensureMethodChannel()
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([])

        reloadAllTabs()
        invokeFlutter(method: "refreshNowPlaying", retriesLeft: 2) { _ in }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        invokeFlutter(method: "refreshNowPlaying", retriesLeft: 2) { _ in }
    }

    func templateWillAppear(_ aTemplate: CPTemplate, animated: Bool) {
        if aTemplate is CPNowPlayingTemplate {
            invokeFlutter(method: "refreshNowPlaying", retriesLeft: 1) { _ in }
        }
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = nil
    }

    private func reloadAllTabs() {
        loadHomeData()
        loadRecentsData()
        loadRecentSearches()
        loadLibraryData()
    }

    private func setupMethodChannelListener(on channel: FlutterMethodChannel) {
        channel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
            guard let self = self else {
                result(false)
                return
            }
            switch call.method {
            case "reloadCarPlay":
                self.reloadAllTabs()
                result(true)
            case "reloadRecents":
                self.loadRecentsData()
                self.loadHomeData()
                result(true)
            case "reloadRecentSearches":
                self.loadRecentSearches()
                result(true)
            case "updateActiveSearch":
                if let args = call.arguments as? [String: Any] {
                    self.activeSearchQuery = (args["query"] as? String ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    self.activeSearchSongs = args["songs"] as? [[String: Any]] ?? []
                    self.activeSearchPlaylists = args["playlists"] as? [[String: Any]] ?? []
                    self.rebuildBrowseTab()
                }
                result(true)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    // MARK: - Data Loaders (4 Tabs)

    private func loadHomeData() {
        invokeFlutter(method: "getHomeData") { [weak self] result in
            guard let self = self,
                  let data = result as? [String: Any],
                  let sectionsData = data["sections"] as? [[String: Any]] else {
                return
            }

            self.cachedHomeSections = sectionsData
            let sections = self.buildSectionsFromHomeData(sectionsData)

            DispatchQueue.main.async {
                self.homeTemplate?.updateSections(sections)
                if self.activeSearchQuery.isEmpty {
                    self.rebuildBrowseTab()
                }
            }
        }
    }

    private func loadRecentsData() {
        invokeFlutter(method: "getRecentsData") { [weak self] result in
            guard let self = self,
                  let data = result as? [String: Any] else {
                return
            }

            let playlists = data["playlists"] as? [[String: Any]] ?? []
            let songs = data["songs"] as? [[String: Any]] ?? []

            var sections: [CPListSection] = []

            if !playlists.isEmpty {
                let cardRows = self.buildPlaylistCardRows(
                    sectionTitle: "Recently Played",
                    playlists: playlists
                )
                if !cardRows.isEmpty {
                    sections.append(CPListSection(items: cardRows, header: nil, sectionIndexTitle: nil))
                }
            }

            if !songs.isEmpty {
                let songItems = songs.map { dict in
                    self.makeSongListItem(from: dict, playlistId: "__recent__")
                }
                sections.append(CPListSection(items: songItems, header: "Recently Played Songs", sectionIndexTitle: nil))
            }

            if sections.isEmpty {
                let empty = CPListItem(text: "No recent playback yet", detailText: "Play music in Aruvi to see recents here", image: UIImage(systemName: "clock"))
                sections.append(CPListSection(items: [empty]))
            }

            DispatchQueue.main.async {
                self.recentsTemplate?.updateSections(sections)
            }
        }
    }

    private func loadLibraryData() {
        invokeFlutter(method: "getLibraryData") { [weak self] result in
            guard let self = self,
                  let data = result as? [String: Any] else {
                return
            }

            let playlists = data["playlists"] as? [[String: Any]] ?? []
            let sharedPlaylists = data["sharedPlaylists"] as? [[String: Any]] ?? []

            var sections: [CPListSection] = []

            if !playlists.isEmpty {
                let rows = self.buildPlaylistCardRows(
                    sectionTitle: "Your Library",
                    playlists: playlists
                )
                if !rows.isEmpty {
                    sections.append(CPListSection(items: rows, header: nil, sectionIndexTitle: nil))
                }
            }

            if !sharedPlaylists.isEmpty {
                let sharedRows = self.buildPlaylistCardRows(
                    sectionTitle: "Shared & Listen Together",
                    playlists: sharedPlaylists
                )
                if !sharedRows.isEmpty {
                    sections.append(CPListSection(items: sharedRows, header: nil, sectionIndexTitle: nil))
                }
            }

            if sections.isEmpty {
                let empty = CPListItem(text: "Your Library is empty", detailText: nil, image: UIImage(systemName: "books.vertical"))
                sections.append(CPListSection(items: [empty]))
            }

            DispatchQueue.main.async {
                self.libraryTemplate?.updateSections(sections)
            }
        }
    }

    private func loadRecentSearches() {
        invokeFlutter(method: "getRecentSearches") { [weak self] result in
            guard let self = self else { return }
            self.cachedRecentSearches = result as? [String] ?? []
            DispatchQueue.main.async {
                self.rebuildBrowseTab()
            }
        }
    }

    private func rebuildBrowseTab() {
        var sections: [CPListSection] = []

        if !activeSearchQuery.isEmpty {
            let headerText = "Results for \"\(activeSearchQuery)\""
            if !activeSearchPlaylists.isEmpty {
                let cardRows = buildPlaylistCardRows(
                    sectionTitle: headerText,
                    playlists: activeSearchPlaylists
                )
                if !cardRows.isEmpty {
                    sections.append(CPListSection(items: cardRows, header: nil, sectionIndexTitle: nil))
                }
            }

            if !activeSearchSongs.isEmpty {
                let songItems = activeSearchSongs.map { song in
                    makeSongListItem(from: song, playlistId: activeSearchQuery)
                }
                let songsHeader = activeSearchPlaylists.isEmpty ? headerText : "Songs"
                sections.append(CPListSection(items: songItems, header: songsHeader, sectionIndexTitle: nil))
            }

            if activeSearchPlaylists.isEmpty && activeSearchSongs.isEmpty {
                let emptyItem = CPListItem(text: "No results found", detailText: nil, image: nil)
                sections.append(CPListSection(items: [emptyItem], header: headerText, sectionIndexTitle: nil))
            }
        }

        if !cachedRecentSearches.isEmpty {
            let recentItems: [CPListItem] = cachedRecentSearches.map { query in
                let item = CPListItem(
                    text: query,
                    detailText: "Recent Search",
                    image: UIImage(systemName: "clock.arrow.circlepath")
                )
                item.accessoryType = .disclosureIndicator
                item.handler = { [weak self] _, completion in
                    self?.performSearch(query: query)
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: recentItems, header: "Recent Searches", sectionIndexTitle: nil))
        }

        if activeSearchQuery.isEmpty && !cachedHomeSections.isEmpty {
            let browseSections = buildSectionsFromHomeData(cachedHomeSections)
            sections.append(contentsOf: browseSections)
        } else if sections.isEmpty {
            let emptyItem = CPListItem(
                text: "Search on iPhone or browse playlists",
                detailText: "Live search results appear here automatically",
                image: UIImage(systemName: "magnifyingglass")
            )
            sections.append(CPListSection(items: [emptyItem]))
        }

        DispatchQueue.main.async {
            self.browseTemplate?.updateSections(sections)
        }
    }

    // MARK: - 3-Column Rounded-Square Cover-Art Playlist Cards

    private func buildSectionsFromHomeData(_ sectionsData: [[String: Any]]) -> [CPListSection] {
        var sections: [CPListSection] = []

        for sectionDict in sectionsData {
            let sectionTitle = sectionDict["title"] as? String ?? "Playlists"
            let itemsData = sectionDict["items"] as? [[String: Any]] ?? []
            if itemsData.isEmpty { continue }

            let playlistDicts = itemsData.filter { dict in
                let pid = dict["playlistId"] as? String ?? ""
                return !pid.isEmpty
            }
            let songDicts = itemsData.filter { dict in
                let pid = dict["playlistId"] as? String ?? ""
                return pid.isEmpty
            }

            if !playlistDicts.isEmpty {
                let cardRows = buildPlaylistCardRows(
                    sectionTitle: sectionTitle,
                    playlists: playlistDicts
                )
                if !cardRows.isEmpty {
                    sections.append(CPListSection(items: cardRows, header: nil, sectionIndexTitle: nil))
                }
            }

            if !songDicts.isEmpty {
                let songItems = songDicts.map { makeSongListItem(from: $0, playlistId: nil) }
                sections.append(CPListSection(items: songItems, header: sectionTitle, sectionIndexTitle: nil))
            }
        }

        return sections
    }

    private func buildPlaylistCardRows(
        sectionTitle: String,
        playlists: [[String: Any]]
    ) -> [CPListTemplateItem] {
        if playlists.isEmpty { return [] }

        let columnsPerRow = max(1, min(3, CPMaximumNumberOfGridImages))
        let cardSize = resolvedCardSize()
        let usesNativeTitles: Bool
        if #available(iOS 17.4, *) {
            usesNativeTitles = true
        } else {
            usesNativeTitles = false
        }

        var rows: [CPListTemplateItem] = []
        var startIdx = 0
        var chunkNumber = 0

        while startIdx < playlists.count {
            let endIdx = min(startIdx + columnsPerRow, playlists.count)
            let chunk = Array(playlists[startIdx..<endIdx])
            let rowHeader = (chunkNumber == 0) ? sectionTitle : ""

            var currentImages: [UIImage] = []
            var cardTitles: [String] = []

            for dict in chunk {
                let title = (dict["title"] as? String ?? "Playlist")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let subtitle = (dict["subtitle"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let playlistId = dict["playlistId"] as? String ?? ""
                let imageUrl = dict["imageUrl"] as? String ?? ""

                let combinedTitle = subtitle.isEmpty ? title : "\(title)\n\(subtitle)"
                cardTitles.append(combinedTitle)

                if let cached = cachedCardArtwork(
                    urlString: imageUrl,
                    title: title,
                    subtitle: subtitle,
                    embedCaption: !usesNativeTitles,
                    size: cardSize
                ) {
                    currentImages.append(cached)
                } else {
                    let placeholder = makePlaceholderCardImage(
                        title: title,
                        subtitle: subtitle,
                        isLikesCard: playlistId == "__liked__",
                        embedCaption: !usesNativeTitles,
                        size: cardSize
                    )
                    currentImages.append(placeholder)
                }
            }

            let rowItem: CPListImageRowItem
            if #available(iOS 17.4, *) {
                rowItem = CPListImageRowItem(
                    text: rowHeader,
                    images: currentImages,
                    imageTitles: cardTitles
                )
            } else {
                rowItem = CPListImageRowItem(
                    text: rowHeader,
                    images: currentImages
                )
            }

            rowItem.listImageRowHandler = { [weak self] _, selectedIndex, completion in
                guard let self = self, selectedIndex >= 0, selectedIndex < chunk.count else {
                    completion()
                    return
                }
                let selected = chunk[selectedIndex]
                let playlistId = selected["playlistId"] as? String ?? ""
                let title = selected["title"] as? String ?? "Playlist"
                if !playlistId.isEmpty {
                    self.openPlaylist(playlistId: playlistId, title: title)
                } else {
                    let songId = selected["songId"] as? String ?? ""
                    if !songId.isEmpty {
                        self.playSong(songId: songId)
                    }
                }
                completion()
            }

            rowItem.handler = { [weak self] _, completion in
                if let self = self, let first = chunk.first {
                    let playlistId = first["playlistId"] as? String ?? ""
                    let title = first["title"] as? String ?? "Playlist"
                    if !playlistId.isEmpty {
                        self.openPlaylist(playlistId: playlistId, title: title)
                    }
                }
                completion()
            }

            for (idx, dict) in chunk.enumerated() {
                let imageUrl = dict["imageUrl"] as? String ?? ""
                if imageUrl.isEmpty { continue }
                let title = (dict["title"] as? String ?? "Playlist")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let subtitle = (dict["subtitle"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                loadCardArtworkAsync(
                    urlString: imageUrl,
                    title: title,
                    subtitle: subtitle,
                    embedCaption: !usesNativeTitles,
                    size: cardSize
                ) { rendered in
                    guard let rendered = rendered else { return }
                    DispatchQueue.main.async {
                        if idx < currentImages.count {
                            currentImages[idx] = rendered
                            rowItem.update(currentImages)
                        }
                    }
                }
            }

            rows.append(rowItem)
            startIdx = endIdx
            chunkNumber += 1
        }

        return rows
    }

    // MARK: - Song List Items & Navigation

    private func makeSongListItem(from dict: [String: Any], playlistId: String?) -> CPListItem {
        let title = dict["title"] as? String ?? "Unknown Title"
        let subtitle = dict["subtitle"] as? String ?? ""
        let songId = dict["songId"] as? String ?? ""
        let imageUrl = dict["imageUrl"] as? String ?? ""
        let thumbSize = resolvedSongThumbSize()

        let initialImage = cachedSongThumb(urlString: imageUrl, size: thumbSize)
            ?? makeSongPlaceholderImage(size: thumbSize)

        let item = CPListItem(text: title, detailText: subtitle, image: initialImage)
        item.handler = { [weak self] _, completion in
            self?.playSong(songId: songId, playlistId: playlistId)
            completion()
        }

        if !imageUrl.isEmpty {
            loadSongThumbAsync(urlString: imageUrl, size: thumbSize) { rendered in
                guard let rendered = rendered else { return }
                DispatchQueue.main.async {
                    item.setImage(rendered)
                }
            }
        }

        return item
    }

    private func performSearch(query: String) {
        let resultsTemplate = CPListTemplate(title: "Results: \"\(query)\"", sections: [])

        DispatchQueue.main.async {
            self.interfaceController?.pushTemplate(resultsTemplate, animated: true, completion: nil)
        }

        invokeFlutter(method: "search", arguments: ["query": query]) { [weak self] result in
            guard let self = self,
                  let list = result as? [[String: Any]] else {
                return
            }

            var playlistDicts: [[String: Any]] = []
            var songDicts: [[String: Any]] = []

            for dict in list {
                let isPlaylist = dict["isPlaylist"] as? Bool ?? false
                if isPlaylist {
                    var normalized = dict
                    if (normalized["playlistId"] as? String ?? "").isEmpty {
                        normalized["playlistId"] = dict["songId"] as? String ?? ""
                    }
                    playlistDicts.append(normalized)
                } else {
                    songDicts.append(dict)
                }
            }

            var sections: [CPListSection] = []
            if !playlistDicts.isEmpty {
                let cardRows = self.buildPlaylistCardRows(
                    sectionTitle: "Playlists",
                    playlists: playlistDicts
                )
                if !cardRows.isEmpty {
                    sections.append(CPListSection(items: cardRows, header: nil, sectionIndexTitle: nil))
                }
            }

            if !songDicts.isEmpty {
                let songItems = songDicts.map { self.makeSongListItem(from: $0, playlistId: query) }
                sections.append(CPListSection(items: songItems, header: "Songs", sectionIndexTitle: nil))
            }

            if sections.isEmpty {
                let emptyItem = CPListItem(text: "No results found", detailText: nil, image: nil)
                sections.append(CPListSection(items: [emptyItem]))
            }

            DispatchQueue.main.async {
                resultsTemplate.updateSections(sections)
            }
        }
    }

    private func openPlaylist(playlistId: String, title: String) {
        let playlistSongsTemplate = CPListTemplate(title: title, sections: [])

        DispatchQueue.main.async {
            self.interfaceController?.pushTemplate(playlistSongsTemplate, animated: true, completion: nil)
        }

        invokeFlutter(method: "getPlaylistSongs", arguments: ["playlistId": playlistId]) { [weak self] result in
            guard let self = self,
                  let songs = result as? [[String: Any]] else {
                return
            }

            let items: [CPListItem]
            if songs.isEmpty {
                items = [CPListItem(text: "No songs in this playlist", detailText: nil, image: nil)]
            } else {
                items = songs.map { self.makeSongListItem(from: $0, playlistId: playlistId) }
            }

            DispatchQueue.main.async {
                playlistSongsTemplate.updateSections([CPListSection(items: items)])
            }
        }
    }

    private func playSong(songId: String, playlistId: String? = nil) {
        if songId.isEmpty { return }
        invokeFlutter(
            method: "playSong",
            arguments: [
                "songId": songId,
                "playlistId": playlistId as Any
            ]
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.pushNowPlayingIfNeeded()
            }
        }
    }

    private func pushNowPlayingIfNeeded() {
        guard let ic = interfaceController else { return }
        if ic.topTemplate is CPNowPlayingTemplate { return }
        if ic.templates.contains(where: { $0 is CPNowPlayingTemplate }) { return }
        ic.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
    }

    // MARK: - Artwork Downloading, Caching & Square Card Rendering

    private func resolvedCardSize() -> CGSize {
        let maxSz = CPListImageRowItem.maximumImageSize
        let rawSide = min(maxSz.width, maxSz.height)
        let side: CGFloat = (rawSide >= 60 && rawSide <= 360) ? rawSide : 160
        return CGSize(width: side, height: side)
    }

    private func resolvedSongThumbSize() -> CGSize {
        let maxSz = CPListItem.maximumImageSize
        let rawSide = min(maxSz.width, maxSz.height)
        let side: CGFloat = (rawSide >= 28 && rawSide <= 120) ? rawSide : 48
        return CGSize(width: side, height: side)
    }

    private func normalizedHttpsUrl(from raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if trimmed.hasPrefix("http://aruvi.thirai.net") {
            trimmed = "https://aruvi.thirai.net" + String(trimmed.dropFirst("http://aruvi.thirai.net".count))
        } else if trimmed.hasPrefix("/") {
            trimmed = "https://aruvi.thirai.net" + trimmed
        }
        if let direct = URL(string: trimmed) {
            return direct
        }
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
            return URL(string: encoded)
        }
        return nil
    }

    private func cardCacheKey(urlString: String, embedCaption: Bool, title: String, size: CGSize) -> NSString {
        let mode = embedCaption ? "cap_\(title)" : "plain"
        return "card_\(Int(size.width))_\(mode)_\(urlString)" as NSString
    }

    private func cachedCardArtwork(
        urlString: String,
        title: String,
        subtitle: String,
        embedCaption: Bool,
        size: CGSize
    ) -> UIImage? {
        if urlString.isEmpty { return nil }
        let key = cardCacheKey(urlString: urlString, embedCaption: embedCaption, title: title, size: size)
        return imageCache.object(forKey: key)
    }

    private func loadCardArtworkAsync(
        urlString: String,
        title: String,
        subtitle: String,
        embedCaption: Bool,
        size: CGSize,
        completion: @escaping (UIImage?) -> Void
    ) {
        let key = cardCacheKey(urlString: urlString, embedCaption: embedCaption, title: title, size: size)
        if let cached = imageCache.object(forKey: key) {
            completion(cached)
            return
        }
        guard let url = normalizedHttpsUrl(from: urlString) else {
            completion(nil)
            return
        }

        urlSession.dataTask(with: url) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let sourceImage = UIImage(data: data) else {
                completion(nil)
                return
            }
            let rendered = self.renderRoundedSquareCard(
                source: sourceImage,
                title: title,
                subtitle: subtitle,
                embedCaption: embedCaption,
                size: size
            )
            self.imageCache.setObject(rendered, forKey: key)
            completion(rendered)
        }.resume()
    }

    private func cachedSongThumb(urlString: String, size: CGSize) -> UIImage? {
        if urlString.isEmpty { return nil }
        let key = "song_\(Int(size.width))_\(urlString)" as NSString
        return imageCache.object(forKey: key)
    }

    private func loadSongThumbAsync(
        urlString: String,
        size: CGSize,
        completion: @escaping (UIImage?) -> Void
    ) {
        let key = "song_\(Int(size.width))_\(urlString)" as NSString
        if let cached = imageCache.object(forKey: key) {
            completion(cached)
            return
        }
        guard let url = normalizedHttpsUrl(from: urlString) else {
            completion(nil)
            return
        }

        urlSession.dataTask(with: url) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let sourceImage = UIImage(data: data) else {
                completion(nil)
                return
            }
            let rendered = self.renderRoundedSquareCard(
                source: sourceImage,
                title: "",
                subtitle: "",
                embedCaption: false,
                size: size,
                cornerRadius: 6
            )
            self.imageCache.setObject(rendered, forKey: key)
            completion(rendered)
        }.resume()
    }

    private func renderRoundedSquareCard(
        source: UIImage,
        title: String,
        subtitle: String,
        embedCaption: Bool,
        size: CGSize,
        cornerRadius: CGFloat? = nil
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 2.0
        format.opaque = false

        let radius = cornerRadius ?? max(10, size.width * 0.08)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()

            let srcSize = source.size
            if srcSize.width > 0 && srcSize.height > 0 {
                let scale = max(size.width / srcSize.width, size.height / srcSize.height)
                let drawW = srcSize.width * scale
                let drawH = srcSize.height * scale
                let drawRect = CGRect(
                    x: (size.width - drawW) * 0.5,
                    y: (size.height - drawH) * 0.5,
                    width: drawW,
                    height: drawH
                )
                source.draw(in: drawRect)
            } else {
                source.draw(in: rect)
            }

            if embedCaption && !title.isEmpty {
                drawBottomCaptionOverlay(in: ctx.cgContext, size: size, title: title, subtitle: subtitle)
            }
        }
    }

    private func makePlaceholderCardImage(
        title: String,
        subtitle: String,
        isLikesCard: Bool,
        embedCaption: Bool,
        size: CGSize
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 2.0
        format.opaque = false

        let radius = max(10, size.width * 0.08)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()

            let bgColor = isLikesCard
                ? UIColor(red: 0.55, green: 0.11, blue: 0.18, alpha: 1.0)
                : UIColor(red: 0.14, green: 0.15, blue: 0.19, alpha: 1.0)
            bgColor.setFill()
            ctx.fill(rect)

            let symbolName = isLikesCard ? "heart.fill" : "music.note.list"
            let config = UIImage.SymbolConfiguration(pointSize: size.width * 0.28, weight: .semibold)
            if let symbol = UIImage(systemName: symbolName, withConfiguration: config)?
                .withTintColor(UIColor.white.withAlphaComponent(0.85), renderingMode: .alwaysOriginal) {
                let symSize = symbol.size
                let symOrigin = CGPoint(
                    x: (size.width - symSize.width) * 0.5,
                    y: (size.height - symSize.height) * (embedCaption ? 0.38 : 0.5)
                )
                symbol.draw(at: symOrigin)
            }

            if embedCaption && !title.isEmpty {
                drawBottomCaptionOverlay(in: ctx.cgContext, size: size, title: title, subtitle: subtitle)
            }
        }
    }

    private func makeSongPlaceholderImage(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 2.0
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: 6).addClip()
            UIColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 1.0).setFill()
            ctx.fill(rect)

            let config = UIImage.SymbolConfiguration(pointSize: size.width * 0.42, weight: .medium)
            if let symbol = UIImage(systemName: "music.note", withConfiguration: config)?
                .withTintColor(UIColor.white.withAlphaComponent(0.8), renderingMode: .alwaysOriginal) {
                let symSize = symbol.size
                let symOrigin = CGPoint(
                    x: (size.width - symSize.width) * 0.5,
                    y: (size.height - symSize.height) * 0.5
                )
                symbol.draw(at: symOrigin)
            }
        }
    }

    private func drawBottomCaptionOverlay(
        in cgContext: CGContext,
        size: CGSize,
        title: String,
        subtitle: String
    ) {
        let overlayHeight = size.height * 0.38
        let overlayRect = CGRect(x: 0, y: size.height - overlayHeight, width: size.width, height: overlayHeight)
        UIColor.black.withAlphaComponent(0.68).setFill()
        cgContext.fill(overlayRect)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        let titleFont = UIFont.systemFont(ofSize: max(11, size.width * 0.085), weight: .semibold)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: titleFont,
            .foregroundColor: UIColor.white,
            .paragraphStyle: paragraph
        ]
        let pad: CGFloat = 8
        let titleRect = CGRect(
            x: pad,
            y: size.height - overlayHeight + 6,
            width: size.width - pad * 2,
            height: titleFont.lineHeight + 2
        )
        (title as NSString).draw(in: titleRect, withAttributes: titleAttrs)

        if !subtitle.isEmpty {
            let subFont = UIFont.systemFont(ofSize: max(9.5, size.width * 0.072), weight: .regular)
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: subFont,
                .foregroundColor: UIColor(white: 0.82, alpha: 1.0),
                .paragraphStyle: paragraph
            ]
            let subRect = CGRect(
                x: pad,
                y: titleRect.maxY + 1,
                width: size.width - pad * 2,
                height: subFont.lineHeight + 2
            )
            (subtitle as NSString).draw(in: subRect, withAttributes: subAttrs)
        }
    }
}
