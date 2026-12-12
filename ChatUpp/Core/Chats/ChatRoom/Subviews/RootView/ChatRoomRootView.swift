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

/// Composition root for the chat screen's view hierarchy. Component
/// construction lives in the factories, constraint assembly in the layout
/// builder, and feature behaviour in the presenters/handlers alongside this
/// file; this class owns the subviews and forwards the public API.
final class ChatRoomRootView: UIView
{
    let contentOffsetSubject: PassthroughSubject = PassthroughSubject<Void, Never>()
    let cancelRecordingSubject: PassthroughSubject = PassthroughSubject<Void, Never>()

    var inputBarBottomConstraint: NSLayoutConstraint!
    var textViewHeightConstraint: NSLayoutConstraint!
    var inputBarStackView: UIStackView!
    var inputBarStackLeadingConstraint: NSLayoutConstraint!
    var actionButtonsContainer: UIView!
    var scrollToBottomBtnBottomConstraint: NSLayoutConstraint!

    private var layoutBuilder: ChatRoomRootViewLayoutBuilder!
    private var voiceRecordingPresenter: ChatRoomVoiceRecordingPresenter!
    private var stickerPanelHandler: ChatRoomStickerPanelHandler!
    private var inputBarHeaderPresenter: ChatRoomInputBarHeaderPresenter!
    private var greetingViewPresenter: ChatRoomGreetingViewPresenter!
    private var scrollBadgePresenter: ChatRoomScrollBadgePresenter!

    var inputBarHeader: InputBarHeaderView? { inputBarHeaderPresenter.inputBarHeader }
    var greetingView: GreetingView? { greetingViewPresenter.greetingView }
    var stickerCollectionView: StickersPackCollectionView? { stickerPanelHandler.stickerCollectionView }
    var stickerCollectionViewTopConstraint: NSLayoutConstraint? { stickerPanelHandler.stickerCollectionViewTopConstraint }
    var trailingItemState: TrailingItemState { stickerPanelHandler.trailingItemState }
    var trailingItemView: UIView! { stickerPanelHandler.textViewTrailingItemView }

    private(set) var inputBarContainer: InputBarContainer = InputBarContainer()

    var textViewGlassBackground: UIVisualEffectView?

    private(set) var unseenMessagesBadge: UnseenMessagesBadge = ChatRoomInputBarFactory.makeUnseenMessagesBadge()

    lazy private(set) var tableView: UITableView = {
        ChatRoomTableViewFactory.makeTableView(backgroundImage: self.backgroungImage)
    }()

    private(set) lazy var messageTextView: MessageTextView = ChatRoomInputBarFactory.makeMessageTextView()

    lazy private(set) var sendMessageButton: UIButton = ChatRoomInputBarFactory.makeSendMessageButton()

    lazy private(set) var voiceRecButton: UIButton = ChatRoomInputBarFactory.makeVoiceRecButton()

    lazy private(set) var addPictureButton: UIButton = ChatRoomInputBarFactory.makeAddPictureButton()

    private(set) var sendEditMessageButton: UIButton = ChatRoomInputBarFactory.makeSendEditMessageButton()

    lazy private(set) var scrollBadgeButton: UIButton = ChatRoomInputBarFactory.makeScrollBadgeButton()

    private(set) lazy var joinChatRoomButton: UIButton = ChatRoomInputBarFactory.makeJoinChatRoomButton()

    private(set) lazy var joinActivityIndicator: NVActivityIndicatorView = ChatRoomInputBarFactory.makeJoinActivityIndicator()

    var onInputBarHeaderHeightChange: (() -> Void)?

    // MARK: - LIFECYCLE

    let backgroungImage: UIImage

