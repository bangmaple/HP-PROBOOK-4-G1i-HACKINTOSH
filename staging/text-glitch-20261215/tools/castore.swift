// castore: Core Animation's client-storage image path, as WindowServer runs it, in this process.
// CA (CA::OGL::MetalContext::copy_image_to_texture) makes a texture over the image's bytes with
//   -[MTLDevice newTiledTextureWithBytesNoCopy:length:descriptor:offset:bytesPerRow:]
// and when the client later redraws those bytes in place, CA::OGL::MetalContext::update_image only sends
//   -[MTLTexture didModifyData]
// WindowServer maps the client's memory READ-ONLY; here a read-only mapping of a file stands for it and a second,
// writable mapping of the same file is "the client".
// args: <width> <height> [ro|rw] [fix]   fix = add a didModifyData IMP at run time that does what the binary patch does
import Metal
import Foundation
import MachO
setvbuf(stdout, nil, _IONBF, 0)
let a = CommandLine.arguments
let W = Int(a.count > 1 ? a[1] : "128")!, H = Int(a.count > 2 ? a[2] : "32")!
let ro = (a.count > 3 ? a[3] : "ro") == "ro", fix = a.count > 4 && a[4] == "fix", binpatch = a.count > 4 && a[4] == "binpatch"
let dev = MTLCreateSystemDefaultDevice()!
let q = dev.makeCommandQueue()!
let bpr = W * 4, len = (bpr * H + 16383) & ~16383
let path = FileManager.default.currentDirectoryPath + "/logs/castore.\(getpid()).mem"
let wfd = open(path, O_CREAT | O_RDWR | O_TRUNC, 0o600); precondition(wfd >= 0 && ftruncate(wfd, off_t(len)) == 0)
let client = mmap(nil, len, PROT_READ | PROT_WRITE, MAP_SHARED, wfd, 0)!.bindMemory(to: UInt32.self, capacity: len / 4)
let rfd = open(path, ro ? O_RDONLY : O_RDWR); unlink(path)
let anon = a.count > 5 && a[5] == "anon"
var serverView = mmap(nil, len, ro ? PROT_READ : (PROT_READ | PROT_WRITE), MAP_SHARED, rfd, 0)!
if anon && !ro {   // writable anonymous memory (an app's own client storage): the server view IS the client's memory
    serverView = mmap(nil, len, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)!
}
let clientPtr: UnsafeMutablePointer<UInt32> = (anon && !ro) ? serverView.bindMemory(to: UInt32.self, capacity: len / 4) : client
func draw(_ v: UInt32) { for i in 0..<(W * H) { clientPtr[i] = v &+ UInt32(i) } }
draw(0x01000000)

if fix {   // what the patched driver does on -[XeMTLTexture didModifyData]
    var base: UInt = 0
    for i in 0..<_dyld_image_count() where String(cString: _dyld_get_image_name(i)).hasSuffix("/XeMTLDriver") { base = UInt(bitPattern: _dyld_get_image_header(i)) }
    precondition(base != 0)
    typealias SyncIn = @convention(c) (UnsafeRawPointer?) -> Void
    let syncIn = unsafeBitCast(base + 0x2bf20, to: SyncIn.self)          // _nvmtl_buffer_sync_in (d7b6dcaa)
    let blk: @convention(block) (AnyObject) -> Void = { t in
        let p = Unmanaged.passUnretained(t).toOpaque()
        var bb = p.load(fromByteOffset: 0x290, as: UnsafeRawPointer?.self)          // _backBuf
        if bb == nil, let parent = p.load(fromByteOffset: 0x108, as: UnsafeRawPointer?.self) { bb = parent.load(fromByteOffset: 0x290, as: UnsafeRawPointer?.self) }
        if let bb = bb { syncIn(bb) }
    }
    class_addMethod(NSClassFromString("XeMTLTexture"), NSSelectorFromString("didModifyData"), imp_implementationWithBlock(blk), "v@:")
}

