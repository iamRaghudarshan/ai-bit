import AVKit
import Flutter
import MediaPlayer
import UIKit
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Talks to `RemoteCommands` on the Dart side.
  private var remote: FlutterMethodChannel?
  private var targetsAttached = false

  /// Background time held across the screen-off sound-only switch, so iOS
  /// does not suspend the app in the moment the sound is paused.
  private var backgroundWork: UIBackgroundTaskIdentifier = .invalid

  /// Background time held from the end of one video to the start of the next
  /// while the app is in the background (KeepAwake in Dart). When the sound
  /// stops at a video's end iOS may suspend the app, and the next video's
  /// suggestions and stream are then never fetched. Separate from
  /// `backgroundWork` so neither ends the other's task.
  private var betweenVideos: UIBackgroundTaskIdentifier = .invalid

  /// Bytes AVPlayer itself downloaded, per player item, for "data used
  /// today". iOS gives an app no counter of its own traffic, but every
  /// AVPlayerItem keeps an access log whose events carry
  /// `numberOfBytesTransferred` - real bytes, not watch time times a bitrate.
  /// Items are held weakly; a finished item's last total is kept in
  /// `retiredPlayerBytes`.
  private final class ItemBytes {
    weak var item: AVPlayerItem?
    var last: Int64 = 0
    init(_ item: AVPlayerItem) { self.item = item }
  }
  private var itemBytes: [ObjectIdentifier: ItemBytes] = [:]
  private var retiredPlayerBytes: Int64 = 0

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // New-upload notifications: shown while the app is open too, and the
    // periodic background check, whose engine needs the plugins registered.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "ai.bit.newUploads",
      earliestBeginInSeconds: NSNumber(value: 2 * 60 * 60)
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // The Cast button is the system output-route picker, which only Apple's
    // own view can present.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RoutePicker") {
      registrar.register(
        RoutePickerViewFactory(),
        withId: "ai.bit/route_picker"
      )
    }

    // Registered here, off a plugin registrar, rather than from the window's
    // root view controller.
    //
    // This app has a SceneDelegate, so the scene owns the window and creates
    // it after `didFinishLaunchingWithOptions` has already returned. Reading
    // `window?.rootViewController` there found nil, the channel was never
    // registered, and every call from Dart hit a missing plugin — which is why
    // the lock screen still showed seek arrows instead of the skip buttons.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AIBitRemoteCommands") {
      setupRemoteChannel(messenger: registrar.messenger())
      setupAwakeChannel(messenger: registrar.messenger())
      observeAudioSession()
      observePlayerTraffic()
    }
  }

  /// Phone calls, alarms, and headphones or Bluetooth going away.
  ///
  /// The player plugin does not listen for any of this, so an incoming call
  /// ducked the audio and left the video running underneath — it kept playing
  /// through the call and carried on past the end of it, having lost the part
  /// you were watching. Neither notification is something Flutter can observe
  /// on its own, so they are forwarded to the app, which owns the decision.
  private func observeAudioSession() {
    let centre = NotificationCenter.default

    centre.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: AVAudioSession.sharedInstance(),
      queue: .main
    ) { [weak self] note in
      guard let info = note.userInfo,
            let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw)
      else { return }

      switch type {
      case .began:
        self?.remote?.invokeMethod("interruptionBegan", arguments: nil)
      case .ended:
        // Only resume when the system says the interruption is over and it is
        // appropriate to. Resuming regardless would start playing over the top
        // of whatever took over.
        let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
        if options.contains(.shouldResume) {
          self?.remote?.invokeMethod("interruptionEnded", arguments: nil)
        }
      @unknown default:
        break
      }
    }

    centre.addObserver(
      forName: AVAudioSession.routeChangeNotification,
      object: AVAudioSession.sharedInstance(),
      queue: .main
    ) { [weak self] note in
      guard let info = note.userInfo,
            let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
      else { return }

      // Headphones pulled out or Bluetooth disconnected. Every audio app
      // pauses here; carrying on means playing out loud without meaning to.
      if reason == .oldDeviceUnavailable {
        self?.remote?.invokeMethod("outputLost", arguments: nil)
      }
    }
  }

  /// Claims the lock-screen skip buttons back from the player plugin.
  ///
  /// better_player_plus turns them off — `nextTrackCommand` and
  /// `previousTrackCommand` are set to `isEnabled = false` in its own
  /// `setupRemoteCommands`, with no target attached and no way to configure
  /// it. That is why the buttons showed greyed out on the lock screen.
  ///
  /// The command centre is a process-wide singleton, so we can take them back
  /// here. The plugin disables them again every time a data source is set up,
  /// which is why Dart re-arms them after each video rather than relying on
  /// this running once at launch.
  private func setupRemoteChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "ai.bit/remote_commands",
      binaryMessenger: messenger
    )
    remote = channel
    channel.setMethodCallHandler {
      [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
      switch call.method {
      case "setTrackAvailability":
        let args = call.arguments as? [String: Any]
        self?.enableTrackCommands(
          hasPrevious: args?["hasPrevious"] as? Bool ?? false,
          hasNext: args?["hasNext"] as? Bool ?? false
        )
        result(nil)
      case "playerBytes":
        result(NSNumber(value: self?.playerBytes() ?? 0))
      case "isAirPlayActive":
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        result(outputs.contains { $0.portType == .airPlay })
      case "beginBackgroundTask":
        self?.beginBackgroundWork()
        result(nil)
      case "endBackgroundTask":
        self?.endBackgroundWork()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Starts tracking every player item once it begins loading - the main
  /// player, feed previews, everything.
  private func observePlayerTraffic() {
    NotificationCenter.default.addObserver(
      forName: .AVPlayerItemNewAccessLogEntry,
      object: nil,
      queue: .main
    ) { [weak self] note in
      guard let self = self, let item = note.object as? AVPlayerItem else { return }
      if AppDelegate.isSoundOnlyCopy(item) { return }
      let id = ObjectIdentifier(item)
      if let old = self.itemBytes[id], old.item !== item {
        // A freed item's address reused by a new one: retire the old total.
        self.retiredPlayerBytes += old.last
        self.itemBytes[id] = nil
      }
      if self.itemBytes[id] == nil {
        self.itemBytes[id] = ItemBytes(item)
      }
    }
  }

  /// The screen-off sound-only copy is read from the app's own loopback
  /// server, so its access log counts local bytes - a whole video's worth of
  /// filler. Dart counts what that server really fetched instead. Only the
  /// sound-only copy: HLS playlists are also served on loopback, but their
  /// segments come from googlevideo and are real.
  private static func isSoundOnlyCopy(_ item: AVPlayerItem) -> Bool {
    guard let url = (item.asset as? AVURLAsset)?.url else { return false }
    let local = url.host == "127.0.0.1" || url.host == "localhost"
    return local && url.pathExtension == "mp4"
  }

  /// Total bytes AVPlayer has downloaded in this process.
  private func playerBytes() -> Int64 {
    var total = retiredPlayerBytes
    for (id, entry) in itemBytes {
      if let item = entry.item {
        let events = item.accessLog()?.events ?? []
        let sum = events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) }
        entry.last = max(entry.last, sum)
        total += entry.last
      } else {
        retiredPlayerBytes += entry.last
        total += entry.last
        itemBytes[id] = nil
      }
    }
    return total
  }

  private func setupAwakeChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "ai.bit/awake", binaryMessenger: messenger)
    channel.setMethodCallHandler {
      [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
      switch call.method {
      case "hold":
        self?.holdBetweenVideos()
        result(nil)
      case "release":
        self?.releaseBetweenVideos()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func holdBetweenVideos() {
    // Already held: keep it. iOS times a task from when it began, and
    // restarting it would not buy more than the system allows anyway.
    guard betweenVideos == .invalid else { return }
    betweenVideos = UIApplication.shared.beginBackgroundTask(
      withName: "between videos"
    ) { [weak self] in
      self?.releaseBetweenVideos()
    }
  }

  private func releaseBetweenVideos() {
    guard betweenVideos != .invalid else { return }
    UIApplication.shared.endBackgroundTask(betweenVideos)
    betweenVideos = .invalid
  }

  private func beginBackgroundWork() {
    endBackgroundWork()
    backgroundWork = UIApplication.shared.beginBackgroundTask(
      withName: "sound-only switch"
    ) { [weak self] in
      self?.endBackgroundWork()
    }
  }

  private func endBackgroundWork() {
    guard backgroundWork != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundWork)
    backgroundWork = .invalid
  }

  private func enableTrackCommands(hasPrevious: Bool, hasNext: Bool) {
    let centre = MPRemoteCommandCenter.shared()
    centre.nextTrackCommand.isEnabled = hasNext
    centre.previousTrackCommand.isEnabled = hasPrevious

    // Targets are attached once. `addTarget` appends rather than replaces, so
    // re-arming on every video would stack handlers up and turn one tap into
    // several skips.
    guard !targetsAttached else { return }
    targetsAttached = true

    _ = centre.nextTrackCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
      self?.remote?.invokeMethod("next", arguments: nil)
      return .success
    }
    _ = centre.previousTrackCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
      self?.remote?.invokeMethod("previous", arguments: nil)
      return .success
    }
  }
}

