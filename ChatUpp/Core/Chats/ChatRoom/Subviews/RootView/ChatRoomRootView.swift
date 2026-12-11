//
//  ConversationViewControllerUI.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 11/4/23.
//

import Foundation
import UIKit
import SkeletonView
import YYText
import NVActivityIndicatorView
import Combine
import SwiftUI

final class ChatRoomRootView: UIView
{
    let contentOffsetSubject: PassthroughSubject = PassthroughSubject<Void, Never>()
    let cancelRecordingSubject: PassthroughSubject = PassthroughSubject<Void, Never>()
    
    private var sendMessageButtonPropertyAnimator: UIViewPropertyAnimator?
    
    private let inputBarViewsTopConstraintConstant: CGFloat = 7.0
    private let inputBarButtonsSize: CGFloat = 39.6
    
    private(set) var inputBarHeader          : InputBarHeaderView?
    private(set) var inputBarBottomConstraint: NSLayoutConstraint!
    private(set) var textViewHeightConstraint: NSLayoutConstraint!
    private(set) var inputBarStackView: UIStackView!
    private(set) var inputBarStackLeadingConstraint: NSLayoutConstraint!
    private(set) var actionButtonsContainer: UIView!
    private var greetingViewCenterYConstraint: NSLayoutConstraint?
    private var cancelButtonCenterXConstraint: NSLayoutConstraint?
    private(set) var stickerCollectionViewTopConstraint: NSLayoutConstraint?

    private(set) var stickerCollectionView: StickersPackCollectionView?

    /// Dismissed panels kept alive off-hierarchy until the table scroll
    /// settles (see `removeStickerView`); released in bulk at idle
    private var retiredStickerPanels: [StickersPackCollectionView] = []

    /// Translucent smoke gradient anchored to the input bar (see
    /// `setupBottomTransitionGlow`): transparent just above the bar,
    /// deepening to a see-through black haze below it - never opaque, so
    /// messages show through dimmed. Faded in while the keyboard / panel
    /// is up or animating, fully transparent at rest.
    private let bottomTransitionGlowView = UIView()
    private let bottomTransitionGlowLayer: CAGradientLayer = {
        let layer = CAGradientLayer()
        layer.colors = [UIColor.black.withAlphaComponent(0).cgColor,
                        UIColor.black.withAlphaComponent(0.40).cgColor,
                        UIColor.black.withAlphaComponent(0.68).cgColor,
                        UIColor.black.withAlphaComponent(0.78).cgColor]
        layer.locations = [0, 0.15, 0.4, 1]
        return layer
    }()
    private var textViewTrailingItem: UIButton!
    private var textViewTrailingItemView: UIView!
    private var textViewTrailingItemHeightConstraint: NSLayoutConstraint?
    let trailingItemState = TrailingItemState()
    private(set) var greetingView: GreetingView?
    
    private var recordingTimer: Timer?
    private var recCounterLabel: UILabel?
    private var recRedDotView: UIView?
    private var recLabelsStackView: UIStackView?
    private(set) var cancelRecButton: UIButton?
    
    private(set) var inputBarContainer: InputBarContainer = InputBarContainer()
    
    /// Liquid glass backing for `messageTextView` on iOS 26+ (nil on older OS).
    private(set) var textViewGlassBackground: UIVisualEffectView?
    
    private(set) var unseenMessagesBadge = {
        let badge = UnseenMessagesBadge()
        
        badge.backgroundColor = ColorScheme.unseenMessagesBadgeBackgroundColor
        badge.font = UIFont.systemFont(ofSize: 15)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.translatesAutoresizingMaskIntoConstraints = false
        
        return badge
    }()
    
    /// Conversation table view
    lazy private(set) var tableView: UITableView = {
        
        // Bottom of table view has padding due to navigation controller
        let tableView                           = UITableView()
        tableView.backgroundColor               = ColorScheme.appBackgroundColor
        tableView.contentInset                  = UIEdgeInsets(top: 0, left: 0, bottom: 85, right: 0)
        tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: 85, right: 0)
        tableView.separatorStyle                = .none
        tableView.sectionHeaderTopPadding       = 0
        
