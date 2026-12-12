//
//  ConversationViewController.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/3/23.

// See FootNote.swift - [31]

import UIKit
import SwiftUI
import Photos
import PhotosUI
import Combine
import SKPhotoBrowser

final class ChatRoomViewController: UIViewController
{
    weak var coordinatorDelegate :Coordinator?
    
    private var messageMenuPresenter: MessageMenuPresenter?
    private weak var pressedBubbleContainer: UIView?
    private var pressedBubbleSource: PressedMessageSource?
    private var pendingPressInWork: DispatchWorkItem?
    private var pendingPreviewCapture: UIImage?

    private var pendingIndexPathForSeenStatusCheck: IndexPath?
    private var isNetworkPaginationRunning: Bool = false
    private var isLocalPaginationRunning: Bool = false
    private var isCatchingUpWithRecentMessage: Bool = false
    private var didUserScrollSinceOpen: Bool = false
    
    private var dragableCell: MessageCellDragable?
    private var draggingCellOriginalCenter: CGPoint = .zero
    private var hapticWasInitiated: Bool = false
    
    private var messageImage: UIImage? = nil
    private var shouldIgnoreUnseenMessagesUpdate: Bool = false
    private let unseenMessagesCheckTrigger = PassthroughSubject<Void, Never>()
    
    private var dataSourceManager : ConversationDataSourceManager!
    private var customNavigationBar :ChatRoomNavigationBar!
    private var rootView: ChatRoomRootView!
    private var viewModel: ChatRoomViewModel!
    private var inputMessageTextViewDelegate: InputBarTextViewDelegate!
    private var subscriptions = Set<AnyCancellable>()
    private lazy var alertPresenter: AlertPresenter = .init()

    private var isKeyboardHidden: Bool = true
    private var pendingStickerToKeyboardRelayout: NSNotification?
    private var didFinishInitialScrollToUnseenIndexPathIfAny: Bool = false
    private var paginateOldMessagesOnInitialChatOpen: Bool = true
    private var isScrollingToNewestMessage: Bool = false
    private var messageFlightDisplayLink  : CADisplayLink?
    private var messageFlightStartOffsetY : CGFloat = 0
    private var messageFlightTargetOffsetY: CGFloat = 0
    private var messageFlightStartedAt    : CFTimeInterval = 0
    private var messageFlightDuration     : TimeInterval = 0
    // See FootNote.swift - [32]
    private var memoizedRowHeights: [String: CGFloat] = [:]
    // See FootNote.swift - [33]
    private var didFinalizeConversationSetup: Bool = false
    // See FootNote.swift - [34]
    private var didFinishControllerSetup: Bool = false
    
    // See FootNote.swift - [35]
    private var isInitialHeightCascadeWindowActive: Bool = false
    private var initialLandingIndexPath: IndexPath?
    
    private var newestIndexPath: IndexPath? {
        let lastSection = rootView.tableView.numberOfSections - 1
        guard lastSection >= 0 else { return nil }
        let rows = rootView.tableView.numberOfRows(inSection: lastSection)
        guard rows > 0 else { return nil }
        return IndexPath(row: rows - 1, section: lastSection)
    }
    
    private var isNewestCellFullyVisible: Bool {
        guard let newestIndexPath else { return true }
        return checkIfCellIsFullyVisible(at: newestIndexPath)
    }
    
    private func isNewestIndexPathVisible() -> Bool {
        guard let newestIndexPath else { return false }
        return rootView.tableView.indexPathsForVisibleRows?.contains(newestIndexPath) ?? false
    }
    
    private var skeletonRowHeights: [Int: CGFloat] = [:]
    
    lazy private var photoBrowser: SKPhotoBrowserManager = SKPhotoBrowserManager()
    
    //MARK: - Lifecycle
    
    init(conversationViewModel: ChatRoomViewModel)
    {
        super.init(nibName: nil, bundle: nil)
        self.viewModel = conversationViewModel
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func loadView()
    {
        let backgroundImage = getBackgroundImage()
        self.rootView = ChatRoomRootView(backgroundImage: backgroundImage)
        view = self.rootView
        inputMessageTextViewDelegate = InputBarTextViewDelegate(view: rootView)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupController()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        if viewModel.conversationInitializationStatus == .finished {
            finalizeConversationSetup()
        }
    }
    
    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)
        
