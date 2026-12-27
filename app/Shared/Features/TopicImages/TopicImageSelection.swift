import Foundation

struct TopicImageSelection {
  private(set) var selectedURLs = Set<URL>()
  private var drag: Drag?

  private struct Drag {
    let anchor: URL
    let baseline: Set<URL>
    let selects: Bool
    var current: URL?
  }

  func imagesToSave(from images: [TopicImage]) -> [URL] {
    images.map(\.url).filter { selectedURLs.contains($0) }
  }

  mutating func toggle(_ url: URL) {
    endDrag()
    if !selectedURLs.insert(url).inserted {
      selectedURLs.remove(url)
    }
  }

  mutating func selectAll(_ urls: [URL]) {
    drag = nil
    selectedURLs = Set(urls)
  }

  mutating func clear() {
    drag = nil
    selectedURLs.removeAll()
  }

  mutating func beginDrag(at url: URL, in urls: [URL]) {
    guard urls.contains(url) else { return }
    drag = Drag(anchor: url, baseline: selectedURLs, selects: !selectedURLs.contains(url))
    updateDrag(to: url, in: urls)
  }

  @discardableResult
  mutating func updateDrag(to url: URL, in urls: [URL]) -> Bool {
    guard let drag, drag.current != url,
          let anchor = urls.firstIndex(of: drag.anchor), let current = urls.firstIndex(of: url)
    else { return false }
    let range = Set(urls[min(anchor, current) ... max(anchor, current)])
    selectedURLs = drag.selects ? drag.baseline.union(range) : drag.baseline.subtracting(range)
    self.drag?.current = url
    return true
  }

  mutating func endDrag(cancelled: Bool = false) {
    if cancelled, let drag {
      selectedURLs = drag.baseline
    }
    drag = nil
  }
}
