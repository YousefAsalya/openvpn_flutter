import Flutter
import UIKit
import NetworkExtension

public class SwiftOpenVPNFlutterPlugin: NSObject, FlutterPlugin {

    private static var utils: VPNUtils = VPNUtils()

    private static let EVENT_CHANNEL_VPN_STAGE = "id.laskarmedia.openvpn_flutter/vpnstage"
    private static let METHOD_CHANNEL_VPN_CONTROL = "id.laskarmedia.openvpn_flutter/vpncontrol"

    private var initialized: Bool = false

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = SwiftOpenVPNFlutterPlugin()
        instance.onRegister(registrar)
    }

    public func onRegister(_ registrar: FlutterPluginRegistrar) {

        let vpnControlM = FlutterMethodChannel(
            name: SwiftOpenVPNFlutterPlugin.METHOD_CHANNEL_VPN_CONTROL,
            binaryMessenger: registrar.messenger()
        )

        let vpnStageE = FlutterEventChannel(
            name: SwiftOpenVPNFlutterPlugin.EVENT_CHANNEL_VPN_STAGE,
            binaryMessenger: registrar.messenger()
        )

        vpnStageE.setStreamHandler(StageHandler())

        vpnControlM.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
            switch call.method {

            case "status":
                SwiftOpenVPNFlutterPlugin.utils.getTraffictStats()
                let value = UserDefaults(
                    suiteName: SwiftOpenVPNFlutterPlugin.utils.groupIdentifier
                )?.string(forKey: "connectionUpdate")
                result(value)

            case "stage":
                result(SwiftOpenVPNFlutterPlugin.utils.currentStatus())

            case "initialize":
                guard
                    let args = call.arguments as? [String: Any],
                    let providerBundleIdentifier = args["providerBundleIdentifier"] as? String,
                    let localizedDescription = args["localizedDescription"] as? String,
                    let groupIdentifier = args["groupIdentifier"] as? String
                else {
                    result(FlutterError(
                        code: "-1",
                        message: "Initialization parameters missing",
                        details: nil
                    ))
                    return
                }

                SwiftOpenVPNFlutterPlugin.utils.providerBundleIdentifier = providerBundleIdentifier
                SwiftOpenVPNFlutterPlugin.utils.localizedDescription = localizedDescription
                SwiftOpenVPNFlutterPlugin.utils.groupIdentifier = groupIdentifier

                SwiftOpenVPNFlutterPlugin.utils.loadProviderManager { error in
                    if let error = error {
                        result(FlutterError(
                            code: "-4",
                            message: error.localizedDescription,
                            details: nil
                        ))
                    } else {
                        self.initialized = true
                        result(SwiftOpenVPNFlutterPlugin.utils.currentStatus())
                    }
                }

            case "connect":
                guard self.initialized else {
                    result(FlutterError(
                        code: "-1",
                        message: "VPNEngine needs initialization",
                        details: nil
                    ))
                    return
                }

                guard
                    let args = call.arguments as? [String: Any],
                    let config = args["config"] as? String
                else {
                    result(FlutterError(
                        code: "-2",
                        message: "Config is empty or null",
                        details: nil
                    ))
                    return
                }

                let username = args["username"] as? String
                let password = args["password"] as? String

                SwiftOpenVPNFlutterPlugin.utils.configureVPN(
                    config: config,
                    username: username,
                    password: password
                ) { error in
                    if let error = error {
                        result(FlutterError(
                            code: "99",
                            message: "permission denied",
                            details: error.localizedDescription
                        ))
                    } else {
                        result(nil)
                    }
                }

            case "disconnect":
                SwiftOpenVPNFlutterPlugin.utils.stopVPN()
                result(nil)

            case "dispose":
                self.initialized = false
                result(nil)

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    class StageHandler: NSObject, FlutterStreamHandler {

        func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
            SwiftOpenVPNFlutterPlugin.utils.stage = events
            return nil
        }

        func onCancel(withArguments arguments: Any?) -> FlutterError? {
            SwiftOpenVPNFlutterPlugin.utils.stage = nil
            return nil
        }
    }
}

