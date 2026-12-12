//
//  ChatRoomRootViewLayoutBuilder.swift
//  ChatUpp
//

import UIKit

/// Assembles the root view's subview hierarchy and constraints.
final class ChatRoomRootViewLayoutBuilder
{
    private unowned let rootView: ChatRoomRootView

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

    init(rootView: ChatRoomRootView)
    {
        self.rootView = rootView
    }

    func setupLayout()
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
    }

    func updateBottomGlowFrame()
    {
        bottomTransitionGlowLayer.frame = bottomTransitionGlowView.bounds
    }

    private func setupTableViewConstraints() {
        rootView.addSubview(rootView.tableView)
        
        rootView.tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            rootView.tableView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            rootView.tableView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            rootView.tableView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            rootView.tableView.topAnchor.constraint(equalTo: rootView.topAnchor),
        ])
    }

    private func setupInputBarContainerConstraints() {
        rootView.addSubviews(rootView.inputBarContainer)
        
        rootView.inputBarBottomConstraint          = rootView.inputBarContainer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        rootView.inputBarBottomConstraint.isActive = true
        
        let heightConstraint              = rootView.inputBarContainer.heightAnchor.constraint(equalToConstant: 80)
        heightConstraint.isActive         = true
        heightConstraint.priority         = .defaultLow
        
        NSLayoutConstraint.activate([
            rootView.inputBarContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            rootView.inputBarContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor)
        ])
    }

    private func setupBottomTransitionGlow()
    {
        bottomTransitionGlowView.isUserInteractionEnabled = false
        bottomTransitionGlowView.alpha = 0
        bottomTransitionGlowView.layer.addSublayer(bottomTransitionGlowLayer)
        rootView.insertSubview(bottomTransitionGlowView, belowSubview: rootView.inputBarContainer)

        bottomTransitionGlowView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bottomTransitionGlowView.topAnchor.constraint(equalTo: rootView.inputBarContainer.topAnchor, constant: -24),
            bottomTransitionGlowView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            bottomTransitionGlowView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            bottomTransitionGlowView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])
    }

    func setBottomTransitionGlowVisible(_ visible: Bool)
    {
        bottomTransitionGlowView.alpha = visible ? 1 : 0
    }

    private func setupMessageTextViewConstraints()
    {
        if #available(iOS 26.0, *) {
            let glassEffect = UIGlassEffect()
            glassEffect.isInteractive = true

            let glassBackground = UIVisualEffectView(effect: glassEffect)
            glassBackground.clipsToBounds                  = true
            glassBackground.layer.cornerRadius             = 18
            glassBackground.layer.cornerCurve              = .continuous
            glassBackground.translatesAutoresizingMaskIntoConstraints = false

            // See FootNote.swift - [152]
            glassBackground.contentView.addSubview(rootView.messageTextView)

            NSLayoutConstraint.activate([
                glassBackground.leadingAnchor.constraint(equalTo: rootView.messageTextView.leadingAnchor),
                glassBackground.trailingAnchor.constraint(equalTo: rootView.messageTextView.trailingAnchor),
                glassBackground.topAnchor.constraint(equalTo: rootView.messageTextView.topAnchor),
                glassBackground.bottomAnchor.constraint(equalTo: rootView.messageTextView.bottomAnchor),
            ])

            rootView.textViewGlassBackground = glassBackground
        }

        rootView.textViewHeightConstraint           = rootView.messageTextView.heightAnchor.constraint(equalToConstant: ChatRoomInputBarMetrics.buttonSize)
        rootView.textViewHeightConstraint.isActive  = true
        rootView.textViewHeightConstraint.priority  = .required
    }

    private func setupInputBarStackView()
    {
        rootView.actionButtonsContainer = UIView()
        rootView.actionButtonsContainer.translatesAutoresizingMaskIntoConstraints = false

        let textViewItem = rootView.textViewGlassBackground ?? rootView.messageTextView

        let stackView = UIStackView(arrangedSubviews: [rootView.addPictureButton, textViewItem, rootView.actionButtonsContainer])
        stackView.axis             = .horizontal
        stackView.alignment        = .top
        stackView.spacing          = 8
        stackView.translatesAutoresizingMaskIntoConstraints = false
        rootView.inputBarContainer.addSubview(stackView)
        rootView.inputBarStackView = stackView

        rootView.inputBarStackLeadingConstraint           = stackView.leadingAnchor.constraint(equalTo: rootView.inputBarContainer.leadingAnchor, constant: 20)
        rootView.inputBarStackLeadingConstraint.isActive  = true

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: rootView.inputBarContainer.topAnchor, constant: ChatRoomInputBarMetrics.viewsTopInset),
            stackView.trailingAnchor.constraint(equalTo: rootView.inputBarContainer.trailingAnchor, constant: -20),
            rootView.addPictureButton.widthAnchor.constraint(equalToConstant: ChatRoomInputBarMetrics.buttonSize),
            rootView.addPictureButton.heightAnchor.constraint(equalToConstant: ChatRoomInputBarMetrics.buttonSize),
            rootView.actionButtonsContainer.widthAnchor.constraint(equalToConstant: ChatRoomInputBarMetrics.buttonSize),
            rootView.actionButtonsContainer.heightAnchor.constraint(equalToConstant: ChatRoomInputBarMetrics.buttonSize),
            rootView.messageTextView.bottomAnchor.constraint(equalTo: rootView.inputBarContainer.bottomAnchor, constant: -rootView.inputBarContainer.bounds.height * 0.52),
        ])
    }

    private func setupSendMessageBtnConstraints() {
        rootView.actionButtonsContainer.addSubview(rootView.sendMessageButton)

        NSLayoutConstraint.activate([
            rootView.sendMessageButton.leadingAnchor.constraint(equalTo: rootView.actionButtonsContainer.leadingAnchor),
            rootView.sendMessageButton.topAnchor.constraint(equalTo: rootView.actionButtonsContainer.topAnchor),
            rootView.sendMessageButton.trailingAnchor.constraint(equalTo: rootView.actionButtonsContainer.trailingAnchor),
            rootView.sendMessageButton.bottomAnchor.constraint(equalTo: rootView.actionButtonsContainer.bottomAnchor),
        ])
    }

    private func setupAudioRecordButtonConstraints()
    {
        rootView.actionButtonsContainer.addSubview(rootView.voiceRecButton)

        NSLayoutConstraint.activate([
            rootView.voiceRecButton.leadingAnchor.constraint(equalTo: rootView.actionButtonsContainer.leadingAnchor),
            rootView.voiceRecButton.topAnchor.constraint(equalTo: rootView.actionButtonsContainer.topAnchor),
            rootView.voiceRecButton.trailingAnchor.constraint(equalTo: rootView.actionButtonsContainer.trailingAnchor),
            rootView.voiceRecButton.bottomAnchor.constraint(equalTo: rootView.actionButtonsContainer.bottomAnchor),
        ])
    }

    private func setupSendEditMessageButtonConstraints() {
        rootView.actionButtonsContainer.addSubview(rootView.sendEditMessageButton)

        NSLayoutConstraint.activate([
            rootView.sendEditMessageButton.leadingAnchor.constraint(equalTo: rootView.actionButtonsContainer.leadingAnchor),
            rootView.sendEditMessageButton.topAnchor.constraint(equalTo: rootView.actionButtonsContainer.topAnchor),
            rootView.sendEditMessageButton.trailingAnchor.constraint(equalTo: rootView.actionButtonsContainer.trailingAnchor),
            rootView.sendEditMessageButton.bottomAnchor.constraint(equalTo: rootView.actionButtonsContainer.bottomAnchor),
        ])
    }

    private func setupScrollToBottomBtn() {
        rootView.addSubview(rootView.scrollBadgeButton)
        
        rootView.scrollToBottomBtnBottomConstraint          = rootView.scrollBadgeButton.bottomAnchor.constraint(equalTo: rootView.inputBarContainer.topAnchor, constant: -10)
        rootView.scrollToBottomBtnBottomConstraint.isActive = true

        rootView.scrollBadgeButton.centerXAnchor.constraint(equalTo: rootView.actionButtonsContainer.centerXAnchor).isActive = true
        rootView.scrollBadgeButton.heightAnchor.constraint(equalToConstant: ChatRoomInputBarMetrics.buttonSize).isActive                                        = true
        rootView.scrollBadgeButton.widthAnchor.constraint(equalToConstant: ChatRoomInputBarMetrics.buttonSize).isActive                                         = true
    }

    private func setupUnseenMessageCounterBadgeConstraints()
    {
        rootView.scrollBadgeButton.addSubview(rootView.unseenMessagesBadge)
        NSLayoutConstraint.activate([
            rootView.unseenMessagesBadge.centerXAnchor.constraint(equalTo: rootView.scrollBadgeButton.centerXAnchor),
            rootView.unseenMessagesBadge.topAnchor.constraint(equalTo: rootView.scrollBadgeButton.topAnchor, constant: -10),
        ])
    }

    private func setupJoinChatRoomButtonConstraints()
    {
        rootView.inputBarContainer.addSubview(rootView.joinChatRoomButton)
        
        NSLayoutConstraint.activate([
            rootView.joinChatRoomButton.centerXAnchor.constraint(equalTo: rootView.inputBarContainer.centerXAnchor),
            rootView.joinChatRoomButton.topAnchor.constraint(equalTo: rootView.inputBarContainer.topAnchor,constant: 10),
        ])
    }

    private func setupActivityIndicatorConstraint()
    {
        rootView.inputBarContainer.addSubview(rootView.joinActivityIndicator)
        
        NSLayoutConstraint.activate([
            rootView.joinActivityIndicator.centerXAnchor.constraint(equalTo: rootView.inputBarContainer.centerXAnchor),
            rootView.joinActivityIndicator.topAnchor.constraint(equalTo: rootView.inputBarContainer.topAnchor,constant: 10),
        ])
    }
}