        /// on iOS 26 scroll views underneath a bar automatically get a soft
        /// "scroll edge effect" that dims the content right below the nav
        /// bar - it sits in the same slot as the date pill header and reads
        /// as a leftover glow/shadow behind the hidden header, so it is
        /// turned off here
        if #available(iOS 26.0, *) {
            tableView.topEdgeEffect.isHidden = true
        }
        
        // for skeleton animation
        tableView.estimatedRowHeight            = UITableView.automaticDimension
        tableView.rowHeight                     = UITableView.automaticDimension
        tableView.isSkeletonable                = true
        tableView.indicatorStyle                = .white
        
        tableView.backgroundView = createBackgroundView()
        createBackgroundBlurEffect(for: tableView.backgroundView!)
        
        registerCells(for: tableView)
        
        return tableView
    }()

    private(set) lazy var messageTextView: MessageTextView = {
        let messageTextView = MessageTextView()
        
        messageTextView.layer.cornerRadius                        = 15
        messageTextView.font                                      = UIFont(name: "HelveticaNeue", size: 17)

        /// symmetric vertical insets center a single line of text vertically
        /// and make the 1-line `sizeThatFits` height equal the height
        /// constraint, so collapsing back to one line restores the
        /// original height instead of shrinking below it
        let verticalInset = (inputBarButtonsSize - (messageTextView.font?.lineHeight ?? 0)) / 2
        messageTextView.textContainerInset                        = .init(top: verticalInset,
                                                                          left: 7,
                                                                          bottom: verticalInset,
                                                                          right: 50)
        messageTextView.textColor                                 = ColorScheme.textFieldTextColor
        messageTextView.isScrollEnabled                           = true
        messageTextView.textContainer.maximumNumberOfLines        = 0
        messageTextView.translatesAutoresizingMaskIntoConstraints = false
        messageTextView.keyboardAppearance = .dark

        if #available(iOS 26.0, *) {
            /// on iOS 26+ the text view sits on a liquid glass backing view
            /// (see `textViewGlassBackground`), so it stays transparent
            messageTextView.backgroundColor = .clear
        } else {
            messageTextView.backgroundColor = ColorScheme.messageTextFieldBackgroundColor
            messageTextView.layer.borderWidth = 0.4
            messageTextView.layer.borderColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1).cgColor
        }
        
        return messageTextView
    }()
    
    lazy private(set) var sendMessageButton: UIButton = {
        let sendMessageButton = UIButton()
        if #available(iOS 26.0, *) {
            /// liquid glass style on iOS 26+; the glass fill is tinted by
            /// the button's own tintColor, content stays white
            sendMessageButton.configuration                  = .prominentGlass()
            sendMessageButton.configuration?.image           = UIImage(systemName: "arrow.up")
            /// semi-transparent tint so the glass material still shows
            /// through - with an opaque color the button renders flat, while
            /// a translucent tint keeps the lensing, rim highlight and shadow
            sendMessageButton.tintColor                      = ColorScheme.sendMessageButtonBackgroundColor.withAlphaComponent(0.65)
            sendMessageButton.configuration?.baseForegroundColor = .white
            sendMessageButton.configuration?.cornerStyle     = .capsule
        } else {
            sendMessageButton.configuration                  = .filled()
            sendMessageButton.configuration?.image           = UIImage(systemName: "arrow.up")
            sendMessageButton.configuration?.baseBackgroundColor = ColorScheme.sendMessageButtonBackgroundColor
        }
        if #available(iOS 26.0, *) {} else {
            sendMessageButton.clipsToBounds = true
        }
        sendMessageButton.isHidden                                  = true
        sendMessageButton.translatesAutoresizingMaskIntoConstraints = false
        return sendMessageButton
    }()
    
    lazy private(set) var voiceRecButton: UIButton = {
        let button = UIButton(type: .custom)

        // Resize custom image
        let originalImage = UIImage(named: "microphone_for_inputbar")
        let imageSize = inputBarButtonsSize - 12
        let targetSize = CGSize(width: imageSize, height: imageSize)
        let resizedImage = originalImage?.resize(to: targetSize)

        if #available(iOS 26.0, *) {
            /// liquid glass style on iOS 26+
            var config = UIButton.Configuration.glass()
            config.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            config.baseForegroundColor   = .systemGray
            config.cornerStyle           = .capsule
            button.configuration         = config
        } else {
            var config = UIButton.Configuration.bordered()

            config.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            config.baseForegroundColor   = .systemGray
            config.baseBackgroundColor   = ColorScheme.messageTextFieldBackgroundColor

            config.background.strokeColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1)
            config.background.strokeWidth = 0.5
            config.background.cornerRadius = inputBarButtonsSize / 2

            button.configuration = config
        }

        button.adjustsImageSizeForAccessibilityContentSizeCategory = false
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()
    
    lazy private(set) var addPictureButton: UIButton = {
        let button = UIButton(type: .custom)

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)

        if #available(iOS 26.0, *) {
            /// liquid glass style on iOS 26+
            var config = UIButton.Configuration.glass()
            config.image                 = UIImage(systemName: "plus")?.withConfiguration(symbolConfig)
            config.baseForegroundColor   = .systemGray
            config.cornerStyle           = .capsule
            button.configuration         = config
        } else {
            var config = UIButton.Configuration.bordered()

            config.image                      = UIImage(systemName: "plus")?.withConfiguration(symbolConfig)
            button.clipsToBounds              = true

            config.background.strokeColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1)
            config.background.strokeWidth = 0.5
            config.background.cornerRadius = inputBarButtonsSize / 2

            config.baseForegroundColor = .systemGray
            config.baseBackgroundColor = ColorScheme.messageTextFieldBackgroundColor

            button.configuration = config
        }

        button.translatesAutoresizingMaskIntoConstraints = false
        button.adjustsImageSizeForAccessibilityContentSizeCategory = false

        return button
    }()
    
    private(set) var sendEditMessageButton: UIButton = {
        let sendEditMessageButton = UIButton()
        if #available(iOS 26.0, *) {
            /// liquid glass style on iOS 26+; the glass fill is tinted by
            /// the button's own tintColor, content stays white
            sendEditMessageButton.configuration                  = .prominentGlass()
            sendEditMessageButton.configuration?.image           = UIImage(systemName: "checkmark")
            /// semi-transparent tint so the glass material still shows
            /// through - with an opaque color the button renders flat, while
            /// a translucent tint keeps the lensing, rim highlight and shadow
            sendEditMessageButton.tintColor                      = ColorScheme.sendMessageButtonBackgroundColor.withAlphaComponent(0.65)
            sendEditMessageButton.configuration?.baseForegroundColor = .white
            sendEditMessageButton.configuration?.cornerStyle     = .capsule
        } else {
            sendEditMessageButton.configuration                  = .filled()
            sendEditMessageButton.configuration?.image           = UIImage(systemName: "checkmark")
            sendEditMessageButton.configuration?.baseBackgroundColor = ColorScheme.sendMessageButtonBackgroundColor
        }
//        sendEditMessageButton.layer.cornerRadius                        = sendEditMessageButton.frame.size.width / 2.0
        if #available(iOS 26.0, *) {} else {
            sendEditMessageButton.clipsToBounds = true
        }
        sendEditMessageButton.isHidden                                  = true
        sendEditMessageButton.translatesAutoresizingMaskIntoConstraints = false
        sendEditMessageButton.adjustsImageSizeForAccessibilityContentSizeCategory = false 
        
        return sendEditMessageButton
    }()
    
    lazy private(set) var scrollBadgeButton: UIButton = {
        let scrollToBottomBtn = UIButton(type: .custom)

        let image = UIImage(named: "angle-arrow-down")
        let imageSize = inputBarButtonsSize - 20
        let targetSize = CGSize(width: imageSize, height: imageSize)
        let resizedImage = image?.resize(to: targetSize)

        if #available(iOS 26.0, *) {
            /// liquid glass style on iOS 26+
            scrollToBottomBtn.configuration = .glass()
            scrollToBottomBtn.configuration?.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            scrollToBottomBtn.configuration?.baseForegroundColor   = .systemGray
            scrollToBottomBtn.configuration?.cornerStyle           = .capsule
        } else {
            scrollToBottomBtn.configuration  = .bordered()

            scrollToBottomBtn.configuration?.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            scrollToBottomBtn.configuration?.background.strokeColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1)
            scrollToBottomBtn.configuration?.background.strokeWidth = 0.5
            scrollToBottomBtn.configuration?.background.cornerRadius = inputBarButtonsSize / 2
            scrollToBottomBtn.configuration?.baseForegroundColor   = .systemGray
            scrollToBottomBtn.configuration?.baseBackgroundColor   = ColorScheme.messageTextFieldBackgroundColor
        }

        scrollToBottomBtn.translatesAutoresizingMaskIntoConstraints = false