/// Hosts the system output-route picker so Flutter can show a real Cast button.
///
/// This is `AVRoutePickerView`, the control the stock apps use: it lists Apple
/// TVs, AirPlay speakers and anything else the device can reach, and lights up
/// on its own while a route is active. Drawing our own button would not work —
/// only Apple's view may present the picker, and only it knows the current
/// route.
///
/// It lives in this file rather than its own because the Xcode project lists
/// its sources explicitly, and a new file would have to be registered in four
/// places in the pbxproj to be compiled at all.
///
/// Chromecast is deliberately absent: it needs the Google Cast SDK as a pod
/// and a receiver app id, which is a decision to take rather than a dependency
/// to add quietly.
class RoutePickerViewFactory: NSObject, FlutterPlatformViewFactory {
  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    return RoutePickerPlatformView(frame: frame)
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    return FlutterStandardMessageCodec.sharedInstance()
  }
}

class RoutePickerPlatformView: NSObject, FlutterPlatformView {
  private let picker: AVRoutePickerView

  init(frame: CGRect) {
    picker = AVRoutePickerView(frame: frame)
    picker.backgroundColor = .clear
    picker.tintColor = .white
    picker.activeTintColor = .systemRed
    super.init()
  }

  func view() -> UIView {
    return picker
  }
}
