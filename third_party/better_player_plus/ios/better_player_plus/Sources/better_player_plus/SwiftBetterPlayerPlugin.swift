import Foundation
import Flutter
import AVFoundation
import AVKit
import UIKit
import MediaPlayer

public class BetterPlayerPlugin: NSObject, FlutterPlugin, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    private var players: [Int64: BetterPlayer] = [:]
    private let registrar: FlutterPluginRegistrar

    private var dataSourceDict: [Int64: [String: Any]] = [:]
    private var timeObserverIdDict: [Int64: Any] = [:]
    // PATCH: keyed by image URL, not player id — see the comment in
    // setupRemoteCommandNotification.
    private var artworkImageDict: [String: MPMediaItemArtwork] = [:]
    private var cacheManager: CacheManager
    private var texturesCount: Int64 = -1
    private var notificationPlayer: BetterPlayer?
    private var remoteCommandsInitialized = false

    init(registrar: FlutterPluginRegistrar) {
        self.messenger = registrar.messenger()
        self.registrar = registrar
        self.cacheManager = CacheManager()
        super.init()
        self.cacheManager.setup()
    }

    @objc public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "better_player_channel", binaryMessenger: registrar.messenger())
        let instance = BetterPlayerPlugin(registrar: registrar)
        registrar.addMethodCallDelegate(instance, channel: channel)
        registrar.register(instance, withId: "com.jhomlala/better_player")
    }

    public func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol) { FlutterStandardMessageCodec.sharedInstance() }

    public func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        guard let dict = args as? [String: Any], let textureId = (dict["textureId"] as? NSNumber)?.int64Value, let player = players[textureId] else {
            return BetterPlayer()
        }
        return player
    }

    private func newTextureId() -> Int64 {
        texturesCount += 1
        return texturesCount
    }

    private func onPlayerSetup(_ player: BetterPlayer, result: FlutterResult) {
        let textureId = newTextureId()
        let eventChannel = FlutterEventChannel(name: "better_player_channel/videoEvents\(textureId)", binaryMessenger: messenger)
        player.setMixWithOthers(false)
        eventChannel.setStreamHandler(player)
        player.eventChannel = eventChannel
        players[textureId] = player
        result(["textureId": NSNumber(value: textureId)])
    }

    private func setupRemoteNotification(_ player: BetterPlayer) {
        notificationPlayer = player
        stopOtherUpdateListener(player)
        guard let dataSource = dataSourceDict[keyForPlayer(player)] else { return }
        let showNotification = (dataSource["showNotification"] as? NSNumber)?.boolValue ?? false
        let title = dataSource["title"] as? String
        let author = dataSource["author"] as? String
        let imageUrl = dataSource["imageUrl"] as? String
        if showNotification {
            setRemoteCommandsNotificationActive()
            setupRemoteCommands(player)
            setupRemoteCommandNotification(player, title: title, author: author, imageUrl: imageUrl)
            setupUpdateListener(player, title: title, author: author, imageUrl: imageUrl)
        }
    }

    private func setRemoteCommandsNotificationActive() {
        // PATCH: same reason as BetterPlayer.setupPipController - activating a
        // session whose category was never set leaves it .soloAmbient, which
        // neither survives backgrounding nor allows Picture in Picture.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    private func setRemoteCommandsNotificationNotActive() {
        if players.isEmpty {
            try? AVAudioSession.sharedInstance().setActive(false)
        }
        UIApplication.shared.endReceivingRemoteControlEvents()
    }

    /// PATCH 33: play from a headset or the lock screen. At the end of the
    /// item AVPlayer cannot play on, so the app is told "next" instead.
    private func remotePlay(_ player: BetterPlayer) {
        if let item = player.player.currentItem,
           item.duration.isNumeric,
           CMTimeGetSeconds(item.duration) > 0,
           CMTimeGetSeconds(item.currentTime()) >= CMTimeGetSeconds(item.duration) - 0.5 {
            player.eventSink?(["event": "skipToNext"])
        } else {
            player.eventSink?(["event": "play"])
        }
    }

    private func setupRemoteCommands(_ player: BetterPlayer) {
        if remoteCommandsInitialized { return }
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = false
        commandCenter.previousTrackCommand.isEnabled = false
        if #available(iOS 9.1, *) {
            commandCenter.changePlaybackPositionCommand.isEnabled = true
        }

        // PATCH 33: a headset's button arrives as the toggle, and this sent
        // "play" while playing and "pause" while paused - the press did
        // nothing either way. Inverted to what a toggle means. Play on a
        // finished video is reported as "next" so the app decides between
        // autoplay and a replay; AVPlayer will not play from its end.
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self, let player = self.notificationPlayer else { return .commandFailed }
            if player.isPlaying {
                player.eventSink?(["event": "pause"])
            } else {
                self.remotePlay(player)
            }
            return .success
        }

        commandCenter.playCommand.addTarget { [weak self] _ in
            guard let self = self, let player = self.notificationPlayer else { return .commandFailed }
            self.remotePlay(player)
            return .success
        }

        commandCenter.pauseCommand.addTarget { [weak self] _ in
            guard let self = self, let player = self.notificationPlayer else { return .commandFailed }
            player.eventSink?(["event": "pause"]) ; return .success
        }

        if #available(iOS 9.1, *) {
            commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
                guard let self = self, let player = self.notificationPlayer, let playbackEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                let time = CMTimeMakeWithSeconds(playbackEvent.positionTime, preferredTimescale: 1)
                let millis = BetterPlayerTimeUtils.cmTimeToMillis(time)
                player.seekTo(Int(millis))
                player.eventSink?(["event": "seek", "position": NSNumber(value: millis)])
                return .success
            }
        }
        remoteCommandsInitialized = true
    }

    private func setupRemoteCommandNotification(_ player: BetterPlayer, title: String?, author: String?, imageUrl: String?) {
        let positionSeconds = Double(player.position()) / 1000.0
        let durationSeconds = Double(player.duration()) / 1000.0
        var nowPlayingInfo: [String: Any] = [
            MPMediaItemPropertyArtist: author ?? "",
            MPMediaItemPropertyTitle: title ?? "",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: NSNumber(value: positionSeconds),
            MPMediaItemPropertyPlaybackDuration: NSNumber(value: durationSeconds),
            MPNowPlayingInfoPropertyPlaybackRate: NSNumber(value: 1)
        ]

        if let imageUrl = imageUrl {
            // PATCH: keyed by the image, not by the player.
            //
            // It used to key on the player's texture id. A host app that keeps
            // one long-lived player — which is how background audio survives
            // leaving the watch page — never changes that id, so the first
            // video's artwork was cached under it and every later video reused
            // it. The lock screen kept showing the first thumbnail for the rest
            // of the session.
            let key = imageUrl
            if let artwork = artworkImageDict[key] {
                nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
            } else {
                DispatchQueue.global(qos: .default).async { [weak self] in
                    guard let self = self else { return }
                    var tempImage: UIImage?
                    if imageUrl.contains("http") {
                        if let url = URL(string: imageUrl), let data = try? Data(contentsOf: url) { tempImage = UIImage(data: data) }
                    } else {
                        tempImage = UIImage(contentsOfFile: imageUrl)
                    }
                    if let image = tempImage {
                        let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                        self.artworkImageDict[key] = artwork
                        nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
                    }
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
                }
            }
        } else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
        }
    }

    private func keyForPlayer(_ player: BetterPlayer) -> Int64 {
        for (key, value) in players where value === player { return key }
        return -1
    }

    private func setupUpdateListener(_ player: BetterPlayer, title: String?, author: String?, imageUrl: String?) {
        let id = player.player.addPeriodicTimeObserver(forInterval: CMTimeMake(value: 1, timescale: 1), queue: nil) { [weak self] _ in
            guard let self = self else { return }
            self.setupRemoteCommandNotification(player, title: title, author: author, imageUrl: imageUrl)
        }
        let key = keyForPlayer(player)
        timeObserverIdDict[key] = id
    }

    private func disposeNotificationData(_ player: BetterPlayer) {
        if player === notificationPlayer {
            notificationPlayer = nil
            remoteCommandsInitialized = false
        }
        let key = keyForPlayer(player)
        if let id = timeObserverIdDict[key] { player.player.removeTimeObserver(id); timeObserverIdDict.removeValue(forKey: key) }
        // Artwork is cached per image, so there is nothing player-specific to
        // drop here. Clearing it all would only force a re-download of images
        // the next video may well use again.
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [:]
    }

    private func stopOtherUpdateListener(_ player: BetterPlayer) {
        // PATCH: removes this player's observer too, not only other players'.
        //
        // It used to skip the current player and then wipe the dictionary,
        // which loses the handle without ever removing the observer. Each
        // observer captures the title and artwork of the video it was created
        // for and rewrites them once a second, so with one long-lived player —
        // which is how this app keeps background audio alive — every video
        // left another one running. Pressing next changed the lock screen and
        // a stale observer changed it straight back: the flicker between the
        // new thumbnail and the old one.
        for (textureId, timeObserver) in timeObserverIdDict {
            if let playerToRemoveListener = players[textureId] {
                playerToRemoveListener.player.removeTimeObserver(timeObserver)
            }
        }
        timeObserverIdDict.removeAll()
    }
}

