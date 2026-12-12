//
//  ConversationViewController.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/3/23.

// See FootNote.swift - [31]

import UIKit
import SwiftUI
import Combine

/// Thin composition root for the chat screen. Feature behaviour lives in
/// the controllers under View/Coordinators (scroll, layout, pagination,
/// composer, gestures, seen-status, table delegate); this class only owns
/// lifecycle, wiring and binding the controllers together.
final class ChatRoomViewController: UIViewController
{
    weak var coordinatorDelegate :Coordinator?

    private var dataSourceManager : ConversationDataSourceManager!
    private var customNavigationBar :ChatRoomNavigationBar!
    private var rootView: ChatRoomRootView!
    private var viewModel: ChatRoomViewModel!
    private var inputMessageTextViewDelegate: InputBarTextViewDelegate!
    private var subscriptions = Set<AnyCancellable>()

    private var scrollCoordinator: ChatRoomScrollCoordinator!
    private var paginationCoordinator: ChatRoomPaginationCoordinator!
    private var layoutCoordinator: ChatRoomLayoutCoordinator!
    private var messageComposer: ChatRoomMessageComposer!
    private var gestureHandler: ChatRoomGestureHandler!
    private var seenStatusTracker: ChatRoomSeenStatusTracker!
    private var tableDelegate: ChatRoomTableDelegate!

    // See FootNote.swift - [33]
    private var didFinalizeConversationSetup: Bool = false
    // See FootNote.swift - [34]
    private var didFinishControllerSetup: Bool = false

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
        
