import CoreImage
import MetalKit
import SwiftUI

/// Live viewfinder: pulls the newest camera frame (and depth map), runs the full
/// body + film pipeline and draws it with Metal — what you see is what you get.
struct FilmPreviewView: UIViewRepresentable {
    let camera: CameraManager
    let settings: AppSettings

    func makeCoordinator() -> Coordinator {
        Coordinator(camera: camera, settings: settings)
    }

    func makeUIView(context: Context) -> MTKView {
        let renderer = FilmRenderer.shared
        let view = MTKView(frame: .zero, device: renderer.device)
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.isOpaque = true
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.delegate = context.coordinator
        if let layer = view.layer as? CAMetalLayer {
            layer.colorspace = renderer.outputColorSpace
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.settings = settings
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let camera: CameraManager
        var settings: AppSettings
        private let commandQueue: MTLCommandQueue?
        private var frameIndex = 0

        init(camera: CameraManager, settings: AppSettings) {
            self.camera = camera
            self.settings = settings
            self.commandQueue = FilmRenderer.shared.device?.makeCommandQueue()
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let live = camera.latest,
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue?.makeCommandBuffer() else { return }

            let renderer = FilmRenderer.shared
            frameIndex &+= 1

            // Keep the preview light: ~1440px on the long side is plenty for the screen.
            var frame = live.image
            let side = max(frame.extent.width, frame.extent.height)
            if side > 1440 {
                let s = 1440 / side
                frame = frame.transformed(by: CGAffineTransform(scaleX: s, y: s))
            }

            // A new grain seed every frame makes the grain "dance" like real film.
            let options = settings.renderOptions(focusDisparity: live.focusDisparity)
            let image = renderer.render(frame, stock: settings.stock, options: options,
                                        depth: live.depth, seed: frameIndex)

            let size = view.drawableSize
            let extent = image.extent
            guard extent.width > 0, extent.height > 0 else { return }
            let scale = min(size.width / extent.width, size.height / extent.height)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let dx = (size.width - scaled.extent.width) / 2 - scaled.extent.minX
            let dy = (size.height - scaled.extent.height) / 2 - scaled.extent.minY
            let positioned = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))

            let destination = CIRenderDestination(
                width: Int(size.width), height: Int(size.height),
                pixelFormat: view.colorPixelFormat, commandBuffer: commandBuffer,
                mtlTextureProvider: { drawable.texture }
            )
            destination.colorSpace = renderer.outputColorSpace
            _ = try? renderer.context.startTask(toClear: destination)
            _ = try? renderer.context.startTask(toRender: positioned, to: destination)

            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
