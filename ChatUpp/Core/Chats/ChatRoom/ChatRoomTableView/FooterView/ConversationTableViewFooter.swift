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
    
    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        setupFooterSection()
        setupDateLabel()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    /// The pill's visibility must be controlled on the CONTENT (the date
    /// label), never on the header view itself: UITableView's floating-header
    /// machinery (`_updateIsFloating...`) resets the header view's alpha to 1
    /// on every layout pass, silently discarding any opacity / alpha applied
    /// to the header (see `toggleSectionHeaderVisibility`).
    func setDatePillVisible(_ visible: Bool, animated: Bool)
    {
        if animated
        {
            /// an explicit UIView.animate animation is used here on purpose:
            /// implicit CATransaction-based animations get suppressed when the
            /// change happens inside UIKit's scroll-event transaction (delegate
            /// callbacks of an active scroll run with layer actions disabled),
            /// which collapsed the fade to an instant jump
            UIView.animate(withDuration: 0.35) {
                self.dateLabel.alpha = visible ? 1.0 : 0.0
            }
        }
        else
        {
            dateLabel.alpha = visible ? 1.0 : 0.0
        }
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
    
    /// Offsets the pill itself, never the header view: the table's header
    /// layout pass resets the header view's transform (like its alpha, see
    /// `setDatePillVisible`) on every pass, so gliding the header view
    /// snaps the pill to its resting spot - see FootNote.swift [30]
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
