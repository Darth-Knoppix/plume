import MetalKit

/// Measure presented frames after the initial plume and fullscreen transition settle.
@MainActor final class Benchmark {
    static let enabled = CommandLine.arguments.contains("--benchmark")
    static let duration = CommandLine.arguments.contains("--long") ? 30.0 : 5.0
    var first: Double?
    var intervals = [Double]()
    var gpu = [Double]()
    var last: Double?
    let start = CACurrentMediaTime()

    func record(_ drawable: CAMetalDrawable, _ command: MTLCommandBuffer) {
        guard CACurrentMediaTime() - start > 3 else { return }
        let width = drawable.texture.width, height = drawable.texture.height
        command.addCompletedHandler { buffer in
            let ms = (buffer.gpuEndTime - buffer.gpuStartTime)*1000
            Task { @MainActor in self.gpu.append(ms) }
        }
        drawable.addPresentedHandler { image in
            let t = image.presentedTime
            Task { @MainActor in
                guard t > 0 else { return }
                guard let last = self.last, let first = self.first else {
                    self.first = t
                    self.last = t
                    return
                }
                self.intervals.append((t-last)*1000)
                self.last = t
                guard t-first >= Self.duration, !self.gpu.isEmpty else { return }
                func percentile(_ values: [Double], _ q: Double) -> Double {
                    values.sorted()[Int(Double(values.count-1)*q)]
                }
                let fps = Double(self.intervals.count)/(t-first)
                let missed = self.intervals.filter { $0 > 25 }.count
                print("\(width)x\(height) · \(self.intervals.count) intervals · \(missed) over 25ms")
                print(String(format:"%.2f FPS · frame p99 %.2f ms · GPU median %.2f / p95 %.2f ms",
                             fps, percentile(self.intervals,0.99),percentile(self.gpu,0.5),percentile(self.gpu,0.95)))
                exit(fps >= 59.5 && percentile(self.intervals,0.99)<20 ? 0 : 1)
            }
        }
    }
}