if binpatch {   // write the staged patch's changed bytes into the driver this process loaded (own process only)
    var base: UInt = 0
    for i in 0..<_dyld_image_count() where String(cString: _dyld_get_image_name(i)).hasSuffix("/XeMTLDriver") { base = UInt(bitPattern: _dyld_get_image_header(i)) }
    let orig = FileManager.default.contents(atPath: "/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver")!
    let pat = FileManager.default.contents(atPath: FileManager.default.currentDirectoryPath + "/../patched.bin")!
    precondition(orig.count == pat.count && base != 0)
    var n = 0
    for (lo, hi) in [(0x2aaf2, 0x2aaf6), (0x84050, 0x84056), (0x132a80, 0x132b40)] {
        let addr = base + UInt(lo), len = hi - lo
        let page = addr & ~UInt(4095), plen = ((addr + UInt(len) + 4095) & ~UInt(4095)) - page
        precondition(mach_vm_protect(mach_task_self_, mach_vm_address_t(page), mach_vm_size_t(plen), 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) == KERN_SUCCESS)
        for k in 0..<len { UnsafeMutablePointer<UInt8>(bitPattern: addr + UInt(k))!.pointee = pat[lo + k]; n += 1 }
        precondition(mach_vm_protect(mach_task_self_, mach_vm_address_t(page), mach_vm_size_t(plen), 0, VM_PROT_READ | VM_PROT_EXECUTE) == KERN_SUCCESS)
    }
    print("binpatch: \(n) bytes of patched.bin written into the loaded driver")
}
let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false)
td.usage = .shaderRead; td.storageMode = .shared
typealias NewTiled = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer, Int, MTLTextureDescriptor, Int, Int) -> Unmanaged<AnyObject>?
let sel = NSSelectorFromString("newTiledTextureWithBytesNoCopy:length:descriptor:offset:bytesPerRow:")
let fn = unsafeBitCast(class_getMethodImplementation(object_getClass(dev)!, sel)!, to: NewTiled.self)
guard let tex = fn(dev, sel, serverView, len, td, 0, bpr)?.takeRetainedValue() as? MTLTexture else { print("no texture"); exit(1) }
func gpuRead() -> UnsafeMutablePointer<UInt32> {
    let out = dev.makeBuffer(length: W * H * 4, options: .storageModeShared)!
    let cb = q.makeCommandBuffer()!; let b = cb.makeBlitCommandEncoder()!
    b.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: W, height: H, depth: 1),
           to: out, destinationOffset: 0, destinationBytesPerRow: W * 4, destinationBytesPerImage: W * H * 4)
    b.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    return out.contents().bindMemory(to: UInt32.self, capacity: W * H)
}
func check(_ tag: String, _ v: UInt32) {
    let p = gpuRead(); var stale = 0; for i in 0..<(W * H) where p[i] != v &+ UInt32(i) { stale += 1 }
    print(String(format: "%-46@ %@", tag as NSString, (stale == 0 ? "GPU sees the NEW pixels" : "STALE: \(stale)/\(W * H) pixels are old") as NSString))
}
print("\(W)x\(H) (\(len) bytes), server mapping \(ro ? "read-only" : "writable"), fix \(fix ? "runtime-IMP" : (binpatch ? "BINARY PATCH" : "off")), XEMTL_NO_STANDIN_POOL=\(getenv("XEMTL_NO_STANDIN_POOL").map { String(cString: $0) } ?? "unset")")
check("1 first draw", 0x01000000)
draw(0x02000000); (tex as AnyObject).perform(NSSelectorFromString("didModifyData"))
check("2 client redraws in place + didModifyData", 0x02000000)
draw(0x03000000); (tex as AnyObject).perform(NSSelectorFromString("didModifyData"))
check("3 again", 0x03000000)
if binpatch {   // the forwarder's other paths still work
    let plain = dev.makeTexture(descriptor: td)!
    (plain as AnyObject).perform(NSSelectorFromString("didModifyData"))           // texture without a stand-in: no-op
    let buf = dev.makeBuffer(length: 4096, options: .storageModeShared)!
    if (buf as AnyObject).responds(to: NSSelectorFromString("didModifyData")) == false { print("buffer does not claim didModifyData (as before)") }
    (buf as AnyObject).perform(NSSelectorFromString("didModifyData"))             // not a texture: stub returns
    (plain as AnyObject).perform(NSSelectorFromString("xemtlPatchProbeSPI"))      // unknown selector: original SPI-STUB path
    print("forwarder paths OK")
}
