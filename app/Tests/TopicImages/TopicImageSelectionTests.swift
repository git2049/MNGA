@testable import MNGA
import XCTest

final class TopicImageSelectionTests: XCTestCase {
  private let urls = (1 ... 8).map { URL(string: "https://example.com/\($0).jpg")! }

  func testTapTogglesOnlyTheTappedImage() {
    var selection = TopicImageSelection()
    selection.toggle(urls[1])
    selection.toggle(urls[4])
    selection.toggle(urls[1])
    XCTAssertEqual(selection.selectedURLs, [urls[4]])
  }

  func testSelectAllReplacesThePreviousScopeAndClearRemovesEverything() {
    var selection = TopicImageSelection()
    selection.toggle(urls[7])
    selection.selectAll(Array(urls.prefix(3)))
    XCTAssertEqual(selection.selectedURLs, [urls[0], urls[1], urls[2]])
    selection.clear()
    XCTAssertTrue(selection.selectedURLs.isEmpty)
  }

  func testDragExpandsAndContractsWhilePreservingEarlierSelections() {
    var selection = TopicImageSelection()
    selection.toggle(urls[7])
    selection.beginDrag(at: urls[1], in: urls)
    selection.updateDrag(to: urls[5], in: urls)
    XCTAssertEqual(selection.selectedURLs, [urls[1], urls[2], urls[3], urls[4], urls[5], urls[7]])
    selection.updateDrag(to: urls[2], in: urls)
    XCTAssertEqual(selection.selectedURLs, [urls[1], urls[2], urls[7]])
    selection.endDrag()
    XCTAssertEqual(selection.selectedURLs, [urls[1], urls[2], urls[7]])
  }

  func testDraggingFromASelectedImageDeselectsAndRestoresContractedRange() {
    var selection = TopicImageSelection()
    selection.selectAll(urls)
    selection.beginDrag(at: urls[5], in: urls)
    selection.updateDrag(to: urls[1], in: urls)
    XCTAssertEqual(selection.selectedURLs, [urls[0], urls[6], urls[7]])
    selection.updateDrag(to: urls[3], in: urls)
    XCTAssertEqual(selection.selectedURLs, [urls[0], urls[1], urls[2], urls[6], urls[7]])
  }

  func testReversingDragAcrossTheAnchorRestoresTheOtherSide() {
    var selection = TopicImageSelection()
    selection.beginDrag(at: urls[3], in: urls)
    selection.updateDrag(to: urls[6], in: urls)
    selection.updateDrag(to: urls[1], in: urls)
    XCTAssertEqual(selection.selectedURLs, [urls[1], urls[2], urls[3]])
  }

  func testCancelledDragRestoresItsStartingSelection() {
    var selection = TopicImageSelection()
    selection.toggle(urls[7])
    selection.beginDrag(at: urls[2], in: urls)
    selection.updateDrag(to: urls[6], in: urls)
    selection.endDrag(cancelled: true)
    XCTAssertEqual(selection.selectedURLs, [urls[7]])
  }

  @MainActor
  func testSavingSelectionPreservesTopicOrderAndNeverIncludesUnselectedImages() async {
    let images = urls.enumerated().map { TopicImage(url: $0.element, floor: UInt32($0.offset)) }
    var selection = TopicImageSelection()
    XCTAssertTrue(selection.imagesToSave(from: images).isEmpty)
    selection.toggle(urls[5])
    selection.toggle(urls[1])
    var saved = [URL]()
    let saver = TopicImageSaver(authorize: { true }) { saved.append($0) }
    await saver.save(selection.imagesToSave(from: images))
    XCTAssertEqual(saved, [urls[1], urls[5]])
    XCTAssertEqual(saver.totalCount, 2)
  }
}
