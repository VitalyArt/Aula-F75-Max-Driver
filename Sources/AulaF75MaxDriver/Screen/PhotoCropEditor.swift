import SwiftUI

/// The centre is relative to the oriented image. Zoom 1 fills the square.
struct PhotoCrop: Equatable, Sendable {
    var x: CGFloat = 0.5
    var y: CGFloat = 0.5
    var zoom: CGFloat = 1

    func rect(width: Int, height: Int) -> CGRect {
        let side = max(1, Int((CGFloat(min(width, height)) / zoom).rounded()))
        return CGRect(
            x: min(width - side, max(0, Int((x * CGFloat(width) - CGFloat(side) / 2).rounded()))),
            y: min(height - side, max(0, Int((y * CGFloat(height) - CGFloat(side) / 2).rounded()))),
            width: side,
            height: side
        )
    }

    mutating func clamp(width: Int, height: Int) {
        let half = CGFloat(min(width, height)) / (2 * zoom)
        x = min(1 - half / CGFloat(width), max(half / CGFloat(width), x))
        y = min(1 - half / CGFloat(height), max(half / CGFloat(height), y))
    }
}

struct PhotoCropEditor: View {
    let url: URL
    let initialCrop: PhotoCrop?
    let apply: (PhotoCrop) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var crop = PhotoCrop()
    @State private var dragOrigin: PhotoCrop?
    @State private var photo: CGImage?
    @State private var loaded = false
    private let viewport: CGFloat = 320

    var body: some View {
        VStack(spacing: 16) {
            Text(L10n.text("Crop Photo")).font(.headline)
            if let photo {
                cropPreview(photo)
                Slider(value: $crop.zoom, in: 1...8) { Text(L10n.text("Zoom")) }
                    .onChange(of: crop.zoom) { _, _ in crop.clamp(width: photo.width, height: photo.height) }
                HStack {
                    Button(L10n.text("Reset")) { crop = PhotoCrop() }
                    Spacer()
                    Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(L10n.text("Apply Crop")) { apply(crop); dismiss() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            } else if loaded {
                Text(L10n.text("Choose a still photo to crop."))
                Button(L10n.text("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            } else {
                ProgressView()
            }
        }
        .padding(24)
        .frame(width: 368)
        .task {
            crop = initialCrop ?? PhotoCrop()
            photo = await Task.detached { DisplayEncoder.orientedPhoto(at: url, maximumSize: 2048) }.value
            loaded = true
        }
    }

    private func cropPreview(_ photo: CGImage) -> some View {
        let scale = viewport * crop.zoom / CGFloat(min(photo.width, photo.height))
        let width = CGFloat(photo.width) * scale
        let height = CGFloat(photo.height) * scale
        return ZStack(alignment: .topLeading) {
            Color.black
            Image(decorative: photo, scale: 1)
                .resizable()
                .frame(width: width, height: height)
                .position(x: viewport / 2 + (0.5 - crop.x) * width,
                          y: viewport / 2 + (0.5 - crop.y) * height)
        }
        .frame(width: viewport, height: viewport)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture().onChanged { value in
            if dragOrigin == nil { dragOrigin = crop }
            guard let origin = dragOrigin else { return }
            crop.x = origin.x - value.translation.width / width
            crop.y = origin.y - value.translation.height / height
            crop.clamp(width: photo.width, height: photo.height)
        }.onEnded { _ in dragOrigin = nil })
        .accessibilityLabel(L10n.text("Crop preview"))
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .left: crop.x -= 0.02
            case .right: crop.x += 0.02
            case .up: crop.y -= 0.02
            case .down: crop.y += 0.02
            @unknown default: break
            }
            crop.clamp(width: photo.width, height: photo.height)
        }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: crop.zoom = min(8, crop.zoom + 0.25)
            case .decrement: crop.zoom = max(1, crop.zoom - 0.25)
            @unknown default: break
            }
        }
    }
}