    init(backgroundImage: UIImage)
    {
        self.backgroungImage = backgroundImage
        // See FootNote.swift - [141]
        super.init(frame: UIScreen.main.bounds)
        makeComponents()
        setupLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews()
    {
        super.layoutSubviews()

        layoutBuilder.updateBottomGlowFrame()

        // See FootNote.swift - [142]
        if #available(iOS 26.0, *) { return }
        
        sendMessageButton.layer.cornerRadius = sendMessageButton.bounds.height / 2
        sendEditMessageButton.layer.cornerRadius = sendEditMessageButton.bounds.height / 2
        scrollBadgeButton.layer.cornerRadius = scrollBadgeButton.bounds.size.width / 2
    }

    deinit
    {
    }

    private func makeComponents()
    {
        layoutBuilder = ChatRoomRootViewLayoutBuilder(rootView: self)
        voiceRecordingPresenter = ChatRoomVoiceRecordingPresenter(rootView: self)
        stickerPanelHandler = ChatRoomStickerPanelHandler(rootView: self)
        inputBarHeaderPresenter = ChatRoomInputBarHeaderPresenter(rootView: self)
        greetingViewPresenter = ChatRoomGreetingViewPresenter(rootView: self)
        scrollBadgePresenter = ChatRoomScrollBadgePresenter(rootView: self)
    }

    private func setupLayout()
    {
        layoutBuilder.setupLayout()
        stickerPanelHandler.setupTextViewTrailingItem()
    }

    // MARK: - Forwarded component API

    func setScrollBadgeLoading(_ isLoading: Bool)
    {
        scrollBadgePresenter.setScrollBadgeLoading(isLoading)
    }

    func setupGreetingView()
    {
        greetingViewPresenter.setupGreetingView()
    }

    func removeGreetingViewIfNeeded()
    {
        greetingViewPresenter.removeGreetingViewIfNeeded()
    }

    func toggleGreetingViewPosition(up: Bool, lineLift: CGFloat = 0)
    {
        greetingViewPresenter.toggleGreetingViewPosition(up: up, lineLift: lineLift)
    }

    func updateGreetingLineLift(_ lineLift: CGFloat)
    {
        greetingViewPresenter.updateGreetingLineLift(lineLift)
    }

    func removeStickerView()
    {
        stickerPanelHandler.removeStickerView()
    }

    func releaseRetiredStickerPanelsIfIdle()
    {
        stickerPanelHandler.releaseRetiredStickerPanelsIfIdle()
    }

    func showStickerIcon()
    {
        stickerPanelHandler.showStickerIcon()
    }

    func reconcileTrailingItemIcon()
    {
        stickerPanelHandler.reconcileTrailingItemIcon()
    }

    func toggleVoiceRecButtonVisibility(_ isShown: Bool)
    {
        voiceRecordingPresenter.toggleVoiceRecButtonVisibility(isShown)
    }

    func setupVoiceRecUIComponents()
    {
        voiceRecordingPresenter.setupVoiceRecUIComponents()
    }

    func destroyVoiceRecUIComponents()
    {
        voiceRecordingPresenter.destroyVoiceRecUIComponents()
    }

    func toggleMessageTextviewInteraction(isDisabled: Bool)
    {
        voiceRecordingPresenter.toggleMessageTextviewInteraction(isDisabled: isDisabled)
    }

    func updateRecCounterLabelText(with time: String)
    {
        voiceRecordingPresenter.updateRecCounterLabelText(with: time)
    }

    func setupInputBarHeaderView(mode: InputBarHeaderView.Mode)
    {
        inputBarHeaderPresenter.setupInputBarHeaderView(mode: mode)
    }

    func destroyInputBarHeaderView()
    {
        inputBarHeaderPresenter.destroyInputBarHeaderView()
    }

    func setBottomTransitionGlowVisible(_ visible: Bool)
    {
        layoutBuilder.setBottomTransitionGlowVisible(visible)
    }

    func resizeImage(_ image: UIImage, to size: CGSize) -> UIImage
    {
        ChatRoomTableViewFactory.resizeImage(image, to: size)
    }

    // MARK: - Internal functions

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

        // See FootNote.swift - [147]
        UIView.animate(withDuration: shouldAnimate ? 0.5 : 0.0)
        {
            self.messageTextView.isHidden = !shouldHideJoinButton
            self.voiceRecButton.isHidden = !shouldHideJoinButton
            self.addPictureButton.isHidden = !shouldHideJoinButton
            self.trailingItemView.isHidden = !shouldHideJoinButton
            self.textViewGlassBackground?.isHidden = !shouldHideJoinButton
            self.layoutIfNeeded()
        }
    }
}

enum AnimationState
{
    case creation
    case destruction
}
