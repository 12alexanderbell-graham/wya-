import MetalKit
import SwiftUI
import simd

/// Draws the world each frame:
/// 1. the sea, by depth, on a one-degree grid in Equal Earth
/// 2. every country's rings into the stencil (even-odd fans), then the land by height inside them
/// 3. each coloured group (stamped lime, wished blue, pressed grey) the same way, on top
/// 4. the lakes
/// 5. borders and coasts, 0.5 pt at every zoom; disputed lines dashed
/// 6. the polar lights
@MainActor
final class MapRenderer: NSObject, MTKViewDelegate {
    /// a find of Upload's on the map: its own colour at 70%, the warm grey a press uses, deeper
    static let foundShade = SIMD4<Float>(0.70, 0.69, 0.67, 1)
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let controller: MapController

    private var fanPipe: MTLRenderPipelineState!
    private var reliefPipe: MTLRenderPipelineState!
    private var linePipe: MTLRenderPipelineState!
    private var auroraPipe: MTLRenderPipelineState!
    private var diamondPipe: MTLRenderPipelineState!
    private var townDotPipe: MTLRenderPipelineState?
    /// the lines' coverage, drawn first into `coverage` (max at each pixel), then laid over the map once
    private var coveragePipe: MTLRenderPipelineState?
    /// a country's own map (Regions, Places): its shape as a mask, and the lines composited through it
    private var compositeFocusPipe: MTLRenderPipelineState?
    private var maskPipe: MTLRenderPipelineState?
    private var focusMask: MTLTexture?
    /// the borders between regions, drawn in and out along their length (A6.9)
    private var regionCoveragePipe: MTLRenderPipelineState?
    private var compositePipe: MTLRenderPipelineState?
    private var coverage: MTLTexture?
    /// the relief laid over what is drawn at a strength (the land round a continent coming over its borders)
    private var sampler: MTLSamplerState!
    /// DEPTH OF FOCUS (direction B): the frame kept sharp, a quarter-size copy blurred, the kept place's mask
    private var lensDownPipe: MTLRenderPipelineState?, lensBlurPipe: MTLRenderPipelineState?, lensCompositePipe: MTLRenderPipelineState?
    private var lensMaskPipe: MTLRenderPipelineState?
    private var lensSharp: MTLTexture?, lensA: MTLTexture?, lensB: MTLTexture?, lensMask: MTLTexture?
    private var lensSampler: MTLSamplerState?

    private var noStencil: MTLDepthStencilState!
    private var markLand: MTLDepthStencilState!      // invert bit 1
    private var insideLand: MTLDepthStencilState!    // test bit 1
    /// a water set's shape off the land: bit 2 set and bit 1 (the land) clear; bit 2 cleared wherever it is tested
    private var insideGroupOffLand: MTLDepthStencilState!
    private var markGroup: MTLDepthStencilState!     // invert bit 2
    private var insideGroup: MTLDepthStencilState!   // test bit 2, clear it

    private var points: MTLBuffer?
    private var fanIndex: MTLBuffer?
    /// each unit's run in the fan index buffer; the land's whole run; the lakes' run
    private var unitRun: [(start: Int, count: Int)] = []
    private var landRun = (start: 0, count: 0)
    private var lakeRun = (start: 0, count: 0)
    /// each place's units
    private var placeUnits: [Int: [Int]] = [:]
    private var segs: MTLBuffer?
    private var segCount = 0
    private var grid: MTLBuffer?
    private var gridIndex: MTLBuffer?
    private var gridCount = 0
    private var reliefTex: MTLTexture?
    private var texel = SIMD2<Float>(0, 0)
    /// A COUNTRY'S FINER RELIEF (Store/ReliefDetail.swift): a country's own picture, eight times the world's detail,
    /// laid over the world's inside its box (the hills stay sharp zoomed in); asked of the data server, kept for the
    /// session. Up to `MapController.fineSlots` at once: the open country first, then the one under the middle
    /// of the screen, then those filling most of it, so the land round a country is never flat beside it
    private struct DetailPic { let cc: String; let tex: MTLTexture; let box: SIMD4<Float>; let texel: SIMD2<Float> }
    private var detailSlots: [DetailPic] = []
    /// the countries the slots were made for (made again when this changes or a picture comes)
    private var detailWanted: [String] = []
    private var detailDirty = true
    /// countries with no finer relief on the server, and those that couldn't be reached (asked again in a few seconds):
    /// Apple's map comes in over them at the usual zoom
    private var detailNone: Set<String> = []
    private var detailOffline: Set<String> = []
    /// the pictures made into textures off the main thread, the oldest let go past `detailBudget` bytes (a big
    /// country's is 32 MB; none of the files' own bytes kept)
    private var detailKept: [DetailPic] = []
    private var detailAsked: Set<String> = []
    /// how many times running each country's finer relief found no connection (the wait before the next ask doubles)
    private var detailMisses: [String: Int] = [:]
    /// THE PICTURES COME IN TOGETHER: when each began to show. One that has come waits for the others asked with it
    /// (`detailHold` at most), then they all come up out of the calm land over `detailEase`. Each used to be drawn whole
    /// the moment it came: on the way to where you are the Alps stood in sharp relief with a straight edge beside a
    /// blank Italy, then Italy, one country after the other
    private var detailIn: [String: CFTimeInterval] = [:]
    private var detailHeld: CFTimeInterval?
    private static let detailHold = 0.4, detailEase = 0.35
    private func detailStrength(_ cc: String, _ now: CFTimeInterval) -> Float {
        guard let t = detailIn[cc] else { return 0 }
        let x = Float(min(1, max(0, (now - t) / Self.detailEase)))
        return x * x * (3 - 2 * x)
    }
    private static let detailBudget = 120 << 20

    private var last: CFTimeInterval = 0
    private let start = CACurrentMediaTime()
    private var built = false

