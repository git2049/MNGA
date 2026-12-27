import SwiftProtobuf
import XCTest
@testable import MNGA

@MainActor
final class TopicImageTests: XCTestCase {
  private func image(_ path: String) -> Span {
    .with { $0.tagged = .with { $0.tag = "img"; $0.spans = [.plainText(path)] } }
  }

  private func post(_ id: String, author: String = "author", spans: [Span] = []) -> Post {
    .with {
      $0.id = .with { $0.tid = "topic"; $0.pid = id }
      $0.authorID = author
      $0.content.spans = spans
    }
  }

  func testExtractsNestedImagesAndAlbumsWithoutQuotesStickersOrVideo() async {
    let spans: [Span] = [
      .with { $0.tagged = .with { $0.tag = "collapse"; $0.spans = [image("first.jpg")] } },
      .with { $0.tagged = .with {
        $0.tag = "quote"
        $0.spans = [
          .with { $0.tagged = .with { $0.tag = "uid"; $0.attributes = ["other"] } },
          .with { $0.tagged = .with { $0.tag = "pid"; $0.attributes = ["5", "topic", "1"] } },
          .with { $0.breakLine = .init() },
          image("quoted.jpg"),
        ]
      } },
      .with { $0.tagged = .with { $0.tag = "album"; $0.spans = [.plainText("second.png"), .plainText("third.gif")] } },
      image("video.mp4"),
      image("mon_201209/14/-47218_5052c104b8e27.png"),
    ]
    XCTAssertEqual(TopicImage.extract(from: post("0", spans: spans)).map(\.url.lastPathComponent), ["first.jpg", "second.png", "third.gif"])
  }

  func testPrefersOriginalAttachmentAndDeduplicatesPreview() async {
    var value = post("0", spans: [image("mon_202610/29/a.jpg.medium.jpg")])
    value.attachments = [.with { $0.type = "img"; $0.url = "mon_202610/29/a.jpg" }]
    XCTAssertEqual(TopicImage.extract(from: value).map(\.url.absoluteString), ["https://img.nga.cn/attachments/mon_202610/29/a.jpg"])
  }

  func testNoimgUsesPostingDateInChinaTime() async {
    var value = post("0", spans: [.with { $0.tagged = .with { $0.tag = "noimg"; $0.spans = [.plainText("old.png")] } }])
    value.postDate = 16 * 3600
    XCTAssertEqual(TopicImage.extract(from: value).first?.url.absoluteString, "https://img.nga.cn/attachments/mon_197001/02/old.png")
  }

  func testWholeTopicClearsSinglePostButKeepsAnonymousAnchorAndAccessScope() async {
    let base = TopicDetailsRequest.with {
      $0.topicID = "topic"; $0.postID = "anchor"; $0.fav = "access"; $0.authorID = "author"; $0.localCache = true
    }
    let normal = TopicImageGalleryModel(request: base).requestForPage(3)
    XCTAssertEqual(normal.postID, "")
    XCTAssertEqual(normal.authorID, "author")
    XCTAssertEqual(normal.fav, "access")
    XCTAssertTrue(normal.localCache)
    XCTAssertEqual(normal.page, 3)
    var anonymous = base
    anonymous.anonymousAuthorOnly = true
    XCTAssertEqual(TopicImageGalleryModel(request: anonymous).requestForPage(2).postID, "anchor")
  }

  func testLoadsPagesWithoutImagesAndDeduplicatesAcrossPages() async {
    var pages = [UInt32]()
    let model = TopicImageGalleryModel(request: .init()) { request in
      pages.append(request.page)
      return .with {
        $0.pages = 3
        $0.replies = [self.post(String(request.page), spans: request.page == 2 ? [] : [self.image("same.jpg")])]
      }
    }
    await model.load()
    XCTAssertEqual(pages, [1, 2, 3])
    XCTAssertEqual(model.images.count, 1)
    XCTAssertTrue(model.isComplete)
  }

  func testAuthorScopeExcludesOtherAuthorsInlineImages() async {
    let model = TopicImageGalleryModel(request: .with { $0.authorID = "owner" }) { _ in
      var parent = self.post("0", author: "owner", spans: [self.image("owner.jpg")])
      parent.comments = [self.post("1", author: "other", spans: [self.image("other.jpg")]), self.post("2", author: "owner", spans: [self.image("comment.jpg")])]
      return .with { $0.pages = 1; $0.replies = [parent] }
    }
    await model.load()
    XCTAssertEqual(model.images.map(\.url.lastPathComponent), ["owner.jpg", "comment.jpg"])
  }

