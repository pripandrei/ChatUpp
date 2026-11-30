//
//  MessageMenuCardView.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/22/26.
//

import UIKit

/// A static re-creation of the system context-menu card: a frosted, blurred,
/// rounded bar of rows (each with a leading symbol and a title), separated
/// by hairlines between row groups. Rows run their action and then notify
/// the owner so the overlay can be dismissed.
///
/// On iOS 26+ the card is real Liquid Glass (`UIGlassEffect`) with
/// `isInteractive` on, so the glass responds to touches (press / bend) -
/// which requires the rows to live inside the effect view's `contentView`,
/// the only hierarchy through which the glass receives touch events.
final class MessageMenuCardView: UIView
{
    static let rowHeight: CGFloat = 45.6
    static let cornerRadius: CGFloat = 26.0
    private static let separatorHeight: CGFloat = 0.5
    /// Space above the first and below the last row inside the card.
    private static let verticalPadding: CGFloat = 9
    /// Leading/trailing inset. Geometric equality with the top/bottom gap
    /// (verticalPadding + (rowHeight - iconSlot) / 2 = 22.8) still reads
    /// optically short, because SF Symbol glyphs and text caps don't fill
    /// their layout boxes - so this is tuned by eye instead.
    private static let horizontalPadding: CGFloat = 27.8
    /// min / max card width the title measurement can land between
    static let minimalWidth: CGFloat = 230.0

    /// Invoked every time one of the rows completes its action; the
    /// presenter uses it to dismiss the overlay.
    var onSelectionHandled: (() -> Void)?

    private let optionGroups: [[MessageMenuOption]]
    private let rowsStack = UIStackView()
    private var rows: [MenuRowView] = []
    /// The row currently highlighted by the finger while it slides across
    /// the rows; on lift, this row's selection is performed.
    private var pressedRow: MenuRowView?

