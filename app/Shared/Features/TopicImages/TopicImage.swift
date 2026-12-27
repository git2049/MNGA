import Foundation

struct TopicImage: Identifiable, Equatable {
  let url: URL
  let floor: UInt32

  var id: URL {
    url
  }

  static func extract(from post: Post) -> [TopicImage] {
    let attachments = post.attachments.filter(\.isImage).compactMap { imageURL($0.url) }
    var urls = [URL]()

    func visit(_ spans: [Span]) {
      for span in spans {
        guard case let .tagged(tag) = span.value else { continue }
        switch tag.tag.lowercased() {
        case "code":
          continue
        case "quote":
          if PostReplyRelationScanner.quotedPost(in: tag) == nil {
            visit(tag.spans)
          }
        case "img",
             "noimg":
          guard case let .plain(value) = tag.spans.first?.value else { continue }
          var text = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
          if tag.tag.lowercased() == "noimg" {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
            let date = Date(timeIntervalSince1970: TimeInterval(post.postDate))
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            guard let year = parts.year, let month = parts.month, let day = parts.day else { continue }
            text = String(format: "mon_%04d%02d/%02d/", year, month, day) + text
          }
          if let url = imageURL(text) {
            urls.append(url)
          }
        case "album":
          for child in tag.spans {
            if case let .plain(value) = child.value, let url = imageURL(value.text) {
              urls.append(url)
            }
          }
        default:
          visit(tag.spans)
        }
      }
    }

    visit(post.content.spans)
    urls.append(contentsOf: attachments)
    var seen = Set<URL>()
    return urls.compactMap { url in
      let original = attachments.first { attachment in
        attachment == url || (
          ["img.nga.cn", "img4.nga.cn"].contains(url.host ?? "") && attachment.host == url.host &&
            attachment.query == url.query &&
            [attachment.path + ".medium.jpg", attachment.path + ".thumb.jpg"].contains(url.path)
        )
      } ?? url
      guard seen.insert(original).inserted else { return nil }
      return TopicImage(url: original, floor: post.floor)
    }
  }

  private static func imageURL(_ text: String) -> URL? {
    guard let url = URLs.attachmentURL(text.trimmingCharacters(in: .whitespacesAndNewlines)),
          var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
          !["mp4", "mov", "m4v", "webm"].contains(url.pathExtension.lowercased()),
          !openSourceStickersNames.contains(url.lastPathComponent)
    else { return nil }
    parts.fragment = nil
    if ["img.nga.cn", "img4.nga.cn"].contains(parts.host?.lowercased() ?? "") {
      parts.scheme = "https"
    }
    return parts.url
  }
}
