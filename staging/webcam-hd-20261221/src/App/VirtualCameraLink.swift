// Host-side connection to the virtual camera: finds the extension's device through the CoreMediaIO C API,
// pushes processed frames into its sink stream and reads back whether any client is streaming.
import Foundation
import CoreMediaIO
import CoreMedia

final class VirtualCameraLink {
    private var deviceID = CMIODeviceID(0)
    private var sinkID = CMIOStreamID(0)
    private var sourceID = CMIOStreamID(0)
    private var queue: CMSimpleQueue?
    private var sinkStarted = false
    private var listenerQueue = DispatchQueue(label: "hp5mphd.link.listener")
    private var listenerBlock: CMIOObjectPropertyListenerBlock?
    private(set) var connected = false
    var onStatusNotification: (() -> Void)?

    private static func addr(_ sel: UInt32, scope: UInt32 = UInt32(kCMIOObjectPropertyScopeGlobal)) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: UInt32(kCMIOObjectPropertyElementMain))
    }

    private static func ids(of object: CMIOObjectID, selector: UInt32) -> [CMIOObjectID] {
        var a = addr(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &a, 0, nil, &size) == 0, size > 0 else { return [] }
        var out = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &a, 0, nil, size, &used, &out) == 0 else { return [] }
        return out
    }

    private static func string(of object: CMIOObjectID, selector: UInt32) -> String? {
        var a = addr(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &a, 0, nil, &size) == 0 else { return nil }
        var ref: Unmanaged<CFString>?
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &a, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &used, &ref) == 0 else { return nil }
        return ref?.takeRetainedValue() as String?
    }

    /// Tries to find the device and open its sink stream. Returns nil on success, otherwise a short reason.
    func connect() -> String? {
        disconnect()
        let want = HPCam.deviceUID.lowercased()
        var dev: CMIODeviceID?
        for d in Self.ids(of: CMIOObjectID(kCMIOObjectSystemObject), selector: UInt32(kCMIOHardwarePropertyDevices)) {
            if let uid = Self.string(of: d, selector: UInt32(kCMIODevicePropertyDeviceUID)), uid.lowercased() == want { dev = d; break }
        }
        guard let device = dev else { return "virtual camera not visible (extension not active?)" }
        var sink: CMIOStreamID?, source: CMIOStreamID?
        for s in Self.ids(of: device, selector: UInt32(kCMIODevicePropertyStreams)) {
            var a = Self.addr(UInt32(kCMIOStreamPropertyDirection))
            var dir: UInt32 = 99
            var used: UInt32 = 0
            guard CMIOObjectGetPropertyData(s, &a, 0, nil, 4, &used, &dir) == 0 else { continue }
            if dir == 1 { sink = s } else if dir == 0 { source = s }
        }
        guard let sinkStream = sink, let sourceStream = source else { return "virtual camera streams missing" }
        var q: Unmanaged<CMSimpleQueue>?
        let st = CMIOStreamCopyBufferQueue(sinkStream, { _, _, _ in }, nil, &q)
        guard st == 0, let qq = q else { return "sink queue unavailable (\(st))" }
        let started = CMIODeviceStartStream(device, sinkStream)
        guard started == 0 else { qq.release(); return "sink start failed (\(started))" }
        deviceID = device; sinkID = sinkStream; sourceID = sourceStream
        queue = qq.takeRetainedValue()
        sinkStarted = true
        connected = true
        var la = Self.addr(HPCam.statusSelector)
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in self?.onStatusNotification?() }
        listenerBlock = block
        CMIOObjectAddPropertyListenerBlock(sourceStream, &la, listenerQueue, block)
        return nil
    }

    func disconnect() {
        if connected {
            if let b = listenerBlock {
                var la = Self.addr(HPCam.statusSelector)
                CMIOObjectRemovePropertyListenerBlock(sourceID, &la, listenerQueue, b)
            }
            if sinkStarted { CMIODeviceStopStream(deviceID, sinkID) }
        }
        listenerBlock = nil
        sinkStarted = false
        queue = nil
        connected = false
    }

    /// Reads the extension's status ("run=<0|1>;fmt=<index>"). nil means the extension could not be reached.
    func readStatus() -> HPCam.Status? {
        guard connected else { return nil }
        var a = Self.addr(HPCam.statusSelector)
        guard CMIOObjectHasProperty(sourceID, &a) else { return nil }
        // Ping first: writing the property makes the extension republish its current value.
        var ping: Unmanaged<CFString>? = Unmanaged.passRetained("ping" as CFString)
        _ = CMIOObjectSetPropertyData(sourceID, &a, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &ping)
        ping?.release()
        var ref: Unmanaged<CFString>?
        var used: UInt32 = 0
        let r = CMIOObjectGetPropertyData(sourceID, &a, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &used, &ref)
        guard r == 0, let s = ref?.takeRetainedValue() as String? else { return nil }
        return HPCam.Status.parse(s)
    }

    /// Enqueues one frame. Returns false when the queue is full (frame dropped) or the link is down.
    @discardableResult
    func enqueue(_ sb: CMSampleBuffer) -> Bool {
        guard connected, let q = queue else { return false }
        if CMSimpleQueueGetCount(q) >= CMSimpleQueueGetCapacity(q) - 1 { return false }
        let p = Unmanaged.passRetained(sb).toOpaque()
        if CMSimpleQueueEnqueue(q, element: p) != 0 {
            Unmanaged<CMSampleBuffer>.fromOpaque(p).release()
            return false
        }
        return true
    }
}