    private lazy var selectionTracker: UILongPressGestureRecognizer =
    {
        let tracker = UILongPressGestureRecognizer(target: self,
                                                   action: #selector(handleSelectionTracker(_:)))
        tracker.minimumPressDuration = 0.01
        /// touches keep flowing into the glass hierarchy while the finger
        /// presses / slides, so interactive Liquid Glass underneath can keep
        /// reacting; the rows are plain views and do nothing on their own
        tracker.cancelsTouchesInView = false
        return tracker
    }()

    convenience init(frame: CGRect, optionGroups: [[MessageMenuOption]])
    {
        self.init(optionGroups: optionGroups)
        self.frame = frame
    }

    init(optionGroups: [[MessageMenuOption]])
    {
        self.optionGroups = optionGroups
        super.init(frame: .zero)
        backgroundColor = .clear
        setupShadow()
        setupContent()
        addGestureRecognizer(selectionTracker)
    }

    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    /// The size the card needs for its rows: width comes from the widest
    /// title (clamped to look like the system card), height from the rows
    /// and the separators between groups.
    static func preferredSize(for optionGroups: [[MessageMenuOption]]) -> CGSize
    {
        let font = UIFont.systemFont(ofSize: 17)

        var rowCount = 0
        var maxTitleWidth: CGFloat = 0
        for group in optionGroups
        {
            rowCount += group.count
            for option in group
            {
                let titleWidth = (option.title as NSString)
                    .size(withAttributes: [.font: font]).width
                maxTitleWidth = max(maxTitleWidth, ceil(titleWidth))
            }
        }

        // horizontal padding + icon slot + gap + title + horizontal padding
        let contentWidth = Self.horizontalPadding + MenuRowView.iconSlot + 10.5 + maxTitleWidth
            + Self.horizontalPadding
        let width = min(240.0, max(Self.minimalWidth, contentWidth))
        let height = CGFloat(rowCount) * rowHeight
            + CGFloat(max(optionGroups.count - 1, 0)) * separatorHeight
            + 2 * Self.verticalPadding
        return CGSize(width: width, height: height)
    }

    // MARK: Private setup

    private func setupShadow()
    {
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowOffset = CGSize(width: 0, height: 8)
        layer.shadowRadius = 24
    }

    /// Liquid Glass on iOS 26+, frosted material below. Both branches keep
    /// the card translucent so the blurred room shows through, in the same
    /// tone as the preview's backdrop blur
    /// (`MessageMenuPresenter` entrance, `.systemUltraThinMaterialDark`).
    static func menuEffect() -> UIVisualEffect
    {
        if #available(iOS 26.0, *)
        {
            /// Untinted glass keeps the material's own depth: filling it dark
            /// turns the card into a flat opaque surface, which reads heavier
            /// than the frosted backdrop next to it.
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            return glass
        }
        return UIBlurEffect(style: .systemUltraThinMaterialDark)
    }

    private func setupContent()
    {
        let effectView = UIVisualEffectView(effect: Self.menuEffect())
        effectView.layer.cornerRadius = Self.cornerRadius
        effectView.layer.masksToBounds = true
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)

        /// Rows live inside the effect view's `contentView` (UIKit's
        /// sanctioned hierarchy) so that interactive glass - and the blurred
        /// material alike - remain the touch-owning visual layer underneath
        /// the rows. No extra tint layer: the card shows the frosted
        /// material only, same translucency as the backdrop blur.
        let rowsStack = self.rowsStack
        rowsStack.axis = .vertical
        rowsStack.alignment = .fill
        rowsStack.distribution = .fill
        rowsStack.layer.cornerRadius = Self.cornerRadius
        rowsStack.layer.masksToBounds = true
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        effectView.contentView.addSubview(rowsStack)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            rowsStack.leadingAnchor.constraint(equalTo: effectView.contentView.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: effectView.contentView.trailingAnchor),
            rowsStack.topAnchor.constraint(equalTo: effectView.contentView.topAnchor,
                                           constant: Self.verticalPadding),
            rowsStack.bottomAnchor.constraint(equalTo: effectView.contentView.bottomAnchor,
                                              constant: -Self.verticalPadding),
        ])

        for (groupIndex, group) in optionGroups.enumerated()
        {
            if groupIndex > 0
            {
                rowsStack.addArrangedSubview(makeSeparatorView())
            }
            for option in group
            {
                let row = MenuRowView(option: option,
                                      rowHeight: Self.rowHeight,
                                      horizontalPadding: Self.horizontalPadding,
                                      highlightInset: Self.verticalPadding + 1)
                row.onRowTapped = { [weak self] in
                    guard let self else { return }
                    self.onSelectionHandled?()
                }
                rows.append(row)
                rowsStack.addArrangedSubview(row)
            }
        }
    }

    // MARK: Drag-select tracking

    /// While the finger is pressed the selection follows it across the rows
    /// (system context-menu behavior): highlight switches on slide, clears
    /// when the finger leaves the rows, and the row under the finger on lift
    /// runs its action.
    @objc private func handleSelectionTracker(_ tracker: UILongPressGestureRecognizer)
    {
        let locationInCard = tracker.location(in: self)

        switch tracker.state
        {
        case .began, .changed:
            setPressedRow(rowAtPoint(locationInCard))
        case .ended:
            let selectedRow = pressedRow
            setPressedRow(nil)
            selectedRow?.performSelection()
        case .cancelled, .failed:
            setPressedRow(nil)
        default:
            break
        }
    }

    private func rowAtPoint(_ pointInCard: CGPoint) -> MenuRowView?
    {
        let pointInStack = rowsStack.convert(pointInCard, from: self)
        return rows.first { $0.frame.contains(pointInStack) }
    }

    private func setPressedRow(_ row: MenuRowView?)
    {
        guard row !== pressedRow else { return }
        pressedRow?.setPressed(false)
        pressedRow = row
        pressedRow?.setPressed(true)
    }

    private func makeSeparatorView() -> UIView
    {
        let separator = UIView()
        separator.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: Self.separatorHeight).isActive = true
        return separator
    }
}