        terminateAudioSession()
    }
    
    deinit {
        print("ChatRoomVC deinit")
        cleanUp()
    }
    
    private func scrollToCell(at indexPath: IndexPath)
    {
        guard indexPath.section < self.rootView.tableView.numberOfSections,
              indexPath.row < self.rootView.tableView.numberOfRows(inSection: indexPath.section)
        else { return }
        
        self.rootView.tableView.scrollToRow(at: indexPath, at: .top, animated: false)
        self.settleScroll(at: indexPath)
        self.initialLandingIndexPath = indexPath
        
    }
    
    private func settleScroll(at indexPath: IndexPath)
    {
        let tableView = rootView.tableView
        
        var passes = 0
        while passes < 5
        {
            tableView.layoutIfNeeded()
            self.updateTopContentInsetToAnchorContentAtBottom()
            
            let minOffsetY = -tableView.adjustedContentInset.top
            let rowTopOffsetY = tableView.rectForRow(at: indexPath).minY - tableView.adjustedContentInset.top
            let targetOffsetY = max(minOffsetY, min(rowTopOffsetY, bottomOffsetY(for: tableView)))
            if abs(targetOffsetY - tableView.contentOffset.y) <= 0.5 { break }
            
            tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                               y: targetOffsetY),
                                       animated: false)
            passes += 1
        }
        
        tableView.layoutIfNeeded()
    }

    private func setupController()
    {
        self.configureTableView()
        self.performAdditionalSetupForRootView()
        self.addGestureToTableView()
        self.setNavigationBarItems()
        self.addTargetsToButtons()
        self.addKeyboardNotificationObservers()
        self.setupBinding()
        self.updateTableViewBottomInset(animated: false)
        self.didFinishControllerSetup = true
    }
    
    private func performAdditionalSetupForRootView()
    {
        if viewModel.conversation == nil || viewModel.conversation?.recentMessageID == nil
        {
            self.rootView.setupGreetingView()
        }
        self.rootView.setInputBarParametersVisibility(shouldHideJoinButton: viewModel.shouldHideJoinGroupOption)
    }
    
    private func configureTableView()
    {
        self.rootView.tableView.delegate = self
        
        let chatType: ChatType = viewModel.conversation?.isGroup == true ? ._group : ._private
        let layoutProvider: MessageLayoutManager = .init(chatType: chatType,
                                                         sourceProvider: self.viewModel.messageClusterRepository)
        self.dataSourceManager = ConversationDataSourceManager(
            dataProvider: self.viewModel.messageClusterRepository,
            layoutProvider: layoutProvider,
            tableView: self.rootView.tableView
        )
    }
    
    private func addTargetsToButtons() {
        addTargetToSendMessageBtn()
        addTargetToAddPictureBtn()
        addTargetToEditMessageBtn()
        addTargetToScrollToBottomBtn()
        addTargetToJoinGroupBtn()
        addTargetToVoiceRecButton()
    }
    
    private func refreshTableView()
    {
        self.toggleSkeletonAnimation(.terminated)
        self.dataSourceManager.configureSnapshot(animationType: .none)
        self.view.layoutIfNeeded()
        self.updateTableViewBottomInset(animated: false)
        self.updateTopContentInsetToAnchorContentAtBottom()
    }
    
    private func finalizeConversationSetup()
    {
        guard didFinishControllerSetup else { return }
        guard !viewModel.isChatDeleted else { return }
        guard !didFinalizeConversationSetup else { return }
        didFinalizeConversationSetup = true
        
        viewModel.resetInitializationStatus()
        
        let unseenIndexPath = viewModel.shouldHideJoinGroupOption == true
        ?
        self.viewModel.findLastUnseenMessageIndexPath() : nil
        
        if let unseenIndexPath {
            viewModel.insertUnseenMessagesTitle(at: unseenIndexPath)
        }
        
        // See FootNote.swift - [3]
        self.didFinishInitialScrollToUnseenIndexPathIfAny = false
        
        refreshTableView()
        
        if let unseenIndexPath {
            self.scrollToCell(at: unseenIndexPath)
        } else {
            self.scrollToBottom(animated: false, delayed: false)
        }

        if !isNewestCellFullyVisible {
            rootView.layoutIfNeeded()
            toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
        
        isInitialHeightCascadeWindowActive = true
        executeAfter(seconds: 1.5) {
            self.isInitialHeightCascadeWindowActive = false
        }
        
        executeAfter(seconds: 1.0) {
            self.didFinishInitialScrollToUnseenIndexPathIfAny = true
            self.paginateOldMessagesOnInitialChatOpen = false

            if !self.isNewestCellFullyVisible {
                self.toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
            }
        }
        
        if viewModel.authParticipantUnreadMessagesCount > 0
        {
            triggerUpdateUnseenMessagesCheck()
        }
        
        toggleSectionHeaderVisibility(isScrollActive: false, withAnimation: false)
    }
    
    private func getBackgroundImage() -> UIImage
    {
        if let backgroundKey = Utilities.retrieveSelectedThemeKey(),
           let data = CacheManager.shared.retrieveData(from: "Themes/\(backgroundKey)"),
           let image = UIImage(data: data)
        {
             return image
        }
        return UIImage(named: "chat_background_default_theme") ?? .actions
    }
    
    //MARK: - Bindings
    
    private func setupBinding()
    {
        ChatRoomSessionManager.chatDeletionSubject
            .sink { [weak self] chatID in
                self?.handleChatDeletion(chatID)
            }.store(in: &subscriptions)
        
        rootView.onInputBarHeaderHeightChange = { [weak self] in
            self?.updateTableLayoutAlongsideInputBarHeader(animated: true)
        }
        
        AudioSessionManager.shared.$currentRecordingTime
            .sink { [weak self] time in
                let minutes = Int(time) / 60
                let seconds = Int(time) % 60
                let milliseconds = (Int((time - floor(time)) * 1000)) / 10
                
                let timeString = String(format: "%2d:%02d.%02d", minutes, seconds, milliseconds)
                self?.rootView.updateRecCounterLabelText(with: timeString)
            }.store(in: &subscriptions)
        
        Publishers.Merge(
            rootView.cancelRecordingSubject,
            AudioSessionManager.shared.recordCancellationSubject
        )
        .sink { [weak self] _ in
            self?.rootView.destroyVoiceRecUIComponents()
            AudioSessionManager.shared.stopRecording(withAudioRecDeletion: true)
            print("cancelled rec publisher")
        }.store(in: &subscriptions)
        
        inputMessageTextViewDelegate.$isTextViewEmpty
            .dropFirst()
            .sink { [weak self] isEmpty in
                
                if case .image(_) = self?.rootView.inputBarHeader?.mode { return }
                
                let shouldBeVisible = isEmpty
                self?.rootView.toggleVoiceRecButtonVisibility(shouldBeVisible)
            }.store(in: &subscriptions)
        
        unseenMessagesCheckTrigger
            .throttle(for: .milliseconds(200), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?.updateSeenStatusForVisibleMessages()
            }.store(in: &subscriptions)
        
        viewModel.messageClusterRepository.$messageClusters
            .receive(on: DispatchQueue.main)
            .sink { [weak self] clusters in
                if !clusters.isEmpty { self?.rootView.removeGreetingViewIfNeeded() }
            }.store(in: &subscriptions)
        
        viewModel.$unseenMessagesCount
            .receive(on: DispatchQueue.main)
            .sink { [weak self] unseenCount in
                self?.rootView.unseenMessagesBadge.unseenCount = unseenCount
            }.store(in: &subscriptions)
        
        viewModel.$conversationInitializationStatus
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] initializationStatus in
                guard let self = self else {return}
                
                switch initializationStatus {
                case .inProgress: self.toggleSkeletonAnimation(.initiated)
                case .finished:
                    self.finalizeConversationSetup()
                default: break
                }
            }.store(in: &subscriptions)
        
        viewModel.datasourceUpdateType 
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updateType in
                guard let self = self else { return }
                
                if updateType == .fade
                {
                    self.handleMessagesRemoval()
                    return
                }
                
                var updateType = updateType
                // See FootNote.swift - [3]
                if !self.didFinishInitialScrollToUnseenIndexPathIfAny {
                    updateType = .none
                }
                // See FootNote.swift - [16]
                let wasAnchoredAtBottom = abs(self.bottomOffsetY(for: self.rootView.tableView)
                    - self.rootView.tableView.contentOffset.y) <= 40

                if updateType == .bottom, !wasAnchoredAtBottom
                {
                    updateType = .none
                }
                let isUpdateAnimationNone = updateType == .none

                self.dataSourceManager.configureSnapshot(animationType: updateType)

                // See FootNote.swift - [36]
                if isUpdateAnimationNone,
                   wasAnchoredAtBottom,
                   self.handleNewMessageDisplay()
                {
                    // See FootNote.swift - [37]
                }
                else
                {
                    self.updateTopContentInsetToAnchorContentAtBottom()

                }

            }.store(in: &subscriptions)
        
        inputMessageTextViewDelegate.lineNumberModificationSubject
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.main)
            .sink { [weak self] updatedLinesNumber, currentLinesNumber in
                self?.adjustTableViewContent(withUpdatedNumberOfLines: updatedLinesNumber,
                                             currentNumberOfLines: currentLinesNumber)
            }
            .store(in: &subscriptions)
        
        inputMessageTextViewDelegate.textViewDidBeginEditing
            .debounce(for: .seconds(0.2),
                      scheduler: DispatchQueue.main)
            .sink { [weak self] didBegin in
                if didBegin && self?.rootView.stickerCollectionView != nil,
                   self?.rootView.messageTextView.isFirstResponder == true
                {
                    self?.rootView.showStickerIcon()
                }
            }
            .store(in: &subscriptions)
        
        rootView.contentOffsetSubject
            .sink { [weak self] _ in
                guard let self else {return}
                
                if self.rootView.messageTextView.isFirstResponder
                {
                    self.rootView.messageTextView.resignFirstResponder()
                    self.isKeyboardHidden = true
                    self.updateTableLayoutAlongsideStickerPanel(obscuringHeight: self.stickerPanelHeight)
                    {
                        self.rootView.updateInputBarBottomConstraint(toSize: -self.stickerPanelHeight)
                        self.rootView.setBottomTransitionGlowVisible(true)
                    }
                    return
                }
                
                if self.rootView.greetingView != nil
                {
                    self.rootView.toggleGreetingViewPosition(up: true,
                                                             lineLift: self.greetingLineLift)
                }
                self.updateTableLayoutAlongsideStickerPanel(obscuringHeight: self.stickerPanelHeight)
                {
                    self.rootView.updateInputBarBottomConstraint(toSize: -self.stickerPanelHeight)
                    self.rootView.setBottomTransitionGlowVisible(true)
                }
            }
            .store(in: &subscriptions)
        
        ChatManager.shared.newStickerSubject
            .sink { [weak self] sticker in
                    self?.createStickerMessage(sticker)
            }.store(in: &subscriptions)
    }
    
    //MARK: - Keyboard notification observers
    
    private func addKeyboardNotificationObservers()
    {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillShow),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardFrameWillChange),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillHide),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    @objc func keyboardWillShow(notification: NSNotification)
    {
        guard (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue != nil
        else { return }

        guard rootView.messageTextView.isFirstResponder else { return }

        rootView.reconcileTrailingItemIcon()

        // See FootNote.swift - [15]
        KeyboardService.shared.update(from: notification as Notification)
        isKeyboardHidden = false
        
        if rootView.greetingView != nil
        {
            self.rootView.toggleGreetingViewPosition(up: true,
                                                     lineLift: self.greetingLineLift)
        }

        if rootView.stickerCollectionView != nil
        {
            dismissStickerPanelAlongsideKeyboard(notification)

            guard abs(-rootView.inputBarBottomConstraint.constant - keyboardRiseHeight) > 0.5 else { return }

            let tableView = rootView.tableView
            guard !tableView.isTracking, !tableView.isDragging, !tableView.isDecelerating else
            {
                pendingStickerToKeyboardRelayout = notification
                return
            }
        }

        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: -self.keyboardRiseHeight)
            self.rootView.setBottomTransitionGlowVisible(true)
        }
    }
    
    // See FootNote.swift - [38]
    @objc private func keyboardFrameWillChange(notification: NSNotification)
    {
        guard let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              endFrame.minY < UIScreen.main.bounds.maxY
        else { return }
        
        guard !isKeyboardHidden,
              rootView.stickerCollectionView == nil,
              messageMenuPresenter == nil,
              endFrame.height != KeyboardService.shared.keyboardHeight
        else { return }
        
        KeyboardService.shared.update(from: notification as Notification)
        
        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: -self.keyboardRiseHeight)
        }
    }
    
    @objc func keyboardWillHide(notification: NSNotification)
    {
        guard (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue != nil
        else { return }

        pendingStickerToKeyboardRelayout = nil
        rootView.reconcileTrailingItemIcon()
        guard self.rootView.stickerCollectionView == nil else
        {
            if let stickerView = rootView.stickerCollectionView
            {
                stickerView.setRenderingPaused(false)
                let (duration, options) = keyboardAnimationParameters(from: notification)
                UIView.animate(withDuration: duration, delay: 0, options: options) {
                    stickerView.transform = .identity
                }
            }
            return
        }
        
        guard messageMenuPresenter == nil else
        {
            let (duration, options) = keyboardAnimationParameters(from: notification)
            UIView.animate(withDuration: duration, delay: 0, options: options)
            {
                self.rootView.updateInputBarBottomConstraint(toSize: 0)
                self.rootView.layoutIfNeeded()
            }
            return
        }
        
        isKeyboardHidden = true
        
        if rootView.greetingView != nil
        {
            rootView.toggleGreetingViewPosition(up: false)
        }

        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: 0)
            self.rootView.setBottomTransitionGlowVisible(false)
        }
    }
    
    //MARK: - Private functions
    
    private func cleanUp()
    {
        NotificationCenter.default.removeObserver(self)
        viewModel.removeAllListeners()
        dataSourceManager?.cleanup()
        CacheManager.shared.clear()
        ChatRoomSessionManager.activeChatID = nil
        AudioSessionManager.shared.cleanupPlaybackMetaData()
    }
    
    // See FootNote.swift - [39]
    private func handleChatDeletion(_ chatID: String)
    {
        guard viewModel.chatID == chatID else { return }
        
        viewModel.prepareForChatDeletion()
        subscriptions.forEach { $0.cancel() }
        subscriptions.removeAll()
        ChatRoomSessionManager.activeChatID = nil
        
        let navController = navigationController ?? Utilities.windowRoot?.navigationController
        navController?.popToRootViewController(animated: true)
    }
    
    @objc private func dismissInputBarView()
    {
        if rootView.stickerCollectionView != nil
        {
            rootView.showStickerIcon()
            dismissStickerView()
        } else {
            resignKeyboard()
        }
    }
    
    private func resignKeyboard()
    {
        if self.rootView.messageTextView.isFirstResponder {
            self.rootView.messageTextView.resignFirstResponder()
        }
    }
    
    private func dismissStickerView()
    {
        let panel = rootView.stickerCollectionView

        panel?.setRenderingPaused(true)

        if rootView.greetingView != nil
        {
            rootView.toggleGreetingViewPosition(up: false)
        }
        self.updateTableLayoutAlongsideStickerPanel(obscuringHeight: 0)
        {
            self.rootView.updateInputBarBottomConstraint(toSize: 0)
            self.rootView.stickerCollectionViewTopConstraint?.constant = 0.0
            self.rootView.setBottomTransitionGlowVisible(false)
        } completion: { finished in
            guard finished else {
                panel?.setRenderingPaused(false)
                self.rootView.reconcileTrailingItemIcon()
                return
            }
            guard self.rootView.stickerCollectionView === panel else { return }
            self.rootView.removeStickerView()
        }
    }

    private func dismissStickerPanelAlongsideKeyboard(_ notification: NSNotification)
    {
        guard let stickerView = rootView.stickerCollectionView else { return }

        stickerView.setRenderingPaused(true)

        let distance = rootView.bounds.height - stickerView.frame.minY
        let (duration, options) = keyboardAnimationParameters(from: notification)

        UIView.animate(withDuration: duration, delay: 0, options: options) {
            stickerView.transform = CGAffineTransform(translationX: 0, y: distance)
            self.rootView.setBottomTransitionGlowVisible(true)
        } completion: { finished in
            guard self.rootView.stickerCollectionView === stickerView else { return }

            guard finished else {
                if !self.rootView.messageTextView.isFirstResponder {
                    stickerView.setRenderingPaused(false)
                }
                return
            }

            guard self.rootView.messageTextView.isFirstResponder else {
                self.isKeyboardHidden = true
                stickerView.setRenderingPaused(false)
                self.rootView.reconcileTrailingItemIcon()
                UIView.animate(withDuration: duration, delay: 0, options: options) {
                    stickerView.transform = .identity
                }
                return
            }

            self.rootView.removeStickerView()
        }
    }

    private func applyPendingStickerToKeyboardRelayoutIfNeeded()
    {
        guard let notification = pendingStickerToKeyboardRelayout else { return }
        pendingStickerToKeyboardRelayout = nil

        let tableView = rootView.tableView
        guard rootView.stickerCollectionView == nil,
              !isKeyboardHidden,
              !tableView.isTracking,
              !tableView.isDragging,
              !tableView.isDecelerating
        else { return }

        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: -self.keyboardRiseHeight)
            self.rootView.setBottomTransitionGlowVisible(true)
        }
    }

    private func animateInputBarHeaderViewDestruction()
    {
        guard let inputBarHeaderView = rootView.inputBarHeader else {return}

        UIView.animate(withDuration: 0.3) {
            self.startInputBarHeaderViewDestruction(inputBarHeaderView)
        } completion: { complition in
            if complition {
                self.endInputBarHeaderViewDestruction()
            }
        }
    }
    
    private func startInputBarHeaderViewDestruction(_ inputBarHeaderView: InputBarHeaderView)
    {
        inputBarHeaderView.inputBarHeightConstraint?.constant = 0
        inputBarHeaderView.subviews.forEach({ view in
            view.layer.opacity = 0.0
        })
        self.rootView.sendEditMessageButton.layer.opacity = 0.0
        
        mainQueue {
            self.inputMessageTextViewDelegate.textViewDidChange(self.rootView.messageTextView)
        }
        
        self.rootView.scrollToBottomBtnBottomConstraint.constant += 45
        self.rootView.layoutIfNeeded()
        self.updateTableLayoutAlongsideInputBarHeader(animated: false)
    }
    
    private func endInputBarHeaderViewDestruction() {
        self.rootView.destroyInputBarHeaderView()
        self.rootView.sendEditMessageButton.isHidden = true
        self.rootView.sendEditMessageButton.layer.opacity = 1.0
        self.rootView.inputBarContainer.pinBlurTopConstraint(to: self.rootView.inputBarContainer)
    }
    
    private func setNavigationBarItems()
    {
        let dataProvider: NavigationBarDataProvider

        if let conversation = viewModel.conversation, conversation.isGroup {
            dataProvider = .chat(conversation)
        } else if let user = viewModel.participant {
            dataProvider = .user(user)
        } else {
            return
        }
        
        let navBarViewModel = ChatRoomNavigationBarViewModel(dataProvider: dataProvider)
        customNavigationBar = ChatRoomNavigationBar(viewController: self,
                                                    viewModel: navBarViewModel,
                                                    coordinator: coordinatorDelegate)
    }
    
    private func getCellVisibilityStatus(at indexPath: IndexPath) -> CellVisibilityStatus?
    {
        let table = rootView.tableView
        
        guard !table.visibleCells.isEmpty else {return nil}
        
        guard let cell = table.cellForRow(at: indexPath) else {
            return .offScreen
        }

        let cellRect = table.convert(cell.frame, to: rootView)
        let inputBarRect = rootView.inputBarContainer.frame

        let isCellVisible = cellRect.maxY <= inputBarRect.minY
        return isCellVisible ? .visible : .underInputBar
    }
    
    private func checkIfCellIsFullyVisible(at indexPath: IndexPath) -> Bool
    {
        let table = rootView.tableView
        
        guard !table.visibleCells.isEmpty else {return true}
        
        guard let lastCell = table.cellForRow(at: indexPath) as? MessageCellSeenable else {
            return false
        }

        let lastCellRect = table.convert(lastCell.frame, to: rootView)
        let inputBarRect = rootView.inputBarContainer.frame

        return lastCellRect.maxY <= inputBarRect.minY
    }
    
    private func toggleScrollBadgeButtonVisibility(shouldBeHidden: Bool)
    {
        guard rootView.scrollBadgeButton.isHidden != shouldBeHidden else {return}
        
        // See FootNote.swift - [40]
        UIView.transition(with: rootView.scrollBadgeButton,
                          duration: 0.3,
                          options: [.transitionCrossDissolve])
        {
            self.rootView.scrollBadgeButton.isHidden = shouldBeHidden
        }
    }
    
    private func terminateAudioSession()
    {
        let audioManager = AudioSessionManager.shared
        
        if audioManager.isRecording()
        {
            audioManager.recordCancellationSubject.send(())
        }
        if audioManager.isAudioPlaying
        {
            audioManager.stopPlayback()
        }
    }
}

