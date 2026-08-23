import Foundation
import MultipeerConnectivity
import UIKit

struct NearbySyncEnvelope: Codable {
    let version: Int
    let senderName: String
    let tracks: [Track]
}

final class NearbySyncService: NSObject, ObservableObject {
    @Published private(set) var nearbyPeers: [MCPeerID] = []
    @Published private(set) var connectedPeers: [MCPeerID] = []
    @Published private(set) var status = "正在等待附近设备"
    @Published private(set) var isRunning = false
    @Published private(set) var isSending = false

    private let serviceType = "quietmusic-sync"
    private let peerID = MCPeerID(displayName: NearbySyncService.makeDisplayName())
    private var session: MCSession!
    private var browser: MCNearbyServiceBrowser?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var receiveHandler: (([Track]) -> Void)?

    override init() {
        super.init()
        session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
    }

    func start(receiveHandler: @escaping ([Track]) -> Void) {
        self.receiveHandler = receiveHandler
        guard !isRunning else { return }
        isRunning = true
        status = "正在搜索附近设备"

        let browser = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
        browser.delegate = self
        browser.startBrowsingForPeers()
        self.browser = browser

        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: ["app": "QuietMusic", "version": "2.1"],
            serviceType: serviceType
        )
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        self.advertiser = advertiser
    }

    func stop() {
        browser?.stopBrowsingForPeers()
        advertiser?.stopAdvertisingPeer()
        session.disconnect()
        browser = nil
        advertiser = nil
        nearbyPeers = []
        connectedPeers = []
        isRunning = false
        isSending = false
        status = "已停止附近同步"
    }

    func connect(to peer: MCPeerID) {
        guard session.connectedPeers.contains(where: { $0.displayName == peer.displayName }) == false else { return }
        browser?.invitePeer(peer, to: session, withContext: nil, timeout: 30)
        status = "正在连接 (peer.displayName)"
    }

    func send(tracks: [Track], to peer: MCPeerID? = nil) {
        guard !tracks.isEmpty else {
            status = "没有可同步的资料"
            return
        }
        let peers = peer.map { target in
            session.connectedPeers.filter { $0.displayName == target.displayName }
        } ?? session.connectedPeers
        guard !peers.isEmpty else {
            status = "请先连接附近设备"
            return
        }
        let envelope = NearbySyncEnvelope(
            version: 1,
            senderName: peerID.displayName,
            tracks: tracks
        )
        do {
            let data = try JSONEncoder().encode(envelope)
            isSending = true
            try session.send(data, toPeers: peers, with: .reliable)
            status = "已发送 (tracks.count) 项资料"
            isSending = false
        } catch {
            isSending = false
            status = "发送失败：(error.localizedDescription)"
        }
    }

    private static func makeDisplayName() -> String {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "QuietMusic 设备" : name
    }
}

extension NearbySyncService: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            self.connectedPeers = session.connectedPeers
            switch state {
            case .connected:
                self.status = "已连接 (peerID.displayName)"
            case .connecting:
                self.status = "正在连接 (peerID.displayName)"
            case .notConnected:
                self.status = session.connectedPeers.isEmpty ? "正在等待附近设备" : "已断开 (peerID.displayName)"
            @unknown default:
                self.status = "附近设备状态已更新"
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let envelope = try? JSONDecoder().decode(NearbySyncEnvelope.self, from: data) else {
            DispatchQueue.main.async { self.status = "收到无法识别的同步资料" }
            return
        }
        DispatchQueue.main.async {
            self.status = "收到 (peerID.displayName) 的 (envelope.tracks.count) 项资料"
            self.receiveHandler?(envelope.tracks)
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {}

    func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {}
}

extension NearbySyncService: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async {
            guard !self.nearbyPeers.contains(where: { $0.displayName == peerID.displayName }) else { return }
            self.nearbyPeers.append(peerID)
            self.status = "发现 (peerID.displayName)"
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            self.nearbyPeers.removeAll { $0.displayName == peerID.displayName }
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async { self.status = "无法搜索附近设备：(error.localizedDescription)" }
    }
}

extension NearbySyncService: MCNearbyServiceAdvertiserDelegate {
    func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        invitationHandler(true, session)
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { self.status = "无法让其他设备发现本机：(error.localizedDescription)" }
    }
}
