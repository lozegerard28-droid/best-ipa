//
//  AndroidEngineScreen.swift
//  Note's (StikKit)
//
//  Écran d'affichage et d'entrées du moteur QEMU embarqué (M4) : la surface
//  invitée pixman x8r8g8b8 (== Metal .bgra8Unorm) est blittée par Metal dans
//  une MTKView, les touches deviennent des événements pointeur absolus
//  (husk_display_send_pointer) et le clavier matériel des touches QEMU
//  (husk_display_send_key). Aucune vue Husk : tout est dans Note's.
//

import MetalKit
import SwiftUI
import UIKit

// MARK: - Vue Metal (affichage + entrées tactiles / clavier)

final class QEMUDisplayView: MTKView, MTKViewDelegate {
    private let symbols: QEMUSymbols
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var samplerState: MTLSamplerState?
    private var texture: MTLTexture?
    private var textureGeneration: UInt64 = .max
    private var lastSequence: UInt64 = .max
    private var guestWidth: Int32 = 0
    private var guestHeight: Int32 = 0

    init(symbols: QEMUSymbols) {
        self.symbols = symbols
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        self.commandQueue = device?.makeCommandQueue()
        self.colorPixelFormat = .bgra8Unorm
        self.framebufferOnly = false
        self.isPaused = false
        self.enableSetNeedsDisplay = false
        self.preferredFramesPerSecond = 60
        self.isMultipleTouchEnabled = false
        self.clearColor = MTLClearColorMake(0, 0, 0, 1)
        self.delegate = self
        buildPipeline()
    }

    required init(coder: NSCoder) {
        fatalError("not supported")
    }

