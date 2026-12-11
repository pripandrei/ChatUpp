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
    /// true while the pill is fading in as part of a message insertion:
    /// external visibility reconciles (`willDisplayHeaderView`,
    /// `toggleSectionHeaderVisibility`) must not override the fade -
    /// they run during the insertion animation's layout passes and
    /// would snap the pill straight to its resting alpha
    private var isInsertionFadeInProgress = false
    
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
        guard !isInsertionFadeInProgress else { return }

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
    
    /// starts the insertion fade-in: the pill goes fully transparent and
    /// ignores visibility reconciles until the fade lands
    func beginInsertionFadeIn()
    {
        isInsertionFadeInProgress = true
        dateLabel.layer.removeAllAnimations()
        dateLabel.alpha = 0
    }

    /// fades the pill from transparent to full opacity - the date
    /// counterpart of the inserted cell's fade-in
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

    /// ends a pending insertion fade at full opacity (the insertion
    /// animation finished or was interrupted) - no-op once the fade
    /// has landed or the view was reused for another section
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