//MARK: - Handle cell message insertion
extension ChatRoomViewController
{
    @discardableResult
    private func handleNewMessageDisplay() -> Bool
    {
        guard isNewestIndexPathVisible() || rootView.tableView.indexPathsForVisibleRows?.isEmpty == true else {
            return false
        }
        
        // See FootNote.swift - [3]
        guard didFinishInitialScrollToUnseenIndexPathIfAny else {
            scrollToNewestMessage(animated: false)
            return true
        }
        
        let isNewSectionAdded = viewModel.messageClusterRepository.messageClusters.last?.items.count == 1
        return animateNewestCellInsertion(withNewSectionAdded: isNewSectionAdded)
    }
    
    private func animateNewestCellInsertion(withNewSectionAdded isNewSectionAdded: Bool) -> Bool
    {
        guard let indexPath = newestIndexPath else { return false }
        let tableView = rootView.tableView
        
        tableView.layoutIfNeeded()
        
        let visibleBottomY = tableView.contentOffset.y + tableView.bounds.height
            - tableView.adjustedContentInset.bottom
        guard let cell = tableView.cellForRow(at: indexPath) else {
            scheduleScrollToNewestFlight()
            return true
        }
        
        // See FootNote.swift - [30]
        let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
        let availableHeight = tableView.bounds.height
            - tableView.adjustedContentInset.bottom
            - systemTopInset
        let isShortContent = tableView.contentSize.height <= availableHeight

        if !isShortContent, cell.frame.minY > visibleBottomY + 1
        {
            fadeInCellForFlight(cell, withNewSectionAdded: isNewSectionAdded, tableView: tableView)
            scheduleScrollToNewestFlight()
            return true
        }
        
        // See FootNote.swift - [30]
        
        var previousRowPositions: [IndexPath: CGFloat] = [:]
        for visibleIndexPath in tableView.indexPathsForVisibleRows ?? []
        {
            guard let visibleCell = tableView.cellForRow(at: visibleIndexPath) else { continue }
            previousRowPositions[visibleIndexPath] = visibleCell.frame.minY - tableView.contentOffset.y
        }

        var previousHeaderPositions: [Int: CGFloat] = [:]
        for section in Set(previousRowPositions.keys.map(\.section)).sorted()
        {
            if isNewSectionAdded, section == tableView.numberOfSections - 1 { continue }
            guard let headerView = tableView.headerView(forSection: section) else { continue }
            previousHeaderPositions[section] = headerView.frame.minY - tableView.contentOffset.y
        }

        updateTopContentInsetToAnchorContentAtBottom()
        tableView.contentOffset = CGPoint(x: tableView.contentOffset.x,
                                          y: bottomOffsetY(for: tableView))
        tableView.layoutIfNeeded()

        let cellTopInView = tableView.convert(cell.frame, to: rootView).minY
        let slideDistance = max(60, rootView.inputBarContainer.frame.minY - cellTopInView)

        cell.transform = CGAffineTransform(translationX: 0, y: slideDistance)
        cell.alpha = 0

        var newSectionHeaderView: UITableViewHeaderFooterView?
        if isNewSectionAdded,
           let headerView = tableView.headerView(forSection: tableView.numberOfSections - 1) {
            newSectionHeaderView = headerView
            // See FootNote.swift - [30]
            headerView.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
                .concatenating(CGAffineTransform(translationX: 0, y: slideDistance))
            // See FootNote.swift - [30]
            (headerView as? SectionDateHeaderView)?.setDatePillVisible(false, animated: false)
        }

        var glidingCells: [UITableViewCell] = []
        for (previousIndexPath, previousVisualY) in previousRowPositions
            where previousIndexPath != indexPath
        {
            guard let previousCell = tableView.cellForRow(at: previousIndexPath) else { continue }
            let shift = previousVisualY - (previousCell.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5
            {
                previousCell.transform = CGAffineTransform(translationX: 0, y: shift)
                glidingCells.append(previousCell)
            }
        }

        var glidingHeaders: [UITableViewHeaderFooterView] = []
        for (section, previousVisualY) in previousHeaderPositions
        {
            guard let headerView = tableView.headerView(forSection: section) else { continue }
            let shift = previousVisualY - (headerView.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5
            {
                headerView.transform = CGAffineTransform(translationX: 0, y: shift)
                glidingHeaders.append(headerView)
            }
        }

        UIView.animate(withDuration: 0.3,
                       delay: 0.1,
                       options: [.beginFromCurrentState])
        {
            cell.transform = .identity
            cell.alpha = 1
            glidingCells.forEach { $0.transform = .identity }
            glidingHeaders.forEach { $0.transform = .identity }

            newSectionHeaderView?.transform = .identity
            (newSectionHeaderView as? SectionDateHeaderView)?.setDatePillVisible(true, animated: true)
        } completion: { _ in
            self.settleScrollAtNewestMessage()
        }
        
        return true
    }
    
    // See FootNote.swift - [30]
    private func fadeInCellForFlight(_ cell: UITableViewCell,
                                     withNewSectionAdded isNewSectionAdded: Bool,
                                     tableView: UITableView)
    {
        cell.alpha = 0

        var headerView: SectionDateHeaderView?
        if isNewSectionAdded,
           let realizedHeader = tableView.headerView(forSection: tableView.numberOfSections - 1) as? SectionDateHeaderView
        {
            headerView = realizedHeader
            realizedHeader.setDatePillVisible(false, animated: false)
        }

        UIView.animate(withDuration: 0.3,
                       delay: 0.1,
                       options: [.beginFromCurrentState])
        {
            cell.alpha = 1
            headerView?.setDatePillVisible(true, animated: true)
        }
    }

    private func scheduleScrollToNewestFlight()
    {
        let flightDelay = rootView.inputBarHeader != nil ? 0.35 : 0.1
        executeAfter(seconds: flightDelay) {
            self.scrollToNewestMessage(animated: true)
        }
    }

    // See FootNote.swift - [41]
    private func handleMessagesRemoval()
    {
        let tableView = rootView.tableView
        tableView.layoutIfNeeded()
        
        let previousOffsetY = tableView.contentOffset.y
        let previousContentHeight = tableView.contentSize.height
        let wasAnchoredAtBottom = abs(previousOffsetY - bottomOffsetY(for: tableView)) <= 0.5
        
        var visibleCellPositions: [MessageCellViewModel: CGFloat] = [:]
        for indexPath in tableView.indexPathsForVisibleRows ?? []
        {
            if let item = dataSourceManager.itemIdentifier(at: indexPath),
               let cell = tableView.cellForRow(at: indexPath)
            {
                visibleCellPositions[item] = cell.frame.minY - tableView.contentOffset.y
            }
        }
        
        var headerPositions: [Date: CGFloat] = [:]
        for section in 0..<tableView.numberOfSections
        {
            if let header = tableView.headerView(forSection: section),
               let date = dataSourceManager.sectionDate(at: section)
            {
                headerPositions[date] = header.frame.minY - tableView.contentOffset.y
            }
        }
        
        dataSourceManager.configureSnapshot(animationType: .none)
        
        tableView.layoutIfNeeded()
        
        updateTopContentInsetToAnchorContentAtBottom()
        if wasAnchoredAtBottom
        {
            var passes = 0
            while passes < 5
            {
                tableView.layoutIfNeeded()
                self.updateTopContentInsetToAnchorContentAtBottom()
                let targetOffsetY = bottomOffsetY(for: tableView)
                if abs(targetOffsetY - tableView.contentOffset.y) <= 0.5 { break }
                tableView.contentOffset.y = targetOffsetY
                passes += 1
            }
            tableView.layoutIfNeeded()
        } else {
            let targetOffsetY = previousOffsetY + (tableView.contentSize.height - previousContentHeight)
            tableView.contentOffset.y = max(targetOffsetY, -tableView.adjustedContentInset.top)
            tableView.layoutIfNeeded()
        }
        
        // See FootNote.swift - [3]
        guard didFinishInitialScrollToUnseenIndexPathIfAny else { return }
        
        var glidingViews: [(view: UIView, shift: CGFloat)] = []
        for (item, oldVisualY) in visibleCellPositions
        {
            guard let newIndexPath = dataSourceManager.indexPath(for: item),
                  let cell = tableView.cellForRow(at: newIndexPath) else { continue }
            
            let shift = oldVisualY - (cell.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5 { glidingViews.append((cell, shift)) }
        }
        for (date, oldVisualY) in headerPositions
        {
            guard let section = dataSourceManager.sectionIndex(for: date),
                  let header = tableView.headerView(forSection: section) else { continue }
            
            let shift = oldVisualY - (header.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5 { glidingViews.append((header, shift)) }
        }
        
        for glidingView in glidingViews
        {
            glidingView.view.transform = CGAffineTransform(translationX: 0, y: glidingView.shift)
            UIView.animate(withDuration: 0.3,
                           delay: 0,
                           options: [.curveEaseOut, .allowUserInteraction])
            {
                glidingView.view.transform = .identity
            }
        }
    }

    private func scrollToBottom(animated: Bool = true, delayed: Bool = true)
    {
        if delayed
        {
            executeAfter(seconds: 0.2) {
                self.scrollToNewestMessage(animated: animated)
            }
        } else {
            scrollToNewestMessage(animated: animated)
        }
    }
    
    private func scrollToNewestMessage(animated: Bool, flightDuration: TimeInterval? = nil)
    {
        let tableView = rootView.tableView
        tableView.layoutIfNeeded()
        
        if animated
        {
            // See FootNote.swift - [42]
            isScrollingToNewestMessage = true
            
            if let flightDuration
            {
                // See FootNote.swift - [43]
                startAnimatedFlightToNewestMessage(duration: flightDuration)
                return
            }
            
            tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                               y: bottomOffsetY(for: tableView)),
                                       animated: true)
            return
        }
        
        tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                           y: bottomOffsetY(for: tableView)),
                                   animated: false)
        settleScrollAtNewestMessage()
    }

