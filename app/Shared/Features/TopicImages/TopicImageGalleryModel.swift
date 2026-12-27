import Foundation
import SwiftUI

@MainActor
final class TopicImageGalleryModel: ObservableObject {
  typealias FetchPage = (TopicDetailsRequest) async throws -> TopicDetailsResponse

  @Published private(set) var images = [TopicImage]()
  @Published private(set) var isLoading = false
  @Published private(set) var isComplete = false
  @Published private(set) var loadedPages = 0
  @Published private(set) var totalPages = 1
  @Published private(set) var error: String?
  @Published private(set) var includesCachedPages = false

  let request: TopicDetailsRequest
  private let fetchPage: FetchPage
  private var seenURLs = Set<URL>()
  private var seenPosts = Set<PostId>()

  var isAuthorOnly: Bool {
    !request.authorID.isEmpty || request.anonymousAuthorOnly
  }

  init(request: TopicDetailsRequest, fetchPage: @escaping FetchPage = { request in
    let result: Result<TopicDetailsResponse, LogicError> = await logicCallAsync(.topicDetails(request), errorToastModel: nil)
    return try result.get()
  }) {
    var request = request
    request.page = 1
    if !request.anonymousAuthorOnly {
      request.postID = ""
    }
    self.request = request
    self.fetchPage = fetchPage
  }

  func requestForPage(_ page: Int) -> TopicDetailsRequest {
    var request = request
    request.page = UInt32(page)
    return request
  }

  func load() async {
    guard !isLoading, !isComplete else { return }
    isLoading = true
    error = nil
    defer { isLoading = false }

    do {
      while !isComplete {
        try Task.checkCancellation()
        let page = loadedPages + 1
        let response = try await fetchPage(requestForPage(page))
        try Task.checkCancellation()
        totalPages = max(Int(response.pages), page)
        includesCachedPages = includesCachedPages || response.isLocalCache

        let identifiers = Set(response.replies.map(\.id))
        if response.replies.isEmpty || (page > 1 && identifiers.isSubset(of: seenPosts)) {
          isComplete = true
          return
        }

        let pageAuthors = Set(response.replies.map(\.authorID))
        func collect(_ post: Post, isComment: Bool = false) {
          guard seenPosts.insert(post.id).inserted else { return }
          let matchesAuthor = request.authorID.isEmpty ? pageAuthors.contains(post.authorID) : post.authorID == request.authorID
          if !isComment || !isAuthorOnly || matchesAuthor {
            for image in TopicImage.extract(from: post) where seenURLs.insert(image.url).inserted {
              images.append(image)
            }
          }
          post.comments.forEach { collect($0, isComment: true) }
        }
        response.replies.forEach { collect($0) }
        loadedPages = page
        isComplete = page >= totalPages
      }
    } catch is CancellationError {
    } catch {
      self.error = error.localizedDescription
    }
  }
}
