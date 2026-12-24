import SwiftUI
import MetalKit

@MainActor final class Controls: ObservableObject {
    @Published var lift: Float = 6
    @Published var curl: Float = 0.85
    @Published var wind: Float = 0
    @Published var density: Float = 1
    @Published var paused = false
    @Published var fps = 0
    @Published var showFPS = false
    @Published var generation = 0
    @Published var yaw: Float = -0.32
    @Published var pitch: Float = 0.29
    @Published var zoom: Float = Benchmark.enabled && CommandLine.arguments.contains("--zoom") ? 2.4 : 1
    func restore() {
        showFPS = false
        lift = 6; curl = 0.85; wind = 0; density = 1
        yaw = -0.32; pitch = 0.29; zoom = 1
    }
}

final class CanvasView: MTKView {
    var renderer: Renderer?
    override func mouseDragged(with e: NSEvent) {
        guard let c = renderer?.model else { return }
        c.yaw -= Float(e.deltaX)*0.009
        c.pitch = min(1.25,max(0.08,c.pitch + Float(e.deltaY)*0.005))
    }
    override func scrollWheel(with e: NSEvent) {
        guard let c = renderer?.model else { return }
        let delta = Float(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.003 : 0.06)
        c.zoom = min(2.4,max(0.5,c.zoom * exp(delta)))
    }
}

struct MetalCanvas: NSViewRepresentable {
    @ObservedObject var model: Controls
    func makeNSView(context: Context) -> CanvasView {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal is unavailable") }
        let view = CanvasView(frame: .zero, device: device)
        // The shader applies the transfer curve. Use a plain UNorm drawable
        // and tag it for ColorSync so it is not encoded a second time.
        if Benchmark.enabled && CommandLine.arguments.contains("--4k") {
            view.autoResizeDrawable = false
            view.drawableSize = CGSize(width: 3840, height: 2160)
        }
        view.colorPixelFormat = .bgr10a2Unorm
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        do {
            view.renderer = try Renderer(device: device, model: model, format: view.colorPixelFormat)
            view.delegate = view.renderer
            if CommandLine.arguments.contains("--smoke-test") { view.framebufferOnly = false }
        } catch {
            print(error)
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
        }
        return view
    }
    func updateNSView(_ view: CanvasView, context: Context) {
        view.isPaused = model.paused
        view.enableSetNeedsDisplay = model.paused
        if model.paused { view.needsDisplay = true }
    }
}

struct PlumeView: View {
    @StateObject private var model = Controls()
    @State private var panel = false
    var body: some View {
        ZStack {
            MetalCanvas(model: model)
            VStack {
                if model.showFPS {
                    Text(model.paused ? "— FPS" : "\(model.fps) FPS")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .allowsHitTesting(false)
                }
                Spacer()
                if panel {
                    VStack(spacing: 12) {
                        slider("Rise speed", $model.lift, 3...10)
                        slider("Turbulence", $model.curl, 0...1.6)
                        slider("Wind", $model.wind, -2.5...2.5)
                        slider("Density", $model.density, 0.2...2)
                        Toggle("Show FPS", isOn: $model.showFPS).toggleStyle(.switch)
                        Button("Restore defaults") { model.restore() }
                    }.padding(18).frame(width: 278).background(.regularMaterial,in: RoundedRectangle(cornerRadius: 18))
                }
                HStack(spacing: 16) {
                    Button { model.paused.toggle() } label: {
                        Image(systemName: model.paused ? "play.fill" : "pause.fill")
                            .foregroundStyle(.black).frame(width: 38,height: 38)
                            .background(Color(red: 0.86,green: 0.91,blue: 1),in: RoundedRectangle(cornerRadius: 12))
                    }.keyboardShortcut(.space, modifiers: []).help("Play or pause")
                    Button { model.generation += 1; model.paused = false } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }.keyboardShortcut("r", modifiers: []).help("Restart")
                    Divider().frame(height: 22)
                    Button { panel.toggle() } label: { Label("Controls", systemImage: "slider.horizontal.3") }
                    Divider().frame(height: 22)
                    Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }.help("Toggle fullscreen").padding(.trailing,8)
                }.buttonStyle(.plain).font(.body.weight(.medium)).padding(8)
                    .background(.regularMaterial,in: RoundedRectangle(cornerRadius: 18))
            }.padding(24)
        }.preferredColorScheme(.dark).frame(minWidth: 390,minHeight: 490)
    }

    func slider(_ title: String, _ value: Binding<Float>, _ range: ClosedRange<Float>) -> some View {
        VStack {
            HStack { Text(title); Spacer(); Text(String(format: "%.2f",value.wrappedValue)).monospacedDigit() }
            Slider(value: value, in: range).accessibilityLabel(title)
        }
    }
}

@main @MainActor final class PlumeApp: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    static func main() {
        let app = NSApplication.shared
        let delegate = PlumeApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Plume", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = windowMenu
        NSApp.mainMenu = menu
        window = NSWindow(contentViewController: NSHostingController(rootView: PlumeView()))
        window.title = "Plume"
        window.styleMask = [.titled,.closable,.resizable,.miniaturizable]
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(NSSize(width: 1060,height: 760))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if Benchmark.enabled {
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now()+Benchmark.duration+15) { exit(2) }
        }
        if CommandLine.arguments.contains("--smoke-test") {
            DispatchQueue.main.asyncAfter(deadline: .now()+20) { exit(2) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
