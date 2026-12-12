//
//  MessageMenuCardView.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/22/26.
//

import UIKit

final class MessageMenuCardView: UIView
{
    static let rowHeight: CGFloat = 45.6
    static let cornerRadius: CGFloat = 26.0
    private static let separatorHeight: CGFloat = 0.5
    private static let verticalPadding: CGFloat = 9
    // See FootNote.swift - [116]
    private static let horizontalPadding: CGFloat = 27.8
    static let minimalWidth: CGFloat = 230.0

    var onSelectionHandled: (() -> Void)?

    private let optionGroups: [[MessageMenuOption]]
    private let rowsStack = UIStackView()
    private var rows: [MenuRowView] = []
    private var pressedRow: MenuRowView?

    private lazy var selectionTracker: UILongPressGestureRecognizer =
    {
        let tracker = UILongPressGestureRecognizer(target: self,
                                                   action: #selector(handleSelectionTracker(_:)))
        tracker.minimumPressDuration = 0.01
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

    static func menuEffect() -> UIVisualEffect
    {
        if #available(iOS 26.0, *)
        {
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

        // See FootNote.swift - [117]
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
