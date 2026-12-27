import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The chosen screenshots, and a button to add some while there's room.
struct ScreenshotStrip: View {
    let viewModel: FeedbackViewModel

    @State private var picked: [PhotosPickerItem] = []
    @State private var picksFiles = false

    private let height: CGFloat = 72

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(viewModel.screenshots.enumerated()), id: \.offset) { index, data in
                    thumbnail(data, at: index)
                }
                if viewModel.isAddingScreenshots {
                    ProgressView().frame(width: 44, height: height)
                } else if viewModel.remainingScreenshots > 0 {
                    addButton
                }
            }
            .padding(.horizontal, 20)
            // Room for the remove buttons, which stick out.
            .padding(.top, 6)
        }
        .scrollIndicators(.hidden)
        .disabled(viewModel.state == .sending)
    }

    // MARK: - Adding

    @ViewBuilder
    private var addButton: some View {
        #if targetEnvironment(macCatalyst)
        // A Mac's screenshots are files, not photos.
        Button { picksFiles = true } label: { addLabel }
            .buttonStyle(.plain)
            .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                let files = ((try? result.get()) ?? []).prefix(viewModel.remainingScreenshots)
                let pictures = files.compactMap { file in
                    let isAllowed = file.startAccessingSecurityScopedResource()
                    defer { if isAllowed { file.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: file)
                }
                Task { await viewModel.add(pictures) }
            }
        #else
        PhotosPicker(selection: $picked, maxSelectionCount: viewModel.remainingScreenshots, matching: .screenshots) { addLabel }
            .buttonStyle(.plain)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task {
                    var pictures: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) { pictures.append(data) }
                    }
                    await viewModel.add(pictures)
                }
            }
        #endif
    }

    private var addLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 20, weight: .medium))
            if viewModel.screenshots.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Add Screenshots").font(.subheadline.weight(.semibold))
                    Text("Up to \(FeedbackDraft.screenshotLimit)").font(.footnote).foregroundStyle(Color(.secondaryLabel))
                }
            }
        }
        .foregroundStyle(.tint)
        .padding(.horizontal, 16)
        .frame(height: viewModel.screenshots.isEmpty ? 52 : height)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Add Screenshots"))
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Chosen

    private func thumbnail(_ data: Data, at index: Int) -> some View {
        Image(uiImage: UIImage(data: data) ?? UIImage())
            .resizable()
            .scaledToFill()
            .frame(width: 52, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5) }
            .accessibilityLabel(Text("Screenshot \(index + 1)"))
            .overlay(alignment: .topTrailing) {
                Button { viewModel.removeScreenshot(at: index) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(.systemBackground), Color(.secondaryLabel))
                        // Larger than it looks, to be easy to hit.
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 14, y: -14)
                .accessibilityLabel(Text("Remove Screenshot"))
            }
    }
}