    private func startAnimatedFlightToNewestMessage(duration: TimeInterval)
    {
        let tableView = rootView.tableView

        messageFlightStartOffsetY  = tableView.contentOffset.y
        messageFlightTargetOffsetY = bottomOffsetY(for: tableView)
        messageFlightStartedAt     = CACurrentMediaTime()
        messageFlightDuration      = duration

        isScrollingToNewestMessage = true

        messageFlightDisplayLink?.invalidate()
        let displayLink = CADisplayLink(target: self,
                                        selector: #selector(updateMessageFlight))
        displayLink.add(to: .main, forMode: .common)
        messageFlightDisplayLink = displayLink
    }

    @objc private func updateMessageFlight()
    {
        guard isScrollingToNewestMessage else
        {
            messageFlightDisplayLink?.invalidate()
            messageFlightDisplayLink = nil
            return
        }

        let progress = min((CACurrentMediaTime() - messageFlightStartedAt) / messageFlightDuration, 1)
        let eased = progress * progress * (3 - 2 * progress)

        rootView.tableView.contentOffset.y = messageFlightStartOffsetY
            + (messageFlightTargetOffsetY - messageFlightStartOffsetY) * eased

        if progress >= 1
        {
            messageFlightDisplayLink?.invalidate()
            messageFlightDisplayLink = nil
            isScrollingToNewestMessage = false
            settleScrollAtNewestMessage()
        }
    }
    
    private func settleScrollAtNewestMessage()
    {
        let tableView = rootView.tableView
        
        var passes = 0
        while passes < 5
        {
            tableView.layoutIfNeeded()
            self.updateTopContentInsetToAnchorContentAtBottom()
            let targetOffsetY = bottomOffsetY(for: tableView)
            if abs(targetOffsetY - tableView.contentOffset.y) <= 0.5 { break }
            
            tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                               y: targetOffsetY),
                                       animated: false)
            passes += 1
        }
        
        tableView.layoutIfNeeded()
    }
    
    private func bottomOffsetY(for tableView: UITableView) -> CGFloat
    {
        let minOffsetY = -tableView.adjustedContentInset.top
        return max(minOffsetY,
                   tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
    }

    // See FootNote.swift - [44]
    private func updateTopContentInsetToAnchorContentAtBottom()
    {
        let tableView = rootView.tableView

        if dataSourceManager.isSkeletonDisplayed
        {
            let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
            let collapsedInset = -systemTopInset

            if tableView.contentInset.top != collapsedInset
            {
                tableView.contentInset.top = collapsedInset
                tableView.contentOffset.y = -tableView.adjustedContentInset.top
            }
            return
        }

        let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
        let availableHeight = tableView.bounds.height
            - tableView.adjustedContentInset.bottom
            - systemTopInset
        let contentHeight = tableView.contentSize.height

            let flexibleInset = max(0, availableHeight - contentHeight)

            if tableView.contentInset.top != flexibleInset
            {
                tableView.contentInset.top = flexibleInset
            }
    }

    private func handleRowAndSectionInsertion(with indexPath: IndexPath,
                                              withAnimation: Bool)
    {
        // See FootNote.swift - [5]
        if withAnimation {
            UIView.animate(withDuration: 0.0) {
                if self.viewModel.messageClusterRepository.messageClusters.count > self.rootView.tableView.numberOfSections
                {
                    self.rootView.tableView.insertSections(IndexSet(integer: 0), with: .none)
                } else {
                    self.rootView.tableView.insertRows(at: [indexPath], with: .automatic)
                }
            }
        } else {
            // See FootNote.swift - [1]
            UIView.performWithoutAnimation {
                if self.viewModel.messageClusterRepository.messageClusters.count > self.rootView.tableView.numberOfSections
                {
                    self.rootView.tableView.insertSections(IndexSet(integer: 0), with: .none)
                } else {
                    self.rootView.tableView.insertRows(at: [indexPath], with: .automatic)
                }
            }
        }
    }
}

//MARK: - Message seen status handler
extension ChatRoomViewController
{
    private func isNewer(_ lhs: IndexPath, than rhs: IndexPath) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section > rhs.section
        }
        return lhs.row > rhs.row
    }

    static var counter = 0
    
    private func updateMessageSeenStatusIfNeeded(_ messageIndexPath: IndexPath)
    {
        guard !viewModel.isChatDeleted else { return }
        
        if let lastIndexPath = pendingIndexPathForSeenStatusCheck,
           !isNewer(messageIndexPath, than: lastIndexPath) {
            return
        }

        guard messageIndexPath.row < rootView.tableView.numberOfRows(inSection: messageIndexPath.section),
              messageIndexPath.row < viewModel.messageClusterRepository.messageClusters[messageIndexPath.section].items.count,
              !checkIfMessageWasSeen(at: messageIndexPath)
        else {
            return
        }
        
        let unseenMessage =
        viewModel.messageClusterRepository.messageClusters[messageIndexPath.section]
            .items[messageIndexPath.row]
            .message
        
        guard let unseenMessage else { return }
        
        pendingIndexPathForSeenStatusCheck = messageIndexPath
        
        Task {
            let updateResult = await viewModel.syncMessagesSeenStatus(startFrom: unseenMessage)

            if case .success(let updatedMessagesCount) = updateResult
            {
                await viewModel.updateMessagesUnseenCounter(
                    numberOfUpdatedMessages: updatedMessagesCount,
                    increment: false
                )
                await MainActor.run {
                    if messageIndexPath == self.pendingIndexPathForSeenStatusCheck
                    {
                        self.pendingIndexPathForSeenStatusCheck = nil
                    }
                }
            }
        }
    }

    private func checkIfMessageWasSeen(at indexPath: IndexPath) -> Bool
    {
        let authUserID = viewModel.authUser.uid
         
        guard let message = viewModel.messageClusterRepository.messageClusters[indexPath.section].items[indexPath.row].message,
              message.senderId != authUserID else { return true }
        
        let messageIsSeenByAuthUser: Bool
        
        if viewModel.conversation?.isGroup == true
        {
            messageIsSeenByAuthUser = message.seenBy.contains(authUserID)
        } else {
            messageIsSeenByAuthUser = message.messageSeen == true
        }

        guard !messageIsSeenByAuthUser else { return true }
        return false
    }
}