@available(iOS 9.0, *)
class VPNUtils {

    var providerManager: NETunnelProviderManager?
    var providerBundleIdentifier: String?
    var localizedDescription: String?
    var groupIdentifier: String?

    var stage: FlutterEventSink?
    var vpnStageObserver: NSObjectProtocol?

    func loadProviderManager(completion: @escaping (_ error: Error?) -> Void) {
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
            if let error = error {
                completion(error)
            } else {
                self.providerManager = managers?.first ?? NETunnelProviderManager()
                completion(nil)
            }
        }
    }

    func currentStatus() -> String {
        guard let manager = providerManager else {
            return "disconnected"
        }
        return onVpnStatusChangedString(notification: manager.connection.status) ?? "disconnected"
    }

    func onVpnStatusChanged(notification: NEVPNStatus) {
        switch notification {
        case .connected:
            stage?("connected")
        case .connecting:
            stage?("connecting")
        case .disconnected:
            stage?("disconnected")
        case .disconnecting:
            stage?("disconnecting")
        case .invalid:
            stage?("invalid")
        case .reasserting:
            stage?("reasserting")
        @unknown default:
            stage?("unknown")
        }
    }

    func onVpnStatusChangedString(notification: NEVPNStatus?) -> String? {
        guard let status = notification else { return "disconnected" }
        switch status {
        case .connected: return "connected"
        case .connecting: return "connecting"
        case .disconnected: return "disconnected"
        case .disconnecting: return "disconnecting"
        case .invalid: return "invalid"
        case .reasserting: return "reasserting"
        @unknown default: return "unknown"
        }
    }

    func configureVPN(
        config: String,
        username: String?,
        password: String?,
        completion: @escaping (_ error: Error?) -> Void
    ) {

        providerManager?.loadFromPreferences { error in
            if let error = error {
                completion(error)
                return
            }

            let tunnelProtocol = NETunnelProviderProtocol()
            tunnelProtocol.serverAddress = ""
            tunnelProtocol.providerBundleIdentifier = self.providerBundleIdentifier

            let emptyData = Data()
            tunnelProtocol.providerConfiguration = [
                "config": config.data(using: .utf8) ?? emptyData,
                "groupIdentifier": self.groupIdentifier?.data(using: .utf8) ?? emptyData,
                "username": username?.data(using: .utf8) ?? emptyData,
                "password": password?.data(using: .utf8) ?? emptyData
            ]

            tunnelProtocol.disconnectOnSleep = false

            self.providerManager?.protocolConfiguration = tunnelProtocol
            self.providerManager?.localizedDescription = self.localizedDescription
            self.providerManager?.isEnabled = true

            self.providerManager?.saveToPreferences { error in
                if let error = error {
                    completion(error)
                    return
                }

                self.providerManager?.loadFromPreferences { error in
                    if let error = error {
                        completion(error)
                        return
                    }

                    if self.vpnStageObserver == nil {
                        self.vpnStageObserver = NotificationCenter.default.addObserver(
                            forName: .NEVPNStatusDidChange,
                            object: nil,
                            queue: nil
                        ) { [weak self] notification in
                            guard
                                let conn = notification.object as? NEVPNConnection
                            else { return }
                            self?.onVpnStatusChanged(notification: conn.status)
                        }
                    }

                    do {
                        if let username = username, let password = password {
                            try self.providerManager?.connection.startVPNTunnel(
                                options: [
                                    "username": username as NSString,
                                    "password": password as NSString
                                ]
                            )
                        } else {
                            try self.providerManager?.connection.startVPNTunnel()
                        }
                        completion(nil)
                    } catch {
                        completion(error)
                    }
                }
            }
        }
    }

    func stopVPN() {
        guard let manager = providerManager else { return }

        let status = manager.connection.status
        guard status != .disconnected && status != .invalid else { return }

        manager.connection.stopVPNTunnel()
    }

    func getTraffictStats() {
        guard let session = providerManager?.connection as? NETunnelProviderSession else { return }
        try? session.sendProviderMessage("OPENVPN_STATS".data(using: .utf8)!) { _ in }
    }
}
