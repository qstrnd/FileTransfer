import UIKit

/// "PDF", "PNG", … on a tinted glass capsule over a file's preview. Same type
/// size and height as the history's "Received"/"Sent" label, so the two read
/// as one family.
public final class FileTypeLabel: UIView {

    private let glassView = UIVisualEffectView()
    private let textLabel = UILabel()

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false

        glassView.cornerConfiguration = .capsule()
        glassView.frame = bounds
        glassView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glassView)

        textLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        textLabel.textAlignment = .center
        textLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        // Above the glass, not in its content view: over a dark picture the glass
        // switches its content to dark mode, which would put the pale dark-mode
        // text on the pale light-mode tint.
        addSubview(textLabel)
        NSLayoutConstraint.activate([
            textLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            textLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            textLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            textLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
        ])
    }

    public required init?(coder: NSCoder) { fatalError() }

    /// - Parameter ext: Uppercased file extension, or `folderFileType`; empty shows "FILE".
    public func configure(extension ext: String) {
        textLabel.text = switch ext {
        case "": String(localized: "FILE", comment: "Badge on a file without an extension")
        case .folderFileType: String(localized: "FOLDER", comment: "Badge on a folder")
        default: ext
        }
        textLabel.textColor = .fileTypeTint(for: ext)
        let glass = UIGlassEffect(style: .regular)
        glass.tintColor = .fileTypeGlass(for: ext)
        glassView.effect = glass
    }
}
