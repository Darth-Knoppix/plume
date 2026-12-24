# Plume

Open `Plume.app` on an Apple Silicon Mac running macOS 15 or later, or open `index.html` in a browser. Both work offline. Quit any older copy of Plume before opening the rebuilt Mac app. The app is ad hoc signed for local development.

Drag left to rotate clockwise as viewed from above, drag right to rotate counterclockwise, scroll to zoom, press Space to pause or resume, and press R to restart with an empty plume. Controls adjust rise speed, turbulence, wind and density. Enable Show FPS in Controls for a top-right counter. Restore defaults hides it and resets the camera.

## Backends

- **Metal** uses a native MTKView, SwiftUI controls and a statically linked Blood library. The app compiles the bundled Metal shader source on launch. It has no browser dependency.
- **WebGPU** runs in browsers that expose a compatible adapter. The browser may restrict WebGPU to secure contexts. Inspect the canvas data-backend attribute to check the active renderer.
- **WebGL 2** is the automatic fallback when WebGPU initialization fails. Append `#webgl` to the page URL to force it. If a GPU device is lost during playback, reload the page.

Blood schedules fixed 30 Hz simulation steps, initial warmup and bounded catch-up on both GPU paths. The GPU advects a 28 × 48 × 28 velocity grid, performs eight Jacobi pressure iterations and projection, and moves 70,000 tracers. Two rendering passes accumulate optical depth in a floating-point texture and composite the plume over a procedural floor. Grid and particle data stay on the GPU during normal playback. The pressure solve is approximate and the updraft is prescribed. There is no combustion or thermal model.

The WebGL fallback uses the original Blood WebAssembly CPU solver with Gauss-Seidel pressure iterations. It can produce a different plume. All backends display render FPS separately from the fixed simulation rate.

## Build and verify

Use Blood 0.0.22. Run `blood test`, `blood check` and `blood lint` in this directory.

- Run `./build.sh` with wasm-ld and Python 3 to regenerate the self-contained browser page. Open it and check the FPS toggle, smoke motion, pause, restart and the sliders. Repeat with `#webgl`.
- Run `./mac/build.sh` with Xcode command line tools and Rust/Cargo. The first build needs the locked Naga dependencies available locally or from Cargo. The build validates `plume.wgsl`, translates it into Metal Shading Language and packages a native app for the host architecture.
- Run `Plume.app/Contents/MacOS/Plume --smoke-test` in a graphical session. After 240 simulation steps the app checks GPU completion, particle positions and visible smoke pixels, then exits. Prefix the command with `MTL_DEBUG_LAYER=1` for Metal API validation.

Edit `plume.wgsl` for the shared GPU kernels and rendering, `main.blood` for scheduling and the CPU solver, `webgpu.js` for WebGPU dispatch, and `mac/Renderer.swift` for Metal dispatch. Rebuild both targets after editing shared code.

## Colour and banding

The Mac app uses a BGR10A2 drawable with 10 bits per RGB channel and opaque alpha. Its MTKView is tagged sRGB for macOS colour management. The native smoke test checks the drawable format and counts distinct green levels in the frame. This measures the app output, not the monitor link or panel.

The browser uses an 8-bit sRGB canvas. Both versions decode the palette, blend smoke in linear light, and encode sRGB once in the final pass. The output is SDR. All renderers use a fixed, screen-space threshold shared by RGB, with a peak-to-peak amplitude of one output code value. The 64 × 64 tile is included in both builds. Run `python3 tools/blue_noise.py` to regenerate it using void-and-cluster ranking.

## Fullscreen performance

On a scaled 4K desktop the native Metal drawable can be 5120 × 2880. At that size, blending overlapping billboards into a full-size RGBA16Float texture dominated GPU time on the M1. Metal and WebGPU now cap just the smoke accumulation texture at 1080 pixels high (1920 × 1080 at 16:9). The final pass samples it with linear filtering at the drawable resolution. The procedural floor, shading, output transfer and dithering still run at the drawable resolution. The trade-off is slightly softer fine smoke detail.

The GPU stores two positions per particle. The renderer interpolates between them using the remainder of the fixed 30 Hz simulation clock. This gives distinct intermediate frames at 60 Hz with up to one simulation tick of latency. Newly emitted particles start at the source without a streak from their old position.

Run the following from the project directory on a 60 Hz display with the app in the foreground. Each run opens a temporary fullscreen window, skips three seconds for startup, measures actual Metal presentation times and GPU command durations, then exits. Avoid switching desktops during measurement.

```sh
Plume.app/Contents/MacOS/Plume --benchmark --long
Plume.app/Contents/MacOS/Plume --benchmark --4k --long
Plume.app/Contents/MacOS/Plume --benchmark --zoom
```

The default run measures five seconds at the display's backing resolution. The optional flags select a 30-second sample, a 3840 × 2160 drawable, or maximum zoom respectively. The benchmark fails below 59.5 presented FPS or when the 99th percentile interval reaches 20 ms. The short smoke test checks correctness during startup and should not be used to benchmark steady-state performance.
