import Security
import UIKit
import Flutter
import AVKit
import CoreMotion
import app_links

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Unclaimed URLs make Flutter replay launch callbacks to legacy plugins,
        // registering flutter_foreground_task's background task twice.
        AppLinks.shared.urlHandledCallBack = { url in
            url.scheme?.lowercased() == "anikumo"
        }
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        registerNasVault(engineBridge.applicationRegistrar.messenger())

        let channel = FlutterMethodChannel(
            name: "com.anikumo.app/intent",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        channel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
            if call.method == "openWithReferer" {
                guard let args = call.arguments else { return }
                if let myArgs = args as? [String: Any],
                   let url = myArgs["url"] as? String,
                   let referer = myArgs["referer"] as? String {
                    self?.openVideoWithReferer(url: url, referer: referer)
                }
                result(nil)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }

        // Batch 314 (#27/#31): gyroscope rotation rates
        // for VR look-around / gyro parallax.
        let gyroChannel = FlutterEventChannel(
            name: "com.anikumo.app/gyro",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        gyroChannel.setStreamHandler(GyroStreamHandler())

        let storageChannel = FlutterMethodChannel(
            name: "com.anikumo.app/storage",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        storageChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
            if call.method == "getAvailableStorage" {
                do {
                    let attrs = try FileManager.default.attributesOfFileSystem(
                        forPath: NSHomeDirectory()
                    )
                    if let freeSize = attrs[.systemFreeSize] as? Int64 {
                        result(freeSize)
                    } else {
                        result(-1)
                    }
                } catch {
                    result(-1)
                }
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }
    
    // TODO: ADD VLC SUPPORT
    // VLC can be downloaded from iOS App Store, but don't know how to build selectable app lists, while checking if it is installled.
    // VLC supports more video formats than AVPlayer but does not support referer while AVPlayer does
    private func openVideoWithReferer(url: String, referer: String) {
        guard let videoUrl = URL(string: url) else { return }

        let headers: [String: String] = [
            "Referer": referer,
        ]
        let asset = AVURLAsset(url: videoUrl, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        let playerViewController = AVPlayerViewController()
        playerViewController.player = player
        playerViewController.videoGravity = AVLayerVideoGravity.resizeAspect

        // Use UIScene API instead of deprecated keyWindow
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootViewController = windowScene.windows.first?.rootViewController else {
            return
        }

        rootViewController.present(playerViewController, animated: true) {
            playerViewController.player?.play()
        }

//        guard let appURL = URL(string: "vlc-x-callback://x-callback-url/stream?url=" + url) else {
//            return
//        }
//        if UIApplication.shared.canOpenURL(appURL) && referer.isEmpty {
//            UIApplication.shared.open(appURL, options: [:], completionHandler: nil)
//        }
    }
}

// Device-local: not synchronized, exported or migrated by the app.
private func registerNasVault(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.anikumo.app/nas_vault", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
        let failure = FlutterError(code: "NAS_VAULT", message: "Credential vault unavailable", details: nil)
        guard let args = call.arguments as? [String: Any], let id = args["id"] as? String,
              id.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else {
            result(failure)
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.anikumo.app.nas-vault",
            kSecAttrAccount as String: id,
        ]
        switch call.method {
        case "read":
            var lookup = query
            lookup[kSecReturnData as String] = true
            lookup[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &item)
            if status == errSecItemNotFound { result(nil) }
            else if status == errSecSuccess, let data = item as? Data,
                    let text = String(data: data, encoding: .utf8) { result(text) }
            else { result(failure) }
        case "write":
            guard let value = args["value"] as? String else { result(failure); return }
            let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
            var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                var newItem = query.merging(attributes) { first, _ in first }
                newItem[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(newItem as CFDictionary, nil)
            }
            if status == errSecSuccess { result(nil) } else { result(failure) }
        case "delete":
            let status = SecItemDelete(query as CFDictionary)
            if status == errSecSuccess || status == errSecItemNotFound { result(nil) } else { result(failure) }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}


/// Batch 314: CoreMotion gyro stream handler. Landscape
/// playback: rotationRate.y is yaw, .x is pitch.
class GyroStreamHandler: NSObject, FlutterStreamHandler {
    private let motion = CMMotionManager()

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        guard motion.isGyroAvailable else {
            return FlutterError(code: "NO_GYRO", message: "No gyroscope on this device", details: nil)
        }
        motion.gyroUpdateInterval = 1.0 / 60.0
        motion.startGyroUpdates(to: .main) { data, _ in
            guard let data = data else { return }
            events([
                "yaw": data.rotationRate.y,
                "pitch": data.rotationRate.x,
                "t": Int(data.timestamp * 1000),
            ])
        }
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        motion.stopGyroUpdates()
        return nil
    }
}
