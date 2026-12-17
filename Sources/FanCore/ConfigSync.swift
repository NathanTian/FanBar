import Foundation

/// 界面草稿只在编辑期间优先。每次重连、轮询或提交完成均以服务回报为准。
public struct ConfigSync {
    public private(set) var revision = 0
    public private(set) var pending = false
    public private(set) var status: DaemonStatus?
    public private(set) var unconfirmedEdit: FanConfig?
    public init() {}

    public mutating func edit(_ draft: FanConfig) -> Int {
        revision += 1
        pending = true
        unconfirmedEdit = draft
        return revision
    }

    @discardableResult
    public mutating func receive(_ reply: DaemonStatus?, revision request: Int) -> Bool {
        guard request == revision else { return false }
        pending = false
        status = reply
        if let reply, reply.config == unconfirmedEdit { unconfirmedEdit = nil }
        return true
    }
}