//        scrollToBottomBtn.configuration?.contentInsets = .init(top: 5, leading: 5, bottom: 5, trailing: 5)
        /// glass effects never render under layer opacity < 1, so the
        /// button's visibility is managed with `isHidden` instead
        scrollToBottomBtn.isHidden = true
        scrollToBottomBtn.adjustsImageSizeForAccessibilityContentSizeCategory = false

        return scrollToBottomBtn
    }()
    
    private lazy var scrollBadgeLoadingIndicator: UIActivityIndicatorView = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.hidesWhenStopped = true
        spinner.color = .systemGray
        spinner.translatesAutoresizingMaskIntoConstraints = false
        return spinner
    }()

    private var scrollBadgeArrowImage: UIImage?

    /// swaps the scroll-to-bottom chevron for a loading spinner while the
    /// "jump to newest" catch-up fetch is running (animated both ways)
    func setScrollBadgeLoading(_ isLoading: Bool)
    {
        let button = scrollBadgeButton

        if scrollBadgeLoadingIndicator.superview == nil
        {
            button.addSubview(scrollBadgeLoadingIndicator)
            NSLayoutConstraint.activate([
                scrollBadgeLoadingIndicator.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                scrollBadgeLoadingIndicator.centerYAnchor.constraint(equalTo: button.centerYAnchor)
            ])
        }

        if isLoading
        {
            scrollBadgeLoadingIndicator.startAnimating()
        } else {
            scrollBadgeLoadingIndicator.stopAnimating()
        }

        UIView.transition(with: button,
                          duration: 0.25,
                          options: [.transitionCrossDissolve])
        {
            if isLoading
            {
                self.scrollBadgeArrowImage = button.configuration?.image
                button.configuration?.image = nil
            } else {
                button.configuration?.image = self.scrollBadgeArrowImage
            }
        }
    }

    private(set) lazy var joinChatRoomButton: UIButton = {
        let joinButton = UIButton()
        joinButton.configuration                             = .plain()
        joinButton.configuration?.title                      = "Join"
        joinButton.configuration?.baseForegroundColor        = ColorScheme.actionButtonsTintColor
        joinButton.translatesAutoresizingMaskIntoConstraints = false
        
        var attributedTitle = AttributedString("Join")
        attributedTitle.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        joinButton.configuration?.attributedTitle = attributedTitle
        
        return joinButton
    }()
  
    private(set) lazy var joinActivityIndicator: NVActivityIndicatorView = {
        let activityIndicator = NVActivityIndicatorView(frame: CGRect(x: 0, y: 0, width: 40, height: 40), type: .circleStrokeSpin, color: .link, padding: 2)
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        return activityIndicator
    }()
    
    private func setupScrollToBottomBtn() {
        addSubview(scrollBadgeButton)
        
        scrollToBottomBtnBottomConstraint          = scrollBadgeButton.bottomAnchor.constraint(equalTo: inputBarContainer.topAnchor, constant: -10)
        scrollToBottomBtnBottomConstraint.isActive = true

        scrollBadgeButton.centerXAnchor.constraint(equalTo: actionButtonsContainer.centerXAnchor).isActive = true
        scrollBadgeButton.heightAnchor.constraint(equalToConstant: inputBarButtonsSize).isActive                                        = true
        scrollBadgeButton.widthAnchor.constraint(equalToConstant: inputBarButtonsSize).isActive                                         = true
    }
    var scrollToBottomBtnBottomConstraint: NSLayoutConstraint!

    /// Called whenever the reply/edit input-bar header appears or disappears,
    /// so the owner can re-compute the table's bottom inset.
    var onInputBarHeaderHeightChange: (() -> Void)?

    // MARK: - LIFECYCLE
    
    let backgroungImage: UIImage
    
    init(backgroundImage: UIImage)
    {
        self.backgroungImage = backgroundImage
        /// start with a real-sized frame: `setInputBarParametersVisibility` forces a
        /// layout pass from `viewDidLoad` (before the view is sized by the navigation
        /// stack), and a zero-width frame makes the greeting / input bar insets
        /// unsatisfiable (Auto Layout "Unable to simultaneously satisfy" warnings)
        super.init(frame: UIScreen.main.bounds)
        setupLayout()
    }
    