    private func buildPipeline() {
        guard let device else { return }
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        constant float2 qemu_pos[4] = { float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0, 1.0) };
        constant float2 qemu_uv[4] = { float2(0.0, 1.0), float2(1.0, 1.0), float2(0.0, 0.0), float2(1.0, 0.0) };
        struct QemuOut { float4 position [[position]]; float2 uv; };
        vertex QemuOut qemu_vertex(uint vid [[vertex_id]]) {
            QemuOut o;
            o.position = float4(qemu_pos[vid], 0.0, 1.0);
            o.uv = qemu_uv[vid];
            return o;
        }
        fragment float4 qemu_fragment(QemuOut in [[stage_in]],
                                      texture2d<float> tex [[texture(0)]],
                                      sampler samp [[sampler(0)]]) {
            return tex.sample(samp, in.uv);
        }
        """
        guard let library = try? device.makeLibrary(source: source, options: nil),
              let vertexFn = library.makeFunction(name: "qemu_vertex"),
              let fragmentFn = library.makeFunction(name: "qemu_fragment") else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFn
        descriptor.fragmentFunction = fragmentFn
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipelineState = try? device.makeRenderPipelineState(descriptor: descriptor)
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        samplerState = device.makeSamplerState(descriptor: samplerDescriptor)
    }

    // MARK: Rendu

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let device, let commandQueue, let pipelineState, let samplerState,
              let drawable = currentDrawable else { return }
        let sequence = symbols.displaySequence()
        var info = HuskFrameInfo()
        let locked = withUnsafeMutablePointer(to: &info) { pointer in
            symbols.lockFrame(UnsafeMutableRawPointer(pointer))
        }
        guard locked else { return }
        if info.width > 0, info.height > 0 {
            if info.generation != textureGeneration || texture == nil {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm,
                    width: Int(info.width),
                    height: Int(info.height),
                    mipmapped: false)
                descriptor.usage = [.shaderRead]
                texture = device.makeTexture(descriptor: descriptor)
                textureGeneration = info.generation
                guestWidth = info.width
                guestHeight = info.height
                lastSequence = .max
            }
            if sequence != lastSequence, let texture, let pixels = info.pixels {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, Int(info.width), Int(info.height)),
                    mipmapLevel: 0,
                    withBytes: pixels,
                    bytesPerRow: Int(info.stride))
                lastSequence = sequence
            }
        }
        symbols.unlockFrame()
        guard let pass = currentRenderPassDescriptor, let texture else { return }
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipelineState)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentSamplerState(samplerState, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: Tactile -> pointeur absolu invité

    private func guestPoint(from point: CGPoint) -> (Int32, Int32)? {
        guard guestWidth > 0, guestHeight > 0, bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(bounds.width / CGFloat(guestWidth), bounds.height / CGFloat(guestHeight))
        let drawWidth = CGFloat(guestWidth) * scale
        let drawHeight = CGFloat(guestHeight) * scale
        let originX = (bounds.width - drawWidth) / 2
        let originY = (bounds.height - drawHeight) / 2
        let gx = (point.x - originX) / scale
        let gy = (point.y - originY) / scale
        guard gx >= 0, gy >= 0, gx < CGFloat(guestWidth), gy < CGFloat(guestHeight) else { return nil }
        return (Int32(gx), Int32(gy))
    }

    private func send(_ touch: UITouch, down: Bool) {
        guard let (x, y) = guestPoint(from: touch.location(in: self)) else { return }
        symbols.sendPointer(x, y, down)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { send(touch, down: true) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { send(touch, down: true) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { send(touch, down: false) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { send(touch, down: false) }
    }

    // MARK: Clavier matériel -> touches QEMU

    override var canBecomeFirstResponder: Bool { true }

    private func qcode(for usage: Int) -> String? {
        if usage >= 0x04 && usage <= 0x1D {
            if let scalar = UnicodeScalar(97 + usage - 0x04) {
                return String(Character(scalar))
            }
            return nil
        }
        switch usage {
        case 0x1E: return "1"
        case 0x1F: return "2"
        case 0x20: return "3"
        case 0x21: return "4"
        case 0x22: return "5"
        case 0x23: return "6"
        case 0x24: return "7"
        case 0x25: return "8"
        case 0x26: return "9"
        case 0x27: return "0"
        case 0x28: return "ret"
        case 0x29: return "esc"
        case 0x2A: return "backspace"
        case 0x2B: return "tab"
        case 0x2C: return "spc"
        case 0x4F: return "right"
        case 0x50: return "left"
        case 0x51: return "down"
        case 0x52: return "up"
        default: return nil
        }
    }

    private func sendKey(_ name: String, _ down: Bool) {
        name.withCString { _ = symbols.sendKey($0, down) }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key, let code = qcode(for: key.keyCode.rawValue) else { continue }
            sendKey(code, true)
            handled = true
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key, let code = qcode(for: key.keyCode.rawValue) else { continue }
            sendKey(code, false)
            handled = true
        }
        if !handled { super.pressesEnded(presses, with: event) }
    }
}

struct AndroidQEMUScreen: UIViewRepresentable {
    let symbols: QEMUSymbols

    func makeUIView(context: Context) -> QEMUDisplayView {
        let view = QEMUDisplayView(symbols: symbols)
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ uiView: QEMUDisplayView, context: Context) {}
}

// MARK: - Écran plein du moteur (affiché par la vue de lancement)

struct AndroidEngineScreen: View {
    @ObservedObject var engine: AndroidQEMUEngine
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let symbols = engine.symbols, engine.displayActive {
                AndroidQEMUScreen(symbols: symbols).ignoresSafeArea()
            } else {
                VStack(spacing: 14) {
                    ProgressView()
                        .tint(.white)
                    Text(engine.runningMode?.title ?? "Moteur QEMU")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text(engine.phaseDetail)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(engine.runningMode?.title ?? "Moteur QEMU")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                        Text(engine.phaseDetail)
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.85))
                            .lineLimit(2)
                    }
                    Spacer()
                    if !engine.isStopped {
                        Button {
                            engine.stop()
                        } label: {
                            Text("Arrêter")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.2))
                                .clipShape(Capsule())
                        }
                        .padding(.trailing, 6)
                    }
                    Button {
                        presentationMode.wrappedValue.dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white.opacity(0.9))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.62))
                Spacer()
                if !engine.serialTail.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(engine.serialTail.indices), id: \.self) { index in
                            Text(engine.serialTail[index])
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(.white.opacity(0.82))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(8)
                    .background(Color.black.opacity(0.55))
                }
            }
        }
        .statusBar(hidden: true)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
