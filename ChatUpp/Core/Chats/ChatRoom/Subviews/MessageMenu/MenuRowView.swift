//
//  MenuRowView.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/22/26.
//

import UIKit

// See FootNote.swift - [114]
final class MenuRowView: UIView
{
    static let iconSlot: CGFloat = 18.0
    var onRowTapped: (() -> Void)?

    private let option: MessageMenuOption
    private let highlightOverlay = UIView()

    init(option: MessageMenuOption, rowHeight: CGFloat, horizontalPadding: CGFloat, highlightInset: CGFloat)
    {
        self.option = option
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: rowHeight).isActive = true

        highlightOverlay.backgroundColor = .white
        highlightOverlay.alpha = 0
        highlightOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlightOverlay)

        let titleLabel = UILabel()
        titleLabel.text = option.title
        titleLabel.font = .systemFont(ofSize: 17)
        titleLabel.textColor = option.isDestructive ? .systemRed : .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        let iconView = UIImageView(image: option.image?.withConfiguration(
            UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)))
        iconView.tintColor = option.isDestructive ? .systemRed : .white
        // See FootNote.swift - [115]
        iconView.contentMode = .center
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: Self.iconSlot),
            iconView.heightAnchor.constraint(equalToConstant: Self.iconSlot),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10.5),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -horizontalPadding),

            highlightOverlay.leadingAnchor.constraint(equalTo: leadingAnchor, constant: highlightInset),
            highlightOverlay.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -highlightInset),
            highlightOverlay.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            highlightOverlay.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
        ])
    }

    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews()
    {
        super.layoutSubviews()
        highlightOverlay.layer.cornerRadius = highlightOverlay.bounds.height / 2
    }

    func setPressed(_ pressed: Bool)
    {
        UIView.animate(withDuration: 0.12)
        {
            self.highlightOverlay.alpha = pressed ? 0.1 : 0
        }
    }

    func performSelection()
    {
        option.action()
        onRowTapped?()
    }
}