//MARK: - VIEW BUTTON'S TARGET'S
extension ChatRoomViewController
{
    private func addTargetToScrollToBottomBtn() {
        rootView.scrollBadgeButton.addTarget(self, action: #selector(scrollToBottomBtnWasTapped), for: .touchUpInside)
    }
    private func addTargetToSendMessageBtn() {
        rootView.sendMessageButton.addTarget(self, action: #selector(sendMessageButtonWasTapped), for: .touchUpInside)
    }
    private func addTargetToAddPictureBtn() {
        rootView.addPictureButton.addTarget(self, action: #selector(addPicture), for: .touchUpInside)
    }
    private func addTargetToEditMessageBtn() {
        rootView.sendEditMessageButton.addTarget(self, action: #selector(editMessageBtnWasTapped), for: .touchUpInside)
    }
    private func addTargetToJoinGroupBtn() {
        rootView.joinChatRoomButton.addTarget(self, action: #selector(joinGroupBtnWasTapped), for: .touchUpInside)
    }
    private func addTargetToVoiceRecButton()
    {
        rootView.voiceRecButton.addTarget(self, action: #selector(beginVoiceRecording), for: .touchUpInside)
    }
    
    private func triggerHapticFeedback(style: UIImpactFeedbackGenerator.FeedbackStyle)
    {
        let haptic = UIImpactFeedbackGenerator(style: style)
        haptic.prepare()
        haptic.impactOccurred()
    }
       
    @objc func beginVoiceRecording()
    {
        triggerHapticFeedback(style: .medium)
        
        executeAfter(seconds: 0.1) // See FootNote.swift - [64]
        {
            PermissionManager.shared.requestMicrophonePermission { granted in
                Task { @MainActor in
                    if granted {
                        self.rootView.setupVoiceRecUIComponents()
                        AudioSessionManager.shared.pause()
                        AudioSessionManager.shared.startRecording()
                    } else
                    {
                        self.alertPresenter.presentPermissionDeniedAlert(from: self, for: .microphone)
                    }
                }
            }
        }
    }
    
    @objc func joinGroupBtnWasTapped()
    {
        UIView.animate(withDuration: 0.4)
        {
            self.rootView.joinChatRoomButton.layer.opacity = 0.0
        } completion: { _ in
            self.rootView.joinChatRoomButton.isHidden = true
            self.rootView.joinActivityIndicator.startAnimating() 
            
            Task { @MainActor in
                try await Task.sleep(for: .seconds(1))
                try await self.viewModel.joinGroup()
                
                self.rootView.joinActivityIndicator.stopAnimating()
                self.rootView.setInputBarParametersVisibility(shouldHideJoinButton: true, shouldAnimate: true)
            }
        }
    }

    @objc func scrollToBottomBtnWasTapped()
    {
        catchUpAndScrollToNewestMessage()
    }
    
    @objc func editMessageBtnWasTapped() {
        guard let editedMessage = rootView.messageTextView.text else {return}
        viewModel.shouldEditMessage?(editedMessage) 
        rootView.sendEditMessageButton.isHidden = true
        rootView.messageTextView.text.removeAll()
        animateInputBarHeaderViewDestruction()
    }
    
    private func determineMessageType(text: String, image: UIImage?) -> MessageType?
    {
        switch (text.isEmpty, image) {
        case (false, .some): return .imageText
        case (false, .none): return .text
        case (true, .some): return .image
        case (true, .none): return nil
        }
    }

    private func clearTextViewInput()
    {
        removeTextViewText()
        inputMessageTextViewDelegate.invalidateTextViewSize(immediately: true)
        callTextViewDidChange()
    }
    
    @objc func sendMessageButtonWasTapped()
    {
        if AudioSessionManager.shared.isRecording() {
            handleAudioMessageSend()
        } else {
            handleComposedMessageSend()
        }
    }

    private func handleAudioMessageSend()
    {
        rootView.destroyVoiceRecUIComponents()
        
        guard let url = AudioSessionManager.shared.getRecordedAudioURL() else {
            AudioSessionManager.shared.stopRecording()
            return
        }
        
        AudioSessionManager.shared.stopRecording()
        
        Task {
            let samples = await viewModel.generateWaveform(from: url)
            viewModel.createVoiceMessage(fromURL: url, withAudioSamples: samples)
            updateUIOnNewMessageCreation(.audio)
        }
    }

    private func handleComposedMessageSend()
    {
        let trimmedText = getTrimmedString()
        let image = messageImage
        messageImage = nil
        
        guard let messageType = determineMessageType(text: trimmedText, image: image) else {
            return
        }
        
        viewModel.ensureConversationExists()
        
        let imageSampleRepo = image.map { ImageSampleRepository(image: $0, type: .message) }
        let media = imageSampleRepo.map { MessageMediaContent.image(path: $0.imagePath(for: .original)) }
        
        let message = viewModel.createMessageLocally(
            ofType: messageType,
            text: trimmedText,
            media: media
        ) 
        
        Task { @MainActor in
            if let repo = imageSampleRepo
            {
                await viewModel.saveImagesLocally(fromImageRepository: repo, for: message.id)
            }
            updateUIOnNewMessageCreation(messageType)
        }
        
        viewModel.syncMessageWithFirestore(message.freeze(), imageRepository: imageSampleRepo)
    }
 
    func createStickerMessage(_ path: String)
    {
        viewModel.ensureConversationExists()
        
        let media = MessageMediaContent.sticker(path: path)
        let message = viewModel.createMessageLocally(ofType: .sticker,
                                                     text: nil,
                                                     media: media)
        updateUIOnNewMessageCreation(.sticker)
        viewModel.syncMessageWithFirestore(message.freeze(), imageRepository: nil)
    }
    
    private func updateUIOnNewMessageCreation(_ messageType: MessageType)
    {
        var wasInputBarExpanded = false
        
        switch messageType
        {
        case .text, .imageText:
            wasInputBarExpanded = inputMessageTextViewDelegate.messageTextViewNumberOfLines > 1
            if wasInputBarExpanded
            {
                let previousLineCount = inputMessageTextViewDelegate.messageTextViewNumberOfLines
                inputMessageTextViewDelegate.updateLinesNumber(1)
                
                if rootView.greetingView != nil
                {
                    rootView.updateGreetingLineLift(self.greetingLineLift)
                }
                
                // See FootNote.swift - [45]
                let tableView = rootView.tableView
                let lineDelta = CGFloat(1 - previousLineCount)
                let previousOffsetY = tableView.contentOffset.y
                
                UIView.animate(withDuration: 0.15)
                {
                    let collapsedInset = tableView.contentInset.bottom + (self.rootView.messageTextView.font!.lineHeight * lineDelta)
                    tableView.contentInset.bottom = collapsedInset
                    tableView.verticalScrollIndicatorInsets.bottom = collapsedInset
                    tableView.contentOffset = CGPoint(x: tableView.contentOffset.x, y: previousOffsetY)
                }
            }
            clearTextViewInput()
        default: break
        }
        closeInputBarHeaderView()
        
        if wasInputBarExpanded
        {
            // See FootNote.swift - [46]
            executeAfter(seconds: 0.15)
            {
                // See FootNote.swift - [16]
                self.dataSourceManager.configureSnapshot(animationType: .none)
                if !self.handleNewMessageDisplay()
                {
                    self.scrollToNewestMessageAfterPendingTransitions()
                }
            }
        } else {
            dataSourceManager.configureSnapshot(animationType: .none)
            if !handleNewMessageDisplay() {
                scrollToNewestMessageAfterPendingTransitions()
            }
        }
    }

    // See FootNote.swift - [47]
    private func scrollToNewestMessageAfterPendingTransitions()
    {
        if rootView.inputBarHeader != nil
        {
            scheduleScrollToNewestFlight()
        } else {
            scrollToNewestMessage(animated: true)
        }
    }

    @objc func addPicture()
    {
        let cameraAvailable = PermissionManager.shared.isCameraAvailable()
        
        alertPresenter.presentImageSourceOptions(from: self,
                                                 cameraAvailable: cameraAvailable)
        {
            PermissionManager.shared.requestCameraPermision() { granted in
                Task { @MainActor in
                    if granted {
                        self.openCamera()
                    } else {
                        self.alertPresenter.presentPermissionDeniedAlert(from: self,
                                                                         for: .camera)
                    }
                }
            }
        } onGallery: {
            Task { @MainActor in
                self.configurePhotoPicker()
            }
        }
    }
    
    private func openCamera()
    {
        let picker = UIImagePickerController()
        picker.delegate = self
        picker.sourceType = .camera
        picker.allowsEditing = true
        picker.cameraCaptureMode = .photo
        present(picker, animated: true)
    }
    
    private func configurePhotoPicker()
    {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = 1
        configuration.filter = .images
        let pickerVC = PHPickerViewController(configuration: configuration)
        pickerVC.delegate = self
        present(pickerVC, animated: true)
    }
}

//MARK: - Helper functions
extension ChatRoomViewController
{
    private func getTrimmedString() -> String {
        return rootView.messageTextView.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func removeTextViewText() {
        rootView.messageTextView.text.removeAll()
    }
    private func callTextViewDidChange() {
        let textView = rootView.messageTextView
        inputMessageTextViewDelegate.textViewDidChange(textView)
    }
}

//MARK: - TABLE OFFSET HANDLER
extension ChatRoomViewController
{
    private var keyboardRiseHeight: CGFloat
    {
        guard !isKeyboardHidden else { return 0 }
        return max(0, KeyboardService.shared.keyboardHeight - rootView.safeAreaInsets.bottom)
    }
    
    private var stickerPanelHeight: CGFloat
    {
        let keyboardHeight = KeyboardService.shared.keyboardHeight
        let effectiveHeight = keyboardHeight > 0
            ? keyboardHeight
            : rootView.bounds.height * 0.38
        return max(0, effectiveHeight - rootView.safeAreaInsets.bottom)
    }
    
    private var greetingLineLift: CGFloat
    {
        let extraLines = max(0, inputMessageTextViewDelegate.messageTextViewNumberOfLines - 1)
        let lineHeight = rootView.messageTextView.font?.lineHeight ?? 0
        guard extraLines > 0 else { return 0 }
        let shiftFactor = 2.0 - pow(2.0, CGFloat(1 - extraLines))
        return -(shiftFactor * lineHeight)
    }
    
    private var bottomObscuringHeight: CGFloat
    {
        if rootView.stickerCollectionView != nil { return stickerPanelHeight }
        return keyboardRiseHeight
    }
    
    private func tableViewBottomInset(obscuringHeightOverride: CGFloat? = nil) -> CGFloat
    {
        let inputBarHeight = rootView.inputBarContainer.bounds.height
        let editViewHeight = rootView.inputBarHeader?.bounds.height ?? 0
        let obscuringHeight = obscuringHeightOverride ?? bottomObscuringHeight
        
        return inputBarHeight + obscuringHeight + editViewHeight + 4 - 20
    }
    
    private func updateTableViewBottomInset(animated: Bool, obscuringHeightOverride: CGFloat? = nil)
    {
        let inset = tableViewBottomInset(obscuringHeightOverride: obscuringHeightOverride)
        let applyInset = {
            self.rootView.tableView.contentInset.bottom = inset
            self.rootView.tableView.verticalScrollIndicatorInsets.bottom = inset
        }
        
        guard animated else {
            applyInset()
            self.updateTopContentInsetToAnchorContentAtBottom()
            return
        }
        
        UIView.animate(withDuration: 0.27, delay: 0, options: [.curveEaseInOut]) {
            applyInset()
        }
        
        self.updateTopContentInsetToAnchorContentAtBottom()
    }
    
    private func updateTableLayoutAlongsideInputBarHeader(animated: Bool)
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        // See FootNote.swift - [48]
        let previousOffsetY = tableView.contentOffset.y
        
        let applyChanges = {
            self.updateTableViewBottomInset(animated: false)
            
            let insetDelta = tableView.contentInset.bottom - previousBottomInset
            let minOffsetY = -tableView.adjustedContentInset.top
            let maxOffsetY = max(minOffsetY,
                                 tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
            tableView.contentOffset.y = min(max(previousOffsetY + insetDelta, minOffsetY), maxOffsetY)
        }
        
        guard animated else {
            applyChanges()
            reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
            return
        }
        
        UIView.animate(withDuration: 0.27, delay: 0, options: [.curveEaseInOut]) {
            applyChanges()
        } completion: { _ in
            self.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
        }
    }
    
    private func updateTableLayoutAlongsideKeyboard(_ notification: NSNotification,
                                                    changes: @escaping () -> Void)
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        // See FootNote.swift - [48]
        let previousOffsetY = tableView.contentOffset.y
        let (duration, options) = keyboardAnimationParameters(from: notification)
        
        UIView.animate(withDuration: duration, delay: 0, options: options) {
            changes()
            
            self.updateTableViewBottomInset(animated: false)
            
            let insetDelta = tableView.contentInset.bottom - previousBottomInset
            let minOffsetY = -tableView.adjustedContentInset.top
            let maxOffsetY = max(minOffsetY,
                                 tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
            tableView.contentOffset.y = min(max(previousOffsetY + insetDelta, minOffsetY), maxOffsetY)

            // See FootNote.swift - [49]
        } completion: { _ in
            self.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: true)
        }
    }
    
    private func updateTableLayoutAlongsideStickerPanel
    (
        obscuringHeight: CGFloat,
        changes: @escaping () -> Void,
        completion: ((Bool) -> Void)? = nil
    )
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        // See FootNote.swift - [48]
        let previousOffsetY = tableView.contentOffset.y

        UIView.animate(withDuration: 0.27, delay: 0, options: [.curveEaseInOut])
        {
            changes()

            self.updateTableViewBottomInset(animated: false,
                                            obscuringHeightOverride: obscuringHeight)
            
            let insetDelta = tableView.contentInset.bottom - previousBottomInset
            let minOffsetY = -tableView.adjustedContentInset.top
            let maxOffsetY = max(minOffsetY,
                                 tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
            tableView.contentOffset.y = min(max(previousOffsetY + insetDelta, minOffsetY), maxOffsetY)

            // See FootNote.swift - [49]
        } completion: { finished in
            self.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
            completion?(finished)
        }
    }
    
    private func keyboardAnimationParameters(from notification: NSNotification)
        -> (duration: TimeInterval, options: UIView.AnimationOptions)
    {
        let info = notification.userInfo
        let reportedDuration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue
        let rawCurve = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue
            ?? UInt(UIView.AnimationCurve.easeInOut.rawValue)
        
        let duration = reportedDuration.flatMap { $0 > 0 ? $0 : nil } ?? 0.25
        let options = UIView.AnimationOptions(rawValue: rawCurve << 16).union(.beginFromCurrentState)
        
        return (duration, options)
    }
    
    private func adjustTableViewContent(withUpdatedNumberOfLines numberOfLines: Int,
                                        currentNumberOfLines: Int)
    {
        let textView = rootView.messageTextView
        let tableView = rootView.tableView
        let numberOfAddedLines = CGFloat(numberOfLines - currentNumberOfLines)
        
        // See FootNote.swift - [50]
        guard numberOfLines != inputMessageTextViewDelegate.messageTextViewNumberOfLines else { return }
        
        inputMessageTextViewDelegate.updateLinesNumber(numberOfLines)
        
        if rootView.greetingView != nil
        {
            rootView.updateGreetingLineLift(self.greetingLineLift)
        }
        
        guard numberOfAddedLines != 0 else { return }
        
        let updatedContentOffset = CGPoint(x: tableView.contentOffset.x,
                                           y: tableView.contentOffset.y + (textView.font!.lineHeight * numberOfAddedLines))
        
        UIView.animate(withDuration: 0.15) {
            self.updateTableViewBottomInset(animated: false)
            tableView.setContentOffset(updatedContentOffset, animated: false)
        } completion: { _ in
            self.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
        }
    }
}

//MARK: - Camera delegate
extension ChatRoomViewController: UIImagePickerControllerDelegate, UINavigationControllerDelegate
{
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any])
    {
        picker.dismiss(animated: true)
        
        if let image = info[.editedImage] as? UIImage
        {
            self.preparePhotoForSending(image)
            return
        }
        
        if let image = info[.originalImage] as? UIImage
        {
            self.preparePhotoForSending(image)
        }
    }
}

//MARK: - Photo picker delegate
extension ChatRoomViewController: PHPickerViewControllerDelegate {
    
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        
        results.forEach { result in
            result.itemProvider.loadObject(ofClass: UIImage.self) { [weak self] reading, error in
                
                guard let self = self,
                      let image = reading as? UIImage, error == nil else {
                    print("Could not read image!")
                    return
                }
                
                self.preparePhotoForSending(image)
            }
        }
    }
}

//MARK: Selected photo preparation
extension ChatRoomViewController
{
    private func preparePhotoForSending(_ photo: UIImage)
    {
        Task { @MainActor in
            guard let imageThumbnail = await photo.byPreparingThumbnail(ofSize: CGSize(width: 80, height: 80)) else {return}
            self.handleContextMenuSelectedAction(
                actionOption: .image(imageThumbnail))
            self.messageImage = photo
        }
    }
}

//MARK: - GESTURES
extension ChatRoomViewController
{
    private func addGestureToTableView()
    {
        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handleTablePan))
        panGesture.delegate = self

        let longPressGesture = PressFeedbackLongPressRecognizer(
            target: self, action: #selector(handleTableLongPress))
        longPressGesture.delegate = self
        longPressGesture.minimumPressDuration = 0.45
        longPressGesture.onTouchDown = { [weak self, weak gesture = longPressGesture] in
            guard let self, let gesture else { return }
            self.handlePressDown(at: gesture.location(in: self.rootView.tableView))
        }
        longPressGesture.onTouchUp = { [weak self, weak gesture = longPressGesture] in
            guard let self, let gesture else { return }
            guard self.messageMenuPresenter == nil else { return }
            self.restorePressedCell()
        }

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(dismissInputBarView))

        tapGesture.delegate = self
        tapGesture.cancelsTouchesInView = false

        rootView.tableView.addGestureRecognizer(panGesture)
        rootView.tableView.addGestureRecognizer(longPressGesture)
        rootView.tableView.backgroundView?.addGestureRecognizer(tapGesture)
    }

    private func addGestureToCloseBtn()
    {
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(closeInputBarHeaderView))
        rootView.inputBarHeader?.closeButton?.addGestureRecognizer(tapGesture)
    }
    