//    override init(frame: CGRect)
//    {
//        super.init(frame: frame)
//        setupLayout()
//    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews()
    {
        super.layoutSubviews()

        bottomTransitionGlowLayer.frame = bottomTransitionGlowView.bounds

        /// on iOS 26+ the glass buttons manage their own capsule shape -
        /// a manual layer.cornerRadius breaks the glass rendering, so the
        /// corner radius is only applied on older OS versions
        if #available(iOS 26.0, *) { return }
        
        sendMessageButton.layer.cornerRadius = sendMessageButton.bounds.height / 2
        sendEditMessageButton.layer.cornerRadius = sendEditMessageButton.bounds.height / 2
        scrollBadgeButton.layer.cornerRadius = scrollBadgeButton.bounds.size.width / 2
    }
    
    deinit
    {
//        print("ChatRoomRootView deinit")
    }

    // MARK: - SETUP CONSTRAINTS
    
    private func setupLayout()
    {
        setupTableViewConstraints()
        setupInputBarContainerConstraints()
        setupBottomTransitionGlow()
        setupMessageTextViewConstraints()
        setupInputBarStackView()
        setupSendMessageBtnConstraints()
        setupAudioRecordButtonConstraints()
        setupSendEditMessageButtonConstraints()
        setupScrollToBottomBtn()
        setupUnseenMessageCounterBadgeConstraints()
        setupJoinChatRoomButtonConstraints()
        setupActivityIndicatorConstraint()
        setupTextViewTrailingItem()
    }
    
    func setupGreetingView()
    {
        self.greetingView = .init()
        addSubview(greetingView!)
        
        greetingView?.translatesAutoresizingMaskIntoConstraints = false
        
        let centerYConstraint = greetingView!.centerYAnchor.constraint(equalTo: centerYAnchor)
        self.greetingViewCenterYConstraint = centerYConstraint
        
        NSLayoutConstraint.activate([
            centerYConstraint,
            greetingView!.centerXAnchor.constraint(equalTo: centerXAnchor),
            greetingView!.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.6),
            greetingView!.heightAnchor.constraint(equalTo: greetingView!.widthAnchor),
        ])
    }
    
    func removeGreetingViewIfNeeded()
    {
        guard self.greetingView != nil else {return}
         
        UIView.animate(withDuration: 0.4)
        {
            self.greetingView?.alpha = 0.0
        } completion: { _ in
            self.greetingView?.removeFromSuperview()
            self.greetingView = nil
        }
    }
    
    func removeStickerView()
    {
        guard let panel = stickerCollectionView else { return }
        stickerCollectionView = nil
        panel.removeFromSuperview()

        /// Retire rather than release while the table is scrolling:
        /// nil-ing the panel here cascades ~12 cell / ThorVG-engine
        /// deallocs synchronously on the main thread in the
        /// dismissal-completion frame, which hitches a table that is
        /// still decelerating. The off-hierarchy panel is kept alive
        /// until the scroll settles (`releaseRetiredStickerPanelsIfIdle`,
        /// driven by the scroll-end delegate callbacks - a user scroll
        /// always ends in one of them). At idle there is nothing to
        /// hitch, so the panel simply deallocs with the local reference.
        guard tableView.isTracking || tableView.isDragging || tableView.isDecelerating else { return }
        retiredStickerPanels.append(panel)
    }

    /// Releases retired sticker panels once the table is no longer
    /// tracking/dragging/decelerating; called from the scroll-end
    /// delegate callbacks in ChatRoomViewController
    func releaseRetiredStickerPanelsIfIdle()
    {
        guard !tableView.isTracking, !tableView.isDragging, !tableView.isDecelerating else { return }
        retiredStickerPanels.removeAll()
    }
    
    func showStickerIcon() {
        setTrailingItem(.stickerItem)
    }

    /// Derives the trailing button's icon from the actual presentation
    /// rather than the last optimistic tap toggle: panel presented (and
    /// keyboard hidden) offers the keyboard, everything else - keyboard
    /// up (panel at most transiently attached while sliding down) or
    /// nothing presented - offers the stickers. Called at keyboard
    /// show/hide settle points so stale async writers (e.g. the
    /// debounced didBeginEditing sink) cannot leave the icon desynced
    /// from what is actually presented below the input bar.
    func reconcileTrailingItemIcon()
    {
        if stickerCollectionView != nil && !messageTextView.isFirstResponder {
            setTrailingItem(.keyboardItem)
        } else {
            setTrailingItem(.stickerItem)
        }
    }

    /// Updates the trailing button's icon + height for the given item.
    /// Cheap UIKit-only work (setImage + one constraint constant), safe to
    /// call mid keyboard/panel animations.
    private func setTrailingItem(_ item: MessageTextViewTrailingItem)
    {
        trailingItemState.item = item

        let image: UIImage?
        let imageHeight: CGFloat
        switch item
        {
        case .keyboardItem:
            image = UIImage(systemName: "keyboard")?.withRenderingMode(.alwaysTemplate)
            imageHeight = 17
        case .stickerItem:
            image = UIImage(named: "sticker_icon_5")?.withRenderingMode(.alwaysTemplate)
            imageHeight = 23
        }

        textViewTrailingItem.setImage(image, for: .normal)
        textViewTrailingItemHeightConstraint?.constant = imageHeight
    }
    
    // MARK: Private functions
    
    private func registerCells(for tableView: UITableView)
    {
        tableView.register(TextImageMessageCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.textImageMessage.identifire)
        tableView.register(StickerMessageCell.self,
                           forCellReuseIdentifier:  ReuseIdentifire.ConversationTableCell.stickerMessage.identifire)
        tableView.register(VoiceMessageCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.voiceMessage.identifire)
        tableView.register(SkeletonViewCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.messageSekeleton.identifire)
        tableView.register(SectionDateHeaderView.self,
                           forHeaderFooterViewReuseIdentifier: ReuseIdentifire.HeaderFooter.footer.identifire)
        tableView.register(UnseenMessagesTitleTableViewCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.unseenTitle.identifire)
        tableView.register(MessageEventCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.eventMessage.identifire)
    }
    
    // MARK: - Internal functions
    
    /// Vertical offset clearing the keyboard / sticker panel reach.
    private var greetingKeyboardLift: CGFloat = 0
    /// Vertical offset clearing the extra height of a multi-line text view.
    private var greetingLineLift: CGFloat = 0
    
    func toggleGreetingViewPosition(up: Bool, lineLift: CGFloat = 0)
    {
        let targetKeyboardLift: CGFloat = up ? -130 : 0
        /// with the input bar at rest the greeting returns to its initial
        /// centered position, regardless of the text view's line count
        let targetLineLift: CGFloat = up ? lineLift : 0

        /// Already there (e.g. keyboardWillShow during the sticker->
        /// keyboard swap, when the panel already raised the greeting):
        /// skip the redundant 0.3s animation + root-wide layoutIfNeeded
        /// inside the transition - mid-scroll that layout is a dropped
        /// frame
        guard greetingKeyboardLift != targetKeyboardLift || greetingLineLift != targetLineLift else { return }

        self.greetingKeyboardLift = targetKeyboardLift
        self.greetingLineLift = targetLineLift
        
        UIView.animate(withDuration: 0.3) {
            self.greetingViewCenterYConstraint?.constant = self.greetingKeyboardLift + self.greetingLineLift
            self.layoutIfNeeded()
        }
    }
    
    /// shifts the greeting view while the input bar grows / shrinks with the
    /// text view's line count. `lineLift` is the absolute offset for the
    /// current line count, which keeps it idempotent when called out of order.
    func updateGreetingLineLift(_ lineLift: CGFloat)
    {
        guard greetingKeyboardLift != 0 else {return}
        self.greetingLineLift = lineLift
        
        /// 0.15 mirrors the text view's own height-change animation; the
        /// layout pass must run inside the animation block, otherwise the
        /// constraint change is applied later and the view just jumps
        UIView.animate(withDuration: 0.15) {
            self.greetingViewCenterYConstraint?.constant = self.greetingKeyboardLift + self.greetingLineLift
            self.layoutIfNeeded()
        }
    }
    
    func updateInputBarBottomConstraint(toSize size: CGFloat) {
        self.inputBarBottomConstraint.constant = size
        self.layoutIfNeeded()
    }
    
    func updateTableViewContentAttributes(isInputBarHeaderRemoved: Bool)
    {
        onInputBarHeaderHeightChange?()
    }
    
    func setTextViewDelegate(to delegate: UITextViewDelegate) {
        messageTextView.delegate = delegate
    }
    
    func setInputBarParametersVisibility(shouldHideJoinButton: Bool, shouldAnimate: Bool = false)
    {
        joinChatRoomButton.isHidden = shouldHideJoinButton

        /// visibility is managed with `isHidden` only - the glass controls
        /// (`voiceRecButton`, `addPictureButton`, `textViewGlassBackground`)
        /// never render their Liquid Glass effect under layer opacity < 1 or
        /// while it animates, which left them stuck in the flat fallback look
        /// after the join transition (see `scrollBadgeButton` below)
        UIView.animate(withDuration: shouldAnimate ? 0.5 : 0.0)
        {
            self.messageTextView.isHidden = !shouldHideJoinButton
            self.voiceRecButton.isHidden = !shouldHideJoinButton
            self.addPictureButton.isHidden = !shouldHideJoinButton
            self.textViewTrailingItemView.isHidden = !shouldHideJoinButton
            self.textViewGlassBackground?.isHidden = !shouldHideJoinButton
            self.layoutIfNeeded()
        }
    }
 
    func toggleVoiceRecButtonVisibility(_ isShown: Bool)
    {
        sendMessageButtonPropertyAnimator?.stopAnimation(true)
        sendMessageButtonPropertyAnimator = nil
        
        // Determine which buttons to animate
        let buttonToShow = isShown ? voiceRecButton : sendMessageButton
        let buttonToHide = isShown ? sendMessageButton : voiceRecButton
        
        buttonToShow.isHidden = false
        buttonToShow.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
        
        sendMessageButtonPropertyAnimator = UIViewPropertyAnimator.runningPropertyAnimator(
            withDuration: 0.1,
            delay: 0.0,
            animations: {
                buttonToHide.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
            },
            completion: { [weak self] _ in
                self?.sendMessageButtonPropertyAnimator = UIViewPropertyAnimator.runningPropertyAnimator(
                    withDuration: 0.2,
                    delay: 0.0,
                    animations: {
                        buttonToHide.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                        buttonToShow.transform = .identity
                    },
                    completion: { _ in
                        buttonToHide.isHidden = true
                    }
                )
            }
        )
    }
}

