import SwiftUI

struct TopicImageGalleryView: View {
  @Environment(\.dismiss) private var dismiss
  @StateObject private var model: TopicImageGalleryModel
  @StateObject private var saver = TopicImageSaver()
  @StateObject private var viewer = ViewingImageModel()
  @State private var saveTask: Task<Void, Never>?
  @State private var loadTask: Task<Void, Never>?
  @State private var isSelecting = false
  @State private var selection = TopicImageSelection()

  init(request: TopicDetailsRequest) {
    _model = StateObject(wrappedValue: TopicImageGalleryModel(request: request))
  }

  init(model: TopicImageGalleryModel) {
    _model = StateObject(wrappedValue: model)
  }

  private var targetURLs: [URL] {
    isSelecting ? selection.imagesToSave(from: model.images) : model.images.map(\.url)
  }

  private var targetsSaved: Bool {
    !targetURLs.isEmpty && targetURLs.allSatisfy { saver.savedURLs.contains($0) }
  }

  private var allSelected: Bool {
    !model.images.isEmpty && selection.selectedURLs.count == model.images.count
  }

  private var saveTitle: String {
    if isSelecting {
      return targetsSaved ? "Selected Images Saved".localized : "Save Selected Images".localized
    }
    return targetsSaved ? "All Images Saved".localized : "Save All Images".localized
  }

  private func loadImages() {
    guard loadTask == nil, !model.isComplete else { return }
    loadTask = Task {
      await model.load()
      loadTask = nil
    }
  }

  private func saveImages() {
    let urls = targetURLs
    guard saveTask == nil, !urls.isEmpty else { return }
    saveTask = Task {
      await saver.save(urls)
      saveTask = nil
    }
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        if isSelecting || model.isAuthorOnly || model.includesCachedPages || model.error != nil || model.isLoading {
          VStack(spacing: 8) {
            if model.isAuthorOnly {
              Label("Images from the current author only", systemImage: "person")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            if model.includesCachedPages {
              Label("Some images are from cached pages", systemImage: "internaldrive")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            if let error = model.error {
              VStack(spacing: 8) {
                Text("The topic has not finished loading.").font(.headline)
                Text(error.errorLocalized).font(.footnote).foregroundStyle(.secondary)
                Button("Retry", action: loadImages)
              }
            }
            if model.isLoading {
              ProgressView("Loading pages: \(model.loadedPages) / \(model.totalPages)")
                .font(.footnote)
            }
            if isSelecting {
              Text("Tap images to select. Swipe horizontally to start selecting a range; drag to the edge to scroll.")
                .font(.footnote).foregroundStyle(.secondary)
            }
          }
          .padding(.horizontal, 16).padding(.top, 12)
        }
        if model.isComplete, model.images.isEmpty {
          ContentUnavailableView("No Images", systemImage: "photo.on.rectangle")
        } else {
          TopicImageGrid(images: model.images, isSelecting: isSelecting, interactionEnabled: !saver.isSaving, selection: $selection) { url in
            viewer.show(urls: model.images.map(\.url), current: url)
          }
        }
      }
      .background(Color(.systemGroupedBackground))
      .navigationTitle("Image Mode")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          if isSelecting {
            Button(allSelected ? "Deselect All".localized : "Select All".localized) {
              if allSelected {
                selection.clear()
              } else {
                selection.selectAll(model.images.map(\.url))
              }
            }
            .disabled(saver.isSaving)
            .accessibilityIdentifier("topic-images-select-all")
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button(isSelecting ? "Cancel Selection".localized : "Select Images".localized) {
            isSelecting.toggle()
            selection.clear()
          }
          .disabled(!model.isComplete || model.images.isEmpty || saver.isSaving)
          .accessibilityIdentifier("topic-images-select")
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done".localized) { loadTask?.cancel(); saveTask?.cancel(); dismiss() }
        }
        ToolbarItem(placement: .bottomBar) {
          if saver.isSaving {
            HStack {
              ProgressView(value: Double(saver.attemptedCount), total: Double(max(saver.totalCount, 1)))
                .frame(width: 80)
              Text("Saving: \(saver.attemptedCount) / \(saver.totalCount)").font(.footnote)
              Button("Cancel".localized) { saveTask?.cancel() }
            }
          } else {
            Button(saveTitle, action: saveImages)
              .disabled(!model.isComplete || targetURLs.isEmpty || targetsSaved)
              .accessibilityIdentifier("topic-images-save")
          }
        }
        ToolbarItem(placement: .bottomBar) {
          Group {
            if isSelecting {
              Text("Selected \(selection.selectedURLs.count) of \(model.images.count)")
            } else {
              Text("\(model.images.count) Images")
            }
          }
          .font(.footnote).foregroundStyle(.secondary).fixedSize()
        }
      }
      .safeAreaInset(edge: .bottom) {
        if let error = saver.error {
          Text(error).font(.footnote).padding().frame(maxWidth: .infinity).background(.regularMaterial)
        } else if !saver.isSaving, !saver.savedURLs.isEmpty || saver.failedCount > 0 {
          Group {
            if saver.failedCount > 0 {
              Text("Saved \(saver.savedURLs.count), failed \(saver.failedCount)")
            } else {
              Text("Saved \(saver.savedURLs.count) Images")
            }
          }
          .font(.footnote).padding(8).frame(maxWidth: .infinity).background(.regularMaterial)
        }
      }
      .onAppear {
        if model.error == nil {
          loadImages()
        }
      }
      .fullScreenCover(isPresented: $viewer.showing) {
        NewImageViewer().environmentObject(viewer)
      }
      .onDisappear {
        if !viewer.showing {
          loadTask?.cancel(); saveTask?.cancel()
        }
      }
    }
  }
}
