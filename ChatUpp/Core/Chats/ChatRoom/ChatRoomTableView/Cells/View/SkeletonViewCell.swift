//
//  SkeletonViewCell.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 6/7/25.
//

import UIKit
import SkeletonView

//MARK: - Skeleton cell
class SkeletonViewCell: UITableViewCell
{
    let customSkeletonView: UIView = {
        let skeletonView = UIView()
        skeletonView.translatesAutoresizingMaskIntoConstraints = false
        skeletonView.isSkeletonable = true
        skeletonView.skeletonCornerRadius = 15
        return skeletonView
    }()
    
    private var barWidthConstraint: NSLayoutConstraint?
    
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        backgroundColor = .clear
        setupCustomSkeletonView()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupCustomSkeletonView()
    {
        contentView.addSubview(customSkeletonView)
        
        let widthConstraint = customSkeletonView.widthAnchor.constraint(equalToConstant: 150)
        
        NSLayoutConstraint.activate([
            customSkeletonView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            widthConstraint,
            customSkeletonView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            customSkeletonView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5)
        ])
        self.barWidthConstraint = widthConstraint
    }
    
    // See FootNote.swift - [91]
    func setSkeletonBarWidth(forRow row: Int, seed: Int)
    {
        let spread = 270 - 120 + 1
        let hash = (row + seed) * 48_271 % spread
        let width = CGFloat(120 + hash)
        
        // See FootNote.swift - [92]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        barWidthConstraint?.constant = width
        CATransaction.commit()
    }
    
    func showBarSkeleton()
    {
        SkeletonAnimationAppearance.initiateSkeletonAnimation(for: customSkeletonView)
    }
}