//MARK: - Voice rec setup
extension ChatRoomRootView
{
    func setupVoiceRecUIComponents()
    {
        toggleMessageTextviewInteraction(isDisabled: true)
        createRecLabelsStackView()
        resizeSendMessageButtonWithAnimation(aniamationState: .creation)
        animateRecLabelsStackViewAppearance(animationState: .creation)
        animateRedDotBlink()
        setupCancelRecButton()
        animateCancelButtonAppearnace(animationState: .creation)
        animateTextViewResize(animationState: .creation)
        animateStickerIconVisibility(animationState: .destruction)
    }
    
    func destroyVoiceRecUIComponents()
    {
        resizeSendMessageButtonWithAnimation(aniamationState: .destruction)
        animateCancelButtonAppearnace(animationState: .destruction)
        animateRecLabelsStackViewAppearance(animationState: .destruction)
        animateTextViewResize(animationState: .destruction)
        animateStickerIconVisibility(animationState: .creation)
        
        executeAfter(seconds: 0.4) { [weak self] in
            self?.recLabelsStackView?.arrangedSubviews.forEach { view in
                self?.recLabelsStackView?.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            self?.recLabelsStackView?.removeFromSuperview()
            self?.cancelRecButton?.removeFromSuperview()
            
            self?.recLabelsStackView = nil
            self?.recCounterLabel = nil
            self?.recRedDotView = nil
            self?.cancelRecButton = nil
        }
        toggleMessageTextviewInteraction(isDisabled: false)
        cancelButtonCenterXConstraint = nil
    }
    
    func toggleMessageTextviewInteraction(isDisabled: Bool)
    {
        messageTextView.isInputDisabled = isDisabled
    }
    
    private func animateCancelButtonAppearnace(animationState: AnimationState)
    {
        self.layoutIfNeeded()
        UIView.animate(withDuration: 0.2, delay: 0.0, animations: {
            self.cancelRecButton?.alpha = animationState == .creation ? 1.0 : 0.0
            self.cancelButtonCenterXConstraint?.constant = 20
        })
    }
    
    private func animateStickerIconVisibility(animationState: AnimationState)
    {
        UIView.animate(withDuration: 0.15) {
            self.textViewTrailingItemView.alpha = animationState == .creation ? 1.0 : 0.0
        }
    }
    
    private func animateRecLabelsStackViewAppearance(animationState: AnimationState)
    {
        self.layoutIfNeeded()
        UIView.animate(withDuration: 0.25) {
            self.recLabelsStackView?.alpha = animationState == .creation ? 1.0 : 0.0
        }
    }
    
    private func resizeSendMessageButtonWithAnimation(aniamationState: AnimationState)
    {
        if aniamationState == .creation
        {
            UIView.animate(withDuration: 0.15)
            {
                self.voiceRecButton.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                self.sendMessageButton.isHidden = false
                self.sendMessageButton.transform = CGAffineTransform(scaleX: 1.3, y: 1.3)
            } completion: { _ in
                UIView.animate(withDuration: 0.1, delay: 0.0, options: [.curveEaseIn]) {
                    self.sendMessageButton.transform = CGAffineTransform(scaleX: 1.0, y: 1.0)
                } completion: { _ in
                    UIView.animate(withDuration: 0.1, delay: 0.0, options: [.curveEaseOut]) {
                        self.sendMessageButton.transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
                    }
                }
                self.voiceRecButton.isHidden = true
            }
            
            return
        }
        
        self.voiceRecButton.isHidden = false
        
        UIView.animate(withDuration: 0.15)
        {
            self.sendMessageButton.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
            self.voiceRecButton.transform = .identity
        } completion: { _ in
            self.sendMessageButton.isHidden = true
        }
    }
    
    private func animateRedDotBlink()
    {
        recRedDotView?.alpha = 1.0
        
        UIView.animate(withDuration: 0.5, delay: 0.3, options: [.repeat, .autoreverse])
        {
            self.recRedDotView?.alpha = 0.0
        }
    }
    
    private func animateTextViewResize(animationState: AnimationState)
    {
        UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveEaseOut])
        {
            self.inputBarStackLeadingConstraint.constant = animationState == .creation ? -30 : 20
            self.addPictureButton.transform = animationState == .creation ? .init(translationX: -40, y: 0.0) : .identity
            self.layoutIfNeeded()
        }
    }
    
    private func createRecLabelsStackView()
    {
        self.recLabelsStackView = UIStackView()
        recLabelsStackView?.axis = .horizontal
        recLabelsStackView?.spacing = 5
        recLabelsStackView?.translatesAutoresizingMaskIntoConstraints = false
        
        self.recRedDotView = makeRecRedDotView()
        self.recCounterLabel = makeRecCounterLabel()
        
        recLabelsStackView?.addArrangedSubview(self.recRedDotView!)
        recLabelsStackView?.addArrangedSubview(self.recCounterLabel!)
        recLabelsStackView?.alpha = 0.0
        
        inputBarContainer.addSubview(recLabelsStackView!)
        
        NSLayoutConstraint.activate([
            recLabelsStackView!.leadingAnchor.constraint(equalTo: messageTextView.leadingAnchor, constant: 15),
            recLabelsStackView!.centerYAnchor.constraint(equalTo: messageTextView.centerYAnchor),
        ])
    }
    
    func makeRecRedDotView() -> UIView
    {
        let dot = UIView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = .red
        dot.layer.cornerRadius = 5  // half of 10

        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10)
        ])

        return dot
    }
    
    func makeRecCounterLabel() -> UILabel
    {
        let label = UILabel()
        label.numberOfLines = 1
        label.text = "00:00"
        label.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        
        return label
    }
    
    private func setupCancelRecButton()
    {
        self.cancelRecButton = UIButton(type: .custom)
        self.cancelRecButton?.setTitle("Cancel", for: .normal)
        self.cancelRecButton?.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        self.cancelRecButton?.setTitleColor(ColorScheme.actionButtonsTintColor, for: .normal)
        self.cancelRecButton?.translatesAutoresizingMaskIntoConstraints = false
        self.cancelRecButton?.addTarget(self, action: #selector(cancelVoiceRecording), for: .touchUpInside)
        self.cancelRecButton?.alpha = 0.0
        
        inputBarContainer.addSubview(cancelRecButton!)
        
        self.cancelButtonCenterXConstraint = self.cancelRecButton!.centerXAnchor.constraint(
            equalTo: messageTextView.centerXAnchor,
            constant: 100
        )
        cancelButtonCenterXConstraint?.isActive = true
        
        NSLayoutConstraint.activate([
            self.cancelRecButton!.centerYAnchor.constraint(equalTo: messageTextView.centerYAnchor),
        ])
    }
    
    @objc func cancelVoiceRecording()
    {
        self.cancelRecordingSubject.send()
    }
    
    func updateRecCounterLabelText(with time: String)
    {
        recCounterLabel?.text = time
    }
}


