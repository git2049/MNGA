import Foundation
import ImageIO
import Photos
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class TopicImageSaver: ObservableObject {
  typealias SaveImage = (URL) async throws -> Void

  @Published private(set) var isSaving = false
  @Published private(set) var savedURLs = Set<URL>()
  @Published private(set) var failedCount = 0
  @Published private(set) var attemptedCount = 0
  @Published private(set) var totalCount = 0
  @Published private(set) var error: String?

  private let authorize: () async -> Bool
  private let saveImage: SaveImage

  init(
    authorize: @escaping () async -> Bool = {
      let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
      return status == .authorized || status == .limited
    },
    saveImage: @escaping SaveImage = TopicImageSaver.saveImage,
  ) {
    self.authorize = authorize
    self.saveImage = saveImage
  }

  func save(_ urls: [URL]) async {
    guard !isSaving else { return }
    var seen = Set<URL>()
    let pending = urls.filter { !savedURLs.contains($0) && seen.insert($0).inserted }
    guard !pending.isEmpty else { return }
    isSaving = true
    failedCount = 0
    attemptedCount = 0
    totalCount = pending.count
    error = nil
    defer { isSaving = false }
    guard await authorize() else {
      error = "Allow MNGA to add photos in Settings, then try again.".localized
      return
    }

    for url in pending {
      if Task.isCancelled {
        return
      }
      do {
        try await saveImage(url)
        savedURLs.insert(url)
      } catch is CancellationError {
        return
      } catch {
        if Task.isCancelled {
          return
        }
        failedCount += 1
      }
      attemptedCount += 1
    }
  }

  private nonisolated static func saveImage(_ url: URL) async throws {
    let (file, response) = try await URLSession.shared.download(from: url)
    defer { try? FileManager.default.removeItem(at: file) }
    guard let http = response as? HTTPURLResponse, (200 ... 299).contains(http.statusCode),
          let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let identifier = CGImageSourceGetType(source)
    else { throw URLError(.cannotDecodeContentData) }
    try Task.checkCancellation()

    let type = UTType(identifier as String)
    let destination = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
      .appendingPathExtension(type?.preferredFilenameExtension ?? url.pathExtension)
    try FileManager.default.moveItem(at: file, to: destination)
    defer { try? FileManager.default.removeItem(at: destination) }
    try await PHPhotoLibrary.shared().performChanges {
      let asset = PHAssetCreationRequest.forAsset()
      let options = PHAssetResourceCreationOptions()
      options.originalFilename = url.lastPathComponent
      if #available(iOS 26.0, *) {
        options.contentType = type
      } else {
        options.uniformTypeIdentifier = identifier as String
      }
      asset.addResource(with: .photo, fileURL: destination, options: options)
    }
  }
}
