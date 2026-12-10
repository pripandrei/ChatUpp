//
//  SkeletonPlaceholderCell.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/3/25.
//

import UIKit
import SkeletonView

/// Reusable placeholder row shown while data is loading (fresh-install chat
/// collection, search, etc.). Deliberately uses per-view skeletons on ordinary
/// cells instead of SkeletonView's table-level dummy data source, which
/// re-renders skeleton rows on app lifecycle passes (app switcher /
/// backgrounding) - the same issue documented in ChatRoomViewController
/// FootNote [17].
final class SkeletonPlaceholderCell: UITableViewCell
{
    /// `.regular` fits an 80pt row (chats list), `.compact` fits a 55pt row
    /// (search results)
    enum Style {
        case regular
        case compact
    }

    static let identifier = "SkeletonPlaceholderCell"

    private let avatarView = UIView()
    private let firstBar = UIView()
    private let secondBar = UIView()
    private let thirdBar = UIView()

    private var regularConstraints: [NSLayoutConstraint] = []
    private var compactConstraints: [NSLayoutConstraint] = []
    private var appliedStyle: Style?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?)
    {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        for placeholder in [avatarView, firstBar, secondBar, thirdBar] {
            placeholder.isSkeletonable = true
            placeholder.clipsToBounds = true
            placeholder.backgroundColor = ColorScheme.skeletonItemColor
            placeholder.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(placeholder)
        }
        regularConstraints = makeRegularConstraints()
        compactConstraints = makeCompactConstraints()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startSkeleton()
    {
        let placeholders = [avatarView, firstBar, secondBar, thirdBar]
        guard !placeholders.contains(where: { $0.sk.isSkeletonActive }) else { return }
        SkeletonAnimationAppearance.initiateSkeletonAnimation(for: avatarView, firstBar, secondBar, thirdBar)
    }

    func apply(style: Style)
    {
        guard appliedStyle != style else { return }
        appliedStyle = style

        NSLayoutConstraint.deactivate(regularConstraints + compactConstraints)
        switch style {
        case .regular:
            NSLayoutConstraint.activate(regularConstraints)
            avatarView.layer.cornerRadius = 30
            avatarView.skeletonCornerRadius = 30
            firstBar.layer.cornerRadius = 7
            secondBar.layer.cornerRadius = 6
            thirdBar.layer.cornerRadius = 6
        case .compact:
            NSLayoutConstraint.activate(compactConstraints)
            avatarView.layer.cornerRadius = 17
            avatarView.skeletonCornerRadius = 17
            firstBar.layer.cornerRadius = 5
            secondBar.layer.cornerRadius = 4
            thirdBar.layer.cornerRadius = 4
        }
    }

    static func register(in tableView: UITableView)
    {
        tableView.register(SkeletonPlaceholderCell.self, forCellReuseIdentifier: identifier)
    }

    static func dequeue(from tableView: UITableView, for indexPath: IndexPath, style: Style = .regular) -> UITableViewCell
    {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: identifier, for: indexPath) as? SkeletonPlaceholderCell else {
            fatalError("Unable to dequeue \(identifier)")
        }
        cell.apply(style: style)
        cell.startSkeleton()
        return cell
    }

    /// Enough rows for the skeleton to cover the whole visible table area
    static func rowCount(fillingHeightOf tableView: UITableView, rowHeight: CGFloat) -> Int
    {
        guard rowHeight > 0, tableView.bounds.height > 0 else { return 8 }
        return Int(ceil(tableView.bounds.height / rowHeight)) + 1
    }

    private func makeRegularConstraints() -> [NSLayoutConstraint]
    {
        return [
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            avatarView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 60),
            avatarView.heightAnchor.constraint(equalToConstant: 60),

            firstBar.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 16),
            firstBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            firstBar.heightAnchor.constraint(equalToConstant: 14),
            firstBar.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.4),

            secondBar.leadingAnchor.constraint(equalTo: firstBar.leadingAnchor),
            secondBar.topAnchor.constraint(equalTo: firstBar.bottomAnchor, constant: 12),
            secondBar.heightAnchor.constraint(equalToConstant: 12),
            secondBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            thirdBar.leadingAnchor.constraint(equalTo: firstBar.leadingAnchor),
            thirdBar.topAnchor.constraint(equalTo: secondBar.bottomAnchor, constant: 10),
            thirdBar.heightAnchor.constraint(equalToConstant: 12),
            thirdBar.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.3)
        ]
    }

    private func makeCompactConstraints() -> [NSLayoutConstraint]
    {
        return [
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            avatarView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 34),
            avatarView.heightAnchor.constraint(equalToConstant: 34),

            firstBar.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            firstBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            firstBar.heightAnchor.constraint(equalToConstant: 10),
            firstBar.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.4),

            secondBar.leadingAnchor.constraint(equalTo: firstBar.leadingAnchor),
            secondBar.topAnchor.constraint(equalTo: firstBar.bottomAnchor, constant: 8),
            secondBar.heightAnchor.constraint(equalToConstant: 8),
            secondBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            thirdBar.leadingAnchor.constraint(equalTo: firstBar.leadingAnchor),
            thirdBar.topAnchor.constraint(equalTo: secondBar.bottomAnchor, constant: 8),
            thirdBar.heightAnchor.constraint(equalToConstant: 8),
            thirdBar.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.3)
        ]
    }
}