  func testRetryContinuesFromFailedPageWithoutLosingImages() async {
    var shouldFail = true
    var pages = [UInt32]()
    let model = TopicImageGalleryModel(request: .init()) { request in
      pages.append(request.page)
      if request.page == 2, shouldFail { shouldFail = false; throw URLError(.notConnectedToInternet) }
      return .with { $0.pages = 2; $0.replies = [self.post(String(request.page), spans: [self.image("\(request.page).jpg")])] }
    }
    await model.load()
    XCTAssertNotNil(model.error)
    XCTAssertEqual(model.images.count, 1)
    await model.load()
    XCTAssertEqual(pages, [1, 2, 2])
    XCTAssertEqual(model.images.count, 2)
    XCTAssertTrue(model.isComplete)
  }

  func testSaveRetriesOnlyFailuresAndDoesNotDuplicateSuccesses() async {
    let first = URL(string: "https://example.com/first.jpg")!
    let second = URL(string: "https://example.com/second.jpg")!
    var attempts = [URL]()
    var shouldFail = true
    let saver = TopicImageSaver(authorize: { true }) { url in
      attempts.append(url)
      if url == second, shouldFail { shouldFail = false; throw URLError(.timedOut) }
    }
    await saver.save([first, second, first])
    XCTAssertEqual(saver.failedCount, 1)
    await saver.save([first, second])
    XCTAssertEqual(attempts, [first, second, second])
    XCTAssertEqual(saver.savedURLs, [first, second])
    XCTAssertEqual(saver.failedCount, 0)
  }

  func testDeniedPhotoPermissionDoesNotDownloadImages() async {
    var downloads = 0
    let saver = TopicImageSaver(authorize: { false }) { _ in downloads += 1 }
    await saver.save([URL(string: "https://example.com/image.jpg")!])
    XCTAssertEqual(downloads, 0)
    XCTAssertNotNil(saver.error)
    XCTAssertFalse(saver.isSaving)
  }

  func testManualQuoteFormattingKeepsItsImages() async {
    let value = post("0", spans: [.with { $0.tagged = .with { $0.tag = "quote"; $0.spans = [image("own.jpg")] } }])
    XCTAssertEqual(TopicImage.extract(from: value).map(\.url.lastPathComponent), ["own.jpg"])
  }

  func testCancellationDiscardsAnInflightPage() async {
    let started = expectation(description: "Page request started")
    var continuation: CheckedContinuation<TopicDetailsResponse, Never>?
    let model = TopicImageGalleryModel(request: .init()) { _ in
      await withCheckedContinuation {
        continuation = $0
        started.fulfill()
      }
    }
    let task = Task { await model.load() }
    await fulfillment(of: [started], timeout: 2)
    task.cancel()
    continuation?.resume(returning: .with { $0.pages = 1; $0.replies = [self.post("0", spans: [self.image("late.jpg")])] })
    await task.value
    XCTAssertTrue(model.images.isEmpty)
    XCTAssertEqual(model.loadedPages, 0)
    XCTAssertFalse(model.isLoading)
    XCTAssertNil(model.error)
  }

  func testCancellingDownloadDoesNotCountAsFailure() async {
    let started = expectation(description: "Download started")
    var continuation: CheckedContinuation<Void, Error>?
    let saver = TopicImageSaver(authorize: { true }) { _ in
      try await withCheckedThrowingContinuation {
        continuation = $0
        started.fulfill()
      }
    }
    let task = Task { await saver.save([URL(string: "https://example.com/image.jpg")!]) }
    await fulfillment(of: [started], timeout: 2)
    task.cancel()
    continuation?.resume(throwing: URLError(.cancelled))
    await task.value
    XCTAssertEqual(saver.failedCount, 0)
    XCTAssertTrue(saver.savedURLs.isEmpty)
    XCTAssertFalse(saver.isSaving)
  }

  func testDifferentImageQueriesRemainDistinct() async {
    var value = post("0", spans: [image("https://example.com/image?id=1"), image("https://example.com/image?id=2")])
    value.attachments = [
      .with { $0.type = "img"; $0.url = "https://example.com/image?id=1" },
      .with { $0.type = "img"; $0.url = "https://example.com/image?id=2" },
    ]
    XCTAssertEqual(TopicImage.extract(from: value).map(\.url.absoluteString), ["https://example.com/image?id=1", "https://example.com/image?id=2"])
  }
}