    @objc func closeInputBarHeaderView()
    {
        if rootView.inputBarHeader != nil
        {
            if case .image(_) = self.rootView.inputBarHeader?.mode, inputMessageTextViewDelegate.isTextViewEmpty
            {
                rootView.toggleVoiceRecButtonVisibility(true)
            }
            viewModel.resetCurrentReplyMessageIfNeeded()
            animateInputBarHeaderViewDestruction()
        }
    }
}

//MARK: - TABLE DELEGATE
extension ChatRoomViewController: UITableViewDelegate
{
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView?
    {
        guard !viewModel.isChatDeleted,
              viewModel.messageClusterRepository.messageClusters.indices.contains(section),
              viewModel.conversationInitializationStatus != .inProgress,
              let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: ReuseIdentifire.HeaderFooter.footer.identifire) as? SectionDateHeaderView else { return nil }
        
        let dateForSection = viewModel.messageClusterRepository.messageClusters[section].date.formattedAsRelativeDayLabel()
        headerView.setDate(dateText: dateForSection)
        return headerView
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return viewModel.conversationInitializationStatus == .inProgress ? 0 : 50
    }
    
    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int)
    {
        view.isHidden = viewModel.conversationInitializationStatus == .inProgress
        view.transform = .identity
        
        let isScrollActive = tableView.isTracking || tableView.isDragging || tableView.isDecelerating
        let viewportTopY = tableView.contentOffset.y + tableView.adjustedContentInset.top
        let isOverlayPinnedHeader = tableView.rectForHeader(inSection: section).minY < viewportTopY - 0.5
        (view as? SectionDateHeaderView)?.setDatePillVisible(isScrollActive || !isOverlayPinnedHeader,
                                                             animated: false)
    }
    
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat
    {
        if viewModel.conversationInitializationStatus == .inProgress {
            if let height = skeletonRowHeights[indexPath.row] {
                return height
            }
            let height = CGFloat((70...120).randomElement()!)
            skeletonRowHeights[indexPath.row] = height
            return height
        }
        
        return  UITableView.automaticDimension
    }
    
    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat
    {
        if viewModel.conversationInitializationStatus == .inProgress {
            return skeletonRowHeights[indexPath.row] ?? 90
        }

        // See FootNote.swift - [51]
        let clusters = viewModel.messageClusterRepository.messageClusters
        guard indexPath.section < clusters.count,
              indexPath.row < clusters[indexPath.section].items.count,
              let message = clusters[indexPath.section].items[indexPath.row].message
        else { return UITableView.automaticDimension }
        
        if let memoizedHeight = memoizedRowHeights[message.id] {
            return memoizedHeight
        }
        
        switch message.type
        {
        case .sticker: return StickerMessageCell.fixedRowHeight
        case .audio: return 90
        case .image, .imageText: return 280
        default: return UITableView.automaticDimension
        }
    }
    
    func tableView(_ tableView: UITableView,
                   didEndDisplaying cell: UITableViewCell,
                   forRowAt indexPath: IndexPath)
    {
        (cell as? StickerMessageCell)?.setVisible(false)
    }
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath)
    {
        // See FootNote.swift - [52]
        (cell as? StickerMessageCell)?.setVisible(true)
        cell.alpha = 1
        cell.transform = .identity
        
        if viewModel.messageClusterRepository.messageClusters.indices.contains(indexPath.section),
           viewModel.messageClusterRepository.messageClusters[indexPath.section].items.indices.contains(indexPath.row),
           let message = viewModel.messageClusterRepository.messageClusters[indexPath.section].items[indexPath.row].message,
           cell.frame.height > 0
        {
            memoizedRowHeights[message.id] = cell.frame.height
        }
        
        guard !viewModel.messageClusterRepository.messageClusters.isEmpty,
              didFinishInitialScrollToUnseenIndexPathIfAny else { return }
        
        if let newestIndexPath,
           indexPath == newestIndexPath,
           let lastItems = viewModel.messageClusterRepository.messageClusters.last?.items,
           lastItems.count > 1
        {
            let newestSenderId = lastItems[lastItems.count - 1].message?.senderId
            let previousSenderId = lastItems[lastItems.count - 2].message?.senderId
            
            if newestSenderId == previousSenderId
            {
                lastItems[lastItems.count - 2].toggleVisibilityOfSenderAvatar(false)
            }
        }
        
        let groupedClusterItems = viewModel.messageClusterRepository.messageClusters.map { $0.items }
        let totalItems = groupedClusterItems.flatMap { $0 }.count
        
        if let globalIndex = globalIndex(for: indexPath,
                                         in: groupedClusterItems)
        {
            // See FootNote.swift - [53]
            let shouldPaginateAnyway: Bool = viewModel.currentTotalMessagesCount < ObjectsPaginationLimit.localMessages * 3
            && paginateOldMessagesOnInitialChatOpen
             
            // See FootNote.swift - [54]
            guard didUserScrollSinceOpen else { return }

            if globalIndex >= totalItems - 6 && !viewModel.isAscendingPaginationComplete
            {
                paginateIfNeeded(ascending: true)
                return
            } else if (globalIndex <= 6) || shouldPaginateAnyway
            {
                paginateIfNeeded(ascending: false)
                return
            }
        }
    }
    
    func tableView(_ tableView: UITableView,
                   didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: false)
         
        guard let cell = tableView.cellForRow(at: indexPath) as? TargetPreviewable else {return}
        
        if let touchLocation = tableView.panGestureRecognizer.location(in: cell) as CGPoint?
        {
            dismissInputBarView()
            
            if cell.contentContainer.frame.contains(touchLocation)
            {
                guard cell.cellViewModel.message?.imagePath != nil,
                      let messageCell = cell as? TextImageMessageCell
                else {
                    return
                }
                initiatePhotoBrowserPresentation(from: messageCell)
            }
        }
    }
    
    private func initiatePhotoBrowserPresentation(from cell: TextImageMessageCell)
    {
        guard let imageView = cell.messageImageView else {return}
        let items = self.viewModel.mediaItems
        guard !items.isEmpty else { return }
        
        let initialIndex = items.firstIndex { $0.imagePath.lastPathComponent == cell.cellViewModel.message?.imagePath }
         
        self.photoBrowser.presentPhotoBrowser(
            on: self,
            usingItems: items,
            initialIndex: initialIndex ?? 0,
            originImageView: imageView
        )
    }
    
    func globalIndex(for indexPath: IndexPath, in groupedData: [[MessageItem]]) -> Int?
    {
        guard indexPath.section < groupedData.count else { return nil }
        
        var index = 0
        for section in 0..<indexPath.section {
            index += groupedData[section].count
        }
        index += indexPath.row
        return index
    }
    
    private func paginateIfNeeded(ascending: Bool)
    {
        Task { @MainActor in
            // See FootNote.swift - [55]
            guard !self.isLocalPaginationRunning else { return }
            self.isLocalPaginationRunning = true
            defer { self.isLocalPaginationRunning = false }

            self.viewModel.isLocalPaginationActive = true

            if await viewModel.paginateAdditionalLocalMessages(ascending: ascending)
            {
                applyPaginationChanges(didPrependMessages: !ascending)
                
                viewModel.isLocalPaginationActive = false
                
                if let startMessage = viewModel.lastPaginatedMessage
                {
                    viewModel.messageListenerService?.addListenerToExistingMessages(
                        startAtMesssage: startMessage,
                        ascending: !ascending,
                        limit: ObjectsPaginationLimit.localMessages)
                }

                // See FootNote.swift - [56]
                if ascending, !viewModel.isAscendingPaginationComplete,
                   !isCatchingUpWithRecentMessage, isNewestIndexPathVisible()
                {
                    DispatchQueue.main.async {
                        self.paginateIfNeeded(ascending: true)
                    }
                }
                return
            }
            
            viewModel.isLocalPaginationActive = false
            if !isNetworkPaginationRunning
            {
                isNetworkPaginationRunning = true
                await viewModel.remoteMessagePaginator?.perform {
                    await preformRemotePagination(ascending: ascending)
                }
            }
        }
    }
    
    // See FootNote.swift - [16]
    private func applyPaginationChanges(
        didPrependMessages: Bool,
        completion: (() -> Void)? = nil)
    {
        let tableView = rootView.tableView
        let currentOffsetY = tableView.contentOffset.y
        let previousContentHeight = tableView.contentSize.height
        let anchorCell = tableView.indexPathsForVisibleRows?.min()
            .flatMap { tableView.cellForRow(at: $0) }
        let previousMinY = anchorCell.flatMap { cell -> CGFloat? in
            guard let indexPath = tableView.indexPath(for: cell) else { return nil }
            return tableView.rectForRow(at: indexPath).minY
        }

        self.shouldIgnoreUnseenMessagesUpdate = true

        UIView.animate(withDuration: 0.0)
        {
            self.dataSourceManager.configureSnapshot(animationType: .automatic)
        }

        if let anchorCell,
           let previousMinY,
           let newAnchorIndexPath = tableView.indexPath(for: anchorCell)
        {
            let newMinY = tableView.rectForRow(at: newAnchorIndexPath).minY
            tableView.contentOffset.y = currentOffsetY + (newMinY - previousMinY)
        }
        else if didPrependMessages
        {
            tableView.contentOffset.y = currentOffsetY
                + (tableView.contentSize.height - previousContentHeight)
        }
        
        self.updateTopContentInsetToAnchorContentAtBottom()
        
        self.shouldIgnoreUnseenMessagesUpdate = false
        completion?()
    }
    
    @discardableResult
    private func preformRemotePagination(ascending: Bool) async -> Bool
    {
        var didPaginate = false
        do {
            let direction: PaginationDirection = ascending ?
                .ascending : .descending
            switch try await viewModel.paginateRemoteMessages(direction: direction)
            {
            case .didPaginate:
                didPaginate = true
                await MainActor.run
                {
                    // See FootNote.swift - [16]
                    let tableView = self.rootView.tableView
                    let anchorCell = tableView.indexPathsForVisibleRows?.min()
                        .flatMap { tableView.cellForRow(at: $0) }
                    let previousMinY = anchorCell.flatMap { cell -> CGFloat? in
                        guard let indexPath = tableView.indexPath(for: cell) else { return nil }
                        return tableView.rectForRow(at: indexPath).minY
                    }
                    let currentOffsetY = tableView.contentOffset.y
                    let previousContentHeight = tableView.contentSize.height
                    
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    
                    self.shouldIgnoreUnseenMessagesUpdate = true
                    
                    self.dataSourceManager.configureSnapshot(
                        animationType: .automatic)
                    {
                        self.shouldIgnoreUnseenMessagesUpdate = false
                        
                        if let anchorCell,
                           let previousMinY,
                           let newAnchorIndexPath = tableView.indexPath(for: anchorCell)
                        {
                            let newMinY = tableView.rectForRow(at: newAnchorIndexPath).minY
                            tableView.contentOffset.y = currentOffsetY + (newMinY - previousMinY)
                        }
                        else if direction == .descending
                        {
                            tableView.contentOffset.y = currentOffsetY
                                + (tableView.contentSize.height - previousContentHeight)
                        }
                        
                        self.updateTopContentInsetToAnchorContentAtBottom()
                        
                        CATransaction.commit()
                        self.isNetworkPaginationRunning = false

                        // See FootNote.swift - [56]
                        if direction == .ascending,
                           !self.viewModel.isAscendingPaginationComplete,
                           !self.isCatchingUpWithRecentMessage,
                           self.isNewestIndexPathVisible()
                        {
                            DispatchQueue.main.async {
                                self.paginateIfNeeded(ascending: true)
                            }
                        }
                    }
                }
            default:
                self.isNetworkPaginationRunning = false
                break
            }
        } catch {
            print("Could not update conversation with additional messages: \(error)")
            self.isNetworkPaginationRunning = false
        }

        return didPaginate
    }

    private func catchUpAndScrollToNewestMessage()
    {
        guard didFinishInitialScrollToUnseenIndexPathIfAny else
        {
            scrollToNewestMessage(animated: true)
            return
        }

        guard !isCatchingUpWithRecentMessage,
              !viewModel.isAscendingPaginationComplete
        else {
            scrollToNewestMessage(animated: true)
            return
        }

        isCatchingUpWithRecentMessage = true
        rootView.setScrollBadgeLoading(true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isCatchingUpWithRecentMessage = false
                self.rootView.setScrollBadgeLoading(false)
            }

            let catchUpStartedAt = Date()

            // See FootNote.swift - [57]
            var pagesFetched = 0
            while !self.viewModel.isAscendingPaginationComplete,
                  pagesFetched < 40
            {
                self.viewModel.isLocalPaginationActive = true
                if await self.viewModel.paginateAdditionalLocalMessages(ascending: true)
                {
                    self.applyPaginationChanges(didPrependMessages: false)
                    self.viewModel.isLocalPaginationActive = false

                    if let startMessage = self.viewModel.lastPaginatedMessage
                    {
                        self.viewModel.messageListenerService?.addListenerToExistingMessages(
                            startAtMesssage: startMessage,
                            ascending: false,
                            limit: ObjectsPaginationLimit.localMessages)
                    }

                    pagesFetched += 1
                    try? await Task.sleep(for: .milliseconds(50))
                    continue
                }
                self.viewModel.isLocalPaginationActive = false

                if self.isNetworkPaginationRunning
                {
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }

                self.isNetworkPaginationRunning = true
                let didPaginate = await self.preformRemotePagination(ascending: true)
                if !didPaginate { break }
                pagesFetched += 1
            }

            while self.isNetworkPaginationRunning
            {
                try? await Task.sleep(for: .milliseconds(100))
            }

            let loadingElapsed = Date().timeIntervalSince(catchUpStartedAt)
            if loadingElapsed < 0.5
            {
                try? await Task.sleep(for: .seconds(0.4 - loadingElapsed))
            }

            self.scrollToNewestMessage(animated: true, flightDuration: 0.5)
        }
    }
}

