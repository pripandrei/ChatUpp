//
//  ConversationTableViewHeader.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 5/13/24.
//

import UIKit

//MARK: - Conversation Section header

final class SectionDateHeaderView: UITableViewHeaderFooterView
{
    private var dateLabel: DateFooterLabel!
    // See FootNote.swift - [30]
    private var isInsertionFadeInProgress = false
    
    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        setupFooterSection()
        setupDateLabel()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // See FootNote.swift - [30]
    func setDatePillVisible(_ visible: Bool, animated: Bool)
    {
        guard !isInsertionFadeInProgress else { return }

        if animated
        {
            // See FootNote.swift - [103]
            UIView.animate(withDuration: 0.35) {
                self.dateLabel.alpha = visible ? 1.0 : 0.0
            }
        }
        else
        {
            dateLabel.alpha = visible ? 1.0 : 0.0
        }
    }
    
    func beginInsertionFadeIn()
    {
        isInsertionFadeInProgress = true
        dateLabel.layer.removeAllAnimations()
        dateLabel.alpha = 0
    }

    func animateInsertionFadeIn(duration: TimeInterval = 0.3, delay: TimeInterval = 0)
    {
        guard isInsertionFadeInProgress else { return }
        UIView.animate(withDuration: duration,
                       delay: delay,
                       options: [.beginFromCurrentState])
        {
            self.dateLabel.alpha = 1
        } completion: { [weak self] _ in
            guard let self,
                  self.isInsertionFadeInProgress else { return }
            self.isInsertionFadeInProgress = false
            self.dateLabel.alpha = 1
        }
    }

    func cancelInsertionFadeIn()
    {
        guard isInsertionFadeInProgress else { return }
        isInsertionFadeInProgress = false
        dateLabel.layer.removeAllAnimations()
        dateLabel.alpha = 1
    }

    override func prepareForReuse()
    {
        super.prepareForReuse()
        isInsertionFadeInProgress = false
        dateLabel.layer.removeAllAnimations()
        dateLabel.alpha = 1
    }

    private func setupFooterSection() {
        self.backgroundConfiguration = .clear()
    }
    
    private func setupDateLabel() 
    {
        dateLabel = DateFooterLabel()
        contentView.addSubview(dateLabel)
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        
        dateLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor).isActive = true
        dateLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor).isActive = true
    }
    
    // See FootNote.swift - [30]
    func setDateLabelVerticalOffset(_ offset: CGFloat)
    {
        dateLabel.transform = CGAffineTransform(translationX: 0, y: offset)
    }

    func setDate(dateText: String)
    {
        dateLabel.text = dateText
    }
    
}

extension SectionDateHeaderView 
{
    private class DateFooterLabel: UILabel
    {
        override init(frame: CGRect) 
        {
            super.init(frame: frame)
            backgroundColor = ColorScheme.footerSectionBackgroundColor
            textColor = .white
            textAlignment = .center
            translatesAutoresizingMaskIntoConstraints = false
            font = UIFont.boldSystemFont(ofSize: 13)
        }

        required init?(coder aDecoder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override var intrinsicContentSize: CGSize 
        {
            let originalContentSize = super.intrinsicContentSize
            let height = originalContentSize.height + 8
            layer.cornerRadius = height / 2
            layer.masksToBounds = true
            return CGSize(width: originalContentSize.width + 15, height: height)
        }
    }
}