// MARK: - TextView trailing items
extension ChatRoomRootView
{
    private func setupTextViewTrailingItem()
    {
        let button = UIButton(type: .system)
        button.adjustsImageWhenHighlighted = false
        button.tintColor = ColorScheme.textFieldPlaceholderColor
        button.imageView?.contentMode = .scaleAspectFit
        button.addTarget(self, action: #selector(trailingItemTapped), for: .touchUpInside)

        self.textViewTrailingItem = button
        self.textViewTrailingItemView = button
        setTrailingItem(.stickerItem)

        inputBarContainer.addSubview(button)

        button.translatesAutoresizingMaskIntoConstraints = false

        textViewTrailingItemHeightConstraint = button.heightAnchor.constraint(equalToConstant: 23)
        NSLayoutConstraint.activate([
            textViewTrailingItemHeightConstraint!,
            button.widthAnchor.constraint(equalToConstant: 27),
            button.trailingAnchor.constraint(equalTo: messageTextView.trailingAnchor, constant: -10),
            button.centerYAnchor.constraint(equalTo: messageTextView.centerYAnchor),
        ])
    }

    @objc private func trailingItemTapped()
    {
        let item = trailingItemState.item

        switch item
        {
        case .stickerItem:
            guard stickerCollectionView == nil else {
                messageTextView.resignFirstResponder()

                /// Bring the (already attached) panel up explicitly
                /// instead of relying on keyboardWillHide alone to do
                /// it: a fast tap back superseding an in-flight keyboard
                /// show can lose/coalesce that notification, leaving the
                /// panel pre-offset below the root view or mid slide-down
                /// with nothing presented below the input bar. willHide's
                /// slide-up then just re-targets the same identity state.
                if let panel = stickerCollectionView {
                    panel.setRenderingPaused(false)
                    UIView.animate(withDuration: 0.27, delay: 0,
                                   options: [.curveEaseInOut, .beginFromCurrentState]) {
                        panel.transform = .identity
                    }
                }

                setTrailingItem(.keyboardItem)
                return
            }
            initiateStickersViewSetup()
            contentOffsetSubject.send()
        case .keyboardItem: initiateKeyboardItem()
        }

        setTrailingItem(item == .keyboardItem ? .stickerItem : .keyboardItem)
    }
    
    private func initiateStickersViewSetup()
    {
        let stickerCollectionView = StickersPackCollectionView()
        addSubview(stickerCollectionView)
        self.stickerCollectionView = stickerCollectionView
        
        stickerCollectionView.translatesAutoresizingMaskIntoConstraints = false
        
        self.stickerCollectionViewTopConstraint = stickerCollectionView.topAnchor.constraint(equalTo: inputBarContainer.bottomAnchor, constant: -25)
        
        NSLayoutConstraint.activate([
            stickerCollectionViewTopConstraint!,
            stickerCollectionView.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: 3),
            stickerCollectionView.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: 1),
            stickerCollectionView.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: -1),
        ])
        self.layoutIfNeeded()

        /// Appearing over the dismissing keyboard (panel swap): start below
        /// the root view so keyboardWillHide can slide the panel up in step
        /// with the keyboard's own dismiss animation, mirroring how the
        /// panel slides down when the keyboard comes back. From rest
        /// (not first responder) no pre-offset - the input bar's rise
        /// already reveals the panel as before.
        if messageTextView.isFirstResponder
        {
            let distance = bounds.height - stickerCollectionView.frame.minY
            stickerCollectionView.transform = CGAffineTransform(translationX: 0, y: distance)
        }
    }

    private func initiateKeyboardItem()
    {
        /// No delayed sticker removal here anymore: keyboardWillShow slides
        /// the panel down and removes it in the animation completion. A
        /// delayed unconditional removal would kill a panel the user
        /// quickly tapped back to within that second.
        messageTextView.becomeFirstResponder()
    }
}