        messageComposer.terminateAudioSession()
    }
    
    deinit {
        print("ChatRoomVC deinit")
        cleanUp()
    }

    private func setupController()
    {
        self.makeControllers()
        self.configureTableView()
        self.performAdditionalSetupForRootView()
        self.gestureHandler.addGestureToTableView()
        self.setNavigationBarItems()
        self.addTargetsToButtons()
        self.layoutCoordinator.addKeyboardNotificationObservers()
        self.setupBinding()
        self.layoutCoordinator.updateTableViewBottomInset(animated: false)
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
        self.rootView.tableView.delegate = self.tableDelegate

        let chatType: ChatType = viewModel.conversation?.isGroup == true ? ._group : ._private
        let layoutProvider: MessageLayoutManager = .init(chatType: chatType,
                                                         sourceProvider: self.viewModel.messageClusterRepository)
        self.dataSourceManager = ConversationDataSourceManager(
            dataProvider: self.viewModel.messageClusterRepository,
            layoutProvider: layoutProvider,
            tableView: self.rootView.tableView
        )
        scrollCoordinator.dataSourceManager = dataSourceManager
        paginationCoordinator.dataSourceManager = dataSourceManager
        messageComposer.dataSourceManager = dataSourceManager
        tableDelegate.dataSourceManager = dataSourceManager
    }

    private func addTargetsToButtons()
    {
        rootView.scrollBadgeButton.addTarget(paginationCoordinator, action: #selector(ChatRoomPaginationCoordinator.scrollToBottomBtnWasTapped), for: .touchUpInside)
        rootView.sendMessageButton.addTarget(messageComposer, action: #selector(ChatRoomMessageComposer.sendMessageButtonWasTapped), for: .touchUpInside)
        rootView.addPictureButton.addTarget(messageComposer, action: #selector(ChatRoomMessageComposer.addPicture), for: .touchUpInside)
        rootView.sendEditMessageButton.addTarget(messageComposer, action: #selector(ChatRoomMessageComposer.editMessageBtnWasTapped), for: .touchUpInside)
        rootView.joinChatRoomButton.addTarget(messageComposer, action: #selector(ChatRoomMessageComposer.joinGroupBtnWasTapped), for: .touchUpInside)
        rootView.voiceRecButton.addTarget(messageComposer, action: #selector(ChatRoomMessageComposer.beginVoiceRecording), for: .touchUpInside)
    }

    private func refreshTableView()
    {
        self.tableDelegate.toggleSkeletonAnimation(.terminated)
        self.dataSourceManager.configureSnapshot(animationType: .none)
        self.view.layoutIfNeeded()
        self.layoutCoordinator.updateTableViewBottomInset(animated: false)
        self.scrollCoordinator.updateTopContentInsetToAnchorContentAtBottom()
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
        self.scrollCoordinator.didFinishInitialScrollToUnseenIndexPathIfAny = false
        
        refreshTableView()
        
        if let unseenIndexPath {
            self.scrollCoordinator.scrollToCell(at: unseenIndexPath)
        } else {
            self.scrollCoordinator.scrollToBottom(animated: false, delayed: false)
        }

        if !scrollCoordinator.isNewestCellFullyVisible {
            rootView.layoutIfNeeded()
            scrollCoordinator.toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
        
        scrollCoordinator.isInitialHeightCascadeWindowActive = true
        executeAfter(seconds: 1.5) {
            self.scrollCoordinator.isInitialHeightCascadeWindowActive = false
        }
        
        executeAfter(seconds: 1.0) {
            self.scrollCoordinator.didFinishInitialScrollToUnseenIndexPathIfAny = true
            self.paginationCoordinator.paginateOldMessagesOnInitialChatOpen = false

            if !self.scrollCoordinator.isNewestCellFullyVisible {
                self.scrollCoordinator.toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
            }
        }
        
        if viewModel.authParticipantUnreadMessagesCount > 0
        {
            seenStatusTracker.triggerUpdateUnseenMessagesCheck()
        }
        
        scrollCoordinator.toggleSectionHeaderVisibility(isScrollActive: false, withAnimation: false)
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
            self?.layoutCoordinator.updateTableLayoutAlongsideInputBarHeader(animated: true)
        }
        
        AudioSessionManager.shared.$currentRecordingTime
            .sink { [weak self] time in
                self?.messageComposer.updateRecordingTime(time)
            }.store(in: &subscriptions)
        
        Publishers.Merge(
            rootView.cancelRecordingSubject,
            AudioSessionManager.shared.recordCancellationSubject
        )
        .sink { [weak self] _ in
            self?.messageComposer.handleRecordingCancellation()
        }.store(in: &subscriptions)
        
        inputMessageTextViewDelegate.$isTextViewEmpty
            .dropFirst()
            .sink { [weak self] isEmpty in
                
                if case .image(_) = self?.rootView.inputBarHeader?.mode { return }
                
                let shouldBeVisible = isEmpty
                self?.rootView.toggleVoiceRecButtonVisibility(shouldBeVisible)
            }.store(in: &subscriptions)
        
        seenStatusTracker.unseenMessagesCheckTrigger
            .throttle(for: .milliseconds(200), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?.seenStatusTracker.updateSeenStatusForVisibleMessages()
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
                case .inProgress: self.tableDelegate.toggleSkeletonAnimation(.initiated)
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
                    self.scrollCoordinator.handleMessagesRemoval()
                    return
                }
                
                var updateType = updateType
                // See FootNote.swift - [3]
                if !self.scrollCoordinator.didFinishInitialScrollToUnseenIndexPathIfAny {
                    updateType = .none
                }
                // See FootNote.swift - [16]
                let wasAnchoredAtBottom = abs(self.scrollCoordinator.bottomOffsetY(for: self.rootView.tableView)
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
                   self.scrollCoordinator.handleNewMessageDisplay()
                {
                    // See FootNote.swift - [37]
                }
                else
                {
                    self.scrollCoordinator.updateTopContentInsetToAnchorContentAtBottom()

                }

            }.store(in: &subscriptions)
        
        inputMessageTextViewDelegate.lineNumberModificationSubject
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.main)
            .sink { [weak self] updatedLinesNumber, currentLinesNumber in
                self?.layoutCoordinator.adjustTableViewContent(withUpdatedNumberOfLines: updatedLinesNumber,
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
                self?.layoutCoordinator.handleContentOffsetChange()
            }
            .store(in: &subscriptions)
        
        ChatManager.shared.newStickerSubject
            .sink { [weak self] sticker in
                    self?.messageComposer.createStickerMessage(sticker)
            }.store(in: &subscriptions)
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

    private func makeControllers()
    {
        scrollCoordinator = ChatRoomScrollCoordinator(rootView: rootView, viewModel: viewModel)
        paginationCoordinator = ChatRoomPaginationCoordinator(rootView: rootView, viewModel: viewModel)
        seenStatusTracker = ChatRoomSeenStatusTracker(rootView: rootView, viewModel: viewModel)
        layoutCoordinator = ChatRoomLayoutCoordinator(rootView: rootView, viewModel: viewModel, inputMessageTextViewDelegate: inputMessageTextViewDelegate)
        messageComposer = ChatRoomMessageComposer(rootView: rootView, viewModel: viewModel, inputMessageTextViewDelegate: inputMessageTextViewDelegate)
        gestureHandler = ChatRoomGestureHandler(rootView: rootView, viewModel: viewModel)
        tableDelegate = ChatRoomTableDelegate(rootView: rootView, viewModel: viewModel)

        paginationCoordinator.scrollCoordinator = scrollCoordinator
        seenStatusTracker.scrollCoordinator = scrollCoordinator
        seenStatusTracker.paginationCoordinator = paginationCoordinator
        layoutCoordinator.scrollCoordinator = scrollCoordinator
        layoutCoordinator.gestureHandler = gestureHandler
        messageComposer.scrollCoordinator = scrollCoordinator
        messageComposer.layoutCoordinator = layoutCoordinator
        messageComposer.gestureHandler = gestureHandler
        messageComposer.presentingViewController = self
        gestureHandler.messageComposer = messageComposer
        gestureHandler.layoutCoordinator = layoutCoordinator
        tableDelegate.scrollCoordinator = scrollCoordinator
        tableDelegate.paginationCoordinator = paginationCoordinator
        tableDelegate.seenStatusTracker = seenStatusTracker
        tableDelegate.layoutCoordinator = layoutCoordinator
        tableDelegate.gestureHandler = gestureHandler
        tableDelegate.presentingViewController = self
    }
}
