//
//  UnseenMessagesBadge.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 11/21/24.
//

import UIKit

class UnseenMessagesBadge: UILabel
{
    private let padding: CGFloat = 5

    var unseenCount: Int = 0 {
        didSet {
            updateBadge()
        }
    }

    /// the pill height only depends on the font (`text height + padding`),
    /// so the corner radius is constant for a given font - applying it
    /// eagerly (at creation / on every update) keeps the very first frame
    /// pill shaped; a `layoutSubviews`-derived radius resolves after the
    /// first frame is already composited, which used to flash a squared
    /// badge on first reveal
    private var pillCornerRadius: CGFloat
    {
        let fontToMeasure = font ?? UIFont.systemFont(ofSize: 15)
        let textHeight = ("8" as NSString).size(withAttributes: [.font: fontToMeasure]).height
        return (textHeight + padding) / 2
    }

    override init(frame: CGRect)
    {
        super.init(frame: frame)
        clipsToBounds = true
        layer.masksToBounds = true
        layer.cornerRadius = pillCornerRadius
    }

    required init?(coder: NSCoder)
    {
        super.init(coder: coder)
        clipsToBounds = true
        layer.masksToBounds = true
        layer.cornerRadius = pillCornerRadius
    }

    override var intrinsicContentSize: CGSize
    {
        let textSize = super.intrinsicContentSize
        let height = textSize.height + padding
        let width = max(height, textSize.width + (padding * 2))

        return CGSize(width: width, height: height)
    }

    override func layoutSubviews()
    {
        super.layoutSubviews()
        layer.cornerRadius = pillCornerRadius
    }

    private func updateBadge()
    {
        guard unseenCount != 0 else {
            UIView.animate(withDuration: 0.3, delay: 0.0) { self.layer.opacity = 0.0 }
            return
        }

        self.text = "\(self.unseenCount)"
        self.invalidateIntrinsicContentSize()
        self.setNeedsLayout()
        self.layoutIfNeeded()

        layer.cornerRadius = pillCornerRadius

        UIView.animate(withDuration: 0.3, delay: 0.0) { self.layer.opacity = 1.0 }
    }
}