    init?(controller: MapController) {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        device = d; queue = q; self.controller = controller
        super.init()
        // Increase Contrast switched while the map is at rest: drawn again with its lines (19.4)
        NotificationCenter.default.addObserver(forName: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil,
                                               queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.needsFrame = true }
        }
    }

    func configure(_ view: MTKView) {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .stencil8
        view.sampleCount = 4
        let deep = Palette.seaV
        view.clearColor = MTLClearColor(red: Double(deep.x), green: Double(deep.y), blue: Double(deep.z), alpha: 1)
        view.clearStencil = 0
        view.preferredFramesPerSecond = 120
        view.isOpaque = true
        // ONE FRAME FOR THE MAP AND WHAT RIDES ON IT. They are UIKit views moved in draw(in:) for this frame's
        // camera, so they show in this run loop's Core Animation commit; a drawable presented on its own shows on its
        // own schedule, a frame either side of them. Presented with the transaction (Apple's
        // CAMetalLayer.presentsWithTransaction), the map's frame and the views' new places reach the screen together.
        (view.layer as? CAMetalLayer)?.presentsWithTransaction = true
        buildPipelines(view)
    }

    private func buildPipelines(_ view: MTKView) {
        // compiled at launch from the shader source in the bundle, so the map never depends on Xcode's Metal toolchain
        guard let url = Bundle.main.url(forResource: "MapShaders", withExtension: "metalsrc"),
              let src = try? String(contentsOf: url, encoding: .utf8) else {
            print("wya map: MapShaders.metalsrc is missing from the bundle"); return
        }
        let lib: MTLLibrary
        do { lib = try device.makeLibrary(source: src, options: nil) } catch {
            // loud in a test build: a shader that does not compile leaves the map blank
            print("wya map: shader compile failed: \(error)"); assertionFailure("MapShaders.metalsrc does not compile"); return
        }
        func pipe(_ v: String, _ f: String, colour: Bool, blend: Bool) -> MTLRenderPipelineState? {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: v)
            p.fragmentFunction = lib.makeFunction(name: f)
            p.rasterSampleCount = view.sampleCount
            p.colorAttachments[0].pixelFormat = view.colorPixelFormat
            p.stencilAttachmentPixelFormat = view.depthStencilPixelFormat
            if !colour { p.colorAttachments[0].writeMask = [] }
            if blend {
                let c = p.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
                c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: p)
        }
        fanPipe = pipe("fanVertex", "fanFragment", colour: false, blend: false)
        reliefPipe = pipe("reliefVertex", "reliefFragment", colour: true, blend: false)
        linePipe = pipe("lineVertex", "lineFragment", colour: true, blend: true)
        auroraPipe = pipe("fullVertex", "auroraFragment", colour: true, blend: true)
        diamondPipe = pipe("diamondVertex", "diamondFragment", colour: true, blend: true)
        townDotPipe = pipe("townDotVertex", "townDotFragment", colour: true, blend: true)
        compositePipe = pipe("fullVertex", "lineComposite", colour: true, blend: true)
        compositeFocusPipe = pipe("fullVertex", "lineCompositeFocus", colour: true, blend: true)
        if let vf = lib.makeFunction(name: "fanVertex"), let ff = lib.makeFunction(name: "maskFragment") {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = vf; p.fragmentFunction = ff
            p.rasterSampleCount = 1
            let c = p.colorAttachments[0]!
            c.pixelFormat = .r8Unorm
            // one minus what is there: the fans fill even-odd
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .oneMinusDestinationColor; c.sourceAlphaBlendFactor = .oneMinusDestinationAlpha
            c.destinationRGBBlendFactor = .zero; c.destinationAlphaBlendFactor = .zero
            maskPipe = try? device.makeRenderPipelineState(descriptor: p)
        }
        if let vf = lib.makeFunction(name: "lineVertex"), let ff = lib.makeFunction(name: "lineCoverage") {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = vf; p.fragmentFunction = ff
            p.rasterSampleCount = 1
            let c = p.colorAttachments[0]!
            c.pixelFormat = .r8Unorm
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .max; c.alphaBlendOperation = .max
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
            coveragePipe = try? device.makeRenderPipelineState(descriptor: p)
            if let rv = lib.makeFunction(name: "regionLineVertex") {
                p.vertexFunction = rv
                regionCoveragePipe = try? device.makeRenderPipelineState(descriptor: p)
            }
        }

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear
        sd.sAddressMode = .repeat; sd.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: sd)
        // the lens's passes: one sample, no stencil, the drawable's format
        func lensPipe(_ f: String, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: "lensVertex")
            p.fragmentFunction = lib.makeFunction(name: f)
            p.rasterSampleCount = 1
            p.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: p)
        }
        lensDownPipe = lensPipe("lensDown", .bgra8Unorm)
        lensBlurPipe = lensPipe("lensBlur", .bgra8Unorm)
        lensCompositePipe = lensPipe("lensComposite", view.colorPixelFormat)
        if let vf = lib.makeFunction(name: "fanVertex"), let ff = lib.makeFunction(name: "maskFragment") {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = vf; p.fragmentFunction = ff
            p.rasterSampleCount = 1
            let c = p.colorAttachments[0]!
            c.pixelFormat = .r8Unorm
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .oneMinusDestinationColor; c.sourceAlphaBlendFactor = .oneMinusDestinationAlpha
            c.destinationRGBBlendFactor = .zero; c.destinationAlphaBlendFactor = .zero
            lensMaskPipe = try? device.makeRenderPipelineState(descriptor: p)
        }
        let ld = MTLSamplerDescriptor()
        ld.minFilter = .linear; ld.magFilter = .linear
        ld.sAddressMode = .clampToEdge; ld.tAddressMode = .clampToEdge
        lensSampler = device.makeSamplerState(descriptor: ld)

        func state(_ f: MTLCompareFunction, read: UInt32, write: UInt32, pass: MTLStencilOperation) -> MTLDepthStencilState? {
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = f
            s.readMask = read; s.writeMask = write
            s.depthStencilPassOperation = pass
            s.stencilFailureOperation = .keep
            s.depthFailureOperation = .keep
            let d = MTLDepthStencilDescriptor()
            d.frontFaceStencil = s; d.backFaceStencil = s
            return device.makeDepthStencilState(descriptor: d)
        }
        noStencil = device.makeDepthStencilState(descriptor: MTLDepthStencilDescriptor())
        markLand = state(.always, read: 0, write: 1, pass: .invert)
        insideLand = state(.equal, read: 1, write: 0, pass: .keep)
        markGroup = state(.always, read: 0, write: 2, pass: .invert)
        insideGroup = state(.equal, read: 2, write: 2, pass: .zero)
        // (a sea stamped lay lime over its islands, Sardinia to Cyprus under the Mediterranean: its shape has no holes,
        // so the land's own bit leaves them out; a pixel the test fails still has its shape's bit cleared)
        insideGroupOffLand = {
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .equal
            s.readMask = 3; s.writeMask = 2
            s.depthStencilPassOperation = .zero
            s.stencilFailureOperation = .zero
            s.depthFailureOperation = .keep
            let d = MTLDepthStencilDescriptor()
            d.frontFaceStencil = s; d.backFaceStencil = s
            return device.makeDepthStencilState(descriptor: d)
        }()
    }

    /// once the world is loaded: the buffers
    private func build() {
        guard let w = controller.world, let r = controller.relief else { return }
        // a rebuild for another borders view starts from nothing of the old one's
        placeUnits = [:]
        awayCache = [:]
        points = device.makeBuffer(bytes: w.points, length: w.points.count * MemoryLayout<SIMD2<Float>>.stride)
        var idx: [UInt32] = []
        idx.reserveCapacity(w.points.count * 3)
        func fans(_ ringIDs: [Int]) {
            for ri in ringIDs {
                let rg = w.rings[ri]
                guard rg.count >= 3 else { continue }
                let s = UInt32(rg.start)
                for i in 1 ..< rg.count - 1 { idx += [s, s + UInt32(i), s + UInt32(i + 1)] }
            }
        }
        unitRun = []
        for u in 0 ..< w.unitRings.count {
            let s = idx.count
            fans(w.unitRings[u])
            unitRun.append((s, idx.count - s))
            let owner = w.unitOwner[u]
            if owner >= 0 { placeUnits[owner, default: []].append(u) }
        }
        landRun = (0, idx.count)
        let ls = idx.count
        fans(w.lakeRings)
        lakeRun = (ls, idx.count - ls)
        fanIndex = device.makeBuffer(bytes: idx, length: idx.count * 4)
        // the world's segments in the lines' layout (ends, the same ends as the morph's start: the world never morphs,
        // its distance along, its kind)
        var s10: [Float] = []
        s10.reserveCapacity(w.segments.count / 6 * 10)
        for i in stride(from: 0, to: w.segments.count - 5, by: 6) {
            let g = w.segments[i ..< i + 6].map { $0 }
            s10 += [g[0], g[1], g[2], g[3], g[0], g[1], g[2], g[3], g[4], g[5]]
        }
        segs = device.makeBuffer(bytes: s10, length: s10.count * 4)
        segCount = s10.count / 10

        // the relief grid, one point a degree, laid in Equal Earth
        var g: [Float] = []
        // past the date line the sea carries on as open ocean, so the curved edge of the projection is never seen;
        // the grid runs 90° further each way
        // (and past the poles: a row far beyond each, the pole's own sea carried on, its uv past 0 and 1 so the sea
        // deepens into open ocean there as it does sideways; the United States framed in the room showed the flat blue
        // of the clear colour above the world's top, a straight seam against the Arctic's night sea, 3 Dec)
        let nx = 540, ny = 182
        let far: Float = 2000
        let poleN = EqualEarth.project(lon: 0, lat: 90).y, poleS = EqualEarth.project(lon: 0, lat: -90).y
        let farUV = far / max(1, poleS - poleN)
        for row in 0 ... ny {
            let lat = 90.0 - Double(min(max(row - 1, 0), 180))
            for col in 0 ... nx {
                let lon = -270.0 + Double(col)
                let p = EqualEarth.project(lon: lon, lat: lat)
                let y = row == 0 ? p.y - far : row == ny ? p.y + far : p.y
                let v = row == 0 ? -farUV : row == ny ? 1 + farUV : Float((90 - lat) / 180)
                // (the first and last columns far out too: the grid's side edges follow the projection's curve, so far
                // south the clear colour showed past them as a strip of another blue beside Oceania, 11 Dec)
                let x = col == 0 ? p.x - far : col == nx ? p.x + far : p.x
                let u = col == 0 ? Float((lon + 180) / 360) - farUV : col == nx ? Float((lon + 180) / 360) + farUV : Float((lon + 180) / 360)
                g += [x, y, u, v]
            }
        }
        var gi: [UInt32] = []
        for row in 0 ..< ny {
            for col in 0 ..< nx {
                let a = UInt32(row * (nx + 1) + col), b = a + 1, d = a + UInt32(nx + 1), e = d + 1
                gi += [a, b, d, b, e, d]
            }
        }
        grid = device.makeBuffer(bytes: g, length: g.count * 4)
        gridIndex = device.makeBuffer(bytes: gi, length: gi.count * 4)
        gridCount = gi.count

        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: r.width, height: r.height, mipmapped: false)
        td.usage = .shaderRead
        if let t = device.makeTexture(descriptor: td) {
            r.bytes.withUnsafeBytes { raw in
                t.replace(region: MTLRegionMake2D(0, 0, r.width, r.height), mipmapLevel: 0,
                          withBytes: raw.baseAddress!, bytesPerRow: r.width * 2)
            }
            reliefTex = t
        }
        texel = SIMD2(1 / Float(r.width), 1 / Float(r.height))
        let d = DetailMaps(device: device, world: w)
        d.onReady = { [weak controller] in controller?.needsFrame = true }
        detail = d
        controller.details = d
        builtWorld = w
        built = true
    }
    /// the world the buffers were made from: a borders view change gives the controller a new one (made off the main
    /// thread), and the next frame builds from it, so the old map stays on screen until the new one is complete
    private weak var builtWorld: World?

    /// the slices: the detailed outlines for the zoom (nil until the world has loaded)
    private var detail: DetailMaps?

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        controller.view = view.bounds.size
        controller.needsFrame = true
    }

    /// the finer relief for the open country and the land on screen: asked for as they change, laid in as they come
    private func wantDetail(_ w: World, _ now: CFTimeInterval) {
        func cc(_ i: Int?) -> String? { i.flatMap { $0 >= 0 && $0 < w.places.count ? w.places[$0].id.lowercased() : nil } }
        let first = cc(controller.focusPlace ?? controller.regionScene?.place ?? controller.placeOpen)
        let mid = cc(controller.underCentre)
        var want: [String] = []
        for c in [first, mid].compactMap({ $0 }) + controller.inView.compactMap({ cc($0) })
        where !want.contains(c) && want.count < MapController.fineSlots { want.append(c) }
        if want != detailWanted { detailWanted = want; detailDirty = true }
        if detailDirty {
            detailDirty = false
            // (the finest first: the shader draws the first whose box holds the point)
            detailSlots = want.compactMap { c in detailKept.first { $0.cc == c } }.sorted { ($0.texel.y, $0.cc) < ($1.texel.y, $1.cc) }
            for c in want where !detailKept.contains(where: { $0.cc == c }) { askDetail(c) }
            controller.needsFrame = true
        }
        // (those waiting for the others: all begin at once; one the server can't be reached for is not waited on)
        let waiting = detailSlots.filter { detailIn[$0.cc] == nil }
        if waiting.isEmpty { detailHeld = nil } else {
            let since = detailHeld ?? now
            detailHeld = since
            if now - since >= Self.detailHold || !want.contains(where: { detailAsked.contains($0) && !detailOffline.contains($0) }) {
                for d in waiting { detailIn[d.cc] = now }
                #if DEBUG
                NSLog("wya relief in %@ after %.2f, wanted %@", waiting.map(\.cc).joined(separator: " "), now - since, want.joined(separator: " "))
                #endif
                detailHeld = nil
            }
            controller.needsFrame = true
        }
        if detailSlots.contains(where: { now - (detailIn[$0.cc] ?? now) < Self.detailEase }) { controller.needsFrame = true }
        // how much finer the relief under the middle is than the world picture: Apple's map comes in that much later
        // (kept as it was while that country's relief is still coming, so the map never goes to Apple's and back)
        if let mid, let d = detailSlots.first(where: { $0.cc == mid }), d.texel.x > 0 {
            controller.setFine(Double(texel.x / d.texel.x))
        } else if mid == nil || detailNone.contains(mid!) || detailOffline.contains(mid!) {
            controller.setFine(1)
        } else { controller.setFine(nil) }
    }
    private func askDetail(_ cc: String) {
        // (one ask a country at a time: back and forth before it comes asks once; none again for one the server hasn't)
        guard !detailAsked.contains(cc), !detailNone.contains(cc) else { return }
        detailAsked.insert(cc)
        let device = self.device
        Task { [weak self] in
            #if DEBUG
            let asked = CACurrentMediaTime()
            #endif
            let got = await Self.detailTexture(cc, device: device)
            #if DEBUG
            NSLog("wya relief got %@ in %.2f, %d", cc, CACurrentMediaTime() - asked, got.made?.tex.width ?? 0)
            #endif
            // (no connection: asked again while the country is still wanted, never only on the next visit; first after
            // 5 s, then 10, 20 ... up to 5 min, so a phone with no data host stops knocking every few seconds; the
            // renderer not held through the wait)
            if got.made == nil, got.offline {
                let n = self?.detailMisses[cc, default: 0] ?? 0
                self?.detailMisses[cc] = n + 1
                self?.detailOffline.insert(cc)
                try? await Task.sleep(for: .seconds(min(300, 5 * Double(1 << min(n, 6)))))
            }
            guard let self else { return }
            self.detailAsked.remove(cc)
            guard let made = got.made else {
                if !got.offline { self.detailNone.insert(cc) }
                self.detailDirty = true
                return
            }
            self.detailOffline.remove(cc)
            self.detailMisses[cc] = nil
            self.detailKept.append(DetailPic(cc: cc, tex: made.tex, box: made.box, texel: made.texel))
            // (over the budget: the oldest not on screen let go)
            var bytes = self.detailKept.reduce(0) { $0 + $1.tex.width * $1.tex.height * 2 }
            while bytes > Self.detailBudget, let k = self.detailKept.firstIndex(where: { !self.detailWanted.contains($0.cc) }) {
                bytes -= self.detailKept[k].tex.width * self.detailKept[k].tex.height * 2
                self.detailIn[self.detailKept[k].cc] = nil
                self.detailKept.remove(at: k)
            }
            self.detailDirty = true
        }
    }
    /// a country's picture read and made into a texture away from the main thread
    @concurrent nonisolated private static func detailTexture(_ cc: String, device: MTLDevice)
        async -> (made: (tex: MTLTexture, box: SIMD4<Float>, texel: SIMD2<Float>)?, offline: Bool) {
        let f = await ReliefDetail.fetch(cc)
        guard let d = f.detail else { return (nil, f.offline) }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: d.width, height: d.height, mipmapped: false)
        td.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: td) else { return (nil, false) }
        d.bytes.withUnsafeBytes { raw in
            t.replace(region: MTLRegionMake2D(0, 0, d.width, d.height), mipmapLevel: 0, withBytes: raw.baseAddress!,
                      bytesPerRow: d.width * 2)
        }
        // (the world picture's u runs west to east from -180, its v north to south from 90)
        let box = SIMD4(Float((d.west + 180) / 360), Float((90 - d.north) / 180), Float((d.east + 180) / 360), Float((90 - d.south) / 180))
        return ((t, box, SIMD2((box.z - box.x) / Float(d.width), (box.w - box.y) / Float(d.height))), false)
    }

    struct Cam { var c: SIMD2<Float>; var k: Float; var time: Float; var view: SIMD2<Float>; var pad = SIMD2<Float>(0, 0) }
    struct Look { var tint: SIMD4<Float>; var kind: Float; var texelU: Float; var texelV: Float; var pad: Float = 0
                  var clip = SIMD4<Float>(0, 0, 0, 0); var clip2 = SIMD4<Float>(1, 0, 0, 0)
                  /// the country's finer relief: its box in the world picture (u0 v0 u1 v1); its texel, and 1 when it is in
                  var det = SIMD4<Float>(0, 0, 0, 0); var det2 = SIMD4<Float>(0, 0, 0, 0)
                  /// the real sun (SunPosition): subsolar latitude and longitude in radians, 1 when on, the night's depth
                  var sun = SIMD4<Float>(0, 0, 0, 0) }
    /// a border set's strength by how far apart its regions stand on screen (`size` points): `least` at `from`, whole at `to`
    static func thin(_ size: Double, from: Double, to: Double, least: Float) -> Float {
        guard size.isFinite else { return 1 }
        return least + (1 - least) * Float(min(1, max(0, (size - from) / (to - from))))
    }
    struct LineStyle { var colour: SIMD4<Float>; var width: Float; var feather: Float; var dash: Float; var gap: Float }
    struct AuroraU { var yNorth: Float; var ySouth: Float; var bottom: Float; var strength: Float; var pin: Float = 0; var away: Float = 0 }

    /// THE CONTINENT'S FLAT BLUE: on a continent's map the sea and the rest of the world's land go into one flat
    /// blue, our blue 60% on cream (the old flatP), over half a second on the old continent curve, cubic-bezier(.3,
    /// 0,.3, 1), and come back the same way. What is away is worked out piece by piece: a country across two
    /// continents is drawn as its pieces, so on Europe's map Russia is Russia to the Urals (the old pieceItems).
    private var flatFrom: Float = 0, flatTo: Float = 0, flatAt: CFTimeInterval = -10
    private var awayKey: String?
    /// DEPTH OF FOCUS: the lens pulls in over 0.45 s on the camera's curve as a card, the region card or the passport
    /// comes up, and back out as it goes
    private var lensFrom: Float = 0, lensTo: Float = 0, lensAt: CFTimeInterval = -10
    private func lensNow(_ now: CFTimeInterval) -> Float {
        lensFrom + (lensTo - lensFrom) * Float(Motion.blend((now - lensAt) / 0.45))
    }
    /// off (25 Nov): the map behind a card, the passport or search is no longer put out of focus; it read as a frost
    /// laid over everything that opens; the rule is clear glass and no blur behind what opens. The lens's code stays
    /// (the test driver's "lens on" shows it again)
    static var lensOff = true
    /// the city names step back behind a card or the passport on their own (the lens no longer does it for them): they
    /// crowded the card's name and buttons when sharp
    private var namesFrom: Float = 0, namesTo: Float = 0, namesAt: CFTimeInterval = -10
    private func namesAway(_ now: CFTimeInterval) -> Float {
        namesFrom + (namesTo - namesFrom) * Float(Motion.blend((now - namesAt) / 0.45))
    }
    /// the set whose marks were last drawn, and when it came (its marks settle in, see the set's marks)
    private var setArrivedFor: String?
    private var setArrivedAt: CFTimeInterval = 0
    /// the set's marks as last drawn, and the ones of the set just left, shrinking away (never gone in one frame)
    private var lastSetMarks: [SetMarkD] = []
    private var lastSetFor: String?
    private var leavingMarks: [SetMarkD] = []
    private var leavingAt: CFTimeInterval = 0
    private var leavingBuffer: MTLBuffer?
    /// a place's shape into a mask (the fans fill even-odd), from the level's slices or the world's own outlines
    private func placeFans(_ me: MTLRenderCommandEncoder, _ fp: Int, _ tiles: [DetailTile]?) -> Bool {
        var drew = false
        if let tiles {
            var m = detail?.morph ?? 1
            me.setVertexBytes(&m, length: 4, index: 3)
            for t in tiles {
                me.setVertexBuffer(t.points, offset: 0, index: 0)
                me.setVertexBuffer(t.from, offset: 0, index: 2)
                for it in t.items where it.place == fp && it.count > 0 {
                    me.drawIndexedPrimitives(type: .triangle, indexCount: it.count, indexType: .uint32, indexBuffer: t.fans,
                                             indexBufferOffset: it.start * 4)
                    drew = true
                }
            }
        } else if let pts = points, let fi = fanIndex {
            var one: Float = 1
            me.setVertexBytes(&one, length: 4, index: 3)
            me.setVertexBuffer(pts, offset: 0, index: 0)
            me.setVertexBuffer(pts, offset: 0, index: 2)
            for u in placeUnits[fp] ?? [] where unitRun[u].count > 0 {
                me.drawIndexedPrimitives(type: .triangle, indexCount: unitRun[u].count, indexType: .uint32, indexBuffer: fi,
                                         indexBufferOffset: unitRun[u].start * 4)
                drew = true
            }
        }
        return drew
    }
    private func flatNow(_ now: CFTimeInterval) -> Float {
        flatFrom + (flatTo - flatFrom) * Float(Motion.blend((now - flatAt) / 0.5))
    }
    /// REGIONS' SELECTION MENU (A6.5): the aurora's bands and the diamonds are away while the menu is up, and back
    /// when it goes; at once, with no movement
    private var menuFrom: Float = 0, menuTo: Float = 0, menuAt: CFTimeInterval = -10
    private func menuNow(_ now: CFTimeInterval) -> Float {
        let x = max(0, now - menuAt) * 15.2
        return menuFrom + (menuTo - menuFrom) * Float(1 - exp(-x) * (1 + x))
    }
    private var awayCache: [String: (units: [Int], places: Set<Int>)] = [:]
    /// each place's towns' buffers (points, fan index), made once per scene
    private var townBuffers: [String: (scene: TownScene, points: MTLBuffer, fans: MTLBuffer)] = [:]
    private var setBuffer: (scene: SetScene, points: MTLBuffer, fans: MTLBuffer)?
    /// a set's marks (the diamonds of its places with no shape to see), filled each frame
    private var setMarkBuffer: MTLBuffer?
    /// an outlined set's boundaries (SetScene.segs)
    private var setSegs: (scene: SetScene, buffer: MTLBuffer)?
    /// the open country's plain towns and its dots, kept until the marks or the pressed town change
    private var plainCache: [String: (key: String, list: [Int])] = [:]
    private var dotCache: [String: (key: String, buffer: MTLBuffer?, count: Int)] = [:]
    /// a focus key (, Regions) and its place
    static func focus(_ k: String) -> Int? { k.hasPrefix("place:") ? Int(k.dropFirst(6)) : nil }

    /// THE REGION MAP'S BUFFERS (6.5), made once per scene
    private weak var regionBuilt: RegionScene?
    private var regionMarksBuilt = -1
    private weak var regionMarksScene: RegionScene?
    private var regionStampedIndex: (MTLBuffer, Int)?, regionWishedIndex: (MTLBuffer, Int)?
    private var regionPoints: MTLBuffer?
    private var regionFans: MTLBuffer?
    /// the scene's parents' borders (RegionScene.bold) and their own coverage
    private var regionBold: MTLBuffer?
    private var coverageBold: MTLTexture?
    /// the three sets of the borders' change and the change they were made for
    private weak var linesBuilt: RegionLines?
    private var linesShared: MTLBuffer?, linesNew: MTLBuffer?, linesOld: MTLBuffer?
    private func buildLines(_ l: RegionLines) {
        linesBuilt = l
        func buf(_ a: [Float]) -> MTLBuffer? { a.isEmpty ? nil : device.makeBuffer(bytes: a, length: a.count * 4) }
        linesShared = buf(l.shared); linesNew = buf(l.new); linesOld = buf(l.old)
    }
    private func buildRegion(_ s: RegionScene) {
        regionBuilt = s
        regionBold = s.bold.isEmpty ? nil : device.makeBuffer(bytes: s.bold, length: s.bold.count * 4)
        regionPoints = s.points.isEmpty ? nil : device.makeBuffer(bytes: s.points, length: s.points.count * MemoryLayout<SIMD2<Float>>.stride)
        regionFans = s.fans.isEmpty ? nil : device.makeBuffer(bytes: s.fans, length: s.fans.count * 4)
    }
    /// the world's units away from continent k (a sliced country's other piece among them), and the places wholly away
    private func away(_ k: String, _ w: World) -> (units: [Int], places: Set<Int>) {
        if let a = awayCache[k] { return a }
        // Regions (6.4): everything but the one country
        if let fp = Self.focus(k) {
            let units = w.unitOwner.indices.filter { w.unitOwner[$0] != fp }
            let a = (units, Set(w.places.indices.filter { $0 != fp }))
            awayCache[k] = a
            return a
        }
        let units = w.unitConts.indices.filter { !w.unitConts[$0].contains(k) }
        let places = Set(w.places.indices.filter { !w.inCont($0, k) })
        awayCache[k] = (units, places)
        return (units, places)
    }

    /// THE LIGHTS' PATH: the real auroral ovals, rings about 23° round the geomagnetic poles (80.7°N 72.7°W and
    /// 80.7°S 107.3°E), so on the map they dip to Hudson Bay and Labrador and ride high over Siberia, and in the south
    /// come up towards Tasmania. Each ring is laid out as one y per slice of the map's width (plus how much of the slice
    /// it covers, so it ends softly at the world's edge).
    static let auroraBins = 200
    static let lightsOn = false
    private lazy var auroraTable: [SIMD2<Float>] = Self.oval(poleLat: 80.7, poleLon: -72.7) + Self.oval(poleLat: -80.7, poleLon: 107.3)
    private static func oval(poleLat: Double, poleLon: Double, radius: Double = 23) -> [SIMD2<Float>] {
        let n = auroraBins
        var sum = [Double](repeating: 0, count: n), hits = [Double](repeating: 0, count: n)
        let p1 = poleLat * .pi / 180, l1 = poleLon * .pi / 180, d = radius * .pi / 180
        for i in 0 ..< 7200 {
            let b = Double(i) / 7200 * 2 * .pi
            let p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(b))
            let l2 = remainder(l1 + atan2(sin(b) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2)), 2 * .pi)
            let q = EqualEarth.project(lon: l2 * 180 / .pi, lat: p2 * 180 / .pi)
            let bin = Int(Double(q.x) / 1000 * Double(n))
            guard bin >= 0, bin < n else { continue }
            sum[bin] += Double(q.y); hits[bin] += 1
        }
        let covered = (0 ..< n).filter { hits[$0] > 0 }
        guard let first = covered.first, let last = covered.last else { return Array(repeating: .zero, count: n) }
        var y = [Double](repeating: 0, count: n)
        for i in covered { y[i] = sum[i] / hits[i] }
        // fill the slices between hits, and hold the ends flat past them
        var prev = first
        for i in covered.dropFirst() {
            if i - prev > 1 { for j in prev + 1 ..< i { y[j] = y[prev] + (y[i] - y[prev]) * Double(j - prev) / Double(i - prev) } }
            prev = i
        }
        for j in 0 ..< first { y[j] = y[first] }
        for j in last + 1 ..< n { y[j] = y[last] }
        return (0 ..< n).map { i in
            // fades out over the last few slices at either end, where the world itself ends
            let edge = Double(min(i - first, last - i))
            let cover = i < first || i > last ? 0 : min(1, max(0, edge / 5))
            return SIMD2(Float(y[i]), Float(cover))
        }
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = last == 0 ? 1.0 / 120 : min(0.05, now - last)
        last = now
        if controller.view != view.bounds.size { controller.view = view.bounds.size }
        let moving = controller.step(dt)
        // the Places map's names (7.4), placed for this frame's camera
        // (Apple's map up: its own names' layer is over it, Map/AppleWorld.swift; ours under it rests)
        if let names = (view as? MapMTKView)?.townNames {
            if controller.appleWorld, controller.appleDrawn { if !names.isHidden { names.isHidden = true } }
            else {
                if names.isHidden { names.isHidden = false }
                // (the names go out of focus with the map they name: they recede as the lens pulls in behind a card or
                // the passport, and come back as it lets go; sharp over a soft map they crowded the card, 25 Nov)
                let away: Float = CardState.shared.shown || RegionCardState.shared.shown ? 1 : 0
                if away != namesTo { namesFrom = namesAway(now); namesTo = away; namesAt = now }
                let n = namesAway(now)
                if abs(n - namesTo) > 0.001 { controller.needsFrame = true }
                names.focus = CGFloat(1 - max(n, lensNow(now)))
                names.update(controller, moving: moving || controller.touching)
            }
        }
        // the history line (Part 13), drawn along for this frame
        controller.stepHistory(now)
        controller.lookForNight(now)
        controller.onFrame?()
        if let mv = view as? MapMTKView, controller.historyTrack != nil || controller.historyShown > 0 || !mv.historyLine.isHidden {
            mv.historyLine.update(controller)
        }
        // 120 a second while anything moves, 30 for the lights alone (10 under a full sheet: MapLayer.cover)
        view.preferredFramesPerSecond = (moving || controller.touching || controller.needsFrame) ? 120 : MapLayer.covered ? 10 : 30
        controller.needsFrame = false

        guard controller.ready, fanPipe != nil, reliefPipe != nil, linePipe != nil, auroraPipe != nil, markLand != nil else { return }
        if !built || (builtWorld !== controller.world && controller.world != nil) { build() }
        guard built, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = queue.makeCommandBuffer(), let w = controller.world else { return }
        if let sc = controller.regionScene, regionBuilt !== sc { buildRegion(sc) }
        wantDetail(w, now)
        if let l = controller.regionLines, linesBuilt !== l { buildLines(l) }

        var cam = Cam(c: SIMD2(Float(controller.c.x), Float(controller.c.y)), k: Float(controller.k),
                      time: Float(now - start), view: SIMD2(Float(view.bounds.width), Float(view.bounds.height)))
        // the slices for this zoom, or nil for the world's own outlines
        let tiles = detail?.visible(c: controller.c, k: controller.k, view: view.bounds.size)
        // a level that came in late settles over 0.35 s: drawn at the full rate until it has
        if detail?.settling == true { controller.needsFrame = true }
        // borders and coasts: one thickness at every zoom (BUILD-BOOK 1.4), 50% black; with Increase Contrast the one
        // darker step, full ink, at the same 0.5 pt (19.4)
        let ink: Float = UIAccessibility.isDarkerSystemColorsEnabled ? 1 : 0.5
        var ls = LineStyle(colour: SIMD4(0, 0, 0, ink), width: 0.5, feather: 0.6, dash: 3, gap: 2)
        // 0. the lines' coverage first, in a pass of its own (see lineCoverage)
        let tw = drawable.texture.width, th = drawable.texture.height
        if coverage == nil || coverage!.width != tw || coverage!.height != th {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: tw, height: th, mipmapped: false)
            td.usage = [.renderTarget, .shaderRead]
            td.storageMode = .private
            coverage = device.makeTexture(descriptor: td)
        }
        var boldOn = false, boldDrawn = false
        if let cov = coverage, let cp = coveragePipe {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = cov
            d.colorAttachments[0].loadAction = .clear
            d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            d.colorAttachments[0].storeAction = .store
            if let ce = cb.makeRenderCommandEncoder(descriptor: d) {
                ce.setRenderPipelineState(cp)
                ce.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
                func lines(_ set: [DetailTile]?, morph: Float) {
                    var st = ls
                    st.colour.w = 1
                    var m = morph
                    ce.setVertexBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 2)
                    ce.setVertexBytes(&m, length: 4, index: 3)
                    ce.setFragmentBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 0)
                    if let set {
                        for t in set where t.segCount > 0 {
                            ce.setVertexBuffer(t.segs, offset: 0, index: 0)
                            ce.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: t.segCount)
                        }
                    } else if segCount > 0 {
                        ce.setVertexBuffer(segs, offset: 0, index: 0)
                        ce.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: segCount)
                    }
                }
                // the level's lines, at their place in the morph (DetailMaps.visible): one set, never two
                if let d = detail {
                    for set in d.lineSets { lines(set.tiles, morph: set.morph) }
                } else {
                    lines(nil, morph: 1)
                }
                // THE BORDERS BETWEEN REGIONS (A6.7, A6.9, A6.13): shared ones as they are, new ones drawing in from both
                // their ends, old ones undrawing back into them, 0.4 s on the camera curve
                if let l = controller.regionLines, linesBuilt === l, let rp = regionCoveragePipe {
                    var st = ls
                    // (a level whose regions stand only a few points across thins its borders: France's 35,000 communes
                    // and the cantons' bold lines over them turned the country black at its own size, 3 Dec; whole from
                    // 24 pt across, a hint at 2, growing as you zoom in)
                    st.colour.w = Self.thin(controller.regionScene.map { Double($0.typical) * controller.k } ?? .infinity, from: 2, to: 24, least: 0.3)
                    ce.setRenderPipelineState(rp)
                    ce.setVertexBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 2)
                    ce.setFragmentBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 0)
                    let dur = 0.4 * RegionLines.slow
                    let tIn = (now - l.start - l.delay * RegionLines.slow) / dur, tOut = (now - l.start) / dur
                    _ = tOut
                    if tIn < 0 { controller.needsFrame = true }
                    func set(_ b: MTLBuffer?, _ count: Int, _ q: Float) {
                        guard let b, count > 0, q > 0.001 else { return }
                        var q = q
                        ce.setVertexBytes(&q, length: 4, index: 3)
                        ce.setVertexBuffer(b, offset: 0, index: 0)
                        ce.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: count * 2)
                    }
                    set(linesShared, l.shared.count / 10, 1)
                    set(linesNew, l.new.count / 10, tIn >= 0 ? 1 : 0)
                    set(linesOld, l.old.count / 10, tIn >= 0 ? 0 : 1)
                    // (the level above's lines, darker and bolder, have a coverage of their own: below)
                    if tIn >= 0, let sc = controller.regionScene, regionBuilt === sc, regionBold != nil { boldOn = true }
                }
                // A SET'S BOUNDARIES: the parks' own boundaries drawn as the borders are, each once it is big enough
                // to see as a shape (8 pt)
                if controller.placesMode, let sc = controller.setScene, sc.outlined, !sc.segs.isEmpty, let c = controller.markCollection {
                    if setSegs?.scene !== sc, let b = device.makeBuffer(bytes: sc.segs, length: sc.segs.count * 4) { setSegs = (sc, b) }
                    if let sb = setSegs, sb.scene === sc {
                        var st = ls
                        st.colour.w = 1
                        var m: Float = 1
                        ce.setRenderPipelineState(cp)
                        ce.setVertexBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 2)
                        ce.setVertexBytes(&m, length: 4, index: 3)
                        ce.setFragmentBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 0)
                        ce.setVertexBuffer(sb.buffer, offset: 0, index: 0)
                        let a = controller.mapPoint(.zero), b = controller.mapPoint(CGPoint(x: controller.view.width, y: controller.view.height))
                        let lo = SIMD2(Float(min(a.x, b.x)), Float(min(a.y, b.y))), hi = SIMD2(Float(max(a.x, b.x)), Float(max(a.y, b.y)))
                        for it in c.items {
                            guard let r = sc.segRuns[it.id], r.count > 0, let bx = sc.box(it.id), bx.z >= lo.x, bx.x <= hi.x, bx.w >= lo.y, bx.y <= hi.y,
                                  Double(max(bx.z - bx.x, bx.w - bx.y)) * controller.k >= 8 else { continue }
                            ce.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: r.count, baseInstance: r.start)
                        }
                    }
                }
                ce.endEncoding()
            }
        }
        // THE LEVEL ABOVE, DARKER AND BOLDER (a state's line among its counties'): the parents' borders into a coverage
        // of their own at twice the width, laid over the map after the other lines at nearly full ink (the one
        // coverage is one strength; in it a wider line of the same grey sank into a dense mesh of the level's own)
        if boldOn, let sc = controller.regionScene, let bb = regionBold, let rp = regionCoveragePipe {
            if coverageBold == nil || coverageBold!.width != tw || coverageBold!.height != th {
                let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: tw, height: th, mipmapped: false)
                td.usage = [.renderTarget, .shaderRead]
                td.storageMode = .private
                coverageBold = device.makeTexture(descriptor: td)
            }
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = coverageBold
            d.colorAttachments[0].loadAction = .clear
            d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            d.colorAttachments[0].storeAction = .store
            if coverageBold != nil, let be = cb.makeRenderCommandEncoder(descriptor: d) {
                var st = ls
                // (the parents' lines only once their regions are big enough to read as shapes: none at 6 pt, whole at 24;
                // on the Towns level, where the names are what is read, from 12 to 36: Germany's districts drew a dark
                // net under its towns' names)
                let (from, to): (Double, Double) = controller.regionTowns ? (12, 36) : (6, 24)
                st.colour.w = Self.thin(Double(sc.parentTypical) * controller.k, from: from, to: to, least: 0)
                st.width = ls.width * 2
                var q: Float = 1
                be.setRenderPipelineState(rp)
                be.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
                be.setVertexBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 2)
                be.setVertexBytes(&q, length: 4, index: 3)
                be.setFragmentBytes(&st, length: MemoryLayout<LineStyle>.stride, index: 0)
                be.setVertexBuffer(bb, offset: 0, index: 0)
                be.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: sc.bold.count / 10 * 2)
                be.endEncoding()
                boldDrawn = true
            }
        }
        // THE OPEN COUNTRY'S MASK (Regions, Places): its shape, so the lines outside it can go with the rest of the world
        let ck0 = controller.keptLand
        if let ck0 { awayKey = ck0 }
        var maskOn = false
        if let fp = awayKey.flatMap(Self.focus), flatNow(now) > 0.001, let mp = maskPipe {
            if focusMask == nil || focusMask!.width != tw || focusMask!.height != th {
                let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: tw, height: th, mipmapped: false)
                td.usage = [.renderTarget, .shaderRead]
                td.storageMode = .private
                focusMask = device.makeTexture(descriptor: td)
            }
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = focusMask
            d.colorAttachments[0].loadAction = .clear
            d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            d.colorAttachments[0].storeAction = .store
            if focusMask != nil, let me = cb.makeRenderCommandEncoder(descriptor: d) {
                me.setRenderPipelineState(mp)
                me.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
                if let tiles {
                    var m = detail?.morph ?? 1
                    me.setVertexBytes(&m, length: 4, index: 3)
                    for t in tiles {
                        me.setVertexBuffer(t.points, offset: 0, index: 0)
                        me.setVertexBuffer(t.from, offset: 0, index: 2)
                        for it in t.items where it.place == fp && it.count > 0 {
                            me.drawIndexedPrimitives(type: .triangle, indexCount: it.count, indexType: .uint32, indexBuffer: t.fans,
                                                     indexBufferOffset: it.start * 4)
                        }
                    }
                } else if let pts = points, let fi = fanIndex {
                    var one: Float = 1
                    me.setVertexBytes(&one, length: 4, index: 3)
                    me.setVertexBuffer(pts, offset: 0, index: 0)
                    me.setVertexBuffer(pts, offset: 0, index: 2)
                    for u in placeUnits[fp] ?? [] where unitRun[u].count > 0 {
                        me.drawIndexedPrimitives(type: .triangle, indexCount: unitRun[u].count, indexType: .uint32, indexBuffer: fi,
                                                 indexBufferOffset: unitRun[u].start * 4)
                    }
                }
                me.endEncoding()
                maskOn = true
            }
        }
        // DEPTH OF FOCUS: what is in front (a card, the region card, the passport) decides; the map draws as always into
        // a texture of its own and is laid over the screen through the lens
        let lensWant: Float = !Self.lensOff && (CardState.shared.shown || RegionCardState.shared.shown || controller.lensAsked) ? 1 : 0
        if lensWant != lensTo { lensFrom = lensNow(now); lensTo = lensWant; lensAt = now }
        let lens = lensNow(now)
        if abs(lens - lensTo) > 0.001 { controller.needsFrame = true }
        var lensOn = false, lensKeep = false
        // THE MAP GREY UNDER GLASS CONTROLS (GreyUnder): the frame goes through the lens's last step, which greys it
        // inside each control (the simulator cannot read back what is drawn, so no pass of its own over the frame)
        GreyUnder.shared.map = controller
        var greys: [SIMD4<Float>] = []
        // (only those on the screen, the highest first: Details' rows laid out below the screen filled the 24 places
        // in no order, and the passport's page and the head's circles over the map went without their grey, 11 Dec)
        // THE SPOTS ARE THE UPRIGHT SCREEN'S: while the map turns for full screen its view is the larger square turned
        // about the screen's middle, so each spot is turned back into the view's own frame (laid as they were, the head's
        // circles and capsules greyed round patches into the map: a pale one on Algeria's lime, a dark one on the sea off
        // Liberia, for the half second of every turn, 18 Dec). Upright controls over a turned map no longer line up with
        // its axes, so their grey goes as the map turns away (gone by about a third of the way)
        let side = Sideways.shared
        let turnR = side.angle * .pi / 180
        let upright = Float(pow(max(0, cos(turnR)), 8))
        let L = controller.layout
        let vb = view.bounds.size
        func inView(_ r: CGRect) -> CGRect {
            guard side.on || side.square else { return r }
            let vx = Double(r.midX - L.W / 2), vy = Double(r.midY - L.H / 2)
            let ux = vx * cos(turnR) + vy * sin(turnR) + Double(vb.width) / 2
            let uy = -vx * sin(turnR) + vy * cos(turnR) + Double(vb.height) / 2
            return CGRect(x: ux - Double(r.width) / 2, y: uy - Double(r.height) / 2, width: Double(r.width), height: Double(r.height))
        }
        let screen = CGRect(origin: .zero, size: vb).insetBy(dx: -4, dy: -4)
        // (a carried group's spots where its carrier has them now: GreyUnder.placed)
        let placedSpots = GreyUnder.shared.spots.map { ($0.key, GreyUnder.shared.placed($0.key, $0.value)) }
        for (id, sp0) in placedSpots.sorted(by: { $0.1.rect.minY < $1.1.rect.minY }) {
            var sp = sp0
            sp.rect = inView(sp0.rect)
            guard sp.rect.intersects(screen) else { continue }
            let own = GreyUnder.shared.amount(id, now: now)
            // (only the grey's own coming and going asks for frames: the turn draws its own, and at rest sideways a grey
            // of 0 must not keep the map drawing)
            if own < 1 { controller.needsFrame = true }
            let a = own * upright
            guard a > 0.001, greys.count < 2 * 32 else { continue }
            greys.append(SIMD4(Float(sp.rect.minX), Float(sp.rect.minY), Float(sp.rect.width), Float(sp.rect.height)))
            greys.append(SIMD4(Float(sp.radius), a, Float(sp.left ?? sp.radius), 0))
        }
        var greyOn = false
        if lens <= 0.001, !greys.isEmpty, lensCompositePipe != nil {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: tw, height: th, mipmapped: false)
            td.usage = [.renderTarget, .shaderRead]; td.storageMode = .private
            if lensSharp == nil || lensSharp!.width != tw || lensSharp!.height != th { lensSharp = device.makeTexture(descriptor: td) }
            if let sharp = lensSharp {
                pass.colorAttachments[0].resolveTexture = sharp
                pass.colorAttachments[0].storeAction = .multisampleResolve
                greyOn = true
            }
        }
        if lens > 0.001, lensDownPipe != nil, lensBlurPipe != nil, lensCompositePipe != nil {
            func tex(_ t: MTLTexture?, _ w: Int, _ h: Int, _ f: MTLPixelFormat) -> MTLTexture? {
                if let t, t.width == w, t.height == h { return t }
                let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
                td.usage = [.renderTarget, .shaderRead]
                td.storageMode = .private
                return device.makeTexture(descriptor: td)
            }
            let qw = max(1, tw / 4), qh = max(1, th / 4)
            lensSharp = tex(lensSharp, tw, th, .bgra8Unorm)
            lensA = tex(lensA, qw, qh, .bgra8Unorm)
            lensB = tex(lensB, qw, qh, .bgra8Unorm)
            lensMask = tex(lensMask, qw, qh, .r8Unorm)
            if let sharp = lensSharp, lensA != nil, lensB != nil, let lm = lensMask {
                pass.colorAttachments[0].resolveTexture = sharp
                pass.colorAttachments[0].storeAction = .multisampleResolve
                lensOn = true
                // the place the card is about, its shape at a quarter (nothing kept: all of the map goes soft)
                let d = MTLRenderPassDescriptor()
                d.colorAttachments[0].texture = lm
                d.colorAttachments[0].loadAction = .clear
                d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                d.colorAttachments[0].storeAction = .store
                if let kp = controller.kept, let mp = lensMaskPipe, let me = cb.makeRenderCommandEncoder(descriptor: d) {
                    me.setRenderPipelineState(mp)
                    me.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
                    lensKeep = placeFans(me, kp, tiles)
                    me.endEncoding()
                } else if let me = cb.makeRenderCommandEncoder(descriptor: d) { me.endEncoding() }
            }
        }
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        enc.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)

        // THE WORLD'S LIGHT: where the sun is this frame (it moves a quarter of a degree a minute)
        let sunNow = SunPosition.uniform()
        func relief(_ kind: Float, _ tint: SIMD4<Float> = .zero, pattern: Float = 0) {
            var look = Look(tint: tint, kind: kind, texelU: texel.x, texelV: texel.y)
            // Differentiate Without Colour (1.14): the pattern in screen points
            if pattern > 0 { look.clip2.z = pattern; look.clip2.x = Float(view.contentScaleFactor) }
            // clip2.y: Map settings' Style Simple (flat cream land, blue 25% on cream sea)
            look.clip2.y = controller.simple ? 1 : 0
            look.det2.z = detailSlots.isEmpty ? 0 : 1
            look.sun = sunNow
            enc.setRenderPipelineState(reliefPipe)
            enc.setVertexBuffer(grid, offset: 0, index: 0)
            enc.setFragmentTexture(reliefTex, index: 0)
            // the finer pictures (slots past the last filled with the world's own, never read), their boxes and texels
            var dets = [SIMD4<Float>](repeating: .zero, count: 2 * MapController.fineSlots + 1)
            for k in 0 ..< MapController.fineSlots {
                let d = k < detailSlots.count ? detailSlots[k] : nil
                enc.setFragmentTexture(d?.tex ?? reliefTex, index: 1 + k)
                if let d { dets[k] = d.box; dets[MapController.fineSlots + k] = SIMD4(d.texel.x, d.texel.y, detailStrength(d.cc, now), 0) }
            }
            dets[2 * MapController.fineSlots] = SIMD4(Float(detailSlots.count), 0, 0, 0)
            enc.setFragmentBytes(dets, length: dets.count * MemoryLayout<SIMD4<Float>>.stride, index: 2)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: gridCount, indexType: .uint32, indexBuffer: gridIndex!, indexBufferOffset: 0)
        }
        func fan(_ run: (start: Int, count: Int)) {
            guard run.count > 0 else { return }
            enc.setRenderPipelineState(fanPipe)
            enc.setVertexBuffer(points, offset: 0, index: 0)
            enc.setVertexBuffer(points, offset: 0, index: 2)
            var one: Float = 1
            enc.setVertexBytes(&one, length: 4, index: 3)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: run.count, indexType: .uint32, indexBuffer: fanIndex!,
                                      indexBufferOffset: run.start * 4)
        }

        // the continent's flat blue now: eased from where it is to where it is going over half a second
        let ck = controller.keptLand
        if let ck { awayKey = ck }
        let goal: Float = ck == nil ? 0 : 1
        if goal != flatTo { flatFrom = goal; flatTo = goal; flatAt = now }
        let flat = flatNow(now)
        if now - flatAt < 0.55 { controller.needsFrame = true }
        let menuGoal: Float = controller.regionsMenu ? 1 : 0
        if menuGoal != menuTo { menuFrom = menuGoal; menuTo = menuGoal; menuAt = now }
        let menu = menuNow(now)
        if now - menuAt < 0.7 { controller.needsFrame = true }

        // 1. the sea, and the lights over it; the sea keeps its relief on a continent too
        enc.setDepthStencilState(noStencil)
        relief(0)
        // the lights, on the real ovals big: from the top edge down to 56°N, from the bottom edge up to 50°S, so it
        // is seen over the northern seas and all round the Southern Ocean (under the land, where there is land) ON A
        // CONTINENT THE BANDS ARE PINNED TO THE SCREEN: each band's outer end on the screen's edge and its inner end
        // at 0.34 of the height from the top (north) and 0.27 from the bottom (south), reached with the continent's
        // blend; only the inner end moves, nothing flies across
        let H = Double(view.bounds.height), k = controller.k, cy = controller.c.y
        let pinNorth = Float(cy + (0.34 * H - H / 2) / k), pinSouth = Float(cy + (0.73 * H - H / 2) / k)
        let worldNorth = EqualEarth.project(lon: 0, lat: 56).y, worldSouth = EqualEarth.project(lon: 0, lat: -50).y
        // zoomed in past the continent's own framing the bands fade away, still pinned while they go, never flying
        let zin = Float(k / max(1, controller.kMin))
        let t = min(max((zin - 1.4) / 1.0, 0), 1), fade = t * t * (3 - 2 * t)
        var au = AuroraU(yNorth: worldNorth + (pinNorth - worldNorth) * flat, ySouth: worldSouth + (pinSouth - worldSouth) * flat,
                         bottom: Float(controller.bottom), strength: 1 - flat * fade, pin: flat, away: menu)
        // THE LIGHTS ARE OFF (10 Dec): drawn in the stamp's lime and the wish's blue they read as smears of your own colours
        // over the sea, and on a continent as a glitch at the screen's edges; one colour, one meaning
        if Self.lightsOn {
            enc.setRenderPipelineState(auroraPipe)
            enc.setFragmentBytes(&au, length: MemoryLayout<AuroraU>.stride, index: 2)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        func tileFans(_ t: DetailTile, start: Int, count: Int) {
            guard count > 0 else { return }
            enc.setRenderPipelineState(fanPipe)
            enc.setVertexBuffer(t.points, offset: 0, index: 0)
            enc.setVertexBuffer(t.from, offset: 0, index: 2)
            var m = detail?.morph ?? 1
            enc.setVertexBytes(&m, length: 4, index: 3)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: t.fans,
                                      indexBufferOffset: start * 4)
        }
        // 2. the land
        enc.setDepthStencilState(markLand)
        if let tiles { for t in tiles { tileFans(t, start: 0, count: t.fanCount) } } else { fan(landRun) }
        enc.setDepthStencilState(insideLand); enc.setStencilReferenceValue(1)
        relief(1)
        // 3. the coloured groups
        func group(_ places: [Int], kind: Float, tint: SIMD4<Float>, pattern: Float = 0) {
            guard !places.isEmpty else { return }
            if let tiles {
                let set = Set(places)
                enc.setDepthStencilState(markGroup)
                var any = false
                for t in tiles {
                    for it in t.items where set.contains(it.place) { tileFans(t, start: it.start, count: it.count); any = true }
                }
                guard any else { return }
            } else {
                let units = places.flatMap { placeUnits[$0] ?? [] }
                guard !units.isEmpty else { return }
                enc.setDepthStencilState(markGroup)
                for u in units { fan(unitRun[u]) }
            }
            enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
            relief(kind, tint, pattern: pattern)
        }
        // Differentiate Without Colour (the system setting, 1.14): stamped hatched, wished dotted
        let dwc = controller.withoutColour
        let hatch: Float = dwc ? 1 : 0, dots: Float = dwc ? 2 : 0
        // the place being pressed: drawn by the press below, not by its group
        // under a finger, or held while its stamping card is up
        let pressed = controller.pressed ?? controller.tapHeld ?? controller.kept ?? controller.menuHeld
        // Style Simple (Part 1.4): an unmarked territory is white with its full lines, every other unmarked land cream
        // (the diamonds' rule, the old MapStyle.fill); Detailed draws all land by its relief
        if controller.simple {
            let marked = (controller.showsStamped ? controller.stamped : []).union(controller.showsWished ? controller.wished : [])
            group(controller.territories.filter { !marked.contains($0) && $0 != pressed }, kind: 2, tint: Palette.whiteV)
        }
        // PLACES (7.4): countries' fills drained so towns read
        let placesOn = controller.placesMode
        // (and under Pins when it came from Places, until Apple's map is up)
        let drained = placesOn || controller.pinsDrained
        // A LIST VIEWED ON THE MAP (MapController.viewing): only its places, lime; your stamps and wishes wait
        let viewing = controller.viewing
        if !drained, let v = viewing {
            if v.tints.isEmpty {
                group(v.places.filter { $0 != pressed }.sorted(), kind: 2, tint: v.tint ?? Palette.limeV, pattern: hatch)
            } else {
                // (each colour's places together, one group a colour)
                var by: [SIMD4<Float>: [Int]] = [:]
                for p in v.places where p != pressed { by[v.tints[p] ?? v.tint ?? Palette.limeV, default: []].append(p) }
                for (c, ps) in by { group(ps.sorted(), kind: 2, tint: c, pattern: hatch) }
            }
        }
        // a country whose region map is on its way is drawn plain meanwhile, as its map will be (11 Dec: France, stamped,
        // flashed lime for a frame between Algeria's regions and its own)
        let coming = controller.regionComing ?? -1
        // Stamped+ and Wishlist+ (1.14): each place by its passes (lime by visits, ink where you lived; blue by want)
        if drained || viewing != nil {
        } else if controller.filter == 2 {
            let sp = controller.stampPasses
            let st = controller.stamped.filter { $0 != pressed && $0 != coming }
            group(st.filter { sp[$0] == 0 }.sorted(), kind: 2, tint: Palette.inkV)
            for n in 1 ... 5 { group(st.filter { (sp[$0] ?? 2) == n }.sorted(), kind: 2, tint: Palette.passes(Palette.limeV, n), pattern: hatch) }
        } else if controller.showsStamped {
            group(controller.stamped.filter { $0 != pressed && $0 != coming }.sorted(), kind: 2, tint: Palette.limeV, pattern: hatch)
        }
        if drained || viewing != nil {
        } else if controller.filter == 3 {
            let wp = controller.wantPasses
            let wi = controller.wished.filter { $0 != pressed && $0 != coming }
            for n in 1 ... 5 { group(wi.filter { (wp[$0] ?? 1) == n }.sorted(), kind: 2, tint: Palette.passes(Palette.blueV, n), pattern: dots) }
        } else if controller.showsWished {
            group(controller.wished.filter { $0 != pressed && $0 != coming }.sorted(), kind: 2, tint: Palette.blueV, pattern: dots)
        }
        // finds (9.4): darkened as a press darkens, over their own colour (a wished one stays blue under the shade);
        // a stamped place is never a find (its row reads instead)
        // (a find darker than a press: at 0.8 a found Portugal at night stood a shade off its unmarked neighbours and the
        // review's four could not be told on the map)
        if !controller.found.isEmpty, !drained {
            let shade = MapRenderer.foundShade
            let f = controller.found.subtracting(controller.stamped).filter { $0 != pressed }
            let blue = controller.showsWished ? f.intersection(controller.wished) : []
            group(f.subtracting(blue).sorted(), kind: 2, tint: Palette.whiteV * shade)
            group(blue.sorted(), kind: 2, tint: Palette.blueV * shade)
        }
        // the press darkens the relief under your finger, keeping the country's own colour (A1.1): the whole place at
        // once
        func mark(_ i: Int) -> Bool {
            if let tiles {
                var any = false
                enc.setDepthStencilState(markGroup)
                for t in tiles { for it in t.items where it.place == i { tileFans(t, start: it.start, count: it.count); any = true } }
                return any
            }
            guard let units = placeUnits[i], !units.isEmpty else { return false }
            enc.setDepthStencilState(markGroup)
            for u in units { fan(unitRun[u]) }
            return true
        }
        // GREY WHILE CHOSEN (grey, and grey for as long as it is chosen): pressed, or kept
        // while its passport is open, a place is the one grey whatever its mark, its relief still showing (it was its
        // own colour darkened, a dark lime or dark blue that read as a different mark)
        if !drained, let p = pressed, mark(p) {
            let shade = SIMD4<Float>(0.80, 0.79, 0.77, 1)
            enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
            relief(2, Palette.whiteV * shade)
        }
        // 3b. THE REGIONS (6.5): over the country, its regions: plain land, then yours lime and wished blue, the one under
        // the finger darkened in its own colour (never outlined)
        if let sc = controller.regionScene, regionBuilt === sc, let rp = regionPoints, let rf = regionFans {
            func regionFan(_ entries: [Int]) -> Bool {
                var any = false
                enc.setRenderPipelineState(fanPipe)
                enc.setVertexBuffer(rp, offset: 0, index: 0)
                enc.setVertexBuffer(rp, offset: 0, index: 2)
                var one: Float = 1
                enc.setVertexBytes(&one, length: 4, index: 3)
                for e in entries {
                    let r = sc.runs[e]
                    guard r.count > 0 else { continue }
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: r.count, indexType: .uint32, indexBuffer: rf,
                                              indexBufferOffset: r.start * 4)
                    any = true
                }
                return any
            }
            func regionGroup(_ units: Set<Int>, kind: Float, tint: SIMD4<Float>, pattern: Float = 0) {
                guard !units.isEmpty else { return }
                enc.setDepthStencilState(markGroup)
                guard regionFan(units.flatMap { sc.unitEntries[$0] }) else { return }
                enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
                relief(kind, tint, pattern: pattern)
            }
            // every region at once: their fans are one run from the start of the index, one draw
            func allRegions() -> Bool {
                guard !sc.fans.isEmpty else { return false }
                enc.setRenderPipelineState(fanPipe)
                enc.setVertexBuffer(rp, offset: 0, index: 0)
                enc.setVertexBuffer(rp, offset: 0, index: 2)
                var one: Float = 1
                enc.setVertexBytes(&one, length: 4, index: 3)
                enc.drawIndexedPrimitives(type: .triangle, indexCount: sc.fans.count, indexType: .uint32, indexBuffer: rf,
                                          indexBufferOffset: 0)
                return true
            }
            // the country's own colour goes first (its stamp or wish is the regions' now): where its outline and its
            // regions' differ by a hair, no sliver of the country's lime shows
            if mark(sc.place) {
                enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
                relief(1)
            }
            enc.setDepthStencilState(markGroup)
            if allRegions() {
                enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
                relief(1)
            }
            // yours: lime and blue, each one draw from an index made once per change of marks
            if regionMarksBuilt != controller.regionMarksVersion || regionMarksScene !== sc {
                regionMarksBuilt = controller.regionMarksVersion
                regionMarksScene = sc
                func index(_ entries: [Int]) -> (MTLBuffer, Int)? {
                    var idx: [UInt32] = []
                    for e in entries { let r = sc.runs[e]; idx += sc.fans[r.start ..< r.start + r.count] }
                    guard !idx.isEmpty, let b = device.makeBuffer(bytes: idx, length: idx.count * 4) else { return nil }
                    return (b, idx.count)
                }
                regionStampedIndex = index(controller.regionStampedEntries)
                regionWishedIndex = index(controller.regionWishedEntries)
            }
            func marked(_ ix: (MTLBuffer, Int)?, tint: SIMD4<Float>, pattern: Float) {
                guard let (b, n) = ix else { return }
                enc.setDepthStencilState(markGroup)
                enc.setRenderPipelineState(fanPipe)
                enc.setVertexBuffer(rp, offset: 0, index: 0)
                enc.setVertexBuffer(rp, offset: 0, index: 2)
                var one: Float = 1
                enc.setVertexBytes(&one, length: 4, index: 3)
                enc.drawIndexedPrimitives(type: .triangle, indexCount: n, indexType: .uint32, indexBuffer: b, indexBufferOffset: 0)
                enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
                relief(2, tint, pattern: pattern)
            }
            // the towns level (6.6): the finest regions as borders only, no fills, so the towns read
            let fills = !controller.regionTowns
            if fills, controller.showsStamped { marked(regionStampedIndex, tint: Palette.limeV, pattern: hatch) }
            if fills, controller.showsWished { marked(regionWishedIndex, tint: Palette.blueV, pattern: dots) }
            let rpress = pressed == sc.place && fills ? controller.regionPressed : nil
            if let u = rpress {
                let st = controller.showsStamped && controller.regionStamped.contains(u)
                let wi = controller.showsWished && controller.regionWished.contains(u)
                let base = st ? Palette.limeV : wi ? Palette.blueV : Palette.whiteV
                regionGroup([u], kind: 2, tint: base * SIMD4<Float>(0.80, 0.79, 0.77, 1))
            }
        }

        // 3c. THE TOWNS (7.4, the old native app's encodeTownShapes): the open country's built-up shapes, every one
        // at once, solid in our grey so neighbours are one colour; yours lime, wished blue; the one under the finger
        // the darker grey (or its colour darkened). They just appear. No circles; dots only with Map settings' Town
        // dots on (with no country open, the towns of the countries in view once the map is close enough: PlacesMap's
        // townCountries; each country's towns drawn as the open one's are) 3c'. AN AREA SET'S SHAPES: a sea, a range,
        // a lake that is yours filled lime as a country is, wished blue; the one under the finger darkened (in its
        // colour when it has one). One that is not yours is only its name, as on any map. They just appear.
        if placesOn, let sc = controller.setScene, !sc.fans.isEmpty {
            if setBuffer?.scene !== sc,
               let pb = device.makeBuffer(bytes: sc.points, length: sc.points.count * MemoryLayout<SIMD2<Float>>.stride),
               let fb = device.makeBuffer(bytes: sc.fans, length: sc.fans.count * 4) {
                setBuffer = (sc, pb, fb)
            }
            if let sb = setBuffer, sb.scene === sc {
                func shapes(_ ids: [String], _ colour: SIMD4<Float>) {
                    let runs = ids.compactMap { sc.runs[$0] }.filter { $0.count > 0 }
                    guard !runs.isEmpty else { return }
                    enc.setDepthStencilState(markGroup)
                    enc.setRenderPipelineState(fanPipe)
                    enc.setVertexBuffer(sb.points, offset: 0, index: 0)
                    enc.setVertexBuffer(sb.points, offset: 0, index: 2)
                    var one: Float = 1
                    enc.setVertexBytes(&one, length: 4, index: 3)
                    for r in runs {
                        enc.drawIndexedPrimitives(type: .triangle, indexCount: r.count, indexType: .uint32, indexBuffer: sb.fans,
                                                  indexBufferOffset: r.start * 4)
                    }
                    if sc.water { enc.setDepthStencilState(insideGroupOffLand) } else { enc.setDepthStencilState(insideGroup) }
                    enc.setStencilReferenceValue(2)
                    relief(3, colour)
                }
                let marks = controller.setMarks(sc)
                let held = controller.thingPressed.flatMap { sc.runs[$0] != nil ? $0 : nil }
                let shade = SIMD4<Float>(0.80, 0.79, 0.77, 1)
                // (under a finger a sea darkens as water, in the sea's own blue; land, an island or a range, as a country does)
                let plain = sc.water ? Palette.blueV * SIMD4<Float>(0.82, 0.82, 0.82, 1) : Palette.whiteV * shade
                // EVERY PLACE OF THE LIST IS ON THE MAP: one that is not yours a step deeper than what it lies in (a
                // sea in the water's blue, a park or a range in the land's white), no line round it; an ocean is the
                // open water itself and has no tint. Only those in sight and big enough to see as a shape (8 pt:
                // under that a place is its mark, drawn with the marks below)
                if let c = controller.markCollection, !sc.untinted {
                    let mine = Set(marks.stamped).union(marks.wished)
                    // (a park in the palette's teal, a range in its brown, each well mixed into the land's white: a grey
                    // step read as the relief's own shading and as the press's grey)
                    let mix = { (c: SIMD4<Float>, t: Float) in Palette.whiteV * (1 - t) + c * t }
                    let base = sc.outlined ? mix(Palette.tealV, 0.60) : mix(Palette.brownV, 0.26)
                    let a = controller.mapPoint(.zero), b = controller.mapPoint(CGPoint(x: controller.view.width, y: controller.view.height))
                    let lo = SIMD2(Float(min(a.x, b.x)), Float(min(a.y, b.y))), hi = SIMD2(Float(max(a.x, b.x)), Float(max(a.y, b.y)))
                    for it in c.items where it.type != "ocean" && it.id != held && !mine.contains(it.id) {
                        guard let bx = sc.box(it.id), bx.z >= lo.x, bx.x <= hi.x, bx.w >= lo.y, bx.y <= hi.y,
                              Double(max(bx.z - bx.x, bx.w - bx.y)) * controller.k >= 8 else { continue }
                        shapes([it.id], base)
                    }
                }
                // (one at a time: each shape's own stencil pass, so two that touch or overlap never cut each other out)
                if controller.showsStamped { for id in marks.stamped where id != held { shapes([id], Palette.limeV) } }
                if controller.showsWished { for id in marks.wished where id != held { shapes([id], Palette.blueV) } }
                if let held {
                    shapes([held], marks.stamped.contains(held) ? Palette.limeV * shade : marks.wished.contains(held) ? Palette.blueV * shade : plain)
                }
            }
        }

        if placesOn || controller.countryNames || !controller.nearbyTowns.isEmpty { controller.updateNearbyTowns() }
        for cc in (placesOn || controller.regionTowns ? controller.townCountries : []) {
            guard let sc = controller.townScenes[cc] else { continue }
            if townBuffers[cc]?.scene !== sc, !sc.fans.isEmpty,
               let pb = device.makeBuffer(bytes: sc.points, length: sc.points.count * MemoryLayout<SIMD2<Float>>.stride),
               let fb = device.makeBuffer(bytes: sc.fans, length: sc.fans.count * 4) {
                townBuffers[cc] = (sc, pb, fb)
            }
            let st = controller.townStamped[cc] ?? [], wi = controller.townWished[cc] ?? []
            // darkened while a finger is on it or its card is up (the press's place, as a region's is)
            let pressedTown = pressed != nil && pressed == controller.world?.placeIndex[cc] ? controller.townPressed.flatMap { $0.cc == cc ? $0.i : nil } : nil
            let grey = Palette.greyV, greyDark = SIMD4<Float>(0xa1, 0x9e, 0x95, 255) / 255
            func dark(_ c: SIMD4<Float>) -> SIMD4<Float> { SIMD4(c.x * 0.75, c.y * 0.75, c.z * 0.75, 1) }
            if let tb = townBuffers[cc], tb.scene === sc {
                func towns(_ set: [Int], _ colour: SIMD4<Float>) {
                    enc.setDepthStencilState(markGroup)
                    enc.setRenderPipelineState(fanPipe)
                    enc.setVertexBuffer(tb.points, offset: 0, index: 0)
                    enc.setVertexBuffer(tb.points, offset: 0, index: 2)
                    var one: Float = 1
                    enc.setVertexBytes(&one, length: 4, index: 3)
                    // one draw per run of neighbouring towns in the index (the towns are laid biggest first, one after another)
                    var draws: [(start: Int, count: Int)] = []
                    for i in set {
                        guard let r = sc.runs[i], r.count > 0 else { continue }
                        if let l = draws.last, l.start + l.count == r.start { draws[draws.count - 1].count += r.count }
                        else { draws.append(r) }
                    }
                    guard !draws.isEmpty else { return }
                    for r in draws {
                        enc.drawIndexedPrimitives(type: .triangle, indexCount: r.count, indexType: .uint32, indexBuffer: tb.fans,
                                                  indexBufferOffset: r.start * 4)
                    }
                    enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
                    relief(3, colour)
                }
                let marked = (controller.showsStamped ? st : []).union(controller.showsWished ? wi : [])
                // the plain towns' list, made again only when the marks or the pressed town change (not every frame)
                let plainKey = "\(cc)|\(controller.townsVersion)|\(pressedTown ?? -1)|\(controller.filter)"
                if plainCache[cc]?.key != plainKey {
                    var plain: [Int] = []
                    for i in sc.runs.indices where !marked.contains(i) && i != pressedTown && !sc.covered[i] { plain.append(i) }
                    plainCache[cc] = (plainKey, plain)
                }
                towns(plainCache[cc]?.list ?? [], grey)
                if controller.showsStamped { towns(st.filter { $0 != pressedTown }.sorted(), Palette.limeV) }
                if controller.showsWished { towns(wi.filter { $0 != pressedTown && !st.contains($0) }.sorted(), Palette.blueV) }
                if let tp = pressedTown {
                    towns([tp], st.contains(tp) ? dark(Palette.limeV) : wi.contains(tp) ? dark(Palette.blueV) : greyDark)
                }
            }
            // dots only with Town dots on (every town, the old app's 2.5 to 6 points by its population in the country)
            if MapSettingsStore.shared.value.townDots, let dp = townDotPipe {
                struct D { var p: SIMD2<Float>; var r: Float; var pad: Float; var colour: SIMD4<Float> }
                // made again only when the marks or the pressed town change
                let dotKey = "\(cc)|\(controller.townsVersion)|\(pressedTown ?? -1)"
                if dotCache[cc]?.key != dotKey {
                    let lo = log(Float(max(1, sc.towns.last?.people ?? 1))), hi = log(Float(max(1, sc.towns.first?.people ?? 1)))
                    let ds: [D] = sc.towns.indices.map { i in
                        let t = hi > lo ? min(1, max(0, (log(Float(max(1, sc.towns[i].people))) - lo) / (hi - lo))) : 0.5
                        var col = st.contains(i) ? Palette.limeV : wi.contains(i) ? Palette.blueV : grey
                        if i == pressedTown { col = st.contains(i) ? dark(Palette.limeV) : wi.contains(i) ? dark(Palette.blueV) : greyDark }
                        return D(p: sc.at[i], r: 2.5 + 3.5 * t, pad: 0, colour: col)
                    }
                    dotCache[cc] = (dotKey, ds.isEmpty ? nil : device.makeBuffer(bytes: ds, length: ds.count * MemoryLayout<D>.stride), ds.count)
                }
                enc.setDepthStencilState(noStencil)
                enc.setRenderPipelineState(dp)
                if let c = dotCache[cc], let b = c.buffer, c.count > 0 {
                    enc.setVertexBuffer(b, offset: 0, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: c.count)
                }
            }
        }
        // 4. the lakes (the slices carry their own, as holes in the land through which the sea's relief shows): drawn
        // with the same sea relief, so a lake is the same colour at every level and nothing changes when a level comes in
        if tiles == nil {
            enc.setDepthStencilState(markGroup)
            fan(lakeRun)
            enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
            relief(0)
        }
        // 5. borders and coasts
        enc.setDepthStencilState(noStencil)
        if maskOn, let cp = compositeFocusPipe, let cov = coverage, let mk = focusMask {
            // a country's own map: the lines outside it go with the rest of the world
            enc.setRenderPipelineState(cp)
            enc.setFragmentTexture(cov, index: 0)
            enc.setFragmentTexture(mk, index: 1)
            // (index 3: the camera stays bound at 1 for the passes after this one)
            var aw = flat
            enc.setFragmentBytes(&aw, length: 4, index: 3)
            enc.setFragmentBytes(&ls, length: MemoryLayout<LineStyle>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        } else if let cp = compositePipe, let cov = coverage {
            enc.setRenderPipelineState(cp)
            enc.setFragmentTexture(cov, index: 0)
            enc.setFragmentBytes(&ls, length: MemoryLayout<LineStyle>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        if boldDrawn, let cp = compositePipe, let cov = coverageBold {
            var dark = ls
            dark.colour.w = min(1, ls.colour.w + 0.4)
            enc.setRenderPipelineState(cp)
            enc.setFragmentTexture(cov, index: 0)
            enc.setFragmentBytes(&dark, length: MemoryLayout<LineStyle>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        // 5b. on a continent, the rest of the world goes into one blue (each place keeping its own colour until the
        // blue has it, so nothing pops); drawn over the lines, so their borders go into the blue with them
        if flat > 0.001, let k = awayKey {
            let aw = away(k, w)
            let focusAway = Self.focus(k)
            let st = controller.showsStamped ? controller.stamped : []
            let wi = controller.showsWished ? controller.wished : []
            func colourOf(_ p: Int) -> Int { p >= 0 && st.contains(p) ? 0 : p >= 0 && wi.contains(p) ? 1 : 2 }
            let tints = [Palette.limeV, Palette.blueV, Palette.whiteV]
            for g in 0 ..< 3 {
                let tint = SIMD4(tints[g].x, tints[g].y, tints[g].z, flat)
                enc.setDepthStencilState(markGroup)
                var any = false
                if let tiles {
                    for t in tiles {
                        for it in t.items {
                            let isAway = focusAway.map { it.place != $0 }
                                ?? it.cont.map { $0 != k } ?? (it.place < 0 || aw.places.contains(it.place))
                            if isAway && colourOf(it.place) == g { tileFans(t, start: it.start, count: it.count); any = true }
                        }
                    }
                } else {
                    for u in aw.units where colourOf(w.unitOwner[u]) == g { fan(unitRun[u]); any = true }
                }
                guard any else { continue }
                enc.setDepthStencilState(insideGroup); enc.setStencilReferenceValue(2)
                // a country's own map: the rest keeps its relief in the sea's lightest blue (kind 6); a continent's: the
                // flat blue (kind 5)
                relief(focusAway == nil ? 5 : 6, tint)
            }
        }
        enc.setDepthStencilState(noStencil)
        // 6. the small places' diamonds, while they are too small to see (one zoom for all of them) (Small places:
        // Everywhere keeps them in Places too, plain: that map has no stamps)
        let everywhere = controller.diamondsEverywhere
        if controller.anyDiamond, !controller.placesMode || everywhere, !controller.pinsDrained, let dp = diamondPipe {
            struct D { var p: SIMD2<Float>; var pad = SIMD2<Float>(0, 0); var colour: SIMD4<Float> }
            var ds: [D] = []
            let spots = controller.diamondSpots()
            for i in controller.tinyPlaces where controller.showsDiamond(i) {
                let pl = w.places[i]
                // (plain where the map shows no stamps: Places, and the faded world round an open country, where
                // Monaco's lime stood beside a France with none)
                let plain = controller.placesMode || (controller.focusPlace != nil && controller.focusPlace != i)
                var c = !plain && controller.stamped.contains(i) && controller.showsStamped ? Palette.limeV
                    : !plain && controller.wished.contains(i) && controller.showsWished ? Palette.blueV
                    // unmarked: a territory pure white, everything else cream
                    : pl.k == "territory" ? Palette.whiteV : Palette.creamV
                // GREY WHILE CHOSEN, as a country's fill is (10 Dec): Liechtenstein stamped with its passport open went a dark olive, the darkened lime the
                // countries dropped for reading as another mark (filmed 10 Dec 15:29); a find keeps its own colour darkened
                if i == pressed { c = Palette.whiteV * SIMD4<Float>(0.80, 0.79, 0.77, 1) }
                else if controller.found.contains(i) && !controller.stamped.contains(i) { c *= MapRenderer.foundShade }
                // away from the continent you're on, the diamond shrinks into its own point at its own colour (A1.15:
                // 0.72 of its size at a quarter of the blend, gone at its end, its place drawn under it), and grows back
                // from it coming out; never blended into the blue
                var size = Float(controller.diamondSize(i))
                // (Everywhere: round an open country they stay; a continent's own rule, 1.12, still holds)
                if flat > 0.001, let k = awayKey, !w.inCont(i, k), !(everywhere && k.hasPrefix("place:")) { size *= 1 - flat }
                // under Regions' selection menu every diamond goes back into its point (A6.5:), unless they are asked
                // for everywhere
                if !everywhere { size *= 1 - menu }
                if size < 0.01 { continue }
                // (moved apart from a neighbour it would touch)
                let at = spots[i] ?? SIMD2(pl.c[0], pl.c[1])
                // NOT ON THE WATER (critic 11 Dec: one sat on the 'o' of 'of 263', one cut in half on the sheet's edge): a
                // diamond goes as it reaches the sheet's top, gone before it would touch it; under the water it could
                // not be tapped anyway
                let top = controller.sheetTop
                if controller.sheetKnown {
                    let y = controller.screenPoint(at).y
                    c.w *= Float(min(1, max(0, (top - 7 - y) / 6)))
                    if c.w < 0.01 { continue }
                }
                // (and none on a passport page's stamps: under the page it goes, as the page comes)
                let under = GreyUnder.shared.hidden(controller.screenPoint(at), now: now)
                if under > 0 { c.w *= 1 - under; if c.w < 0.01 { continue } }
                ds.append(D(p: SIMD2(Float(at.x), Float(at.y)), pad: SIMD2(size, 0), colour: c))
            }
            if !ds.isEmpty {
                enc.setRenderPipelineState(dp)
                ds.withUnsafeBytes { enc.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: ds.count)
            }
        }
        // 6''. REGIONS TOO SMALL TO SEE: on a region map, a region alone in the sea and under 6 pt across is the
        // map's diamond: white, lime when stamped, blue when wished, darker under a finger
        if let sc = controller.regionScene, regionBuilt === sc, let dp = diamondPipe {
            struct D { var p: SIMD2<Float>; var pad = SIMD2<Float>(0, 0); var colour: SIMD4<Float> }
            var ds: [D] = []
            for u in sc.unitSpot.indices {
                let size = Float(controller.regionDiamondSize(u))
                guard size > 0.01, ds.count < 120 else { continue }
                var c = controller.regionStamped.contains(u) && controller.showsStamped ? Palette.limeV
                    : controller.regionWished.contains(u) && controller.showsWished ? Palette.blueV : Palette.whiteV
                if controller.regionPressed == u { c *= SIMD4<Float>(0.80, 0.79, 0.77, 1) }
                ds.append(D(p: SIMD2(sc.unitSpot[u].x, sc.unitSpot[u].y), pad: SIMD2(size, 0), colour: c))
            }
            if !ds.isEmpty {
                enc.setRenderPipelineState(dp)
                ds.withUnsafeBytes { enc.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: ds.count)
            }
        }
        // 6'. A SET'S MARKS: a place with no shape to see (a World Heritage site, a peak, a park still under 8 pt
        // across) is the map's diamond, smaller than a country's, the same for every place: cream, lime when stamped,
        // blue when wished, darker under a finger. All of the list's places at every zoom; nothing comes or goes as
        // the map moves. THE SET JUST LEFT: another set picked, its marks shrink away where they stand over 0.22 s on
        // the arriving marks' curve, also while the next one is still loading; leaving Places takes them at once, as
        // before
        let setNow = placesOn ? controller.markCollection?.id : nil
        // (while the next set loads there is no set for a moment: that is a change too; only leaving Places is not)
        if let f = lastSetFor, setNow != f {
            if placesOn { leavingMarks = lastSetMarks; leavingAt = now }
            lastSetMarks = []; lastSetFor = nil
        }
        if !placesOn { leavingMarks = [] }
        let gone = Float(now - leavingAt)
        if !leavingMarks.isEmpty, gone < 0.22, let dp = diamondPipe,
           let lb = leavingBuffer ?? device.makeBuffer(length: 4096 * MemoryLayout<SetMarkD>.stride) {
            leavingBuffer = lb
            controller.needsFrame = true
            let x = gone / 0.22 * 6, k = exp(-x) * (1 + x)
            let out = leavingMarks.prefix(4096).map { var d = $0; d.pad.x *= k; return d }
            out.withUnsafeBytes { lb.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            enc.setRenderPipelineState(dp)
            enc.setVertexBuffer(lb, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: out.count)
        } else if !leavingMarks.isEmpty, gone >= 0.22 { leavingMarks = [] }
        if placesOn, let c = controller.markCollection, !(c.shapes != nil && controller.setScene == nil), let dp = diamondPipe {
            typealias D = SetMarkD
            let scene = controller.setScene
            var plain: [D] = [], wished: [D] = [], stamped: [D] = [], pressed: [D] = []
            let W = Float(controller.view.width), H = Float(controller.view.height)
            // (one size for all of them at any zoom, smaller far out where they are many: the map's one mark)
            let size0 = Float(controller.markPad)
            // A NEW SET SETTLES IN (no teleports): its marks grow into place from the middle of the screen outward,
            // each over 0.32 s on a spring with no bounce, the last 0.28 s after the first (the old set's shrink away above)
            if setArrivedFor != c.id { setArrivedFor = c.id; setArrivedAt = now }
            let since = Float(now - setArrivedAt)
            if since < 0.7 { controller.needsFrame = true }
            let diag = max(1, (W * W + H * H).squareRoot() / 2)
            for it in c.items where controller.setMarkShown(it, scene) {
                let q = controller.screenPoint(SIMD2(Double(it.at.x), Double(it.at.y)))
                guard Float(q.x) > -10, Float(q.x) < W + 10, Float(q.y) > -10, Float(q.y) < H + 10 else { continue }
                var size = size0
                if since < 0.7 {
                    let dx = Float(q.x) - W / 2, dy = Float(q.y) - H / 2
                    let t = min(1, max(0, (since - 0.28 * min(1, (dx * dx + dy * dy).squareRoot() / diag)) / 0.32))
                    // (critically damped: quick out, settling without overshoot)
                    let x = t * 6
                    size *= 1 - exp(-x) * (1 + x)
                    if size < 0.02 { continue }
                }
                let st = MarkStore.shared.state(it.key)
                // (one that is yours and big enough to see is its filled shape, not also a mark on it)
                if st.stamped || st.wished, let a = scene?.across(it.id), Double(a) * controller.k >= 8 { continue }
                // (one named on its own middle: its name is its mark)
                if controller.setMiddleNamed.contains(it.id), controller.thingPressed != it.id { continue }
                // (ink until it is yours: cream on the land's white was a speck nobody could see)
                var col = st.stamped && controller.showsStamped ? Palette.limeV : st.wished && controller.showsWished ? Palette.blueV : Palette.inkV
                // (the one pressed, or found in search and shown with its card: half as big again and drawn over the
                // others, in its own colour. A grey one was the faintest mark on the map, where it should be the one seen)
                if controller.thingPressed == it.id {
                    if st.stamped || st.wished { col = col * SIMD4<Float>(0.80, 0.79, 0.77, 1) }
                    pressed.append(D(p: it.at, pad: SIMD2(size * 1.5, 0), colour: col))
                    continue
                }
                let d = D(p: it.at, pad: SIMD2(size, 0), colour: col)
                if st.stamped { stamped.append(d) } else if st.wished { wished.append(d) } else { plain.append(d) }
            }
            let ds = plain + wished + stamped + pressed
            // (kept at full size each frame: what shrinks away if the set changes)
            do { lastSetMarks = ds.map { var d = $0; d.pad.x = size0; return d }; lastSetFor = c.id }
            if !ds.isEmpty {
                let need = ds.count * MemoryLayout<D>.stride
                if setMarkBuffer == nil || setMarkBuffer!.length < need { setMarkBuffer = device.makeBuffer(length: max(need, 4096) * 2) }
                if let buf = setMarkBuffer {
                    ds.withUnsafeBytes { buf.contents().copyMemory(from: $0.baseAddress!, byteCount: need) }
                    enc.setRenderPipelineState(dp)
                    enc.setVertexBuffer(buf, offset: 0, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: ds.count)
                }
            }
        }
        _ = w
        enc.endEncoding()
        if lensOn, let sharp = lensSharp, let qa = lensA, let qb = lensB, let lm = lensMask, let ls = lensSampler {
            func pass1(_ target: MTLTexture, _ pipe: MTLRenderPipelineState?, _ body: (MTLRenderCommandEncoder) -> Void) {
                let d = MTLRenderPassDescriptor()
                d.colorAttachments[0].texture = target
                d.colorAttachments[0].loadAction = .dontCare
                d.colorAttachments[0].storeAction = .store
                guard let pipe, let e = cb.makeRenderCommandEncoder(descriptor: d) else { return }
                e.setRenderPipelineState(pipe)
                e.setFragmentSamplerState(ls, index: 0)
                body(e)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            // (its strength grows with the lens: about 6 pt across at full, in quarter texels at this scale)
            let sigma = Float(view.contentScaleFactor) * 6 / 4 * lens
            pass1(qa, lensDownPipe) { $0.setFragmentTexture(sharp, index: 0); $0.setFragmentTexture(lm, index: 1) }
            pass1(qb, lensBlurPipe) { e in var u = SIMD4<Float>(1, 0, sigma, 0); e.setFragmentTexture(qa, index: 0); e.setFragmentBytes(&u, length: 16, index: 0) }
            pass1(qa, lensBlurPipe) { e in var u = SIMD4<Float>(0, 1, sigma, 0); e.setFragmentTexture(qb, index: 0); e.setFragmentBytes(&u, length: 16, index: 0) }
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = drawable.texture
            d.colorAttachments[0].loadAction = .dontCare
            d.colorAttachments[0].storeAction = .store
            if let cp = lensCompositePipe, let e = cb.makeRenderCommandEncoder(descriptor: d) {
                var u = SIMD4<Float>(lens, lensKeep ? 1 : 0, Float(greys.count / 2), Float(view.contentScaleFactor))
                e.setRenderPipelineState(cp)
                e.setFragmentSamplerState(ls, index: 0)
                e.setFragmentTexture(sharp, index: 0)
                e.setFragmentTexture(qa, index: 1)
                e.setFragmentBytes(&u, length: 16, index: 0)
                var gb = greys.isEmpty ? [SIMD4<Float>(0, 0, 0, 0)] : greys
                e.setFragmentBytes(&gb, length: gb.count * 16, index: 1)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
        } else if greyOn, let sharp = lensSharp, let cp = lensCompositePipe, let ls = lensSampler {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = drawable.texture
            d.colorAttachments[0].loadAction = .dontCare
            d.colorAttachments[0].storeAction = .store
            if let e = cb.makeRenderCommandEncoder(descriptor: d) {
                var u = SIMD4<Float>(0, 0, Float(greys.count / 2), Float(view.contentScaleFactor))
                e.setRenderPipelineState(cp)
                e.setFragmentSamplerState(ls, index: 0)
                e.setFragmentTexture(sharp, index: 0)
                e.setFragmentTexture(sharp, index: 1)
                e.setFragmentBytes(&u, length: 16, index: 0)
                e.setFragmentBytes(&greys, length: greys.count * 16, index: 1)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
        }
        #if DEBUG
        // the frame's cost, measured: CPU time to build it, and the GPU's time once it has run (logged every 2 s
        // while the map draws, so lag can be found by numbers, not by eye)
        let cpu = CACurrentMediaTime() - now
        cb.addCompletedHandler { [weak self] b in
            let gpu = b.gpuEndTime - b.gpuStartTime
            DispatchQueue.main.async { self?.timing(cpu: cpu, gpu: gpu) }
        }
        #endif
        cb.commit()
        // with presentsWithTransaction: scheduled first, then presented inside the current transaction
        cb.waitUntilScheduled()
        drawable.present()
    }

    #if DEBUG
    private var tCount = 0, tCPU = 0.0, tGPU = 0.0, tMaxCPU = 0.0, tMaxGPU = 0.0, tAt = CACurrentMediaTime()
    private func timing(cpu: Double, gpu: Double) {
        tCount += 1; tCPU += cpu; tGPU += gpu; tMaxCPU = max(tMaxCPU, cpu); tMaxGPU = max(tMaxGPU, gpu)
        if FrameStats.on { FrameStats.cpu.append(cpu); FrameStats.gpu.append(gpu) }
        let t = CACurrentMediaTime()
        if t - tAt > 2 {
            NSLog("wya frame %d frames: cpu avg %.2f max %.2f ms, gpu avg %.2f max %.2f ms; %@", tCount, tCPU / Double(tCount) * 1000,
                  tMaxCPU * 1000, tGPU / Double(tCount) * 1000, tMaxGPU * 1000, detail?.debugState ?? "")
            tCount = 0; tCPU = 0; tGPU = 0; tMaxCPU = 0; tMaxGPU = 0; tAt = t
        }
    }
    #endif
}

/// The Metal view owns the map's fingers itself, the old app's way: - one finger pans; two fingers zoom about their
/// middle and pan with it, in the same event - when the number of fingers changes, the ones left carry on from where
/// they are (nothing jumps) - a quick one-finger flick glides on; a pinch never flings - a touch stops anything
/// moving where it is - a press darkens the place under the finger; locked, it does nothing but a soft knock (the
/// lock stops stamping, it never stops looking) - a double tap zooms in about the finger
final class MapMTKView: MTKView, UIContextMenuInteractionDelegate {
    weak var controller: MapController?
    /// the Places map's names, over the map (they take no touch)
    lazy var townNames: TownNamesView = {
        let v = TownNamesView(frame: bounds)
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(v)
        return v
    }()
    /// the history line (Part 13), over the map and under the names
    lazy var historyLine: HistoryLineView = {
        let v = HistoryLineView(frame: bounds)
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        insertSubview(v, at: 0)
        return v
    }()
    private var downAt: CGPoint?
    private var downTime: CFTimeInterval = 0
    private var lastTapTime: CFTimeInterval = 0
    private var lastTapAt: CGPoint = .zero
    private var last: CGPoint?
    private var lastMid: CGPoint?
    private var lastDist: CGFloat = 0
    private var pinched = false
    /// two fingers down together (the two-finger tap): where, when, and whether they moved since
    private var twoAt: CGPoint?
    private var twoTime: CFTimeInterval = 0
    private var twoMoved = false
    private var velocity = SIMD2<Double>(0, 0)
    private var lastMoveTime: CFTimeInterval = 0
    /// ONE-FINGER ZOOM (Part 1.3, Apple Maps' gesture): a second touch-down within the double-tap window, held and
    /// dragged: up zooms in, down zooms out (as Apple Maps:), about the first tap; let go without moving it is the
    /// double tap
    private var zoomAnchor: CGPoint?
    private var zoomStartY: CGFloat = 0
    private var zoomLast: Double = 1

    // MARK: VoiceOver (1.9's row, 19.4): the places on screen as elements, top to bottom and left to right within a
    // row; each says its name and its state; a double tap is a tap (its card); its hold menu's rows are its actions;
    // rotors go through Stamped, Wishlist and Not stamped. Worked out again only once the camera has come to rest or
    // a mark has changed, never while it moves. The Countries map, a region map's regions (, 6.5) and Places' town
    // and thing names (Pins are Apple's map, whose pins say their own names).
    final class PlaceElement: UIAccessibilityElement {
        let place: Int
        var state = MarkState.none
        /// a country of the map (its place index), not a region, a town or your own place
        var country = false
        var activate: (@MainActor () -> Void)?
        var actions: (@MainActor () -> [UIAccessibilityCustomAction])?
        init(container: Any, place: Int) { self.place = place; super.init(accessibilityContainer: container) }
        // (VoiceOver asks on the main thread)
        override func accessibilityActivate() -> Bool { MainActor.assumeIsolated { activate?() }; return activate != nil }
        override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
            get { MainActor.assumeIsolated { actions?() } }
            set {}
        }
    }
    private var axKey: [Int] = []
    private var axCache: [PlaceElement] = []
    /// the elements by what they stand for ("c:fr",, "t:…", "w:Q…"), kept from one rebuild to the next so the one
    /// VoiceOver is on stays the same object (its focus never jumps when the map comes to rest or a mark changes)
    private var axPool: [String: PlaceElement] = [:]

    override var accessibilityElements: [Any]? {
        get { placeElements() }
        set {}
    }
    override var accessibilityCustomRotors: [UIAccessibilityCustomRotor]? {
        get {
            var r = [rotor("Stamped") { $0.state.stamped }, rotor("Wishlist") { $0.state.wished && !$0.state.stamped },
                     rotor("Not stamped") { !$0.state.stamped }]
            // an upload's finds on the map (9.4, 9.5): the countries found, waiting or at the review
            if let c = controller, !c.found.isEmpty { r.insert(rotor("Found") { [weak c] e in e.country && c?.found.contains(e.place) == true }, at: 0) }
            return r
        }
        set {}
    }

    /// the element for `id`, made once
    private func element(_ id: String, place: Int) -> PlaceElement {
        if let e = axPool[id], e.place == place { return e }
        let e = PlaceElement(container: self, place: place)
        axPool[id] = e
        return e
    }
    /// what is seen of the map: between the head and the water's top (nothing at full)
    private func openMap(_ c: MapController) -> CGRect {
        let r = c.layout.room(sheetTop: c.sheetKnown ? c.sheetTop : c.layout.top(.quarter))
        guard r.upperBound - r.lowerBound > 4 else { return .null }
        return CGRect(x: 0, y: r.lowerBound, width: bounds.width, height: max(0, r.upperBound - r.lowerBound))
    }
    private static func readingOrder<T>(_ a: [(CGRect, T)]) -> [(CGRect, T)] {
        a.sorted { x, y in
            let rx = Int(x.0.midY / 80), ry = Int(y.0.midY / 80)
            return rx != ry ? rx < ry : x.0.midX < y.0.midX
        }
    }

    private func placeElements() -> [Any] {
        // Regions' list over the map, or Pins (Apple's map, its own pins): nothing of ours to read
        // (a place's page up: it covers the map, so none of the map is read under it)
        guard let c = controller, let w = c.world, !c.pinsMode, !c.regionsMenu, !PlacePageState.shared.isOpen else { return [] }
        let names = c.placesMode || c.regionTowns
            ? (townNames.nameFrames.keys.sorted() + townNames.thingNameFrames.keys.sorted()).joined(separator: "|").hashValue : 0
        let key = [c.restVersion, MarkStore.shared.version, Int(bounds.width), Int(bounds.height), w.places.count,
                   c.drawnContinent?.hashValue ?? 0, c.regionScene.map { $0.place * 100 + $0.row } ?? -1, names,
                   c.placeOpen ?? -1, c.regionTowns ? 1 : 0, Int(c.sheetTop / 8), c.locked ? 1 : 0,
                   // (the camera, coarsely: it can move with no rest of its own, a sideways turn or a continent's follow)
                   Int(c.c.x), Int(c.c.y), Int(log(max(c.k, 1e-9)) * 40),
                   c.historyTrack == nil ? 0 : 1, Int(c.historyShown * 4), c.placesMode ? OwnPlaces.shared.all.count : 0,
                   Passport.shared.isOpen ? Int(Passport.shared.covers.minY) * 10_000 + Int(Passport.shared.covers.maxY) : -1]
        // the journey's capsules ride on top (they come and go with taps, so they are asked for each time)
        let caps: [Any] = historyLine.spokenCapsules(c)
        if key == axKey { return axCache + caps }
        axKey = key
        let seen = openMap(c)
        // (under the passport: not read, and not found by a touch before the passport's own buttons)
        let cover = Passport.shared.isOpen ? Passport.shared.covers : .null
        var used = Set<String>()
        defer { axPool = axPool.filter { used.contains($0.key) } }
        // a region map's towns level: its town names; a region map: its regions
        if c.regionTowns { axCache = nameElements(c, seen, &used); return axCache + caps }
        if let sc = c.regionScene { axCache = regionElements(sc, c, seen, &used); return axCache + caps }
        // PLACES (7.4): the town and thing names on the map, each its page on a double tap (as a tap on a name) and its
        // hold menu as actions; then the countries, as on the Countries map
        let named = c.placesMode ? nameElements(c, seen, &used) : []
        var found: [(CGRect, Int)] = []
        for i in w.places.indices {
            if let k = c.drawnContinent, !w.inCont(i, k) { continue }
            guard let f = w.frame(of: i) else { continue }
            var r = c.screenRect(f).intersection(seen)
            if !r.isNull, !cover.isNull, r.intersects(cover) { r = Self.outside(r, cover) }
            guard !r.isNull, r.width >= 4, r.height >= 4 else { continue }
            found.append((r, i))
        }
        axCache = named + Self.readingOrder(found).map { r, i in
            let id = "c:" + w.places[i].id
            used.insert(id)
            let e = element(id, place: i)
            e.country = true
            let st = MarkStore.shared.state(.country(w.places[i].id))
            e.state = st
            e.accessibilityFrameInContainerSpace = r
            e.accessibilityLabel = Self.label(w.places[i].n, st)
            e.accessibilityTraits = .button
            let at = CGPoint(x: r.midX, y: r.midY)
            e.activate = { [weak c] in c?.onPlaceTap?(i, at) }
            // (the lock: no menu, so no actions, as the hold gives none)
            e.actions = { [weak c] in
                guard let c, !c.locked, let menu = c.menuForPlace?(i) else { return [] }
                return Self.actions(menu)
            }
            return e
        }
        return axCache + caps
    }

    /// what of `r` lies outside `k`: the biggest of the strips beside it (an element is one rectangle)
    private static func outside(_ r: CGRect, _ k: CGRect) -> CGRect {
        let strips = [CGRect(x: r.minX, y: r.minY, width: max(0, k.minX - r.minX), height: r.height),
                      CGRect(x: k.maxX, y: r.minY, width: max(0, r.maxX - k.maxX), height: r.height),
                      CGRect(x: r.minX, y: r.minY, width: r.width, height: max(0, k.minY - r.minY)),
                      CGRect(x: r.minX, y: k.maxY, width: r.width, height: max(0, r.maxY - k.maxY))]
        return strips.max { $0.width * $0.height < $1.width * $1.height } ?? .null
    }

    private func nameElements(_ c: MapController, _ seen: CGRect, _ used: inout Set<String>) -> [PlaceElement] {
        var out: [(CGRect, PlaceElement)] = []
        for (id, f) in townNames.nameFrames where seen.intersects(f) {
            guard let (cc, i) = townNames.townOf(id), let sc = c.townScenes[cc], i < sc.towns.count else { continue }
            let t = sc.towns[i]
            let key = "t:" + id
            used.insert(key)
            let e = element(key, place: -1)
            let st = MarkStore.shared.state(t.key)
            e.state = st
            e.accessibilityFrameInContainerSpace = f
            e.accessibilityLabel = Self.label(t.name, st)
            e.accessibilityTraits = .button
            e.activate = { [weak self, weak c] in if let self, let c { _ = self.townNames.openPage((id, nil), c) } }
            let at = CGPoint(x: f.midX, y: f.midY)
            e.actions = { [weak c] in
                guard let c, !c.locked else { return [] }
                return c.menuForTown?(cc, i, at).map { Self.actions($0) } ?? []
            }
            out.append((f, e))
        }
        for (id, f) in townNames.thingNameFrames where seen.intersects(f) {
            guard let (_, t) = ThingStore.shared.thing(id) else { continue }
            let key = "w:" + id
            used.insert(key)
            let e = element(key, place: -1)
            let st = MarkStore.shared.state(t.key)
            e.state = st
            e.accessibilityFrameInContainerSpace = f
            e.accessibilityLabel = Self.label(t.name, st)
            e.accessibilityTraits = .button
            e.activate = { [weak self, weak c] in if let self, let c { _ = self.townNames.openPage((nil, id), c) } }
            e.actions = { [weak c] in
                guard let c, !c.locked else { return [] }
                return c.menuForThing?(id).map { Self.actions($0) } ?? []
            }
            out.append((f, e))
        }
        // your own places (7.8) in Places: their names, a double tap their card, their menu as actions
        if c.placesMode, let w = c.world {
            for o in OwnPlaces.shared.all {
                let q = c.screenPoint(SIMD2(Double(o.point.x), Double(o.point.y)))
                let f = CGRect(x: q.x - 22, y: q.y - 22, width: 44, height: 44)
                guard seen.intersects(f), let pi = w.placeIndex[o.cc] ?? w.placeIndex[o.cc.uppercased()] else { continue }
                let key = "o:" + o.id
                used.insert(key)
                let e = element(key, place: pi)
                let st = MarkStore.shared.state(o.key)
                e.state = st
                e.accessibilityFrameInContainerSpace = f
                e.accessibilityLabel = Self.label("\(o.name), your place", st)
                e.accessibilityTraits = .button
                let id = o.id
                e.activate = { [weak c] in
                    guard let c else { return }
                    c.ownPressed = id
                    c.onPlaceTap?(pi, q)
                }
                e.actions = { [weak c] in
                    guard let c, !c.locked else { return [] }
                    return c.menuForOwn?(id).map { Self.actions($0) } ?? []
                }
                out.append((f, e))
            }
        }
        return Self.readingOrder(out).map(\.1)
    }

    /// a region map's regions, in the same reading order; a double tap is a tap on the region (its card, 6.7)
    private func regionElements(_ sc: RegionScene, _ c: MapController, _ seen: CGRect, _ used: inout Set<String>) -> [PlaceElement] {
        let kind = (RegionCatalog.shared.used(sc.id).first { $0.row == sc.row }?.level.one ?? "region").lowercased()
        var found: [(CGRect, Int)] = []
        for u in sc.unitIDs.indices {
            guard let b = sc.unitBox(u) else { continue }
            let r = c.screenRect(b).intersection(seen)
            guard !r.isNull, r.width >= 4, r.height >= 4 else { continue }
            found.append((r, u))
        }
        return Self.readingOrder(found).map { r, u in
            let key = "u:" + sc.unitIDs[u]
            used.insert(key)
            let e = element(key, place: u)
            let st = MarkStore.shared.state(PlaceKey(.region, sc.unitIDs[u]))
            e.state = st
            e.accessibilityFrameInContainerSpace = r
            e.accessibilityLabel = Self.label("\(RegionNames.english(sc.id, sc.unitNames[u])), \(kind)", st)
            e.accessibilityTraits = .button
            let at = CGPoint(x: r.midX, y: r.midY)
            e.activate = { [weak c] in
                guard let c else { return }
                c.regionPressed = u
                c.onPlaceTap?(sc.place, at)
            }
            e.actions = { [weak c] in
                guard let c, !c.locked else { return [] }
                return c.menuForUnit?(u).map { Self.actions($0) } ?? []
            }
            return e
        }
    }

    /// ,,,, (1.9)
    static func label(_ name: String, _ s: MarkState) -> String {
        if s.lived { return "\(name), lived here" }
        if s.stamped { return s.visits > 1 ? "\(name), stamped, \(s.visits) times" : "\(name), stamped" }
        if s.wished { return "\(name), on your wishlist" }
        return "\(name), not stamped"
    }

    /// a hold menu's rows that can be chosen now, as VoiceOver actions (each acts as the row does)
    static func actions(_ m: UIMenu, _ prefix: String = "") -> [UIAccessibilityCustomAction] {
        m.children.flatMap { e -> [UIAccessibilityCustomAction] in
            // a submenu's rows say whose they are; an inline group's are plain rows
            if let sub = e as? UIMenu {
                return actions(sub, sub.options.contains(.displayInline) || sub.title.isEmpty ? prefix : "\(sub.title): ")
            }
            guard let a = e as? UIAction, !a.attributes.contains(.disabled) else { return [] }
            return [UIAccessibilityCustomAction(name: prefix + a.title) { _ in a.performWithSender(nil, target: nil); return true }]
        }
    }

    private func rotor(_ name: String, _ match: @escaping @MainActor (PlaceElement) -> Bool) -> UIAccessibilityCustomRotor {
        UIAccessibilityCustomRotor(name: name) { [weak self] p in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                let els = self.placeElements().compactMap { $0 as? PlaceElement }
                let forward = p.searchDirection == .next
                let now = (p.currentItem.targetElement as? PlaceElement).flatMap { e in els.firstIndex { $0 === e } }
                var k = now.map { forward ? $0 + 1 : $0 - 1 } ?? (forward ? 0 : els.count - 1)
                while k >= 0, k < els.count {
                    if match(els[k]) { return UIAccessibilityCustomRotorItemResult(targetElement: els[k], targetRange: nil) }
                    k += forward ? 1 : -1
                }
                return nil
            }
        }
    }

    func installGestures() {
        isMultipleTouchEnabled = true
        // APPLE'S HOLD MENU ON THE MAP (Part 11.3): the one interaction on the map view; our own touches carry on and
        // stop when the menu begins
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    // MARK: the hold menu (11.3): no lift; the held place darkens in place and Apple's menu opens at the finger
    private var menuTarget: UIView?
    /// the menu is on screen (between willDisplay and willEnd); until then a press that pans or lifts leaves nothing
    private var menuUp = false
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        // UIKit asks this as the press starts, before it knows the press is a hold: nothing changes here; the place
        // darkens, other things close and the menu's actions are made only once the menu shows (willDisplay)
        // (while drawing, a held finger is drawing: no menu)
        guard let c = controller, !DrawTool.shared.on else { return nil }
        #if DEBUG
        NSLog("wya hold menu asked at %.0f %.0f", location.x, location.y)
        #endif
        // locked: no menu; the lift refuses the hold (finish) (11.7)
        if c.locked { return nil }
        // a tap then a hold is a one-finger zoom, never a hold
        if zoomAnchor != nil { return nil }
        // THE JOURNEY (13.4): held on its line, a leg or a capsule, the journey's own menu
        if c.historyTrack != nil, historyLine.hit(location, c) != nil, let menu = historyLine.menu(c) {
            menuTarget?.removeFromSuperview()
            let v = UIView(frame: CGRect(x: location.x - 22, y: location.y - 22, width: 44, height: 44))
            v.backgroundColor = .clear
            v.isUserInteractionEnabled = false
            addSubview(v)
            menuTarget = v
            return UIContextMenuConfiguration(identifier: NSNumber(value: -1), previewProvider: nil) { _ in menu }
        }
        // the sea, or a place off the continent you're on: no menu and no haptic
        guard let i = c.hit(at: location) else { return nil }
        if let k = c.drawnContinent, let w = c.world, !w.inCont(i, k) { return nil }
        // made now, once (making it changes nothing; its actions change things only when chosen), so what shows is
        // what was decided at the press
        #if DEBUG
        NSLog("wya hold menu on %@ piece %@", c.world?.places[i].id ?? "?", c.piece(at: location) ?? "none")
        #endif
        guard let menu = c.menuFor?(i, location) else { return nil }
        menuTarget?.removeFromSuperview()
        let v = UIView(frame: CGRect(x: location.x - 22, y: location.y - 22, width: 44, height: 44))
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        addSubview(v)
        menuTarget = v
        return UIContextMenuConfiguration(identifier: NSNumber(value: i), previewProvider: nil) { [weak c] _ in
            // runs as the menu is about to show
            c?.menuHeld = i
            return menu
        }
    }
    private func clearTarget() -> UITargetedPreview? {
        guard let v = menuTarget else { return nil }
        let p = UIPreviewParameters()
        p.backgroundColor = .clear
        p.visiblePath = UIBezierPath(ovalIn: v.bounds)
        return UITargetedPreview(view: v, parameters: p)
    }
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? { clearTarget() }
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? { clearTarget() }
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        // our own press and pan stop: the hold is the menu's now
        #if DEBUG
        NSLog("wya hold menu shown for %d", controller?.menuHeld ?? -1)
        #endif
        menuUp = true
        lastTapTime = 0
        downAt = nil; last = nil; lastMid = nil; lastMoveTime = 0; velocity = .zero
        controller?.pressed = nil
    }
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        let done = { [weak self] in
            self?.menuUp = false
            self?.menuTarget?.removeFromSuperview(); self?.menuTarget = nil
            self?.controller?.menuHeld = nil
        }
        if let animator { animator.addCompletion(done) } else { done() }
    }

    private func active(_ event: UIEvent?) -> [UITouch] {
        // the map's own fingers only: a thumb on the water, a tab or a card is not a second finger on the map
        (event?.allTouches ?? []).filter { $0.view === self && $0.phase != .ended && $0.phase != .cancelled }
            .sorted { $0.timestamp < $1.timestamp }
    }

    private func reset(_ touches: [UITouch]) {
        if touches.count >= 2 {
            let a = touches[0].location(in: self), b = touches[1].location(in: self)
            lastMid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            lastDist = hypot(a.x - b.x, a.y - b.y)
            last = nil
        } else if let t = touches.first {
            last = t.location(in: self); lastMid = nil; lastDist = 0
        } else {
            last = nil; lastMid = nil; lastDist = 0
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let c = controller else { return }
        c.onTouch?()
        let now = active(event)
        if now.count == touches.count { c.grab(); pinched = false; velocity = .zero; lastMoveTime = 0 }
        if now.count >= 2 { pinched = true; c.pressed = nil; downAt = nil; c.dropSetPress() }
        if now.count == 2, let e = event, now.allSatisfy({ e.timestamp - $0.timestamp < 0.12 }) || twoAt == nil {
            let a = now[0].location(in: self), b = now[1].location(in: self)
            twoAt = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2); twoTime = now.map(\.timestamp).min() ?? 0; twoMoved = false
        }
        if now.count > 2 { twoAt = nil }
        reset(now)
        // DRAWING (Map/DrawTool.swift): one finger draws, never presses, pans or zooms; a second finger drops the stroke
        // it has begun and the two move the map as always
        if DrawTool.shared.on {
            if now.count == 1, let t = now.first { DrawTool.shared.touchBegan(t.location(in: self)); downAt = nil; c.pressed = nil; return }
            DrawTool.shared.touchCancelled()
        }
        if now.count == 1, let t = now.first, let w = c.world {
            let p = t.location(in: self)
            downAt = p; downTime = t.timestamp
            if t.timestamp - lastTapTime < Map.doubleTapWindow, hypot(p.x - lastTapAt.x, p.y - lastTapAt.y) < 30 {
                // the second tap of a double tap, or the start of a one-finger zoom: never a press
                zoomAnchor = lastTapAt; zoomStartY = p.y; zoomLast = 1
                c.pressed = nil
                return
            }
            zoomAnchor = nil
            _ = w
            if !c.locked {
                let hit = c.hit(at: p)
                // on a continent's map only that continent's places take a touch (the old MapView)
                if let h = hit, let k = c.drawnContinent, !w.inCont(h, k) { c.pressed = nil } else { c.pressed = hit }
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let c = controller else { return }
        let now = active(event)
        if now.count >= 2 {
            let a = now[0].location(in: self), b = now[1].location(in: self)
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let d = hypot(a.x - b.x, a.y - b.y)
            if let ta = twoAt, hypot(mid.x - ta.x, mid.y - ta.y) > 10 || abs(d - lastDist) > 10 { twoMoved = true }
            if let lm = lastMid, lastDist > 0, d > 0 {
                c.zoom(by: Double(d / lastDist), about: mid)
                c.pan(by: SIMD2(Double(mid.x - lm.x), Double(mid.y - lm.y)))
            }
            lastMid = mid; lastDist = d
        } else if DrawTool.shared.on, now.count == 1, let t = now.first {
            DrawTool.shared.touchMoved(t.location(in: self))
        } else if let t = now.first, let anchor = zoomAnchor {
            // one-finger zoom: 2x for every 100 pt up, half for every 100 pt down
            let p = t.location(in: self)
            let f = pow(2, Double(zoomStartY - p.y) / 100)
            c.zoom(by: f / zoomLast, about: anchor)
            zoomLast = f
            if let d0 = downAt, hypot(p.x - d0.x, p.y - d0.y) > 8 { downAt = nil }
        } else if let t = now.first {
            let p = t.location(in: self)
            if let l = last {
                let d = SIMD2(Double(p.x - l.x), Double(p.y - l.y))
                c.pan(by: d)
                let dt = max(0.004, t.timestamp - lastMoveTime)
                let v = d / dt
                velocity = lastMoveTime == 0 ? v : velocity * 0.5 + v * 0.5
                lastMoveTime = t.timestamp
            }
            last = p
            // (a press that became a drag is no press: a set's place it darkened is let go with it)
            if let d0 = downAt, hypot(p.x - d0.x, p.y - d0.y) > 8 { c.pressed = nil; downAt = nil; c.dropSetPress() }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, event, cancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, event, cancelled: true) }

    private func finish(_ touches: Set<UITouch>, _ event: UIEvent?, cancelled: Bool) {
        guard let c = controller else { return }
        let left = active(event).filter { !touches.contains($0) }
        // a press UIKit readied a menu for, lifted before the menu showed: its clear target goes (not on a cancel:
        // UIKit cancels the touches as the menu begins, before it shows)
        if left.isEmpty, !cancelled, !menuUp, menuTarget != nil {
            menuTarget?.removeFromSuperview(); menuTarget = nil
            c.menuHeld = nil
        }
        if !left.isEmpty {
            // fingers remain: they carry on from where they are
            reset(left)
            return
        }
        let t = touches.first
        // the drawing finger lifted: its stroke or corner is kept (a cancel drops it)
        if DrawTool.shared.on, twoAt == nil, lastMid == nil, let t {
            if cancelled { DrawTool.shared.touchCancelled() } else { DrawTool.shared.touchEnded(t.location(in: self)) }
            downAt = nil; last = nil; lastMoveTime = 0; velocity = .zero
            touching(false, c)
            return
        }
        // TWO FINGERS TAPPED TOGETHER (no move, quick): one step out about the point between them (Part 1.3, A1.21)
        if !cancelled, let at = twoAt, !twoMoved, let t, t.timestamp - twoTime < 0.3 {
            twoAt = nil
            c.twoFingerTap(at: at)
            c.pressed = nil; c.dropSetPress()
            downAt = nil; last = nil; lastMid = nil; lastMoveTime = 0; velocity = .zero
            touching(false, c)
            return
        }
        twoAt = nil
        if zoomAnchor != nil {
            zoomAnchor = nil
            // held and dragged: the zoom stays where the finger left it; not dragged: the double tap
            if downAt == nil || cancelled {
                lastTapTime = 0
                c.release(velocity: nil)
                c.pressed = nil; c.dropSetPress()
                downAt = nil; last = nil; lastMid = nil; lastMoveTime = 0; velocity = .zero
                return
            }
        }
        // a tap (no move): a second one within `Map.doubleTapWindow`, near the first, zooms in (Parts 1.3, 4.2.1: the
        // one window for the double tap and for a single tap's wait, so one gesture never does both)
        if !cancelled, let d0 = downAt, let t, t.timestamp - downTime < 0.3 {
            if t.timestamp - lastTapTime < Map.doubleTapWindow, hypot(d0.x - lastTapAt.x, d0.y - lastTapAt.y) < 30 {
                c.tapHeld = nil; c.doubleTap(at: d0); lastTapTime = 0; c.dropSetPress()
            } else {
                lastTapTime = t.timestamp; lastTapAt = d0
                // THE JOURNEY (13.4): a capsule or a leg within 12 pt takes the tap (once the double-tap window has
                // passed, as a place's does); any other tap takes a leg's capsule away and goes on as always
                let journey = c.historyTrack != nil ? historyLine.hit(d0, c) : nil
                if journey == nil { historyLine.dismissLeg(c) }
                // A NAME: a town's or thing's name on the map opens its page (its shape or mark still stamps or opens
                // its card)
                let name = journey == nil ? townNames.nameHit(d0) : nil
                if c.locked { Feel.refuse(); c.lockedPress(); c.dropSetPress() }
                // (one press, one job: this touch closed a card, the book or Details; the journey's tap is not also made)
                else if let journey, CACurrentMediaTime() - c.touchClosedAt > 0.6 {
                    let stamp = t.timestamp
                    DispatchQueue.main.asyncAfter(deadline: .now() + Map.doubleTapWindow) { [weak self, weak c] in
                        guard let self, let c, self.lastTapTime == stamp, self.downAt == nil else { return }
                        self.historyLine.tapped(journey, c)
                    }
                }
                else if let name {
                    let stamp = t.timestamp, hit = c.pressed
                    DispatchQueue.main.asyncAfter(deadline: .now() + Map.doubleTapWindow) { [weak self, weak c] in
                        guard let self, let c, self.lastTapTime == stamp, self.downAt == nil else { return }
                        // (a name's tap answers to the place tap's guards; refused, it opens nothing)
                        guard c.namePageAllowed?() ?? true else { return }
                        // no page (a collection's stop): the tap goes on as a tap on what is under it
                        // (a place of no country, a sea's name: its tap comes as a tap off every country)
                        if !self.townNames.openPage(name, c) { if let hit { c.onPlaceTap?(hit, d0) } else { c.onSeaTap?() } }
                    }
                }
                else if let hit = c.pressed {
                    // A CONFIRMED TAP (Part 4.2.1): once the double-tap window has passed with no second tap, the place
                    // is handed over (the stamping card opens); a double tap within the window never opens anything
                    // (held darkened meanwhile: MapController.tapHeld)
                    let stamp = t.timestamp
                    c.tapHeld = hit
                    DispatchQueue.main.asyncAfter(deadline: .now() + Map.doubleTapWindow) { [weak self, weak c] in
                        guard let c else { return }
                        defer { if c.tapHeld == hit { c.tapHeld = nil } }
                        guard let self, self.lastTapTime == stamp, self.downAt == nil else { return }
                        c.onPlaceTap?(hit, d0)
                    }
                }
                else {
                    // the sea: handed over too, for the few things a tap on the sea ends (the review, 9.5)
                    let stamp = t.timestamp
                    DispatchQueue.main.asyncAfter(deadline: .now() + Map.doubleTapWindow) { [weak self, weak c] in
                        guard let self, let c, self.lastTapTime == stamp, self.downAt == nil else { return }
                        c.onSeaTap?()
                    }
                }
            }
        } else if !cancelled, c.locked, downAt != nil {
            // LOCKED, a hold that didn't move (11.7): refused once, the padlock pressing in
            Feel.refuse(); c.lockedPress(); c.dropSetPress()
        } else {
            // no tap (held, dragged, taken away): nothing stays darkened
            c.dropSetPress()
        }
        let recent = t.map { $0.timestamp - lastMoveTime < 0.08 } ?? false
        c.release(velocity: (!pinched && !cancelled && recent && downAt == nil) ? velocity : nil)
        c.pressed = nil
        downAt = nil; last = nil; lastMid = nil; lastMoveTime = 0; velocity = .zero
    }
}

extension MapMTKView {
    /// the fingers are off with no glide
    fileprivate func touching(_ on: Bool, _ c: MapController) { if !on { c.release(velocity: nil) } }
}

/// The map's touch constants (Part 1.3)
enum Map {
    /// the one window for a double tap and for a single tap's wait (a starting value to tune; Parts 1.3, 4.2.1)
    static let doubleTapWindow: CFTimeInterval = 0.25
}

struct MapLayer: UIViewRepresentable {
    let controller: MapController

    final class Coordinator { var renderer: MapRenderer? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MapMTKView {
        let v = MapMTKView(frame: .zero, device: nil)
        Self.view = v
        v.controller = controller
        if let r = MapRenderer(controller: controller) {
            r.configure(v)
            v.delegate = r
            context.coordinator.renderer = r
        }
        v.installGestures()
        // a size change (the sideways turn, 1.11) keeps the last frame's pixels where they were, centred, until the next
        // frame is drawn at the new size: never stretched or squeezed for a frame (the camera's centre is the view's)
        v.layer.contentsGravity = .center
        return v
    }
    func updateUIView(_ uiView: MapMTKView, context: Context) {}

    /// the map's view, to rest it while another tab covers it
    @MainActor static weak var view: MapMTKView?
    /// THE MAP RESTS UNDER LISTS AND THE PROFILE (26 Nov): their own ground covers the whole screen, and the map went on
    /// drawing under it, 30 times a second, for nothing; it stops once the other tab is up and starts again as the Map
    /// tab comes back (its last picture is there until the next is drawn)
    /// the map at rest now (or not there)
    @MainActor static var resting: Bool { view == nil || asleep }
    @MainActor private static var asleep = false
    @MainActor static func rest(_ on: Bool) {
        guard let v = view, asleep != on else { return }
        asleep = on
        v.isPaused = asleep || turning
        if !on { v.controller?.needsFrame = true }
    }
    /// UNDER A FULL SHEET (23 Dec): the water at full blurs the whole map, its lights with it, and with Regions' list
    /// standing still the map went on drawing them 30 times a second. A second after the water has come to stand at full
    /// it draws 10; as the water moves or is taken by a finger it is at the full rate at once
    @MainActor private(set) static var covered = false
    @MainActor private static var coverJob = 0
    @MainActor static func cover(_ on: Bool) {
        coverJob += 1
        let job = coverJob
        if on { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if coverJob == job { covered = true } }; return }
        covered = false
        guard let v = view else { return }
        v.preferredFramesPerSecond = 120
        v.controller?.needsFrame = true
    }
    /// DRAWN BY THE TURN (23 Dec): full screen's turn sets the map's angle on its own clock while the map drew on
    /// another, so a late picture stood at a newer angle, framed for the older one: past the world's top edge, a blue
    /// arc over Siberia, for a frame. While it turns the map's own clock rests and the turn draws each frame itself,
    /// right after its angle and its camera, so the three reach the screen in one transaction
    @MainActor private static var turning = false
    @MainActor static func turn(_ on: Bool) {
        guard turning != on else { return }
        turning = on
        view?.isPaused = asleep || turning
        if !on { view?.controller?.needsFrame = true }
    }
    @MainActor static func drawTurn() {
        guard turning, !asleep else { return }
        view?.draw()
    }
}


/// WHERE THE SUN IS: the point on Earth with the sun straight overhead right now, from the usual low-precision solar
/// formulas (good to a fraction of a degree, nothing online)
enum SunPosition {
    static func subsolar(at date: Date = Date()) -> (lat: Double, lon: Double) {
        let n = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0
        let rad = Double.pi / 180
        let L = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360)
        let g = (357.528 + 0.9856003 * n).truncatingRemainder(dividingBy: 360) * rad
        let lambda = (L + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad
        let eps = (23.439 - 0.0000004 * n) * rad
        let dec = asin(sin(eps) * sin(lambda))
        let ra = atan2(cos(eps) * sin(lambda), cos(lambda))
        let gmst = (280.46061837 + 360.98564736629 * n).truncatingRemainder(dividingBy: 360) * rad
        var lon = ra - gmst
        while lon > .pi { lon -= 2 * .pi }
        while lon < -.pi { lon += 2 * .pi }
        return (dec, lon)
    }
    /// for the relief: on unless the test switch turns it off; the night's depth
    static func uniform() -> SIMD4<Float> {
        guard UserDefaults.standard.object(forKey: "wya.sunLight") as? Bool ?? true else { return .zero }
        let s = subsolar(at: Date().addingTimeInterval(UserDefaults.standard.double(forKey: "wya.sunShift")))
        return SIMD4(Float(s.lat), Float(s.lon), 1, 1)
    }
}

/// one of a set's marks as the diamond pipeline takes it: where, its size, its colour
struct SetMarkD { var p: SIMD2<Float>; var pad = SIMD2<Float>(0, 0); var colour: SIMD4<Float> }