extension BetterPlayerPlugin {
    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "init" {
            for (_, player) in players { player.dispose() }
            players.removeAll()
            result(nil)
            return
        }
        if call.method == "create" {
            let player = BetterPlayer(frame: .zero)
            onPlayerSetup(player, result: result)
            return
        }

        guard let argsMap = call.arguments as? [String: Any], let textureId = (argsMap["textureId"] as? NSNumber)?.int64Value, let player = players[textureId] else {
            result(FlutterMethodNotImplemented)
            return
        }

        switch call.method {
        case "setDataSource":
            player.clear()
            let dataSource = argsMap["dataSource"] as? [String: Any] ?? [:]
            dataSourceDict[textureId] = dataSource
            // PATCH: refresh the lock screen for the new video here, not only
            // when a "play" call arrives. Autoplaying the next video starts
            // playback inside the plugin without one, so the lock screen kept
            // showing the previous title and artwork for the whole video.
            defer { setupRemoteNotification(player) }
            let assetArg = dataSource["asset"] as? String
            let uriArg = dataSource["uri"] as? String
            let key = dataSource["key"] as? String
            let certificateUrl = dataSource["certificateUrl"] as? String
            let licenseUrl = dataSource["licenseUrl"] as? String
            let headers = dataSource["headers"] as? [String: Any] ?? [:]
            let cacheKey = dataSource["cacheKey"] as? String
            let maxCacheSize = dataSource["maxCacheSize"] as? NSNumber
            let videoExtension = dataSource["videoExtension"] as? String
            let overriddenDuration = (dataSource["overriddenDuration"] as? NSNumber)?.intValue ?? 0

            let useCache = (dataSource["useCache"] as? NSNumber)?.boolValue ?? false
            if useCache { cacheManager.setMaxCacheSize(maxCacheSize) }

            if let assetArg = assetArg {
                let assetPath: String
                if let pkg = dataSource["package"] as? String, !pkg.isEmpty {
                    assetPath = registrar.lookupKey(forAsset: assetArg, fromPackage: pkg)
                } else {
                    assetPath = registrar.lookupKey(forAsset: assetArg)
                }
                player.setDataSourceAsset(assetPath, key: key, certificateUrl: certificateUrl, licenseUrl: licenseUrl, cacheKey: cacheKey, cacheManager: cacheManager, overriddenDuration: overriddenDuration)
            } else if let uriArg = uriArg, let url = URL(string: uriArg) {
                player.setDataSourceURL(url, key: key, certificateUrl: certificateUrl, licenseUrl: licenseUrl, headers: headers, useCache: useCache, cacheKey: cacheKey, cacheManager: cacheManager, overriddenDuration: overriddenDuration, videoExtension: videoExtension)
            } else {
                result(FlutterMethodNotImplemented)
                return
            }
            result(nil)
        case "dispose":
            player.clear()
            disposeNotificationData(player)
            setRemoteCommandsNotificationNotActive()
            players.removeValue(forKey: textureId)
            if players.isEmpty { try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation]) }
            result(nil)
        case "setLooping":
            if let looping = (argsMap["looping"] as? NSNumber)?.boolValue { player.isLooping = looping }
            result(nil)
        case "setVolume":
            if let vol = (argsMap["volume"] as? NSNumber)?.doubleValue { player.setVolume(vol) }
            result(nil)
        case "play":
            setupRemoteNotification(player)
            player.play(); result(nil)
        case "position":
            result(NSNumber(value: player.position()))
        case "absolutePosition":
            result(NSNumber(value: player.absolutePosition()))
        case "seekTo":
            if let location = (argsMap["location"] as? NSNumber)?.intValue { player.seekTo(location) }
            result(nil)
        case "pause":
            player.pause(); result(nil)
        case "preloadNext":
            // PATCH 34: see BetterPlayer.preloadNext.
            player.preloadNext(argsMap["uri"] as? String, headers: argsMap["headers"] as? [String: Any] ?? [:])
            result(nil)
        case "setSpeed":
            if let speed = (argsMap["speed"] as? NSNumber)?.doubleValue { player.setSpeed(speed, result: result) } else { result(nil) }
        case "setTrackParameters":
            let width = (argsMap["width"] as? NSNumber)?.intValue ?? 0
            let height = (argsMap["height"] as? NSNumber)?.intValue ?? 0
            let bitrate = (argsMap["bitrate"] as? NSNumber)?.intValue ?? 0
            player.setTrackParameters(width: width, height: height, bitrate: bitrate)
            result(nil)
        case "enablePictureInPicture":
            let left = (argsMap["left"] as? NSNumber)?.doubleValue ?? 0
            let top = (argsMap["top"] as? NSNumber)?.doubleValue ?? 0
            let width = (argsMap["width"] as? NSNumber)?.doubleValue ?? 0
            let height = (argsMap["height"] as? NSNumber)?.doubleValue ?? 0
            // PATCH: the result now carries the reason PiP did not start, or
            // nil on success. It used to return immediately and unconditionally,
            // so every native refusal reached Dart as a success.
            player.enablePictureInPicture(
                CGRect(x: left, y: top, width: width, height: height)
            ) { failure in
                result(failure)
            }
        case "setAutomaticPictureInPicture":
            // PATCH: opt-in automatic PiP on leaving the app. See
            // BetterPlayer.setAutomaticPictureInPicture for why a layer has to
            // exist during inline playback for this to work at all.
            let enabled = (argsMap["enabled"] as? NSNumber)?.boolValue ?? false
            let left = (argsMap["left"] as? NSNumber)?.doubleValue ?? 0
            let top = (argsMap["top"] as? NSNumber)?.doubleValue ?? 0
            let width = (argsMap["width"] as? NSNumber)?.doubleValue ?? 0
            let height = (argsMap["height"] as? NSNumber)?.doubleValue ?? 0
            player.setAutomaticPictureInPicture(enabled, frame: CGRect(x: left, y: top, width: width, height: height))
            result(nil)
        case "isPictureInPictureSupported":
            if #available(iOS 9.0, *), AVPictureInPictureController.isPictureInPictureSupported() {
                result(NSNumber(value: true)); return
            }
            result(NSNumber(value: false))
        case "disablePictureInPicture":
            player.disablePictureInPicture(); player.setPictureInPicture(false); result(nil)
        case "setAudioTrack":
            let name = argsMap["name"] as? String ?? ""
            let index = (argsMap["index"] as? NSNumber)?.intValue ?? 0
            player.setAudioTrack(name: name, index: index)
            result(nil)
        case "setMixWithOthers":
            let mix = (argsMap["mixWithOthers"] as? NSNumber)?.boolValue ?? false
            player.setMixWithOthers(mix)
            result(nil)
        case "preCache":
            let dataSource = argsMap["dataSource"] as? [String: Any] ?? [:]
            let urlArg = dataSource["uri"] as? String
            let cacheKey = dataSource["cacheKey"] as? String
            let headers = dataSource["headers"] as? [String: Any] ?? [:]
            let maxCacheSize = dataSource["maxCacheSize"] as? NSNumber
            let videoExtension = dataSource["videoExtension"] as? String
            if let urlArg = urlArg, let url = URL(string: urlArg) {
                if cacheManager.isPreCacheSupported(url: url, videoExtension: videoExtension) {
                    cacheManager.setMaxCacheSize(maxCacheSize)
                    cacheManager.preCacheURL(url, cacheKey: cacheKey, videoExtension: videoExtension, withHeaders: headers as NSDictionary as! [NSObject: AnyObject]) { _ in }
                } else {
                    NSLog("Pre cache is not supported for given data source.")
                }
            }
            result(nil)
        case "clearCache":
            cacheManager.clearCache(); result(nil)
        case "stopPreCache":
            let urlArg = argsMap["url"] as? String
            let cacheKey = argsMap["cacheKey"] as? String
            let videoExtension = argsMap["videoExtension"] as? String
            if let urlArg = urlArg, let url = URL(string: urlArg) {
                if cacheManager.isPreCacheSupported(url: url, videoExtension: videoExtension) {
                    cacheManager.stopPreCache(url, cacheKey: cacheKey) { _ in }
                } else {
                    NSLog("Stop pre cache is not supported for given data source.")
                }
            }
            result(nil)
        case "setAspectRatio":
            guard let aspectRatioValue = argsMap["ratio"] as? String else {
                result(nil)
                return
            }
            let aspectRatio: AVLayerVideoGravity = switch(aspectRatioValue) {
            case "aspect":
                    .resizeAspect
            case "fill":
                    .resizeAspectFill
            case "stretch":
                    .resize
            default: .resizeAspect
                
            }
            player.setAspectRatio(aspectRatio)
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        for (_, player) in players { player.disposeSansEventChannel() }
        players.removeAll()
    }
}
