import SDWebImageSwiftUI
import SwiftUI
import UIKit

struct TopicImageGrid: UIViewRepresentable {
  let images: [TopicImage]
  let isSelecting: Bool
  let interactionEnabled: Bool
  @Binding var selection: TopicImageSelection
  let openImage: (URL) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeUIView(context: Context) -> UICollectionView {
    let layout = UICollectionViewCompositionalLayout { _, environment in
      let width = max(1, environment.container.effectiveContentSize.width - 32)
      let columns = max(1, Int((width + 8) / 148))
      let edge = (width - CGFloat(columns - 1) * 8) / CGFloat(columns)
      let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(edge), heightDimension: .absolute(edge)))
      let group = NSCollectionLayoutGroup.horizontal(
        layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(edge)),
        repeatingSubitem: item, count: columns,
      )
      group.interItemSpacing = .fixed(8)
      let section = NSCollectionLayoutSection(group: group)
      section.interGroupSpacing = 8
      section.contentInsets = .init(top: 16, leading: 16, bottom: 16, trailing: 16)
      return section
    }
    let collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
    collection.backgroundColor = .clear
    collection.alwaysBounceVertical = true
    collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "image")
    collection.dataSource = context.coordinator
    collection.delegate = context.coordinator
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectRange(_:)))
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    pan.isEnabled = isSelecting && interactionEnabled
    collection.addGestureRecognizer(pan)
    collection.panGestureRecognizer.require(toFail: pan)
    context.coordinator.collection = collection
    context.coordinator.selectionPan = pan
    return collection
  }

  func updateUIView(_ collection: UICollectionView, context: Context) {
    let previous = context.coordinator.parent
    context.coordinator.parent = self
    collection.isUserInteractionEnabled = interactionEnabled
    context.coordinator.selectionPan?.isEnabled = isSelecting && interactionEnabled
    if previous.images != images {
      context.coordinator.stopScrolling()
      collection.reloadData()
    } else {
      for index in collection.indexPathsForVisibleItems {
        let url = images[index.item].url
        if context.coordinator.displayedSelecting != isSelecting || context.coordinator.displayedSelection.contains(url) != selection.selectedURLs.contains(url),
           let cell = collection.cellForItem(at: index)
        {
          context.coordinator.configure(cell, at: index)
        }
      }
    }
    context.coordinator.displayedSelecting = isSelecting
    context.coordinator.displayedSelection = selection.selectedURLs
  }

  static func dismantleUIView(_: UICollectionView, coordinator: Coordinator) {
    coordinator.stopScrolling()
  }

  final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate, UIGestureRecognizerDelegate {
    var parent: TopicImageGrid
    weak var collection: UICollectionView?
    weak var selectionPan: UIPanGestureRecognizer?
    var displayedSelection = Set<URL>()
    var displayedSelecting = false
    private var displayLink: CADisplayLink?
    private var fingerInWindow = CGPoint.zero

    init(parent: TopicImageGrid) {
      self.parent = parent
    }

    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
      parent.images.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
      let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "image", for: indexPath)
      configure(cell, at: indexPath)
      return cell
    }

    func configure(_ cell: UICollectionViewCell, at index: IndexPath) {
      let image = parent.images[index.item]
      let isSelected = parent.selection.selectedURLs.contains(image.url)
      let isSelecting = parent.isSelecting
      cell.contentConfiguration = UIHostingConfiguration {
        TopicImageThumbnail(image: image, isSelecting: isSelecting, isSelected: isSelected)
          .accessibilityHidden(true)
      }.margins(.all, 0)
      cell.isAccessibilityElement = true
      cell.accessibilityIdentifier = "topic-image-\(index.item)"
      cell.accessibilityLabel = String(format: "Image %lld".localized, Int64(index.item + 1))
      cell.accessibilityTraits = isSelecting && isSelected ? [.button, .selected] : [.button]
      cell.accessibilityHint = isSelecting ? "Tap to select or deselect this image.".localized : "View full screen".localized
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
      collectionView.deselectItem(at: indexPath, animated: false)
      let url = parent.images[indexPath.item].url
      if parent.isSelecting {
        parent.selection.toggle(url)
      } else {
        parent.openImage(url)
      }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard parent.isSelecting, parent.interactionEnabled,
            let pan = gestureRecognizer as? UIPanGestureRecognizer, let collection
      else { return false }
      let velocity = pan.velocity(in: collection)
      let point = pan.location(in: collection)
      let translation = pan.translation(in: collection)
      let start = CGPoint(x: point.x - translation.x, y: point.y - translation.y)
      return abs(velocity.x) > abs(velocity.y) && collection.indexPathForItem(at: start) != nil
    }

    @objc func selectRange(_ pan: UIPanGestureRecognizer) {
      guard let collection else { return }
      fingerInWindow = pan.location(in: collection.window)
      switch pan.state {
      case .began:
        let point = pan.location(in: collection)
        let translation = pan.translation(in: collection)
        let start = CGPoint(x: point.x - translation.x, y: point.y - translation.y)
        guard let index = collection.indexPathForItem(at: start) else { return }
        parent.selection.beginDrag(at: parent.images[index.item].url, in: parent.images.map(\.url))
        updateRange()
        let target = ScrollTarget()
        target.coordinator = self
        let link = CADisplayLink(target: target, selector: #selector(ScrollTarget.step(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
      case .changed:
        updateRange()
      case .ended,
           .cancelled,
           .failed:
        stopScrolling()
        parent.selection.endDrag(cancelled: pan.state != .ended)
      default:
        break
      }
    }

    private func updateRange() {
      guard let collection, !parent.images.isEmpty else { return }
      let point = collection.convert(fingerInWindow, from: collection.window)
      let visiblePoint = CGPoint(
        x: min(max(point.x, collection.bounds.minX + 16), collection.bounds.maxX - 16),
        y: min(max(point.y, collection.bounds.minY + 1), collection.bounds.maxY - 1),
      )
      let attributes = collection.collectionViewLayout.layoutAttributesForElements(in: collection.bounds)
      let index = collection.indexPathForItem(at: visiblePoint) ?? attributes?.filter { $0.representedElementCategory == .cell }.min {
        hypot($0.center.x - visiblePoint.x, $0.center.y - visiblePoint.y) < hypot($1.center.x - visiblePoint.x, $1.center.y - visiblePoint.y)
      }?.indexPath
      guard let index else { return }
      var selection = parent.selection
      if selection.updateDrag(to: parent.images[index.item].url, in: parent.images.map(\.url)) {
        parent.selection = selection
      }
    }

    func scroll(_ elapsed: CFTimeInterval) {
      guard let collection else { return }
      let point = collection.convert(fingerInWindow, from: collection.window)
      let y = point.y - collection.bounds.minY
      let edge: CGFloat = 64
      let speed: CGFloat = if y < edge {
        -min(1, (edge - y) / edge) * 480
      } else if y > collection.bounds.height - edge {
        min(1, (y - collection.bounds.height + edge) / edge) * 480
      } else {
        0
      }
      guard speed != 0 else { return }
      let minimum = -collection.adjustedContentInset.top
      let maximum = max(minimum, collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom)
      let offset = min(maximum, max(minimum, collection.contentOffset.y + speed * min(elapsed, 1 / 15)))
      guard offset != collection.contentOffset.y else { return }
      collection.setContentOffset(CGPoint(x: collection.contentOffset.x, y: offset), animated: false)
      updateRange()
    }

    func stopScrolling() {
      displayLink?.invalidate()
      displayLink = nil
    }

    private final class ScrollTarget: NSObject {
      weak var coordinator: Coordinator?
      @objc func step(_ link: CADisplayLink) {
        coordinator?.scroll(link.targetTimestamp - link.timestamp)
      }
    }
  }
}

private struct TopicImageThumbnail: View {
  let image: TopicImage
  let isSelecting: Bool
  let isSelected: Bool

  var body: some View {
    Color(.secondarySystemGroupedBackground)
      .overlay {
        WebImage(url: image.url, context: [.imageThumbnailPixelSize: CGSize(width: 600, height: 600)]).resizable()
          .indicator(.activity)
          .scaledToFill()
      }
      .clipped()
      .overlay {
        if isSelecting, isSelected {
          Color.accentColor.opacity(0.2)
        }
      }
      .overlay(alignment: .bottomLeading) {
        Text("#\(image.floor)").font(.caption.monospacedDigit()).padding(5)
          .background(.regularMaterial, in: .capsule).padding(6)
      }
      .overlay(alignment: .bottomTrailing) {
        if isSelecting {
          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title2).symbolRenderingMode(.palette)
            .foregroundStyle(.white, isSelected ? Color.accentColor : .black.opacity(0.3))
            .padding(8)
        }
      }
      .clipShape(.rect(cornerRadius: 12))
  }
}