// MARK: - SETUP EDIT VIEW
extension ChatRoomRootView
{
    func setupInputBarHeaderView(mode: InputBarHeaderView.Mode)
    {
        if self.inputBarHeader == nil
        {
            inputBarHeader = InputBarHeaderView(mode: mode) 
            setupInputBarHeaderConstraints()
            inputBarHeader?.transform = CGAffineTransform(translationX: 0, y: 80)
            self.layoutIfNeeded()
            
            UIView.animate(withDuration: 0.3)
            {
                self.inputBarContainer.pinBlurTopConstraint(to: self.inputBarHeader!)
                self.inputBarHeader?.transform = .identity
                self.scrollToBottomBtnBottomConstraint.constant -= 45
                /// the forced layout runs BEFORE the table's inset / offset are
                /// shifted (see `updateTableViewContentAttributes`): it both
                /// gives the table's bottom-inset update the header's real,
                /// already-laid-out height, and avoids tiling the table for the
                /// final offset - which would evict the cells that are still
                /// leaving the viewport and blank them for the animation
                self.layoutIfNeeded()
                self.updateTableViewContentAttributes(isInputBarHeaderRemoved: false)
            }
        } else {
            self.inputBarHeader?.applyMode(mode)
            self.inputBarHeader?.animateComponents(isUpdating: true)
            if !mode.isImage && messageTextView.text.isEmpty && voiceRecButton.isHidden
            {
                toggleVoiceRecButtonVisibility(true)
            }
        }
        
        self.sendEditMessageButton.isHidden = !{
            if case .edit = mode { return true }
            return false
        }()
    }
    
    func destroyInputBarHeaderView() {
        inputBarHeader?.removeSubviews()
        inputBarHeader?.removeFromSuperview()
        inputBarHeader = nil
    }
}

// MARK: - SETUP SUBVIEW'S CONSTRAINTS
extension ChatRoomRootView
{
    private func setupActivityIndicatorConstraint()
    {
        inputBarContainer.addSubview(joinActivityIndicator)
        
        NSLayoutConstraint.activate([
            joinActivityIndicator.centerXAnchor.constraint(equalTo: inputBarContainer.centerXAnchor),
            joinActivityIndicator.topAnchor.constraint(equalTo: inputBarContainer.topAnchor,constant: 10),
        ])
    }
    
    private func setupJoinChatRoomButtonConstraints()
    {
        inputBarContainer.addSubview(joinChatRoomButton)
        
        NSLayoutConstraint.activate([
            joinChatRoomButton.centerXAnchor.constraint(equalTo: inputBarContainer.centerXAnchor),
            joinChatRoomButton.topAnchor.constraint(equalTo: inputBarContainer.topAnchor,constant: 10),
        ])
    }
    
    private func setupUnseenMessageCounterBadgeConstraints()
    {
        scrollBadgeButton.addSubview(unseenMessagesBadge)
        NSLayoutConstraint.activate([
            unseenMessagesBadge.centerXAnchor.constraint(equalTo: scrollBadgeButton.centerXAnchor),
            unseenMessagesBadge.topAnchor.constraint(equalTo: scrollBadgeButton.topAnchor, constant: -10),
        ])
    }
    
    private func setupInputBarContainerConstraints() {
        self.addSubviews(inputBarContainer)
        
        inputBarBottomConstraint          = inputBarContainer.bottomAnchor.constraint(equalTo: self.bottomAnchor)
        inputBarBottomConstraint.isActive = true
        
        let heightConstraint              = inputBarContainer.heightAnchor.constraint(equalToConstant: 80)
        heightConstraint.isActive         = true
        heightConstraint.priority         = .defaultLow
        
        NSLayoutConstraint.activate([
            inputBarContainer.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            inputBarContainer.trailingAnchor.constraint(equalTo: self.trailingAnchor)
        ])
    }
    
