//
//  CarPlaySceneDelegate.swift
//  Runner
//

import UIKit
import CarPlay
import Flutter
import MediaPlayer
import AVFoundation

@objc(CarPlaySceneDelegate)
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPInterfaceControllerDelegate {

    private var interfaceController: CPInterfaceController?
    private weak var registeredChannel: FlutterMethodChannel?

    private var homeTemplate: CPListTemplate?
    private var recentsTemplate: CPListTemplate?
    private var browseTemplate: CPListTemplate?
    private var libraryTemplate: CPListTemplate?
    private var tabBarTemplate: CPTabBarTemplate?

    private weak var currentPushedListTemplate: CPListTemplate?
    private var currentPushedSongItems: [(songId: String, item: CPListItem)] = []

    private var activeSearchQuery: String = ""
    private var activeSearchSongs: [[String: Any]] = []
    private var activeSearchPlaylists: [[String: Any]] = []

    private var cachedHomeSections: [[String: Any]] = []
    private var cachedRecentsPlaylists: [[String: Any]] = []
    private var cachedRecentsSongs: [[String: Any]] = []
    private var cachedRecentSearches: [String] = []

    // Live Now Playing & Mini-Player state
    private var nowPlayingSongId: String = ""
    private var nowPlayingTitle: String = ""
    private var nowPlayingSubtitle: String = ""
    private var nowPlayingAlbum: String = ""
    private var nowPlayingImageUrl: String = ""
    private var nowPlayingDurationSec: Double = 0
    private var nowPlayingPositionSec: Double = 0
    private var nowPlayingIsPlaying: Bool = false
    private var nowPlayingSpeed: Double = 1.0
    private var lastMiniPlayerBannerSignature: String = ""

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
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate,
           let vc = appDelegate.findSceneFlutterViewController() {
            return vc
        }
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

        if let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared {
            appDelegate.ensureSharedFlutterEngineRunning()
            appDelegate.ensureFlutterChannels()
            resolved = appDelegate.carplayChannel
        }
        if resolved == nil, let controller = findFlutterViewController() {
            let channel = FlutterMethodChannel(
                name: "com.saalai.salaimusicapp/carplay",
                binaryMessenger: controller.binaryMessenger
            )
            if let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared {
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
        retriesLeft: Int = 15,
        completion: @escaping (Any?) -> Void
    ) {
        guard let channel = ensureMethodChannel() else {
            if retriesLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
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

    // MARK: - Native Remote Command Center & MPNowPlayingInfoCenter (Real CarPlay Hardware)

    private func configureRemoteCommandCenter() {
        let cc = MPRemoteCommandCenter.shared()

        // Disable stopCommand so CarPlay always displays Pause/Play instead of a Stop square
        cc.stopCommand.isEnabled = false
        cc.stopCommand.removeTarget(nil)

        cc.playCommand.isEnabled = true
        cc.playCommand.removeTarget(nil)
        cc.playCommand.addTarget(self, action: #selector(handleRemotePlay(_:)))

        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.removeTarget(nil)
        cc.pauseCommand.addTarget(self, action: #selector(handleRemotePause(_:)))

        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.removeTarget(nil)
        cc.togglePlayPauseCommand.addTarget(self, action: #selector(handleRemoteTogglePlayPause(_:)))

        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.removeTarget(nil)
        cc.nextTrackCommand.addTarget(self, action: #selector(handleRemoteNextTrack(_:)))

        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.removeTarget(nil)
        cc.previousTrackCommand.addTarget(self, action: #selector(handleRemotePreviousTrack(_:)))

        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.removeTarget(nil)
        cc.changePlaybackPositionCommand.addTarget(self, action: #selector(handleRemoteChangePosition(_:)))
    }

    @objc private func handleRemotePlay(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        nowPlayingIsPlaying = true
        applyNativeNowPlayingInfo()
        invokeFlutter(method: "remotePlay", retriesLeft: 2) { _ in }
        return .success
    }

    @objc private func handleRemotePause(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        nowPlayingIsPlaying = false
        applyNativeNowPlayingInfo()
        invokeFlutter(method: "remotePause", retriesLeft: 2) { _ in }
        return .success
    }

    @objc private func handleRemoteTogglePlayPause(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        nowPlayingIsPlaying.toggle()
        applyNativeNowPlayingInfo()
        invokeFlutter(method: "remoteTogglePlayPause", retriesLeft: 2) { _ in }
        return .success
    }

    @objc private func handleRemoteNextTrack(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        nowPlayingIsPlaying = true
        nowPlayingPositionSec = 0
        applyNativeNowPlayingInfo()
        invokeFlutter(method: "remoteNext", retriesLeft: 2) { _ in }
        return .success
    }

    @objc private func handleRemotePreviousTrack(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        nowPlayingIsPlaying = true
        nowPlayingPositionSec = 0
        applyNativeNowPlayingInfo()
        invokeFlutter(method: "remotePrevious", retriesLeft: 2) { _ in }
        return .success
    }

    @objc private func handleRemoteChangePosition(_ event: MPChangePlaybackPositionCommandEvent) -> MPRemoteCommandHandlerStatus {
        nowPlayingPositionSec = max(0, event.positionTime)
        applyNativeNowPlayingInfo()
        let posMs = Int(nowPlayingPositionSec * 1000.0)
        invokeFlutter(method: "remoteSeek", arguments: ["positionMs": posMs], retriesLeft: 1) { _ in }
        return .success
    }

    private func applyNativeNowPlayingInfo() {
        guard !nowPlayingTitle.isEmpty else { return }

        (UIApplication.shared.delegate as? AppDelegate)?.activatePlaybackAudioSessionForCarPlay()
        configureRemoteCommandCenter()

        let center = MPNowPlayingInfoCenter.default()
        var info = center.nowPlayingInfo ?? [String: Any]()

        info[MPMediaItemPropertyTitle] = nowPlayingTitle
        info[MPMediaItemPropertyArtist] = nowPlayingSubtitle.isEmpty ? "Aruvi Music" : nowPlayingSubtitle
        info[MPMediaItemPropertyAlbumTitle] = nowPlayingAlbum.isEmpty ? "Aruvi" : nowPlayingAlbum
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0.0, nowPlayingPositionSec)
        info[MPNowPlayingInfoPropertyPlaybackRate] = nowPlayingIsPlaying ? max(0.5, nowPlayingSpeed) : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0

        if nowPlayingDurationSec > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = nowPlayingDurationSec
        } else {
            info.removeValue(forKey: MPMediaItemPropertyPlaybackDuration)
        }

        let fullArtKey = "np_art_\(nowPlayingImageUrl)" as NSString
        if !nowPlayingImageUrl.isEmpty, let cachedFull = imageCache.object(forKey: fullArtKey) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cachedFull.size) { _ in cachedFull }
        } else if !nowPlayingImageUrl.isEmpty,
                  let thumb = cachedSongThumb(urlString: nowPlayingImageUrl, size: resolvedSongThumbSize()) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: thumb.size) { _ in thumb }
            loadFullNowPlayingArtworkAsync(urlString: nowPlayingImageUrl)
        } else if !nowPlayingImageUrl.isEmpty {
            loadFullNowPlayingArtworkAsync(urlString: nowPlayingImageUrl)
        }

        center.nowPlayingInfo = info
        center.playbackState = nowPlayingIsPlaying ? .playing : .paused
    }

    private func loadFullNowPlayingArtworkAsync(urlString: String) {
        let key = "np_art_\(urlString)" as NSString
        if imageCache.object(forKey: key) != nil { return }
        guard let url = normalizedHttpsUrl(from: urlString) else { return }

        urlSession.dataTask(with: url) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let img = UIImage(data: data) else { return }
            self.imageCache.setObject(img, forKey: key)
            DispatchQueue.main.async {
                guard self.nowPlayingImageUrl == urlString else { return }
                let center = MPNowPlayingInfoCenter.default()
                var info = center.nowPlayingInfo ?? [String: Any]()
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                center.nowPlayingInfo = info
                self.refreshMiniPlayerUI(forceBannerRebuild: true)
            }
        }.resume()
    }

    // MARK: - CarPlay Mini-Player (Top-Right Bar Button + Live Banner + Playing Indicators)

    private func makeNowPlayingBarButton() -> CPBarButton {
        return CPBarButton(title: "Now Playing ›") { [weak self] _ in
            self?.pushNowPlayingIfNeeded()
        }
    }

    private func makeMiniPlayerSection() -> CPListSection? {
        guard !nowPlayingTitle.isEmpty else { return nil }
        let thumbSize = resolvedSongThumbSize()
        let fullArtKey = "np_art_\(nowPlayingImageUrl)" as NSString
        let artImage: UIImage
        if !nowPlayingImageUrl.isEmpty, let full = imageCache.object(forKey: fullArtKey) {
            artImage = renderRoundedSquareCard(
                source: full,
                title: "",
                subtitle: "",
                embedCaption: false,
                size: thumbSize,
                cornerRadius: 6
            )
        } else if let thumb = cachedSongThumb(urlString: nowPlayingImageUrl, size: thumbSize) {
            artImage = thumb
        } else {
            artImage = makeSongPlaceholderImage(size: thumbSize)
        }

        let statusPrefix = nowPlayingIsPlaying ? "Playing" : "Paused"
        let detail = nowPlayingSubtitle.isEmpty
            ? "\(statusPrefix) • Tap to open player"
            : "\(statusPrefix) • \(nowPlayingSubtitle)"

        let item = CPListItem(text: nowPlayingTitle, detailText: detail, image: artImage)
        item.isPlaying = nowPlayingIsPlaying
        item.playingIndicatorLocation = .trailing
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, completion in
            completion()
            self?.pushNowPlayingIfNeeded()
        }
        return CPListSection(items: [item], header: "Now Playing", sectionIndexTitle: nil)
    }

    private func updateNavigationBarMiniPlayerButtons() {
        let hasActiveSong = !nowPlayingTitle.isEmpty
        let templates: [CPListTemplate?] = [
            homeTemplate,
            recentsTemplate,
            browseTemplate,
            libraryTemplate,
            currentPushedListTemplate
        ]
        for tpl in templates {
            guard let listTpl = tpl else { continue }
            listTpl.trailingNavigationBarButtons = hasActiveSong ? [makeNowPlayingBarButton()] : []
        }
    }

    private func updatePlayingIndicatorsInLists() {
        for entry in currentPushedSongItems {
            let isMatch = !nowPlayingSongId.isEmpty && entry.songId == nowPlayingSongId
            if entry.item.isPlaying != isMatch {
                entry.item.isPlaying = isMatch
            }
        }
    }

    private func refreshMiniPlayerUI(forceBannerRebuild: Bool = false) {
        updateNavigationBarMiniPlayerButtons()
        updatePlayingIndicatorsInLists()

        let sig = "\(nowPlayingSongId)|\(nowPlayingTitle)|\(nowPlayingSubtitle)|\(nowPlayingIsPlaying)|\(nowPlayingImageUrl)"
        if forceBannerRebuild || sig != lastMiniPlayerBannerSignature {
            lastMiniPlayerBannerSignature = sig
            rebuildHomeSectionsFromCache()
            rebuildRecentsSectionsFromCache()
        }
    }

    // MARK: - Scene Lifecycle

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
        imageCache.countLimit = 300

        if let appDelegate = (UIApplication.shared.delegate as? AppDelegate) ?? AppDelegate.shared {
            appDelegate.ensureSharedFlutterEngineRunning()
            appDelegate.activatePlaybackAudioSessionForCarPlay()
        }
        configureRemoteCommandCenter()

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
        CPNowPlayingTemplate.shared.isUpNextButtonEnabled = false
        CPNowPlayingTemplate.shared.isAlbumArtistButtonEnabled = false
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([])

        reloadAllTabs()
        invokeFlutter(method: "refreshNowPlaying", retriesLeft: 3) { _ in }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        (UIApplication.shared.delegate as? AppDelegate)?.activatePlaybackAudioSessionForCarPlay()
        configureRemoteCommandCenter()
        applyNativeNowPlayingInfo()
        invokeFlutter(method: "refreshNowPlaying", retriesLeft: 2) { _ in }
    }

    func templateWillAppear(_ aTemplate: CPTemplate, animated: Bool) {
        if aTemplate is CPNowPlayingTemplate {
            (UIApplication.shared.delegate as? AppDelegate)?.activatePlaybackAudioSessionForCarPlay()
            configureRemoteCommandCenter()
            applyNativeNowPlayingInfo()
            invokeFlutter(method: "refreshNowPlaying", retriesLeft: 1) { _ in }
        } else if let listTpl = aTemplate as? CPListTemplate {
            listTpl.trailingNavigationBarButtons = nowPlayingTitle.isEmpty ? [] : [makeNowPlayingBarButton()]
            updatePlayingIndicatorsInLists()
        }
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = nil
        self.currentPushedListTemplate = nil
        self.currentPushedSongItems.removeAll()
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
            case "updateNowPlaying":
                if let args = call.arguments as? [String: Any] {
                    self.handleFlutterNowPlayingUpdate(args)
                }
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

    private func handleFlutterNowPlayingUpdate(_ args: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let incomingTitle = (args["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if incomingTitle.isEmpty { return }

            self.nowPlayingSongId = args["songId"] as? String ?? self.nowPlayingSongId
            self.nowPlayingTitle = incomingTitle
            self.nowPlayingSubtitle = args["subtitle"] as? String ?? ""
            self.nowPlayingAlbum = args["album"] as? String ?? "Aruvi"
            let incomingImg = args["imageUrl"] as? String ?? ""
            if !incomingImg.isEmpty {
                self.nowPlayingImageUrl = incomingImg
            }
            if let durMs = (args["durationMs"] as? NSNumber)?.doubleValue, durMs > 0 {
                self.nowPlayingDurationSec = durMs / 1000.0
            }
            if let posMs = (args["positionMs"] as? NSNumber)?.doubleValue, posMs >= 0 {
                self.nowPlayingPositionSec = posMs / 1000.0
            }
            if let playing = args["isPlaying"] as? Bool {
                self.nowPlayingIsPlaying = playing
            }
            if let spd = (args["speed"] as? NSNumber)?.doubleValue, spd > 0 {
                self.nowPlayingSpeed = spd
            }

            self.applyNativeNowPlayingInfo()
            self.refreshMiniPlayerUI(forceBannerRebuild: false)
        }
    }

    // MARK: - Data Loaders (4 Tabs)

    private func rebuildHomeSectionsFromCache() {
        guard !cachedHomeSections.isEmpty || !nowPlayingTitle.isEmpty else { return }
        var sections: [CPListSection] = []
        if let mini = makeMiniPlayerSection() {
            sections.append(mini)
        }
        sections.append(contentsOf: buildSectionsFromHomeData(cachedHomeSections))
        homeTemplate?.trailingNavigationBarButtons = nowPlayingTitle.isEmpty ? [] : [makeNowPlayingBarButton()]
        homeTemplate?.updateSections(sections)
    }

    private func loadHomeData() {
        invokeFlutter(method: "getHomeData") { [weak self] result in
            guard let self = self,
                  let data = result as? [String: Any],
                  let sectionsData = data["sections"] as? [[String: Any]] else {
                return
            }

            self.cachedHomeSections = sectionsData
            DispatchQueue.main.async {
                self.rebuildHomeSectionsFromCache()
                if self.activeSearchQuery.isEmpty {
                    self.rebuildBrowseTab()
                }
            }
        }
    }

    private func rebuildRecentsSectionsFromCache() {
        var sections: [CPListSection] = []
        if let mini = makeMiniPlayerSection() {
            sections.append(mini)
        }

        if !cachedRecentsPlaylists.isEmpty {
            let cardRows = buildPlaylistCardRows(
                sectionTitle: "Recently Played",
                playlists: cachedRecentsPlaylists
            )
            if !cardRows.isEmpty {
                sections.append(CPListSection(items: cardRows, header: nil, sectionIndexTitle: nil))
            }
        }

        if !cachedRecentsSongs.isEmpty {
            let songItems = cachedRecentsSongs.map { dict in
                self.makeSongListItem(from: dict, playlistId: "__recent__", playlistTitle: "Recently Played")
            }
            sections.append(CPListSection(items: songItems, header: "Recently Played Songs", sectionIndexTitle: nil))
        }

        if sections.isEmpty {
            let empty = CPListItem(
                text: "No recent playback yet",
                detailText: "Play music in Aruvi to see recents here",
                image: UIImage(systemName: "clock")
            )
            sections.append(CPListSection(items: [empty]))
        }

        recentsTemplate?.trailingNavigationBarButtons = nowPlayingTitle.isEmpty ? [] : [makeNowPlayingBarButton()]
        recentsTemplate?.updateSections(sections)
    }

    private func loadRecentsData() {
        invokeFlutter(method: "getRecentsData") { [weak self] result in
            guard let self = self,
                  let data = result as? [String: Any] else {
                return
            }

            self.cachedRecentsPlaylists = data["playlists"] as? [[String: Any]] ?? []
            self.cachedRecentsSongs = data["songs"] as? [[String: Any]] ?? []

            DispatchQueue.main.async {
                self.rebuildRecentsSectionsFromCache()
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
                self.libraryTemplate?.trailingNavigationBarButtons = self.nowPlayingTitle.isEmpty ? [] : [self.makeNowPlayingBarButton()]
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
                    makeSongListItem(from: song, playlistId: activeSearchQuery, playlistTitle: headerText)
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
                    completion()
                    self?.performSearch(query: query)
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
            self.browseTemplate?.trailingNavigationBarButtons = self.nowPlayingTitle.isEmpty ? [] : [self.makeNowPlayingBarButton()]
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
                let songItems = songDicts.map { makeSongListItem(from: $0, playlistId: nil, playlistTitle: sectionTitle) }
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
                completion()
                guard let self = self, selectedIndex >= 0, selectedIndex < chunk.count else {
                    return
                }
                let selected = chunk[selectedIndex]
                let playlistId = selected["playlistId"] as? String ?? ""
                let title = selected["title"] as? String ?? "Playlist"
                if !playlistId.isEmpty {
                    self.openPlaylist(playlistId: playlistId, title: title)
                } else {
                    self.playSong(from: selected, playlistId: nil, playlistTitle: sectionTitle)
                }
            }

            rowItem.handler = { [weak self] _, completion in
                completion()
                if let self = self, let first = chunk.first {
                    let playlistId = first["playlistId"] as? String ?? ""
                    let title = first["title"] as? String ?? "Playlist"
                    if !playlistId.isEmpty {
                        self.openPlaylist(playlistId: playlistId, title: title)
                    }
                }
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

    // MARK: - Song List Items & Instant Navigation

    private func makeSongListItem(
        from dict: [String: Any],
        playlistId: String?,
        playlistTitle: String? = nil
    ) -> CPListItem {
        let title = dict["title"] as? String ?? "Unknown Title"
        let subtitle = dict["subtitle"] as? String ?? ""
        let songId = dict["songId"] as? String ?? ""
        let imageUrl = dict["imageUrl"] as? String ?? ""
        let thumbSize = resolvedSongThumbSize()

        let initialImage = cachedSongThumb(urlString: imageUrl, size: thumbSize)
            ?? makeSongPlaceholderImage(size: thumbSize)

        let item = CPListItem(text: title, detailText: subtitle, image: initialImage)
        item.isPlaying = !nowPlayingSongId.isEmpty && songId == nowPlayingSongId
        item.playingIndicatorLocation = .trailing
        item.handler = { [weak self] _, completion in
            // Complete CarPlay tap immediately so the row never hangs with a 9-second spinner
            completion()
            self?.playSong(from: dict, playlistId: playlistId, playlistTitle: playlistTitle)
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
        resultsTemplate.trailingNavigationBarButtons = nowPlayingTitle.isEmpty ? [] : [makeNowPlayingBarButton()]
        currentPushedListTemplate = resultsTemplate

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

            var trackedItems: [(songId: String, item: CPListItem)] = []
            if !songDicts.isEmpty {
                let songItems = songDicts.map { sDict -> CPListItem in
                    let it = self.makeSongListItem(from: sDict, playlistId: query, playlistTitle: "Search: \(query)")
                    trackedItems.append((songId: sDict["songId"] as? String ?? "", item: it))
                    return it
                }
                sections.append(CPListSection(items: songItems, header: "Songs", sectionIndexTitle: nil))
            }

            if sections.isEmpty {
                let emptyItem = CPListItem(text: "No results found", detailText: nil, image: nil)
                sections.append(CPListSection(items: [emptyItem]))
            }

            DispatchQueue.main.async {
                self.currentPushedSongItems = trackedItems
                resultsTemplate.trailingNavigationBarButtons = self.nowPlayingTitle.isEmpty ? [] : [self.makeNowPlayingBarButton()]
                resultsTemplate.updateSections(sections)
            }
        }
    }

    private func openPlaylist(playlistId: String, title: String) {
        let playlistSongsTemplate = CPListTemplate(title: title, sections: [])
        playlistSongsTemplate.trailingNavigationBarButtons = nowPlayingTitle.isEmpty ? [] : [makeNowPlayingBarButton()]
        currentPushedListTemplate = playlistSongsTemplate
        currentPushedSongItems.removeAll()

        DispatchQueue.main.async {
            self.interfaceController?.pushTemplate(playlistSongsTemplate, animated: true, completion: nil)
        }

        invokeFlutter(method: "getPlaylistSongs", arguments: ["playlistId": playlistId]) { [weak self] result in
            guard let self = self,
                  let songs = result as? [[String: Any]] else {
                return
            }

            let items: [CPListItem]
            var trackedItems: [(songId: String, item: CPListItem)] = []
            if songs.isEmpty {
                items = [CPListItem(text: "No songs in this playlist", detailText: nil, image: nil)]
            } else {
                let playIcon = UIImage(systemName: "play.circle.fill")?.withTintColor(
                    UIColor(red: 0.90, green: 0.04, blue: 0.08, alpha: 1.0),
                    renderingMode: .alwaysOriginal
                )
                let playAllItem = CPListItem(
                    text: "Play All",
                    detailText: "\(songs.count) \(songs.count == 1 ? "Song" : "Songs") • \(title)",
                    image: playIcon
                )
                playAllItem.handler = { [weak self] _, completion in
                    completion()
                    if let self = self, let firstSong = songs.first {
                        self.playSong(from: firstSong, playlistId: playlistId, playlistTitle: title)
                    }
                }
                let songItems = songs.map { sDict -> CPListItem in
                    let it = self.makeSongListItem(from: sDict, playlistId: playlistId, playlistTitle: title)
                    trackedItems.append((songId: sDict["songId"] as? String ?? "", item: it))
                    return it
                }
                items = [playAllItem] + songItems
            }

            DispatchQueue.main.async {
                self.currentPushedSongItems = trackedItems
                playlistSongsTemplate.trailingNavigationBarButtons = self.nowPlayingTitle.isEmpty ? [] : [self.makeNowPlayingBarButton()]
                playlistSongsTemplate.updateSections([CPListSection(items: items)])
            }
        }
    }

    private func playSong(from dict: [String: Any], playlistId: String? = nil, playlistTitle: String? = nil) {
        let songId = dict["songId"] as? String ?? ""
        let title = (dict["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if songId.isEmpty && title.isEmpty { return }

        let subtitle = dict["subtitle"] as? String ?? ""
        let imageUrl = dict["imageUrl"] as? String ?? ""

        // 1. Optimistically populate MPNowPlayingInfoCenter & Mini-Player in 0ms
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.nowPlayingSongId = songId
            self.nowPlayingTitle = title.isEmpty ? "Playing..." : title
            self.nowPlayingSubtitle = subtitle
            self.nowPlayingAlbum = playlistTitle ?? "Aruvi"
            self.nowPlayingImageUrl = imageUrl
            self.nowPlayingDurationSec = 0
            self.nowPlayingPositionSec = 0
            self.nowPlayingIsPlaying = true

            self.applyNativeNowPlayingInfo()
            self.refreshMiniPlayerUI(forceBannerRebuild: false)

            // 2. Open CPNowPlayingTemplate IMMEDIATELY (0ms — no waiting for network/stream/ads!)
            self.pushNowPlayingIfNeeded()
        }

        // 3. Start audio playback asynchronously in Dart
        invokeFlutter(
            method: "playSong",
            arguments: [
                "songId": songId,
                "playlistId": playlistId as Any,
                "title": title
            ]
        ) { _ in }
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
            self.imageCache.setObject(sourceImage, forKey: "np_art_\(urlString)" as NSString)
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
