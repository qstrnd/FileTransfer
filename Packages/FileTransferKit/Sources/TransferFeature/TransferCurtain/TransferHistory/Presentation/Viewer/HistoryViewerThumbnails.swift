import Domain
import UIKit

/// Every item of a transfer: in a row under the open one, or in a grid.
final class HistoryViewerThumbnails: UICollectionView, UICollectionViewDataSource, UICollectionViewDelegate {
    enum Arrangement { case row, grid }

    static let rowItemSize = CGSize(width: 46, height: 54)
    static let rowSpacing: CGFloat = 6
    static let rowInset: CGFloat = 7

    var onSelect: ((Int) -> Void)?
    private let urls: [URL]
    private let gate: any HistoryThumbnailGate
    private let arrangement: Arrangement
    private var current: Int

    init(urls: [URL], current: Int, arrangement: Arrangement, gate: any HistoryThumbnailGate) {
        self.urls = urls
        self.current = current
        self.arrangement = arrangement
        self.gate = gate
        super.init(frame: .zero, collectionViewLayout: Self.layout(for: arrangement))
        backgroundColor = .clear
        showsHorizontalScrollIndicator = false
        register(HistoryViewerThumbnailCell.self, forCellWithReuseIdentifier: "item")
        dataSource = self
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The row's width when every item fits.
    static func rowWidth(itemCount: Int) -> CGFloat {
        CGFloat(itemCount) * (rowItemSize.width + rowSpacing) - rowSpacing + 2 * rowInset
    }

    private static func layout(for arrangement: Arrangement) -> UICollectionViewLayout {
        switch arrangement {
        case .row:
            let layout = UICollectionViewFlowLayout()
            layout.scrollDirection = .horizontal
            layout.itemSize = rowItemSize
            layout.minimumLineSpacing = rowSpacing
            layout.sectionInset = UIEdgeInsets(top: rowInset, left: rowInset, bottom: rowInset, right: rowInset)
            return layout
        case .grid:
            return UICollectionViewCompositionalLayout { _, environment in
                let width = environment.container.effectiveContentSize.width - 32
                let columns = max(3, Int(width / 150))
                let item = NSCollectionLayoutItem(layoutSize: .init(
                    widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .fractionalHeight(1)))
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: .init(widthDimension: .fractionalWidth(1),
                                      heightDimension: .fractionalWidth(1.15 / CGFloat(columns))),
                    repeatingSubitem: item, count: columns)
                group.interItemSpacing = .fixed(10)
                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 10
                section.contentInsets = .init(top: 12, leading: 16, bottom: 16, trailing: 16)
                return section
            }
        }
    }

    func show(current index: Int, animated: Bool) {
        current = index
        for path in indexPathsForVisibleItems {
            (cellForItem(at: path) as? HistoryViewerThumbnailCell)?.isCurrent = path.item == index
        }
        guard bounds.width > 0 else { return }
        scrollToItem(at: IndexPath(item: index, section: 0),
                     at: arrangement == .row ? .centeredHorizontally : .centeredVertically, animated: animated)
    }

    // MARK: - UICollectionView

    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { urls.count }

    func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = dequeueReusableCell(withReuseIdentifier: "item", for: path) as! HistoryViewerThumbnailCell
        cell.configure(with: urls[path.item], showsName: arrangement == .grid, gate: gate)
        cell.isCurrent = path.item == current
        return cell
    }

    func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
        deselectItem(at: path, animated: false)
        onSelect?(path.item)
    }
}