////MARK: - SCROLL VIEW DELEGATE
extension ChatRoomViewController: UIScrollViewDelegate
{
    func scrollViewDidScroll(_ scrollView: UIScrollView)
    {
        // See FootNote.swift - [13]
        if shouldIgnoreUnseenMessagesUpdate
        {
            self.pendingIndexPathForSeenStatusCheck = nil
            return
        }
        
        if isInitialHeightCascadeWindowActive,
           didFinishInitialScrollToUnseenIndexPathIfAny == false,
           !scrollView.isTracking,
           !scrollView.isDragging,
           !scrollView.isDecelerating,
           !isScrollingToNewestMessage
        {
            DispatchQueue.main.async {
                guard self.isInitialHeightCascadeWindowActive,
                      !self.rootView.tableView.isTracking,
                      !self.rootView.tableView.isDragging,
                      !self.rootView.tableView.isDecelerating,
                      !self.isScrollingToNewestMessage
                else { return }
                
                if let initialLandingIndexPath = self.initialLandingIndexPath {
                    self.settleScroll(at: initialLandingIndexPath)
                } else {
                    self.settleScrollAtNewestMessage()
                }
            }
        }

        triggerUpdateUnseenMessagesCheck()

        if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
        {
            isNewestCellFullyVisible ?
            toggleScrollBadgeButtonVisibility(shouldBeHidden: true)
            :
            toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
        else if isNewestCellFullyVisible
        {
            toggleScrollBadgeButtonVisibility(shouldBeHidden: true)
        }
    }
    
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView)
    {
        triggerUpdateUnseenMessagesCheck()

        toggleSectionHeaderVisibility(isScrollActive: false)

        applyPendingStickerToKeyboardRelayoutIfNeeded()
        rootView.releaseRetiredStickerPanelsIfIdle()
    }
    
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool)
    {
        triggerUpdateUnseenMessagesCheck()

        toggleSectionHeaderVisibility(isScrollActive: decelerate)

        guard !decelerate else { return }
        applyPendingStickerToKeyboardRelayoutIfNeeded()
        rootView.releaseRetiredStickerPanelsIfIdle()
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // See FootNote.swift - [58]
        restorePressedCell()

        didUserScrollSinceOpen = true

        isScrollingToNewestMessage = false
        
        toggleSectionHeaderVisibility(isScrollActive: true)
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView)
    {
        triggerUpdateUnseenMessagesCheck()
        
        if !isNewestCellFullyVisible
        {
            toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
    }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView)
    {
        if isScrollingToNewestMessage
        {
            isScrollingToNewestMessage = false
            settleScrollAtNewestMessage()
        }
        
        triggerUpdateUnseenMessagesCheck()
        
        toggleSectionHeaderVisibility(isScrollActive: false)
    }
    
    private func triggerUpdateUnseenMessagesCheck()
    {
        unseenMessagesCheckTrigger.send(())
    }
    
    private func updateSeenStatusForVisibleMessages()
    {
        guard !shouldIgnoreUnseenMessagesUpdate else { return }
        
        if viewModel.shouldHideJoinGroupOption
        {
            if let index = findNewestVisibleIndexPath()
            {
                updateMessageSeenStatusIfNeeded(index)
            }
        }
    }
}

//MARK: - ScrollView helper functions
extension ChatRoomViewController
{
    private func findNewestVisibleIndexPath() -> IndexPath?
    {
        if let visibleIndices = rootView.tableView.indexPathsForVisibleRows?.sorted(),
           let lastVisible = visibleIndices.last(where: { checkIfCellIsFullyVisible(at: $0) })
        {
            return lastVisible
        }
        return nil
    }

    private func reconcileSectionHeaderVisibilityAfterOffsetShift(animated: Bool)
    {
        let tableView = rootView.tableView
        let isScrollActive = tableView.isTracking || tableView.isDragging || tableView.isDecelerating
        toggleSectionHeaderVisibility(isScrollActive: isScrollActive, withAnimation: animated)
    }
    