    private func setupInputBarHeaderConstraints()
    {
        inputBarContainer.addSubview(inputBarHeader!)
//        inputBarContainer.sendSubviewToBack(inputBarHeader!)
        inputBarContainer.bringSubviewToFront(inputBarHeader!)
        
        inputBarHeader!.translatesAutoresizingMaskIntoConstraints                                       = false
        inputBarHeader!.leadingAnchor.constraint(equalTo: self.leadingAnchor,
                                                 constant: 10).isActive                                 = true
        inputBarHeader!.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -10).isActive = true
        inputBarHeader!.bottomAnchor.constraint(equalTo: inputBarContainer.topAnchor).isActive          = true
    }
    
    /// Translucent smoke gradient behind the input bar and sticker panel,
    /// Telegram-style: anchored to the input bar's top (24pt above it),
    /// transparent there, deepening below the bar to a see-through black
    /// haze (max ~78% alpha at the bottom - never opaque). While the
    /// keyboard or panel is animating, table messages in the gap between
    /// the bar and the rising panel/keyboard show through the smoke
    /// dimmed and softened, so the panel emerges from the haze instead of
    /// over fully readable messages. Alpha is driven by
    /// ChatRoomViewController inside its keyboard / panel animation blocks
    /// via `setBottomTransitionGlowVisible`; at rest it is fully transparent.
    private func setupBottomTransitionGlow()
    {
        bottomTransitionGlowView.isUserInteractionEnabled = false
        bottomTransitionGlowView.alpha = 0
        bottomTransitionGlowView.layer.addSublayer(bottomTransitionGlowLayer)
        insertSubview(bottomTransitionGlowView, belowSubview: inputBarContainer)

        bottomTransitionGlowView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bottomTransitionGlowView.topAnchor.constraint(equalTo: inputBarContainer.topAnchor, constant: -24),
            bottomTransitionGlowView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            bottomTransitionGlowView.trailingAnchor.constraint(equalTo: self.trailingAnchor),
            bottomTransitionGlowView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
        ])
    }

    /// Animatable with the surrounding UIView animation block - callers set
    /// this inside their keyboard / panel animation changes.
    func setBottomTransitionGlowVisible(_ visible: Bool)
    {
        bottomTransitionGlowView.alpha = visible ? 1 : 0
    }

    private func setupTableViewConstraints() {
        self.addSubview(tableView)
        
        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.trailingAnchor.constraint(equalTo: self.trailingAnchor),
            tableView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            tableView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
            tableView.topAnchor.constraint(equalTo: self.topAnchor),
        ])
    }
    
    private func setupMessageTextViewConstraints()
    {
        if #available(iOS 26.0, *) {
            /// liquid glass backing view pinned to the text view's frame.
            /// `isInteractive` makes the glass expand with highlights on
            /// tap and hold, like system glass controls
            let glassEffect = UIGlassEffect()
            glassEffect.isInteractive = true

            let glassBackground = UIVisualEffectView(effect: glassEffect)
            glassBackground.clipsToBounds                  = true
            glassBackground.layer.cornerRadius             = 18
            glassBackground.layer.cornerCurve              = .continuous
            glassBackground.translatesAutoresizingMaskIntoConstraints = false

            /// the text view lives inside the effect view's contentView so
            /// touches reach the interactive glass (a sibling view on top
            /// would swallow them and the glass would never react)
            glassBackground.contentView.addSubview(messageTextView)

            NSLayoutConstraint.activate([
                glassBackground.leadingAnchor.constraint(equalTo: messageTextView.leadingAnchor),
                glassBackground.trailingAnchor.constraint(equalTo: messageTextView.trailingAnchor),
                glassBackground.topAnchor.constraint(equalTo: messageTextView.topAnchor),
                glassBackground.bottomAnchor.constraint(equalTo: messageTextView.bottomAnchor),
            ])

            textViewGlassBackground = glassBackground
        }

        textViewHeightConstraint           = messageTextView.heightAnchor.constraint(equalToConstant: inputBarButtonsSize)
        textViewHeightConstraint.isActive  = true
        textViewHeightConstraint.priority  = .required
    }

    private func setupInputBarStackView()
    {
        actionButtonsContainer = UIView()
        actionButtonsContainer.translatesAutoresizingMaskIntoConstraints = false

        /// the text view sits on the glass backing on iOS 26+, otherwise
        /// it joins the stack directly
        let textViewItem = textViewGlassBackground ?? messageTextView

        let stackView = UIStackView(arrangedSubviews: [addPictureButton, textViewItem, actionButtonsContainer])
        stackView.axis             = .horizontal
        stackView.alignment        = .top
        stackView.spacing          = 8
        stackView.translatesAutoresizingMaskIntoConstraints = false
        inputBarContainer.addSubview(stackView)
        inputBarStackView = stackView

        inputBarStackLeadingConstraint           = stackView.leadingAnchor.constraint(equalTo: inputBarContainer.leadingAnchor, constant: 20)
        inputBarStackLeadingConstraint.isActive  = true

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: inputBarContainer.topAnchor, constant: inputBarViewsTopConstraintConstant),
            stackView.trailingAnchor.constraint(equalTo: inputBarContainer.trailingAnchor, constant: -20),
            addPictureButton.widthAnchor.constraint(equalToConstant: inputBarButtonsSize),
            addPictureButton.heightAnchor.constraint(equalToConstant: inputBarButtonsSize),
            actionButtonsContainer.widthAnchor.constraint(equalToConstant: inputBarButtonsSize),
            actionButtonsContainer.heightAnchor.constraint(equalToConstant: inputBarButtonsSize),
            messageTextView.bottomAnchor.constraint(equalTo: inputBarContainer.bottomAnchor, constant: -inputBarContainer.bounds.height * 0.52),
        ])
    }
    
    private func setupSendMessageBtnConstraints() {
        actionButtonsContainer.addSubview(sendMessageButton)

        NSLayoutConstraint.activate([
            sendMessageButton.leadingAnchor.constraint(equalTo: actionButtonsContainer.leadingAnchor),
            sendMessageButton.topAnchor.constraint(equalTo: actionButtonsContainer.topAnchor),
            sendMessageButton.trailingAnchor.constraint(equalTo: actionButtonsContainer.trailingAnchor),
            sendMessageButton.bottomAnchor.constraint(equalTo: actionButtonsContainer.bottomAnchor),
        ])
    }

    private func setupAudioRecordButtonConstraints()
    {
        actionButtonsContainer.addSubview(voiceRecButton)

        NSLayoutConstraint.activate([
            voiceRecButton.leadingAnchor.constraint(equalTo: actionButtonsContainer.leadingAnchor),
            voiceRecButton.topAnchor.constraint(equalTo: actionButtonsContainer.topAnchor),
            voiceRecButton.trailingAnchor.constraint(equalTo: actionButtonsContainer.trailingAnchor),
            voiceRecButton.bottomAnchor.constraint(equalTo: actionButtonsContainer.bottomAnchor),
        ])
    }

    private func setupSendEditMessageButtonConstraints() {
        actionButtonsContainer.addSubview(sendEditMessageButton)

        NSLayoutConstraint.activate([
            sendEditMessageButton.leadingAnchor.constraint(equalTo: actionButtonsContainer.leadingAnchor),
            sendEditMessageButton.topAnchor.constraint(equalTo: actionButtonsContainer.topAnchor),
            sendEditMessageButton.trailingAnchor.constraint(equalTo: actionButtonsContainer.trailingAnchor),
            sendEditMessageButton.bottomAnchor.constraint(equalTo: actionButtonsContainer.bottomAnchor),
        ])
    }
}

//MARK: - setup table view background
extension ChatRoomRootView
{
    private func createBackgroundView() -> UIView
    {
        let view = UIView()
//        let backgroundImageView = UIImageView(image: UIImage(named: "chat_background_theme_1"))
        let backgroundImageView = UIImageView(image: backgroungImage)
        backgroundImageView.contentMode = .scaleAspectFill
        backgroundImageView.frame = view.bounds
        backgroundImageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backgroundImageView)
        return view
    }
    
    private func createBackgroundBlurEffect(for imageView: UIView)
    {
        let blurEffect = UIBlurEffect(style: .systemMaterialDark)
        let blurEffectView = UIVisualEffectView(effect: blurEffect)
        blurEffectView.alpha = 0.2
//        blurEffectView.layer.opacity = 0.8
        blurEffectView.frame = imageView.bounds
        blurEffectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.addSubview(blurEffectView)
    }
}

extension ChatRoomRootView
{
    func resizeImage(_ image: UIImage, to size: CGSize) -> UIImage
    {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}


enum AnimationState
{
    case creation
    case destruction
}
