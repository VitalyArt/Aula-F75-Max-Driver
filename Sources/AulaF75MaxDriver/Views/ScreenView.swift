import SwiftUI
import UniformTypeIdentifiers

/// The keyboard's 128 × 128 display: an exact, animated preview of the chosen
/// image on the dark stage, plus clock sync and upload. Images can be dropped
/// straight onto the page.
struct ScreenView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsCropEditor = false
    @State private var isDropTargeted = false
    @State private var isWindowVisible = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DeviceRequirementNote(.usbCable)
                stage
                controls
            }
            .pageColumn()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 12) {
                Stepper(L10n.text("Slot") + " · " + String(model.slot), value: $model.slot, in: 1...255)
                    .fixedSize()
                    .disabled(isLocked)
                Spacer()
                if model.progress.totalChunks > 0 {
                    ProgressView(value: model.progress.fraction)
                        .frame(maxWidth: 140)
                        .accessibilityLabel(L10n.text("Upload progress"))
                        .help(uploadProgressText)
                }
                Button {
                    model.uploadSelectedImage()
                } label: {
                    Label(L10n.text("Upload to Keyboard"), systemImage: "display.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isLocked || model.selectedFile == nil)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(SidebarPage.screen.title)
        .trackingWindowVisibility($isWindowVisible)
        .sheet(isPresented: $showsCropEditor) {
            if let url = model.selectedFile {
                PhotoCropEditor(url: url, initialCrop: model.photoCrop) { crop in
                    guard model.selectedFile == url else { return }
                    model.setPhotoCrop(crop)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.selectImage(at: url)
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    // MARK: - Stage

    @State private var wideStage = false

    private var stage: some View {
        let layout = wideStage
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 28))
            : AnyLayout(VStackLayout(alignment: .center, spacing: 20))
        return StageBackdrop {
            let frames = model.screenPreviewFrames
            let durations = frames.map(\.duration)
            let playing = frames.count > 1 && !reduceMotion && isWindowVisible
            layout {
                if playing {
                    TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { tick in
                        let index = ScreenPreviewPlayback.frameIndex(
                            durations: durations, at: tick.date.timeIntervalSinceReferenceDate
                        )
                        previewColumn(frames: frames, index: index, image: frames[index].image)
                    }
                } else {
                    previewColumn(frames: frames, index: 0, image: frames.first?.image)
                }
                keyboard(frames: playing ? frames : Array(frames.prefix(1)))
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width >= 304 + 28 + 320
            } action: { wideStage = $0 }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                }
            }
        }
    }

    private func previewColumn(frames: [ScreenPreviewFrame], index: Int, image: CGImage?) -> some View {
        VStack(spacing: 12) {
            ScreenPreviewView(image: image)
                .overlay {
                    if model.isPreparingScreenPreview {
                        ProgressView()
                            .controlSize(.large)
                    }
                }
            if frames.count > 1 {
                ScreenFrameStrip(frames: frames, currentIndex: index)
            } else {
                Text(frames.isEmpty
                     ? L10n.text("Exactly what the keyboard screen will show")
                     : L10n.text("Still image"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func keyboard(frames: [ScreenPreviewFrame]) -> some View {
        KeyboardStageView(
            settings: model.lastAppliedLighting ?? Self.idleLighting,
            isScreenPreview: true, screenFrames: frames
        )
        .frame(minWidth: 320, maxWidth: 520, maxHeight: 220)
    }

    private static let idleLighting = LightingSettings(
        mode: 7, brightness: 2, speed: 2, direction: 0, colorful: false, red: 255, green: 255, blue: 255
    )

    // MARK: - Controls

    private var controls: some View {
        ResponsiveColumns {
            pictureCard
            clockCard
        }
    }

    private var pictureCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                CardRow(title: L10n.text("Image")) {
                    HStack {
                        Text(model.selectedFile?.lastPathComponent ?? L10n.text("No file selected"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(model.selectedFile == nil ? .secondary : .primary)
                        Button(L10n.text("Choose File…")) {
                            model.chooseFile()
                        }
                        .disabled(model.isWorking)
                    }
                }
                if let file = model.selectedFile, file.pathExtension.lowercased() != "gif" {
                    CardRow(title: L10n.text("Crop")) {
                        HStack {
                            if model.photoCrop != nil {
                                Button(L10n.text("Clear Crop")) { model.setPhotoCrop(nil) }
                            }
                            Button(L10n.text("Crop…")) { showsCropEditor = true }
                        }
                        .disabled(model.isWorking)
                    }
                }
                Divider()
                CardRow(title: L10n.text("Fit")) {
                    Picker(L10n.text("Fit"), selection: $model.fitMode) {
                        ForEach(ScreenFitMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(model.isWorking || model.photoCrop != nil)
                }
                Divider()
                CardFootnote(L10n.text("PNG, JPEG, GIF, BMP, TIFF or WebP. Shown at 128 × 128."))
            }
        } label: {
            Label(L10n.text("Picture"), systemImage: "photo")
        }
    }

    private var clockCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                CardRow(title: L10n.text("Keyboard clock"), detail: L10n.text("Sets the screen clock to this Mac's time.")) {
                    Button {
                        model.syncTime()
                    } label: {
                        Label(L10n.text("Sync Clock"), systemImage: "clock.arrow.circlepath")
                    }
                    .disabled(isLocked)
                }
            }
        } label: {
            Label(L10n.text("Clock"), systemImage: "clock")
        }
    }

    /// True while another command runs or the cable is missing.
    private var isLocked: Bool {
        model.isWorking || !model.isWiredDevicePresent
    }

    private var uploadProgressText: String {
        guard model.progress.totalChunks > 0 else {
            return L10n.text("0%")
        }
        return L10n.format("%d%%  %d/%d", Int((model.progress.fraction * 100).rounded()), model.progress.sentChunks, model.progress.totalChunks)
    }
}