    private func toggleSectionHeaderVisibility(isScrollActive: Bool, withAnimation: Bool = true)
    {
        let tableView = rootView.tableView
        
        guard let visibleIndices = tableView.indexPathsForVisibleRows
        else { return }
        
        // See FootNote.swift - [30]
        let viewportTopY = tableView.contentOffset.y + tableView.adjustedContentInset.top
        
        for section in Set(visibleIndices.map(\.section))
        {
            guard let headerView = tableView.headerView(forSection: section)
            else { continue }
            
            let isOverlayPinnedHeader = tableView.rectForHeader(inSection: section).minY < viewportTopY - 0.5
            let isPillVisible = isScrollActive || !isOverlayPinnedHeader
            
            (headerView as? SectionDateHeaderView)?.setDatePillVisible(isPillVisible,
                                                                       animated: withAnimation)
        }
    }
}

//MARK: - Message selection menu (custom long-press presentation)
extension ChatRoomViewController
{
    private struct PressedMessageSource
    {
        let bubbleSourceView: UIView
        let optionGroups: [[MessageMenuOption]]
        let message: Message
    }

    @objc private func handleTableLongPress(_ gesture: UILongPressGestureRecognizer)
    {
        switch gesture.state
        {
        case .began:
            // See FootNote.swift - [59]
            guard dragableCell == nil else
            {
                restorePressedCell()
                return
            }
            presentMessageMenu(at: gesture.location(in: rootView.tableView))
        case .ended, .cancelled, .failed:
            restorePressedCell()
        default:
            break
        }
    }

    private func handlePressDown(at locationInTable: CGPoint)
    {
        // See FootNote.swift - [60]
        let table = rootView.tableView
        guard viewModel.shouldHideJoinGroupOption,
              messageMenuPresenter == nil,
              dragableCell == nil,
              !table.isDragging,
              !table.isDecelerating,
              let source = resolveMenuSource(at: locationInTable)
        else { return }

        pressedBubbleSource = source
        pressedBubbleContainer = source.bubbleSourceView

        guard !excludesPressFeedback(at: locationInTable) else { return }

        pendingPreviewCapture = MessageMenuPresenter.captureBubbleImage(
            from: source.bubbleSourceView,
            afterScreenUpdates: false)

        pendingPressInWork?.cancel()
        let pressInWork = DispatchWorkItem { [weak self] in
            self?.startPressInShrink()
        }
        pendingPressInWork = pressInWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: pressInWork)
    }

    private func startPressInShrink()
    {
        guard messageMenuPresenter == nil,
              let source = pressedBubbleSource
        else { return }

        UIView.animate(withDuration: 0.6,
                       delay: 0,
                       usingSpringWithDamping: 0.85,
                       initialSpringVelocity: 0.1,
                       options: [.beginFromCurrentState])
        {
            source.bubbleSourceView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        }
    }

    private func restorePressedCell()
    {
        pendingPressInWork?.cancel()
        pendingPressInWork = nil
        pressedBubbleSource = nil
        pendingPreviewCapture = nil
        guard let container = pressedBubbleContainer else { return }
        pressedBubbleContainer = nil
        UIView.animate(withDuration: 0.35,
                       delay: 0,
                       usingSpringWithDamping: 0.8,
                       initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState])
        {
            container.transform = .identity
        }
    }

    private func presentMessageMenu(at locationInTable: CGPoint)
    {
        guard viewModel.shouldHideJoinGroupOption,
              messageMenuPresenter == nil,
              !rootView.tableView.isDragging,
              !rootView.tableView.isDecelerating,
              let source = pressedBubbleSource ?? resolveMenuSource(at: locationInTable)
        else
        {
            restorePressedCell()
            return
        }

        pressedBubbleContainer = nil
        pressedBubbleSource = nil
        pendingPressInWork?.cancel()
        pendingPressInWork = nil
        self.messageMenuPresenter = MessageMenuPresenter(
            rootView: self.rootView,
            message: source.message,
            bubbleSourceView: source.bubbleSourceView,
            optionGroups: source.optionGroups,
            preCapturedImage: pendingPreviewCapture,
            onReactionSelection: { [weak self] reactionEmoji in
                self?.viewModel.updateReactionInDataBase(reactionEmoji, from: source.message)
            },
            onFinished: { [weak self] in
                self?.messageMenuPresenter = nil
            }
        )
        pendingPreviewCapture = nil

        triggerHapticFeedback(style: .medium)
        messageMenuPresenter?.present()
    }

    private func excludesPressFeedback(at locationInTable: CGPoint) -> Bool
    {
        let table = rootView.tableView
        guard let indexPath = table.indexPathForRow(at: locationInTable),
              let voiceCell = table.cellForRow(at: indexPath) as? VoiceMessageCell
        else { return false }
        return voiceCell.excludesPressFeedback(
            at: table.convert(locationInTable, to: voiceCell))
    }

    private func resolveMenuSource(
        at locationInTable: CGPoint
    ) -> PressedMessageSource?
    {
        let table = rootView.tableView
        guard let indexPath = table.indexPathForRow(at: locationInTable),
              let cell = table.cellForRow(at: indexPath)
        else { return nil }

        let menuBuilder = MessageMenuBuilder(
            viewModel: self.viewModel,
            rootView: self.rootView,
            cell: cell
        )
        { [weak self] actionOption in
            self?.handleContextMenuSelectedAction(
                actionOption: actionOption
            )
        }

        // See FootNote.swift - [61]
        if let eventCell = cell as? MessageEventCell,
           let message = eventCell.cellViewModel.message
        {
            let tapLocationInCell = eventCell.contentView.convert(locationInTable, from: table)
            guard eventCell.contentContainer.frame.contains(tapLocationInCell) else { return nil }

            return PressedMessageSource(
                bubbleSourceView: eventCell.contentContainer,
                optionGroups: menuBuilder.buildMenuOptionGroups(event: message),
                message: message)
        }
        else if let messageCell = cell as? TargetPreviewable,
                let message = messageCell.cellViewModel.message
        {
            let tapLocationInCell = messageCell.contentView.convert(locationInTable, from: table)
            guard messageCell.contentContainer.frame.contains(tapLocationInCell) else { return nil }

            (messageCell as? VoiceMessageCell)?.onWaveformScrubBegan = { [weak self] in
                self?.restorePressedCell()
            }

            return PressedMessageSource(
                bubbleSourceView: messageCell.contentContainer,
                optionGroups: menuBuilder.buildMenuOptionGroups(message: message),
                message: message)
        }
        return nil
    }

    private func handleContextMenuSelectedAction(
        actionOption: InputBarHeaderView.Mode
    )
    {
        self.rootView.setupInputBarHeaderView(mode: actionOption)
        self.addGestureToCloseBtn()
        self.rootView.messageTextView.becomeFirstResponder()
        self.inputMessageTextViewDelegate.textViewDidChange(self.rootView.messageTextView)

        if case .image(_) = actionOption,
           self.rootView.sendMessageButton.isHidden
        {
            self.rootView.toggleVoiceRecButtonVisibility(false)
        }
    }
}

//MARK: Draggable cell
extension ChatRoomViewController: UIGestureRecognizerDelegate
{
    @objc private func handleTablePan(_ gesture: UIPanGestureRecognizer)
    {
        let table = self.rootView.tableView
        let location = gesture.location(in: table)
        let translation = gesture.translation(in: table)
        
        var translationX = translation.x
        let dragTreshhold: CGFloat = 50.0
        let resistanceFactor: CGFloat = 0.30
        
        switch gesture.state
        {
        case .began:
            guard viewModel.shouldHideJoinGroupOption else { return }
            // See FootNote.swift - [62]
            guard messageMenuPresenter == nil else { return }
            guard let indexPath = table.indexPathForRow(at: location),
                  let dragableCell = table.cellForRow(at: indexPath) as? MessageCellDragable else {return}
            self.dragableCell = dragableCell
            self.draggingCellOriginalCenter = dragableCell.center
            restorePressedCell()
        case .changed:
            guard translation.x < 0 else {return}
            
            let absX = abs(translationX)
            
            if absX >= dragTreshhold
            {
                let excess = absX - dragTreshhold
                let resitance = excess * resistanceFactor
                translationX = -dragTreshhold - resitance
                if !hapticWasInitiated {
                    self.triggerHapticFeedback(style: .heavy)
                    self.hapticWasInitiated = true
                }
            }
            self.dragableCell?.center = CGPoint(
                x: draggingCellOriginalCenter.x + translationX,
                y: draggingCellOriginalCenter.y
            )
        case .cancelled, .ended:
            UIView.animate(withDuration: 0.25) {
                self.dragableCell?.center = self.draggingCellOriginalCenter
            }
            self.hapticWasInitiated = false
            
            if let dragableCell = self.dragableCell,
               translation.x < 0,
               abs(translationX) >= dragTreshhold
            {
                self.viewModel.currentlyReplyToMessageID = dragableCell.messageID
                self.handleContextMenuSelectedAction(
                    actionOption: .reply(
                        senderName: dragableCell.messageSenderName,
                        text: dragableCell.messageText,
                        image: dragableCell.messageImage)
                )
            }
            
            self.dragableCell = nil
        default: break
        }
    }
}

//MARK: - Gesture delegate
extension ChatRoomViewController
{
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool
    {
        guard let panGesture = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }
        
        guard viewModel.shouldHideJoinGroupOption else {
            return false
        }
        
        let translation = panGesture.translation(in: rootView.tableView)
        
        if abs(translation.x) <= abs(translation.y) {
            return false
        }
        
        let location = panGesture.location(in: rootView.tableView)
        guard let indexPath = rootView.tableView.indexPathForRow(at: location),
              let _ = rootView.tableView.cellForRow(at: indexPath) as? MessageCellDragable else {
            return false
        }
        
        return true
    }

    // See FootNote.swift - [63]
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool
    {
        guard gestureRecognizer is PressFeedbackLongPressRecognizer
                || otherGestureRecognizer is PressFeedbackLongPressRecognizer
        else { return false }

        return !(gestureRecognizer is UIPanGestureRecognizer)
            && !(otherGestureRecognizer is UIPanGestureRecognizer)
    }
}

//MARK: - SkeletonView animation
extension ChatRoomViewController
{
    private func toggleSkeletonAnimation(_ state: SkeletonAnimationState)
    {
        switch state {
        case .initiated:
            skeletonRowHeights.removeAll()
            rootView.tableView.estimatedRowHeight = 50 // See FootNote.swift - [17]
            dataSourceManager.setSkeletonDisplay(displayed: true)
            updateTopContentInsetToAnchorContentAtBottom()
            rootView.tableView.isScrollEnabled = false
            rootView.tableView.isUserInteractionEnabled = false
        case .terminated:
            rootView.tableView.estimatedRowHeight = UITableView.automaticDimension // See FootNote.swift - [17]
            dataSourceManager.setSkeletonDisplay(displayed: false)
            rootView.tableView.isScrollEnabled = true
            rootView.tableView.isUserInteractionEnabled = true
            skeletonRowHeights.removeAll()
        default: break
        }
    }
}

extension ChatRoomViewController
{
    enum CellVisibilityStatus {
        case visible
        case underInputBar
        case offScreen
    }
}
