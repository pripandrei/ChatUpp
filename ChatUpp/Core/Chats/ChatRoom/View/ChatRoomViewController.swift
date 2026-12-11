//
//  ConversationViewController.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/3/23.

// NOTE: The conversation table view is a STANDARD (non-inverted) table:
// index 0 / section 0 is the OLDEST message, the last row is the NEWEST.
// The table is pinned to the whole root view and the input bar overlays its
// bottom edge, so bottom content insets keep the newest message visible.


import UIKit
import SwiftUI
import Photos
import PhotosUI
import Combine
import SKPhotoBrowser

final class ChatRoomViewController: UIViewController
{
    weak var coordinatorDelegate :Coordinator?
    
    /// Presents the custom long-press message menu (blur + flown bubble +
    /// reaction panel + system-look menu card); see `MessageMenuPresenter`.
    private var messageMenuPresenter: MessageMenuPresenter?
    /// The bubble currently shrunk by the press-in feedback; restored on any
    /// non-began long-press state, or handed over to the presenter when the
    /// preview begins.
    private weak var pressedBubbleContainer: UIView?
    /// The resolved press target (view + message + menu options) captured at
    /// touch-down, so the preview uses exactly what was captured, not a
    /// re-resolved lookup (cells may move between press-down and initiation).
    private var pressedBubbleSource: PressedMessageSource?
    /// The scheduled press-in shrink; cancelled when the fingers leave before
    /// it fires, so brief touches never start pressing.
    private var pendingPressInWork: DispatchWorkItem?
    /// Full-size snapshot captured at touch-down (before the shrink), consumed
    /// by the presenter at initiation. Lets the preview fly without paying the
    /// capture cost at that moment, and without the transform reset/restore
    /// dance that flashed the message at full size mid-shrink.
    private var pendingPreviewCapture: UIImage?

    private var pendingIndexPathForSeenStatusCheck: IndexPath?
    private var isNetworkPaginationRunning: Bool = false
    private var isLocalPaginationRunning: Bool = false
    private var isCatchingUpWithRecentMessage: Bool = false
    /// Latched on the user's first drag since open. Until then, layout-driven
    /// `willDisplay` bursts (rows measured at both edges during batch applies
    /// right after landing) must not masquerade as scroll-to-edge triggers.
    private var didUserScrollSinceOpen: Bool = false
    
    private var dragableCell: MessageCellDragable?
    private var draggingCellOriginalCenter: CGPoint = .zero
    private var hapticWasInitiated: Bool = false
    
    private var messageImage: UIImage? = nil
    private var shouldIgnoreUnseenMessagesUpdate: Bool = false
    /// all scroll-event driven unseen-message checks funnel through this
    /// subject: it is throttled (leading + latest) so rapid scroll events
    /// coalesce into one check per 0.2s instead of spawning a sync task each
    private let unseenMessagesCheckTrigger = PassthroughSubject<Void, Never>()
    
    private var dataSourceManager : ConversationDataSourceManager!
    private var customNavigationBar :ChatRoomNavigationBar!
    private var rootView: ChatRoomRootView!
    private var viewModel: ChatRoomViewModel!
    private var inputMessageTextViewDelegate: InputBarTextViewDelegate!
    private var subscriptions = Set<AnyCancellable>()
    private lazy var alertPresenter: AlertPresenter = .init()

    private var isKeyboardHidden: Bool = true
    /// Set when a sticker->keyboard swap's height reconciliation is
    /// deferred because the table is still scrolling (see
    /// `keyboardWillShow`); applied when the scroll settles
    private var pendingStickerToKeyboardRelayout: NSNotification?
    private var didFinishInitialScrollToUnseenIndexPathIfAny: Bool = false
    private var paginateOldMessagesOnInitialChatOpen: Bool = true
    /// set while the animated scroll-to-newest flight is running, so its
    /// completion (`scrollViewDidEndScrollingAnimation`) can re-land the view
    /// on the real bottom edge - see `settleScrollAtNewestMessage`.
    private var isScrollingToNewestMessage: Bool = false
    private var messageFlightDisplayLink  : CADisplayLink?
    private var messageFlightStartOffsetY : CGFloat = 0
    private var messageFlightTargetOffsetY: CGFloat = 0
    private var messageFlightStartedAt    : CFTimeInterval = 0
    private var messageFlightDuration     : TimeInterval = 0
    /// Last self-sized height per message, fed back as the row estimate:
    /// without it every diffable apply re-estimates off-screen rows from the
    /// static per-type guesses, and `contentSize` balloons/deflates by
    /// hundreds of points on each listener update (the offset can't follow
    /// that, so the table drifts off the bottom anchor)
    private var memoizedRowHeights: [String: CGFloat] = [:]
    /// Guards `finalizeConversationSetup()` against a second invocation:
    /// both the debounced `$conversationInitializationStatus` subscription and
    /// `viewDidLayoutSubviews` can observe `.finished`, and re-running would
    /// re-apply the snapshot and re-scroll (the "table shifts back and forth
    /// on chat room open" bug).
    private var didFinalizeConversationSetup: Bool = false
    /// True only after every step of `setupController()` has run. `viewDidLayoutSubviews`
    /// can fire mid-setup (e.g. `performAdditionalSetupForRootView` forces a layout pass
    /// via `setInputBarParametersVisibility` -> `layoutIfNeeded`), and for a fresh chat
    /// the initialization status is already `.finished` at that point - without this
    /// guard `finalizeConversationSetup` would run before `dataSourceManager` exists.
    private var didFinishControllerSetup: Bool = false
    
    /// Active for a short window after the initial landing: on a freshly
    /// fetched chat the landing targets a content size built on ESTIMATED row
    /// heights, and over the next frames the real self-sized heights cascade
    /// in (contentSize shrinks/grows by hundreds of points). UIKit's own
    /// offset compensation during that cascade strands the viewport away from
    /// the landing anchor (the "room opens a bit offset" bug - the newest
    /// messages end up cut below the fold). While the window is active, every
    /// offset change re-lands the view on its anchor until the position is
    /// stable; the cascade completes well inside the window.
    private var isInitialHeightCascadeWindowActive: Bool = false
    /// The row the initial landing pinned to the viewport top edge (the
    /// "Unread Messages" divider) - nil when the room landed on the newest
    /// message. The cascade re-land uses it as its anchor.
    private var initialLandingIndexPath: IndexPath?
    
    /// Index path of the newest message (last section, last row) in the current table.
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
    
    /// Randomized heights the skeleton cells display with while the chat room
    /// waits for remote messages. `heightForRowAt` is re-queried by UIKit on
    /// every layout pass during the opening sequence (frame / safe area /
    /// input bar settling, inset changes), so drawing a fresh random value per
    /// query visibly re-shuffles the skeleton cell sizes right after open -
    /// one height is therefore fixed per row and reused until the skeleton
    /// animation is terminated / re-initiated for the next room.
    private var skeletonRowHeights: [Int: CGFloat] = [:]
    

    lazy private var photoBrowser: SKPhotoBrowserManager = SKPhotoBrowserManager()
    
    //MARK: - Lifecycle
    
    init(conversationViewModel: ChatRoomViewModel)
    {
        super.init(nibName: nil, bundle: nil)
        self.viewModel = conversationViewModel
    }
    
    //    convenience init(conversationViewModel: ChatRoomViewModel) {
    //        self.init()
    //        self.viewModel = conversationViewModel
    //    }
    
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
        // The chat room lives on the outer navigation controller above the
        // tab bar; bring its nav bar (title & items) along with the push.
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
        /// land on the "Unread Messages" divider at the top so the unseen
        /// block below it is visible
        guard indexPath.section < self.rootView.tableView.numberOfSections,
              indexPath.row < self.rootView.tableView.numberOfRows(inSection: indexPath.section)
        else { return }
        
        self.rootView.tableView.scrollToRow(at: indexPath, at: .top, animated: false)
        self.settleScroll(at: indexPath)
        self.initialLandingIndexPath = indexPath
        
        /// the badge must stay hidden until the user scrolls: this initial
        /// landing is a programmatic scroll (see `scrollViewDidScroll`), so
        /// revealing the badge here would show it on open / on data arrival
        /// even though the user never scrolled - only user scrolling reveals it
    }
    
    /// lands precisely with the given row pinned to the top edge after a
    /// direct (non animated) scroll: `scrollToRow` targets a content size
    /// built on ESTIMATED heights for the never-displayed rows between the
    /// table's top and the landing position. Once the following layout pass
    /// resolves those rows to their real self-sized heights, everything
    /// above the viewport grows / shrinks and the whole visible block shifts
    /// by that delta (the chat room opens "a bit offset"). Land, lay out and
    /// re-pin the row until the position is stable (bounded, mirroring
    /// `settleScrollAtNewestMessage`).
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
            /// never reach above the top edge or past the bottom-anchored
            /// position (a divider near the end of a short conversation
            /// cannot be pinned to the top edge)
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
        /// the input bar has been laid out by now, so its real height is known
        self.updateTableViewBottomInset(animated: false)
        self.updateTopContentInsetToAnchorContentAtBottom()
    }
    
    private func finalizeConversationSetup()
    {
        /// a layout pass triggered mid-`setupController` can land here before
        /// `dataSourceManager` exists (fresh chats report `.finished` from init)
        guard didFinishControllerSetup else { return }
        /// the chat was deleted while the room was still loading
        guard !viewModel.isChatDeleted else { return }
        /// only ever run once (see note on `didFinalizeConversationSetup`)
        guard !didFinalizeConversationSetup else { return }
        didFinalizeConversationSetup = true
        
        viewModel.resetInitializationStatus()
        
        let unseenIndexPath = viewModel.shouldHideJoinGroupOption == true
        ?
        self.viewModel.findLastUnseenMessageIndexPath() : nil
        
        if let unseenIndexPath {
            viewModel.insertUnseenMessagesTitle(at: unseenIndexPath)
        }
        
        /// Block `willDisplay`-triggered pagination (and the "new message"
        /// entrance animation) until the initial scroll has settled, so data
        /// prepends/appends can't fight the initial scroll positioning.
        /// Applies in BOTH branches - the scroll-to-bottom branch used to leave
        /// the gate open, which let the initial forced pagination prepend
        /// messages mid-scroll and shift the table back and forth.
        self.didFinishInitialScrollToUnseenIndexPathIfAny = false
        
        refreshTableView()
        
        if let unseenIndexPath {
            self.scrollToCell(at: unseenIndexPath)
        } else {
            /// no unseen messages: land on the newest message
            self.scrollToBottom(animated: false, delayed: false)
        }

        /// the initial landing may sit away from the newest message (e.g. on
        /// the unseen divider): reveal the scroll-to-bottom badge right away,
        /// together with the unseen counter - the reveal is user-scroll gated
        /// in scrollViewDidScroll, so it must be applied explicitly here
        if !isNewestCellFullyVisible {
            /// resolve the badge's frame before the reveal cross-dissolve
            /// snapshots the button, so the counter is pill shaped and in
            /// place from the very first visible frame
            rootView.layoutIfNeeded()
            toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
        
        /// the estimate -> real height cascade resolves over the next frames
        /// and strands the viewport off its anchor - re-land on every offset
        /// change until it converges (see `isInitialHeightCascadeWindowActive`)
        isInitialHeightCascadeWindowActive = true
        executeAfter(seconds: 1.5) {
            self.isInitialHeightCascadeWindowActive = false
        }
        
        executeAfter(seconds: 1.0) {
            self.didFinishInitialScrollToUnseenIndexPathIfAny = true
            self.paginateOldMessagesOnInitialChatOpen = false

            /// the initial scroll may have landed away from the newest message
            /// (e.g. on the unseen divider) - the badge reveal is user-scroll
            /// gated in scrollViewDidScroll, so evaluate it once here after
            /// the initial landing settles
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
                
                // return if input bar currently contains image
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
//            .debounce(for: 0.3, scheduler: DispatchQueue.main)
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
                
                /// row removals are reconciled manually - an animated diffable
                /// apply races the flexible top inset update (contentSize shrinks
                /// at an indeterminate moment), which sometimes strands the table
                /// above the bottom-anchored offset or kills the shift animation
                /// (see `handleMessagesRemoval`)
                if updateType == .fade
                {
                    self.handleMessagesRemoval()
                    return
                }
                
                var updateType = updateType
                /// while the initial scroll hasn't settled the table must stay
                /// still - incoming (gap-fill) messages simply appear instead
                /// of animating, otherwise the table shifts back and forth
                /// right after chat room open
                if !self.didFinishInitialScrollToUnseenIndexPathIfAny {
                    updateType = .none
                }
                /// the user scrolled away from the bottom: remote arrivals
                /// must preserve their scroll position. An animated apply of
                /// rows inserted below the viewport triggers UIKit's implicit
                /// "scroll to make the inserted cell visible" action (See
                /// FootNote.swift [16]) which would drag the user down - so
                /// batch arrivals apply instantly as well. (`.top` gap-fills
                /// are excluded - they rely on their own offset compensation.)
                /// must be captured BEFORE the snapshot apply: the arriving
                /// rows grow the content below the viewport, so after the apply
                /// the table no longer rests on the bottom offset even though
                /// the user was anchored there
                let wasAnchoredAtBottom = abs(self.bottomOffsetY(for: self.rootView.tableView)
                    - self.rootView.tableView.contentOffset.y) <= 40

                if updateType == .bottom, !wasAnchoredAtBottom
                {
                    updateType = .none
                }
                let isUpdateAnimationNone = updateType == .none

                self.dataSourceManager.configureSnapshot(animationType: updateType)

                /// the reveal / bottom flight is only for a user anchored at
                /// the bottom: a receiver scrolled up - even slightly, with the
                /// newest message just hidden behind the input bar - must keep
                /// their scroll position. "Visible" in UIKit terms also counts
                /// cells sitting under the input bar, which used to teleport
                /// such a user to the bottom on every remote arrival.
                if isUpdateAnimationNone,
                   wasAnchoredAtBottom,
                   self.handleNewMessageDisplay()
                {
                    /// the entrance flow owns the flexible top inset update:
                    /// shrinking it here (while the table still rests on the
                    /// old, larger inset) pushes the minimum offset above the
                    /// current offset, and the next layout pass clamps the
                    /// offset instantly - an un-animated upward jump before
                    /// the row's entrance (the inset lands instead inside
                    /// `settleScrollAtNewestMessage`, exactly like the send
                    /// path in `updateUIOnNewMessageCreation`)
                }
                else
                {
                    self.updateTopContentInsetToAnchorContentAtBottom()

                    /// no bottom flight here: this path only runs for REMOTE
                    /// message events (the sender's own messages are applied
                    /// directly in `updateUIOnNewMessageCreation`). A received
                    /// message lands below the viewport when the user is
                    /// scrolled up - the user must keep their scroll position
                    /// (the unread badge reflects the arrival instead).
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
                /// Gate on still being first responder when the debounce
                /// fires: after a fast tap back to the sticker panel the
                /// text view has resigned again, and flipping to the
                /// sticker icon here would override the keyboard icon
                /// the tap-back just set while the panel is presented.
                if didBegin && self?.rootView.stickerCollectionView != nil,
                   self?.rootView.messageTextView.isFirstResponder == true
                {
                    /// Panel removal itself is owned by
                    /// `dismissStickerPanelAlongsideKeyboard`'s animation
                    /// completion (keyboardWillShow) - the delayed removal +
                    /// inset recomputation that used to run here ~1s after
                    /// the switch only added a redundant layout pass in the
                    /// middle of the user's next scroll.
                    self?.rootView.showStickerIcon()
                }
            }
            .store(in: &subscriptions)
        
        rootView.contentOffsetSubject
            .sink { [weak self] _ in
                guard let self else {return}
                
                if self.rootView.messageTextView.isFirstResponder
                {
                    /// swapping the keyboard for the sticker panel: dismiss the
                    /// keyboard but keep the input bar raised for the panel
                    self.rootView.messageTextView.resignFirstResponder()
                    /// the keyboardWillHide handler skips the layout while the
                    /// sticker panel is attached, so the hidden state must be
                    /// reconciled here (otherwise the keyboard's rise height
                    /// keeps padding the inset after the panel is gone)
                    self.isKeyboardHidden = true
                    self.updateTableLayoutAlongsideStickerPanel(obscuringHeight: self.stickerPanelHeight)
                    {
                        self.rootView.updateInputBarBottomConstraint(toSize: -self.stickerPanelHeight)
                        self.rootView.setBottomTransitionGlowVisible(true)
                    }
                    return
                }
                
                /// raise the input bar so the sticker panel can fill the space
                /// below it - the in-animation offset shift keeps the table in
                /// sync with the input bar instead of catching up afterwards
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

        /// A duplicate/late willShow (notifications can fire multiple times
        /// per transition, and posting is asynchronous) arriving after a
        /// fast tap back to the sticker panel already resigned the text
        /// view must not dismiss the panel: the keyboard it announces is
        /// no longer coming up, so removing the panel would leave nothing
        /// presented below the input bar.
        guard rootView.messageTextView.isFirstResponder else { return }

        rootView.reconcileTrailingItemIcon()

        /// See FootNote.swift [15]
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

            /// The panel already raised the input bar and padded the table by
            /// its height. When that matches the keyboard's rise (the measured
            /// case) there is nothing to re-layout: running the keyboard
            /// layout update anyway forces a synchronous layout pass over the
            /// whole root view inside the animation block and freezes the
            /// transition for a frame. Only a bar raised by the estimated
            /// first-panel height needs reconciling to the real keyboard.
            guard abs(-rootView.inputBarBottomConstraint.constant - keyboardRiseHeight) > 0.5 else { return }

            /// Reconciling to the real keyboard height right now runs a
            /// synchronous root-wide layout (via
            /// `updateInputBarBottomConstraint`) and shifts the table's
            /// offset while UIScrollView's deceleration owns it - mid-
            /// scroll that lands as a visible freeze. Defer just the
            /// geometry reconciliation until the scroll settles
            /// (`applyPendingStickerToKeyboardRelayoutIfNeeded`); the
            /// panel's slide-down above is transform-only and already
            /// running, and the bar settles onto the keyboard height
            /// once the table is idle.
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
    
    /// A frame change while the keyboard is already up - emoji picker,
    /// input mode switch, hardware / floating keyboard. `keyboardWillShow`
    /// does not reliably re-fire for these, so the input bar and the table's
    /// bottom padding are re-aligned here with the keyboard's own animation.
    /// Pure shows are left to `keyboardWillShow` (this fires before it), and
    /// the sticker panel / message preview own their choreography.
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

        /// A hide supersedes any deferred sticker->keyboard relayout
        pendingStickerToKeyboardRelayout = nil
        rootView.reconcileTrailingItemIcon()
        guard self.rootView.stickerCollectionView == nil else
        {
            /// The keyboard is being swapped for the sticker panel: slide the
            /// panel up from below in step with the keyboard's own dismiss
            /// animation (it was pre-offset in `initiateStickersViewSetup`),
            /// mirroring `dismissStickerPanelAlongsideKeyboard`. The glow
            /// stays up - the panel replaces the keyboard in the same space.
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
        
        /// Message preview choreography: when the preview takes the keyboard
        /// away, the input bar follows it down to its resting bottom position
        /// (behind the preview's blur) with the keyboard's own duration and
        /// curve, while the TABLE's viewport stays completely untouched - no
        /// inset change, no offset shift, no settling - so the chat keeps its
        /// exact keyboard-up position for the whole session. The full table
        /// layout instead resolves with the keyboard's return, which the
        /// presenter triggers after its reveal (`keyboardWillShow`).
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
    
    /// The chat was deleted remotely (the other participant removed the
    /// conversation) while this room is open: tear the room down before the
    /// local chat data is removed, otherwise every access to the invalidated
    /// Realm objects crashes.
    private func handleChatDeletion(_ chatID: String)
    {
        guard viewModel.chatID == chatID else { return }
        
        /// The local chat data is removed only after the pop animation
        /// finishes (see `ChatsViewModel.deleteRealmChat`), so the outgoing
        /// room can keep its current snapshot on screen while it slides away.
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

        /// Freeze lottie rendering while the panel drops away (see
        /// `dismissStickerPanelAlongsideKeyboard`)
        panel?.setRenderingPaused(true)

        /// the input bar drop and the table's offset shift run inside one
        /// animation (padding already targets 0 while the panel is still
        /// attached), so they move together instead of the table catching up
        /// after the chrome settles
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

    /// Swapping the sticker panel for the keyboard: slide the panel down out
    /// of the root view in step with the keyboard's own rise, then remove it.
    /// Transform-only animation - no layout pass over the departing panel or
    /// the table while the keyboard animates in. The keyboard window covers
    /// the bottom of the app window as it rises, so the panel reads as being
    /// pushed down and away by it, mirroring the keyboard's own motion.
    private func dismissStickerPanelAlongsideKeyboard(_ notification: NSNotification)
    {
        guard let stickerView = rootView.stickerCollectionView else { return }

        /// Freeze the panel's lottie rendering for the swap: the panel
        /// slides away under the rising keyboard anyway, and ~12 animated
        /// cells at 60fps (each frame ending in a main-thread layer
        /// commit) would otherwise compete with the keyboard
        /// presentation - and with a still-decelerating table scroll.
        /// The panel is removed on completion.
        stickerView.setRenderingPaused(true)

        let distance = rootView.bounds.height - stickerView.frame.minY
        let (duration, options) = keyboardAnimationParameters(from: notification)

        UIView.animate(withDuration: duration, delay: 0, options: options) {
            stickerView.transform = CGAffineTransform(translationX: 0, y: distance)
            self.rootView.setBottomTransitionGlowVisible(true)
        } completion: { finished in
            /// Only ever remove the panel this animation started with -
            /// a stale completion must not remove a newer panel created
            /// by a fast tap back.
            guard self.rootView.stickerCollectionView === stickerView else { return }

            guard finished else {
                /// Interrupted by the slide back up (keyboardWillHide):
                /// resume rendering for the returning panel. Interrupted
                /// by a duplicate willShow's slide-down instead, while
                /// still first responder: that animation owns the panel
                /// and removes it on its own completion.
                if !self.rootView.messageTextView.isFirstResponder {
                    stickerView.setRenderingPaused(false)
                }
                return
            }

            guard self.rootView.messageTextView.isFirstResponder else {
                /// The slide-down finished but the user already fast-
                /// tapped back to the stickers and resigned (its
                /// willHide slide-up never interrupted this animation):
                /// removing the panel would present nothing below the
                /// input bar, so bring the panel back up instead.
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

    /// Applies a height reconciliation deferred from `keyboardWillShow`
    /// (see there) once the scroll is idle. Dropped if the swap was
    /// superseded meanwhile (panel back up, or keyboard hidden again) -
    /// those paths run their own layout update.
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
    
    /// - Navigation bar items setup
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
        
        /// - data source is not empty and table didn't layed out cells yet, return true
        guard !table.visibleCells.isEmpty else {return nil}
        
        guard let cell = table.cellForRow(at: indexPath) else {
            return .offScreen
        }

        let cellRect = table.convert(cell.frame, to: rootView)
        let inputBarRect = rootView.inputBarContainer.frame

        /// a cell is visible when its bottom edge sits above the input bar top
        let isCellVisible = cellRect.maxY <= inputBarRect.minY
        return isCellVisible ? .visible : .underInputBar
    }
    
    private func checkIfCellIsFullyVisible(at indexPath: IndexPath) -> Bool
    {
        let table = rootView.tableView
        
        /// - data source is not empty and table didn't layed out cells yet, return true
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
        
        /// cross-dissolve instead of animating opacity - a visual effect
        /// view rendered under group opacity (any opacity < 1) comes back
        /// blank, which wiped the button's glass background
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
        
        /// during the initial load window the table must stay still:
        /// a new/gap message just appears and the view simply stays pinned to
        /// the bottom, with no entrance animation or extra animated scroll
        /// (prevents the shift back and forth on chat room open)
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
        
        /// `visibleBottomY` is the last pixel above the bottom inset area
        /// (input bar / keyboard / sticker panel), i.e. the bottom edge of
        /// what the user actually sees
        let visibleBottomY = tableView.contentOffset.y + tableView.bounds.height
            - tableView.adjustedContentInset.bottom
        guard let cell = tableView.cellForRow(at: indexPath) else {
            scheduleScrollToNewestFlight()
            return true
        }
        
        /// See FootNote.swift [30]
        let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
        let availableHeight = tableView.bounds.height
            - tableView.adjustedContentInset.bottom
            - systemTopInset
        let isShortContent = tableView.contentSize.height <= availableHeight

        if !isShortContent, cell.frame.minY > visibleBottomY + 1
        {
            /// the row materialized well below the viewport (an inset collapse
            /// or offset compensation is mid-flight) - no reveal to perform,
            /// the animated scroll to it is the whole entrance
            fadeInCellForFlight(cell, withNewSectionAdded: isNewSectionAdded, tableView: tableView)
            scheduleScrollToNewestFlight()
            return true
        }
        
        /// the normal send case: the table sits anchored at the bottom and the
        /// new row materialized exactly at the bottom edge, fully hidden.
        /// The final geometry (flexible top inset + bottom offset) is landed
        /// first, in this same runloop turn, and the entrance is then a pure
        /// transform/alpha glide: the new cell (and a new section's date
        /// header) slide up from below the input bar while the pre-existing
        /// rows glide up by the height the insert took from them - one
        /// motion. Animating `contentInset`/`contentOffset` themselves made
        /// the date header launch from its pre-landing position and fly to
        /// its resting spot detached from the message (see FootNote.swift [30]).
        
        /// capture the pre-existing rows' visual positions BEFORE the final
        /// geometry lands, so they can be glided up by transform afterwards
        var previousRowPositions: [IndexPath: CGFloat] = [:]
        for visibleIndexPath in tableView.indexPathsForVisibleRows ?? []
        {
            guard let visibleCell = tableView.cellForRow(at: visibleIndexPath) else { continue }
            previousRowPositions[visibleIndexPath] = visibleCell.frame.minY - tableView.contentOffset.y
        }

        /// capture the pre-existing section headers' visual positions the
        /// same way: an existing section's date header must glide with the
        /// rows below it, otherwise landing the final geometry jumps the
        /// pill straight to its resting spot while the rows slide up
        var previousHeaderPositions: [Int: CGFloat] = [:]
        for section in Set(previousRowPositions.keys.map(\.section)).sorted()
        {
            /// a brand-new section's header gets its own entrance below
            if isNewSectionAdded, section == tableView.numberOfSections - 1 { continue }
            guard let headerView = tableView.headerView(forSection: section) else { continue }
            previousHeaderPositions[section] = headerView.frame.minY - tableView.contentOffset.y
        }

        /// land the final flexible-top-inset + bottom-offset geometry now,
        /// in this same runloop turn - the entrance below is then pure
        /// transform/alpha, and every view already sits at its resting spot
        updateTopContentInsetToAnchorContentAtBottom()
        tableView.contentOffset = CGPoint(x: tableView.contentOffset.x,
                                          y: bottomOffsetY(for: tableView))
        tableView.layoutIfNeeded()

        let cellTopInView = tableView.convert(cell.frame, to: rootView).minY
        let slideDistance = max(60, rootView.inputBarContainer.frame.minY - cellTopInView)

        cell.transform = CGAffineTransform(translationX: 0, y: slideDistance)
        cell.alpha = 0

        /// the date header of a freshly added section (new day / first message
        /// of the cluster) starts from its collapsed state and is brought back
        /// within the same animation as the message cell, so the date label
        /// enters together with the insert instead of running its own delayed
        /// pass afterwards
        var newSectionHeaderView: UITableViewHeaderFooterView?
        if isNewSectionAdded,
           let headerView = tableView.headerView(forSection: tableView.numberOfSections - 1) {
            newSectionHeaderView = headerView
            /// the header shares the cell's slide translation - scale FIRST,
            /// translate after, otherwise the scale shrinks the translation
            /// to 10% and the pill launches near the bottom edge (see [30])
            headerView.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
                .concatenating(CGAffineTransform(translationX: 0, y: slideDistance))
            /// the pill starts hidden and fades in inside the animation block
            /// below (see FootNote.swift [30])
            (headerView as? SectionDateHeaderView)?.setDatePillVisible(false, animated: false)
        }

        /// the pre-existing rows glide up by transform: each starts shifted
        /// down by the exact delta between its pre-landing and resting
        /// visual positions, so the whole conversation moves as one motion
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

        /// the pre-existing section headers glide with the same delta, so
        /// an existing section's date pill moves together with its rows
        /// instead of jumping to its resting spot when the geometry lands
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
            /// self-sizing rows can refine heights while the offset glides -
            /// re-land on the true bottom once the entrance settles
            self.settleScrollAtNewestMessage()
        }
        
        return true
    }
    
    /// when the inserted row lands below the viewport the entrance is the
    /// scroll flight itself - the row (and a brand-new section's date pill)
    /// simply fade in over the flight's delay instead of sliding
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

    /// the flight must not race the input-bar / image-preview dismissal (a
    /// ~0.3s transition that also animates insets and offset) - when one is
    /// running, wait for it to finish before starting the animated scroll
    private func scheduleScrollToNewestFlight()
    {
        let flightDelay = rootView.inputBarHeader != nil ? 0.35 : 0.1
        executeAfter(seconds: flightDelay) {
            self.scrollToNewestMessage(animated: true)
        }
    }

    /// Row removals must not run through an animated diffable apply: the row
    /// removal and the flexible top inset update (contentSize shrinks) land at
    /// an indeterminate order relative to each other, leaving the final offset
    /// wrong and the surviving cells' shift unpredictable. Instead the data
    /// change is applied instantly, the inset & offset are set to their final
    /// values deterministically, and the surviving visible cells are glided
    /// from their pre-removal visual positions into the new layout.
    private func handleMessagesRemoval()
    {
        let tableView = rootView.tableView
        tableView.layoutIfNeeded()
        
        let previousOffsetY = tableView.contentOffset.y
        let previousContentHeight = tableView.contentSize.height
        let wasAnchoredAtBottom = abs(previousOffsetY - bottomOffsetY(for: tableView)) <= 0.5
        
        /// visual Y positions of the currently visible cells and date headers,
        /// keyed by stable identity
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
        
        /// the diffable apply can materialize lazily: force the layout first so
        /// contentSize reflects the removal before the inset & offset are landed
        tableView.layoutIfNeeded()
        
        updateTopContentInsetToAnchorContentAtBottom()
        if wasAnchoredAtBottom
        {
            /// self-sizing rows can still refine their heights once landed at
            /// the bottom position - land, lay out and re-land until stable
            /// (bounded, so a pathological estimate mismatch can't spin it)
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
            /// keep the viewport stable: the removed content sits above it
            let targetOffsetY = previousOffsetY + (tableView.contentSize.height - previousContentHeight)
            tableView.contentOffset.y = max(targetOffsetY, -tableView.adjustedContentInset.top)
            tableView.layoutIfNeeded()
        }
        
        /// during the initial load window the table must stay still
        guard didFinishInitialScrollToUnseenIndexPathIfAny else { return }
        
        /// glide the surviving cells & date headers from their pre-removal
        /// visual positions into the new layout (views whose position didn't
        /// change are skipped)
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
            /// the animation target is computed ONCE here, from a content size
            /// that still contains ESTIMATED heights for rows that were skipped
            /// during scrolling (e.g. a block just inserted by a pagination
            /// prepend). While the flight runs, UIKit loads cells and those
            /// rows resolve to their real heights, moving the true bottom
            /// edge - but `setContentOffset` never re-targets. The flight ends
            /// a few messages short of the bottom, so once it completes
            /// (`scrollViewDidEndScrollingAnimation`) the view is re-landed
            /// on the real bottom via `settleScrollAtNewestMessage`.
            isScrollingToNewestMessage = true
            
            if let flightDuration
            {
                /// the offset is driven frame by frame with a display link
                /// instead of an `UIView.animate` + `layoutIfNeeded` flight:
                /// inside an animation context the cells' own layout gets
                /// animated too, and messages scrolled in mid-flight appeared
                /// with invisible content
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

    /// interpolates the scroll flight to the newest message over a fixed,
    /// eased duration. Driven with a CADisplayLink so cell configuration
    /// stays completely outside any animation context (an `UIView.animate` +
    /// `layoutIfNeeded` flight animated the cells' own layout, leaving their
    /// content invisible mid-flight).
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
        /// a user-driven scroll took over mid-flight: stop driving the
        /// offset and skip the landing correction
        guard isScrollingToNewestMessage else
        {
            messageFlightDisplayLink?.invalidate()
            messageFlightDisplayLink = nil
            return
        }

        let progress = min((CACurrentMediaTime() - messageFlightStartedAt) / messageFlightDuration, 1)
        /// smoothstep ease-in-out keeps the flight readable at both ends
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
    
    /// lands precisely on the bottom edge after a direct (non animated)
    /// scroll: self-sizing rows resolve their REAL heights only once they are
    /// laid out at the bottom position, after which the content size changes
    /// and the previously computed offset no longer reaches the true bottom.
    /// Land, lay out and re-land until the position is stable (bounded, so a
    /// pathological estimate mismatch can't spin it forever).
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

    /// When the whole content is shorter than the visible area (no scrolling
    /// needed), chat messages must sit pinned to the BOTTOM, above the input
    /// bar, with the empty space ABOVE them - every new message pushes the
    /// existing ones up, like in any chat.
    /// Implemented as a flexible TOP content inset: with it, the table's
    /// minimum offset coincides exactly with the "at the very bottom" offset
    /// (`bottomOffsetY`), so all of the existing scroll / landing / keyboard
    /// anchoring logic keeps working unchanged.
    private func updateTopContentInsetToAnchorContentAtBottom()
    {
        let tableView = rootView.tableView

        /// While the skeleton placeholder rows are up, the table is aligned
        /// with the TOP of the visible area instead of being bottom-anchored:
        /// the flexible space above short skeleton content reads as a dead gap
        /// below the navigation bar, whereas a skeleton list starting at the
        /// very top - intentionally bleeding under the navigation bar - reads
        /// as "content is loading". Normal bottom-anchoring resumes with the
        /// real messages (see `refreshTableView`).
        if dataSourceManager.isSkeletonDisplayed
        {
            /// neutralize whatever the system (safe area / nav bar) contributes
            /// on top so the adjusted top inset is 0 and row 0 sits at the
            /// table frame's top edge
            let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
            let collapsedInset = -systemTopInset

            if tableView.contentInset.top != collapsedInset
            {
                tableView.contentInset.top = collapsedInset
                /// re-anchor the scroll position to the new top edge, so the
                /// cells land at the beginning without a stray blank strip
                tableView.contentOffset.y = -tableView.adjustedContentInset.top
            }
            return
        }

        /// what the system (safe area etc.) contributes on top; it must be
        /// restored untouched when the flexible space is not needed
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
        /// See FootNote.swift [5]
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
            // - See Footnote.swift [1]
            UIView.performWithoutAnimation {
    //        UIView.animate(withDuration: 0.0) {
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
        
        // Update last processed index path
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
         
        // proceed further only if message does not belong to authenticated user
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
        
        executeAfter(seconds: 0.1) /// for haptic to work we need to delay rec start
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

    /// - Handle text / image / text + image message sending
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
        
        // Start message remote sync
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
            /// read before the input bar collapses back to a single line
            wasInputBarExpanded = inputMessageTextViewDelegate.messageTextViewNumberOfLines > 1
            if wasInputBarExpanded
            {
                let previousLineCount = inputMessageTextViewDelegate.messageTextViewNumberOfLines
                /// the delegate's line count is updated here so the debounced
                /// pipeline event for this same collapse is skipped by the
                /// staleness guard in `adjustTableViewContent` - the table's
                /// bottom inset is corrected below instead, without the 0.1s
                /// typing debounce
                inputMessageTextViewDelegate.updateLinesNumber(1)
                
                if rootView.greetingView != nil
                {
                    rootView.updateGreetingLineLift(self.greetingLineLift)
                }
                
                /// the bottom inset is brought to the collapsed bar height
                /// inside the same 0.15s animation as the bar's own height
                /// collapse. The inset change alone would make the scroll view
                /// clamp the bottom-anchored offset instantly (content jump) -
                /// the offset is re-set to its pre-clamp value inside the same
                /// transaction, so the content stays visually put while the
                /// bar drops, and the insertion reveal then slides the message
                /// up into the freed space.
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
            /// the multi-line input bar collapse (0.15s height animation plus
            /// the matching inset / offset shift) moves the table WHILE a
            /// reveal would run - the two animations fight
            /// over the content offset and the message pops into its final
            /// position. The whole insertion (snapshot apply + reveal) is
            /// deferred until the collapse has settled: the row then
            /// materializes and receives its entrance transform inside the
            /// same runloop turn, so it is never rendered at its final
            /// position before the slide. Applying the snapshot earlier is
            /// not an option - the collapse's layout passes would display
            /// the row at its resting spot for a fraction of a second
            /// before the delayed reveal moves it.
            executeAfter(seconds: 0.15)
            {
                /// always applied instantly (.none): the entrance is handled
                /// entirely by `animateNewestCellInsertion` (slide-in reveal
                /// or the animated flight to the inserted row). An animated
                /// diffable insert at the resting offset triggers UIKit's
                /// implicit scroll-to-inserted-cell animation, which lands
                /// the message about mid-screen instead of pinned above the
                /// input bar - See FootNote.swift [16]
                self.dataSourceManager.configureSnapshot(animationType: .none)
                if !self.handleNewMessageDisplay()
                {
                    self.scrollToNewestMessageAfterPendingTransitions()
                }
            }
        } else {
            /// always applied instantly (.none): see the comment in the
            /// expanded-input branch above
            dataSourceManager.configureSnapshot(animationType: .none)
            if !handleNewMessageDisplay() {
                scrollToNewestMessageAfterPendingTransitions()
            }
        }
    }

    /// the sender is scrolled away from the bottom: fly back to the newest
    /// message with a native animated scroll. While the input-bar header
    /// (image preview) is dismissing - a ~0.3s transition that animates insets
    /// and offset on its own - the flight must wait for it, otherwise the two
    /// animations fight over the content offset.
    ///
    /// The native `setContentOffset(_:animated:)` flight is used instead of a
    /// `UIView.animate` offset glide on purpose: a UIView-driven offset
    /// presentation is a raw CA interpolation that is never re-clamped against
    /// the real content, so on a self-sizing table (estimates resolving into
    /// real heights mid-flight, e.g. the generous image estimates) the
    /// viewport slides past the true content end and the cells along the way
    /// render blank until the flight settles. The scroll view's own animated
    /// scroll manages offset vs. content size - and loads cells - exactly
    /// like a user-driven scroll, and `scrollViewDidEndScrollingAnimation`
    /// re-lands the view on the true bottom via `settleScrollAtNewestMessage`.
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
    /// Distance the input bar is raised above its resting position while the
    /// keyboard is shown. The keyboard frame includes the bottom safe area,
    /// which the input bar already covers, so that part is subtracted.
    private var keyboardRiseHeight: CGFloat
    {
        guard !isKeyboardHidden else { return 0 }
        return max(0, KeyboardService.shared.keyboardHeight - rootView.safeAreaInsets.bottom)
    }
    
    /// Height of the sticker panel, which replaces the keyboard.
    private var stickerPanelHeight: CGFloat
    {
        /// No measured height exists until the keyboard has been shown once
        /// this launch (KeyboardService starts at .zero), so opening the
        /// panel first would raise the input bar by 0. Fall back to a
        /// typical keyboard height (~38% of the height) until the real one
        /// is measured; it is retained while the keyboard is down, so this
        /// only affects the first panel presentation before any keyboard use.
        let keyboardHeight = KeyboardService.shared.keyboardHeight
        let effectiveHeight = keyboardHeight > 0
            ? keyboardHeight
            : rootView.bounds.height * 0.38
        return max(0, effectiveHeight - rootView.safeAreaInsets.bottom)
    }
    
    /// Vertical offset for the greeting view that clears the extra height the
    /// multi-line text view adds to the raised input bar. Each successive line
    /// contributes half of its predecessor's shift - 1st extra line: 1×line
    /// height, 2nd: ½, 3rd: ¼ … - a geometric series capping at 2×. The sum is
    /// symmetric, so removing lines restores the positions line by line.
    private var greetingLineLift: CGFloat
    {
        let extraLines = max(0, inputMessageTextViewDelegate.messageTextViewNumberOfLines - 1)
        let lineHeight = rootView.messageTextView.font?.lineHeight ?? 0
        guard extraLines > 0 else { return 0 }
        let shiftFactor = 2.0 - pow(2.0, CGFloat(1 - extraLines))
        return -(shiftFactor * lineHeight)
    }
    
    /// Extra space currently covering the bottom of the table, below the input bar.
    private var bottomObscuringHeight: CGFloat
    {
        if rootView.stickerCollectionView != nil { return stickerPanelHeight }
        return keyboardRiseHeight
    }
    
    /// Single source of truth for the table's bottom padding.
    /// `inputBarContainer.bounds.height` already grows with the text view
    /// (multi-line input), so it is not added to again here.
    private func tableViewBottomInset(obscuringHeightOverride: CGFloat? = nil) -> CGFloat
    {
        let inputBarHeight = rootView.inputBarContainer.bounds.height
        let editViewHeight = rootView.inputBarHeader?.bounds.height ?? 0
        let obscuringHeight = obscuringHeightOverride ?? bottomObscuringHeight
        
        return inputBarHeight + obscuringHeight + editViewHeight + 4 - 20
    }
    
    /// Applies `tableViewBottomInset` to both the content and scroll indicator insets.
    /// `obscuringHeightOverride` decouples the inset from the sticker panel's
    /// attachment state: during the panel's dismiss animation the panel is still
    /// in the view hierarchy, but the bottom padding must already target 0.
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
    
    /// Applies the reply / edit preview's height change to the table's bottom
    /// padding and shifts the content offset by the same delta. This mirrors
    /// `updateTableLayoutAlongsideKeyboard` for the preview's show / dismiss
    /// transitions, which are animated manually (no keyboard notifications drive
    /// them): without the offset shift the newest messages slide behind the
    /// preview when it appears and stay lifted after it is dismissed.
    private func updateTableLayoutAlongsideInputBarHeader(animated: Bool)
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        /// Captured before the inset changes. Changing the inset makes the scroll
        /// view clamp an out-of-range offset by itself (which happens when the
        /// table sits at the bottom), so the delta must be applied to the offset
        /// from before that clamp, otherwise it is applied twice.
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
    
    /// Applies the input bar position, the table's bottom padding and the table's
    /// content offset inside a single animation that mirrors the keyboard's own
    /// duration and curve, so the table starts and finishes together with it.
    ///
    /// The offset is shifted by the same delta as the bottom padding, exactly as
    /// the pre-inversion `handleTableViewOffset` did. Doing the shift (instead of
    /// scrolling to the bottom) keeps the newest message anchored above the input
    /// bar and makes showing and hiding perfectly symmetric.
    private func updateTableLayoutAlongsideKeyboard(_ notification: NSNotification,
                                                    changes: @escaping () -> Void)
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        /// Captured before the inset changes. Changing the inset makes the scroll
        /// view clamp an out-of-range offset by itself (which happens when the
        /// table sits at the bottom), so the delta must be applied to the offset
        /// from before that clamp, otherwise it is applied twice.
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

            /// NO forced layout after the inset / offset model changes: the
            /// input bar was already laid out by `changes()`, which runs while
            /// the table's inset / offset still hold their pre-animation
            /// values. A layout pass here would tile the table for the FINAL
            /// offset and evict the cells that are only now leaving the
            /// viewport - during the animation the vacating top region renders
            /// blank, because those cells are already gone from the table
            /// while its offset presentation is still sliding across them.
        } completion: { _ in
            self.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: true)
        }
    }
    
    /// Applies the sticker panel's input bar raise / drop and the resulting
    /// table bottom padding inside a single animation, shifting the content
    /// offset by the same delta. This mirrors `updateTableLayoutAlongsideKeyboard`
    /// for the panel's show / dismiss transitions, which are animated manually
    /// (no keyboard notifications drive them): without the in-animation offset
    /// shift the table only catches up when the animation completes.
    ///
    /// `obscuringHeight` is the padding the panel contributes for the target
    /// layout: panelHeight when the panel fills the space below the input bar,
    /// 0 while it is dismissed. The panel is removed only in the completion,
    /// so the inset must not derive from its (still attached) state mid-flight.
    private func updateTableLayoutAlongsideStickerPanel
    (
        obscuringHeight: CGFloat,
        changes: @escaping () -> Void,
        completion: ((Bool) -> Void)? = nil
    )
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        /// Captured before the inset changes. Changing the inset makes the scroll
        /// view clamp an out-of-range offset by itself (which happens when the
        /// table sits at the bottom), so the delta must be applied to the offset
        /// from before that clamp, otherwise it is applied twice.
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

            /// NO forced layout after the inset / offset model changes - same
            /// reason as in `updateTableLayoutAlongsideKeyboard`: it would tile
            /// the table for the final offset and blank the cells that are
            /// still leaving the viewport during the animation. The input bar
            /// is laid out by `changes()` instead, before the inset / offset
            /// are touched.
        } completion: { finished in
            self.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
            completion?(finished)
        }
    }
    
    /// Keyboard notifications carry their own animation duration and curve.
    /// UIKit encodes the curve in the upper 16 bits of `UIView.AnimationOptions`.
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
        
        /// the send path collapses the input bar immediately (see
        /// `updateUIOnNewMessageCreation`) and adjusts the table directly -
        /// the debounced pipeline event for that same change arrives later
        /// and its inset / offset shift must not run a second time
        guard numberOfLines != inputMessageTextViewDelegate.messageTextViewNumberOfLines else { return }
        
        inputMessageTextViewDelegate.updateLinesNumber(numberOfLines)
        
        /// keep the greeting view clear of the input bar growing / shrinking
        /// with each text view line - the 0.1s debounce aligns it with the
        /// moment the text view's own height animation starts, and animating
        /// the absolute offset for the current line count keeps it in sync
        /// with the text view expansion (no drift over successive changes)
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
        /// The preview initiation trips as the press-in sink reaches its
        /// final phase (sink starts at 0.1s, duration 0.6s), so almost no
        /// dead pause is left between the sink's motion and the preview
        /// animation (hold reduced ~2.5x from the 0.7s baseline).
        longPressGesture.minimumPressDuration = 0.45
        longPressGesture.onTouchDown = { [weak self, weak gesture = longPressGesture] in
            guard let self, let gesture else { return }
            self.handlePressDown(at: gesture.location(in: self.rootView.tableView))
        }
        /// Every press's end, guaranteed - even presses that ended before the
        /// hold threshold, where the recognizer may never report its state.
        /// Restores the shrink unless the preview already took the bubble over.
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
        /// while the skeleton placeholder rows are up, `messageClusters` is still
        /// empty, so the header must not try to read a section date from it
        guard !viewModel.isChatDeleted,
              viewModel.messageClusterRepository.messageClusters.indices.contains(section),
              viewModel.conversationInitializationStatus != .inProgress,
              let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: ReuseIdentifire.HeaderFooter.footer.identifire) as? SectionDateHeaderView else { return nil }
        
        let dateForSection = viewModel.messageClusterRepository.messageClusters[section].date.formattedAsRelativeDayLabel()
        headerView.setDate(dateText: dateForSection)
        return headerView
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        /// while the skeleton placeholder rows are up the header is not
        /// rendered (`viewForHeaderInSection` returns nil) - a non-zero height
        /// would then show up as a blank strip between the navigation bar and
        /// the first skeleton cell
        return viewModel.conversationInitializationStatus == .inProgress ? 0 : 50
    }
    
    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int)
    {
        view.isHidden = viewModel.conversationInitializationStatus == .inProgress
        view.transform = .identity
        
        /// a freshly realized (or recycled) header comes back at default
        /// opacity 1 - reconcile it with the date-pill visibility rule (see
        /// `toggleSectionHeaderVisibility`): a header held pinned over the
        /// viewport top edge only shows its pill while scrolling is active,
        /// and idle chat room opens / data applies that (re)create a pinned
        /// header must not pop the pill into view - it only fades away on
        /// the next scroll-end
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
        /// While the skeleton runs the heights must be EXACT, not estimated:
        /// on every reload UIKit lays cells out with the estimate first and
        /// corrects to the real height right after, which is visible as the
        /// rows briefly "resetting" their size. Since `heightForRowAt` draws
        /// memoized values for skeleton rows, hand the same number to the
        /// estimator (the 90 fallback is a reasonable guess for a row whose
        /// height hasn't been drawn yet).
        if viewModel.conversationInitializationStatus == .inProgress {
            return skeletonRowHeights[indexPath.row] ?? 90
        }

        /// With `estimatedRowHeight = .automatic` every off-screen self-sizing
        /// row is estimated at ~44pt until it is displayed. For sticker
        /// messages that estimate is far off (real height ~191pt), and in
        /// chats whose newest messages are stickers the bottom-most block was
        /// undercounted by roughly one viewport worth of height - the room
        /// opened offset a few messages above the most recent one.
        /// Stickers have a fixed size, so give the table the real number.
        /// Audio rows are fixed-height too, and image rows are given a
        /// deliberately GENEROUS estimate: when the scroll-to-newest flight
        /// targets a content size built on these numbers, an over-estimate
        /// gets clamped to the real bottom on arrival, while an under-estimate
        /// lands short and shows as a visible correction jump.
        let clusters = viewModel.messageClusterRepository.messageClusters
        guard indexPath.section < clusters.count,
              indexPath.row < clusters[indexPath.section].items.count,
              let message = clusters[indexPath.section].items[indexPath.row].message
        else { return UITableView.automaticDimension }
        
        /// a previously displayed row is estimated at its last real height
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
        /// sticker rendering is started/stopped purely from willDisplay /
        /// didEndDisplaying (`FrameTicker`), so it MUST run even while the
        /// initial-load gate below is closed, otherwise a sticker visible
        /// right after chat room open is never registered with the frame
        /// ticker and stays blank until it gets recycled by scrolling it
        /// off-screen and back.
        (cell as? StickerMessageCell)?.setVisible(true)
        cell.alpha = 1
        cell.transform = .identity
        
        /// memoize the resolved height so later applies estimate this row at
        /// its real height instead of a static guess (must run before the
        /// initial-load gate below)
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
            /// terminate on the loaded messages total count, not on the
            /// cluster count: pages of same-day messages land in existing
            /// clusters, so a cluster-count bound never triggers and the
            /// prefill loops until the whole local store is exhausted
            let shouldPaginateAnyway: Bool = viewModel.currentTotalMessagesCount < ObjectsPaginationLimit.localMessages * 3
            && paginateOldMessagesOnInitialChatOpen
             
            /// ascending order: index 0 is the OLDEST, the last index is the NEWEST.
            /// Both thresholds sit 6 items away from the edge of the list, so the
            /// page is always requested before its edge cell becomes visible.
            /// Suppressed until the user's first drag since open: batch-apply
            /// layout passes display edge rows for measuring, which otherwise
            /// fire both-direction triggers and jump the viewport on open.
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
    
    /// Pagination
    private func paginateIfNeeded(ascending: Bool)
    {
        Task { @MainActor in
            /// Single-flight guard (mirrors `isNetworkPaginationRunning`):
            /// `willDisplay` spawns one task per edge cell, and concurrent
            /// local pages race their snapshot applies + offset corrections,
            /// drifting the viewport. Drop triggers while a chain is in
            /// flight; the next edge display re-triggers if more is needed.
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

                /// Chain stall: a page inserting rows above the viewport does
                /// not re-fire `willDisplay` for the bottom cells that stayed
                /// on screen, so a user parked at the bottom never triggers
                /// the next chunk. Continue the chain while still at the
                /// bottom (hopped async so the single-flight guard resets).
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
    
    /// Applies the current repository contents to the data source without any
    /// visible animation and keeps the scroll position untouched, as if
    /// nothing was inserted. Used by the LOCAL pagination path - the remote
    /// path has its own application (see `preformRemotePagination`), ported
    /// from the pre-inversion code with its CATransaction-based suppression
    /// of UIKit's implicit scroll action.
    /// - the snapshot is applied through an **animated** diffable apply
    ///   wrapped in `UIView.animate(withDuration: 0.0)` - the animation
    ///   collapses to zero, but the update goes through `performBatchUpdates`,
    ///   which spreads its work over the (now 0-duration) animation frames
    ///   and keeps the scroll momentum intact. A non animated apply must NOT
    ///   be used here: it re-builds the content synchronously like
    ///   `reloadData` does and stalls an ongoing scroll for a beat.
    /// - for prepends the offset is shifted by the anchor cell's rect delta
    ///   right after the apply (the batch update inserts the rows
    ///   synchronously), i.e. exactly the height of the rows added above the
    ///   visible area. The content-size delta must NOT be used for this:
    ///   pre-apply `contentSize` is built on estimated heights, which can
    ///   collapse by thousands of points once rows measure for real, sending
    ///   the correction wildly negative and clamping the viewport to the
    ///   top (mirrors the remote path's anchor-cell correction).
    /// - See also FootNote.swift [16]: the 0-duration animation wrapper also
    ///   neutralizes UIKit's implicit "scroll to make the inserted cell
    ///   visible" behavior.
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

        /// the batch update inserts the rows synchronously, so the offset can
        /// be locked in the same tick, before the next frame is rendered.
        /// Re-pin whenever an anchor exists, both directions: ascending
        /// pages insert above the viewport when a middle chunk fills in,
        /// and UIKit's implicit adjustment can lag a frame behind during
        /// deceleration, flashing the inserted chunk.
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
                    /// Remote pagination landing: port of the pre-inversion
                    /// solution (see commit `eaf4682b`) adapted to the
                    /// standard (non-inverted) table.
                    ///
                    /// Unlike the local path, a remote page arrives while the
                    /// table typically rests at / hovers around its TOP edge
                    /// (the user scrolled up to the oldest local message and
                    /// waited for the fetch). There, on new-row insertion,
                    /// UIKit applies its implicit "animate scrolling to the
                    /// inserted cell" action (See FootNote.swift [16]) and
                    /// `UIView.animate(withDuration: 0.0)` - used by the local
                    /// path - does NOT suppress it reliably in this context;
                    /// only a CATransaction with disabled actions did, which
                    /// is exactly how the old code wrapped the remote apply.
                    ///
                    /// The offset is anchored to the previously visible
                    /// top-most cell and corrected INSIDE the apply
                    /// completion, from its NEW rect - the non-inverted
                    /// equivalent of the old code's
                    /// `offsetTableContentOnPaginationCompletion`, valid for
                    /// any scroll position of a standard table (the old
                    /// `-90.0` guard existed for the overscroll zone of the
                    /// rotated geometry). Computing it in the completion
                    /// makes it land correctly whenever UIKit actually
                    /// commits the batch update.
                    let tableView = self.rootView.tableView
                    let anchorCell = tableView.indexPathsForVisibleRows?.min()
                        .flatMap { tableView.cellForRow(at: $0) }
                    let previousMinY = anchorCell.flatMap { cell -> CGFloat? in
                        guard let indexPath = tableView.indexPath(for: cell) else { return nil }
                        return tableView.rectForRow(at: indexPath).minY
                    }
                    let currentOffsetY = tableView.contentOffset.y
                    /// fallback, used only if the anchor cell gets detached
                    /// during the update (mutually exclusive with the anchor)
                    let previousContentHeight = tableView.contentSize.height
                    
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    
                    self.shouldIgnoreUnseenMessagesUpdate = true
                    
                    self.dataSourceManager.configureSnapshot(
                        animationType: .automatic)
                    {
                        self.shouldIgnoreUnseenMessagesUpdate = false
                        
                        /// Re-pin for BOTH directions: an ascending page can
                        /// insert ABOVE the viewport (middle chunk filling
                        /// in), and UIKit's implicit adjustment lags the
                        /// batch commit by a frame during deceleration -
                        /// flashing the inserted chunk for one frame.
                        /// Absolute target from pre-captured values, so it
                        /// is a no-op when UIKit already preserved position.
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

                        /// Chain while parked at the bottom (see the local
                        /// path in `paginateIfNeeded`): cells that stayed
                        /// displayed across the insert never re-fire
                        /// `willDisplay`, stalling the remaining chunks.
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
            /// otherwise the guard would stay latched and remote pagination
            /// would never be attempted again
            self.isNetworkPaginationRunning = false
        }

        return didPaginate
    }

    /// "Jump to newest" fast path for the scroll-to-bottom button: while the
    /// table hasn't caught up with the chat's recent message yet (e.g. a
    /// large unseen block that streams in page by page as the user scrolls),
    /// the button must not just fly to the bottom of the currently loaded
    /// block - it first paginates the remaining messages in (locally when
    /// possible, remotely otherwise) and only then flies to the newest row.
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

            /// hard bound (40 pages * ~50 messages): the caught-up check can
            /// never stop the loop if `recentMessageID` keeps moving while
            /// new messages arrive during the fetch, so the page count must
            var pagesFetched = 0
            while !self.viewModel.isAscendingPaginationComplete,
                  pagesFetched < 40
            {
                /// local first: the remaining messages may already be in the db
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
                    /// let the runloop breathe between synchronous applies so
                    /// the appended rows actually render while catching up
                    try? await Task.sleep(for: .milliseconds(50))
                    continue
                }
                self.viewModel.isLocalPaginationActive = false

                if self.isNetworkPaginationRunning
                {
                    /// a scroll-driven fetch is in flight - wait it out
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }

                self.isNetworkPaginationRunning = true
                let didPaginate = await self.preformRemotePagination(ascending: true)
                if !didPaginate { break }
                pagesFetched += 1
            }

            /// the last snapshot apply finishes asynchronously (it resets
            /// `isNetworkPaginationRunning` in its completion) - the newest
            /// row must already be in the table before the flight starts
            while self.isNetworkPaginationRunning
            {
                try? await Task.sleep(for: .milliseconds(100))
            }

            /// keep the loading state readable: an instant catch-up must
            /// still hold the spinner for a beat before the flight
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
        /// See FootNote.swift [13]
        if shouldIgnoreUnseenMessagesUpdate
        {
            self.pendingIndexPathForSeenStatusCheck = nil
            return
        }
        
        /// the estimate -> real height cascade moved the viewport off its
        /// initial landing anchor - re-land until the position is stable
        /// (see `isInitialHeightCascadeWindowActive`). User-driven scrolling
        /// and the animated flight own the offset instead.
        if isInitialHeightCascadeWindowActive,
           didFinishInitialScrollToUnseenIndexPathIfAny == false,
           !scrollView.isTracking,
           !scrollView.isDragging,
           !scrollView.isDecelerating,
           !isScrollingToNewestMessage
        {
            /// async hop: `scrollViewDidScroll` can fire from inside UIKit's
            /// own layout / offset-compensation pass - forcing a layout there
            /// would re-enter it mid-flight
            DispatchQueue.main.async {
                /// the window may have closed (or the user taken over) by the
                /// time this runs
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

        /// the check itself is throttled inside the trigger subject's
        /// subscription (0.2s, leading + latest)
        triggerUpdateUnseenMessagesCheck()

        /// Toggle scrollToBottom badge
        /// Only actual user scrolling reveals the badge. Programmatic scrolls
        /// (send-flow re-pins, initial scrolls, input bar / inset adjustments)
        /// are anchored to a known end position and simply pass through
        /// transient positions where the newest cell is not fully visible -
        /// evaluating those would flash the badge on for a split second right
        /// before the input bar readjusts when a multi-line message is sent.
        /// Such scrolls may therefore only move the badge towards HIDDEN.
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

        /// The table is idle now: safe to run work deferred from the
        /// sticker->keyboard swap mid-scroll (height relayout, retired
        /// panel release) without hitching a deceleration frame
        applyPendingStickerToKeyboardRelayoutIfNeeded()
        rootView.releaseRetiredStickerPanelsIfIdle()
    }
    
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool)
    {
        triggerUpdateUnseenMessagesCheck()

        toggleSectionHeaderVisibility(isScrollActive: decelerate)

        /// No deceleration follows, so the scroll is already idle: run
        /// swap-deferred work now (helpers no-op while still scrolling)
        guard !decelerate else { return }
        applyPendingStickerToKeyboardRelayoutIfNeeded()
        rootView.releaseRetiredStickerPanelsIfIdle()
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        /// A press whose finger started scrolling: the scroll took the touch
        /// over, so the press pipeline (pending sink or already shrunk
        /// bubble) must be torn down right here. UIKit may fail the long
        /// press recognizer SILENTLY for pre-threshold movement - no
        /// `.ended/.failed/.cancelled` state and no touch cancellation is
        /// delivered to it - so `onTouchUp` cannot be relied on to have
        /// restored the bubble (it used to stay pressed-in mid-sink while
        /// the table scrolled). No-op when no press is active.
        restorePressedCell()

        didUserScrollSinceOpen = true

        /// the user took over the animated scroll flight - no automatic
        /// landing correction should apply anymore
        isScrollingToNewestMessage = false
        
        toggleSectionHeaderVisibility(isScrollActive: true)
    }
    
    func scrollViewDidScrollToTop(_ scrollView: UIScrollView)
    {
        triggerUpdateUnseenMessagesCheck()
        
        /// not tracked as user dragging, so the badge reveal must be applied
        /// explicitly (newer messages are below the now-visible top)
        if !isNewestCellFullyVisible
        {
            toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
    }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView)
    {
        /// an animated scroll-to-newest flight just finished; its target was
        /// computed against the (partially estimate-based) content size at
        /// flight start, so re-land on the real bottom edge
        if isScrollingToNewestMessage
        {
            isScrollingToNewestMessage = false
            settleScrollAtNewestMessage()
        }
        
        triggerUpdateUnseenMessagesCheck()
        
        /// the programmatic flight has landed - apply the resting header
        /// state (overlay pinned pills fade out again)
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
    /// find the newest fully visible index path, to update all messages up to it
    ///
    private func findNewestVisibleIndexPath() -> IndexPath?
    {
        if let visibleIndices = rootView.tableView.indexPathsForVisibleRows?.sorted(),
           let lastVisible = visibleIndices.last(where: { checkIfCellIsFullyVisible(at: $0) })
        {
            return lastVisible
        }
        return nil
    }

    /// Re-applies the resting pill visibility after a programmatic
    /// inset/offset shift settles (keyboard, sticker panel, input-bar
    /// header, text line growth): such a shift can pin the header over the
    /// viewport top (keyboard up) or return it to its natural position
    /// (keyboard dismissed) without any scroll event, and `willDisplay`
    /// is not re-fired for a header that merely un-floats - without this
    /// the pill keeps its stale hidden/shown state until the next scroll.
    /// `animated` is reserved for keyboard shifts: the sticker panel and
    /// the other non-keyboard shifts apply the change instantly instead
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
        
        /// Date pill visibility rules:
        /// - a pill sitting at its section's own start position on screen
        ///   (the section begins inside the viewport) is always visible,
        ///   even at rest
        /// - a pill whose section start has already scrolled above the
        ///   viewport top is held pinned over the content at the viewport
        ///   top edge by the table view - such a pill is only visible while
        ///   scrolling is active and fades out at rest
        /// - the visibility is applied to the header's CONTENT, not to the
        ///   header view: UITableView's floating-header machinery resets the
        ///   header view's alpha to 1 on every layout pass (see
        ///   `SectionDateHeaderView.setDatePillVisible`)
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
    /// Telegram-like press imitation: the long press gesture reports the
    /// touch-down through `PressFeedbackLongPressRecognizer`.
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
            /// A drag-to-reply that took over the same touch must always win
            /// over the preview: once the finger moves sideways the press
            /// pipeline is torn down (see `handleTablePan` .began), so the
            /// hold can never escalate into the message preview mid-drag -
            /// not even when the drag is so slow it is still under the pan
            /// threshold when the hold trips.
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

    /// Called the moment fingers land: resolves the pressed message and
    /// captures its full-size state (still at identity), but does NOT shrink
    /// yet - a bare touch or a fraction-of-a-second tap must not start any
    /// pressing. The press-in shrink is scheduled with a small delay and is
    /// cancelled if the fingers leave before it, so it only ever runs for
    /// actual holds. Duration is sized so the shrink completes exactly when
    /// the hold threshold (0.45s, see `addGestureToTableView`) trips and the
    /// preview initiation begins straightaway.
    private func handlePressDown(at locationInTable: CGPoint)
    {
        /// A touch landing while the table is scrolling (drag or deceleration)
        /// belongs to the scroll, not to a press: none of the press pipeline
        /// may start, or a bare touch mid-gesture leaves the bubble stuck in
        /// its pressed-in state. `isTracking` is deliberately NOT checked -
        /// every fresh touch (including a legitimate press) tracks from the
        /// first moment; only the table declaring an actual scroll blocks it.
        let table = rootView.tableView
        guard viewModel.shouldHideJoinGroupOption,
              messageMenuPresenter == nil,
              /// a drag-to-reply already owns the touch - no press feedback
              /// may start underneath it
              dragableCell == nil,
              !table.isDragging,
              !table.isDecelerating,
              let source = resolveMenuSource(at: locationInTable)
        else { return }

        pressedBubbleSource = source
        pressedBubbleContainer = source.bubbleSourceView

        /// The voice play button owns simple taps: the press-in shrink must
        /// not start there, or a plain play/pause tap leaves the bubble
        /// pressed in. The hold itself still presents the menu from the
        /// source resolved above.
        guard !excludesPressFeedback(at: locationInTable) else { return }

        /// full-size capture happens NOW, while the view is still at its idle
        /// identity transform - removes both the capture cost from the
        /// initiation moment and the reset/restore flash around it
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

    /// The delayed press-in feedback, only for actual holds.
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

    /// Springs the pressed bubble back to full size when the press resolves
    /// without a menu (moved finger, early release, drag took over). Returns
    /// from wherever the shrink currently stands, so an early release mid-shrink
    /// restores the original state with animation.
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
        /// Same scroll rule as the press-down: an initiation may never fire
        /// into a scrolling table (e.g. a drag started from a second finger
        /// while the first one holds the press). The pressed bubble restores
        /// instead of the preview flying out mid-scroll.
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

        /// the presenter takes over the pressed bubble's restore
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

        /// Event (title) cells first: `MessageEventCell` also conforms to
        /// `TargetPreviewable`, so checking that first shadowed this branch
        /// and title messages only offered Delete to their sender.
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

            /// Scrubbing owns the touch once the waveform drag begins:
            /// revert the press-in feedback so the rewind takes priority
            /// over the message preview, mirroring the drag-to-reply rule.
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
            /// a group opened by a non-member has no reply/input bar, so the
            /// drag may not capture a message either
            guard viewModel.shouldHideJoinGroupOption else { return }
            /// The drag takes the pressed message over: the pending / running
            /// press-in sink is torn down right here and the bubble springs
            /// back to full size while the cell starts following the finger -
            /// the restore animation and the drag run concurrently (restore
            /// animates the bubble's transform, the drag moves the cell's
            /// center), so they stay in sync exactly like an early finger
            /// lift. `restorePressedCell` also disarms the preview
            /// initiation (`pressedBubbleSource` cleared), and together with
            /// the `dragableCell` guard in `handleTableLongPress` this makes
            /// the preview unreachable once a drag has begun.
            /// A drag starting before the 0.1s press-in fires therefore never
            /// sinks the bubble in at all; a drag starting mid-sink cancels it.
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
            
            /// only an actual captured drag cell may trigger the reply - a
            /// pan that began on a non-dragable row (event cell, header) must
            /// not open the reply bar with empty message data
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
        
        /// drag-to-reply is not available when the group has not been joined
        guard viewModel.shouldHideJoinGroupOption else {
            return false
        }
        
        let translation = panGesture.translation(in: rootView.tableView)
        
        // Only allow if horizontal drag is dominant (to avoid interfering with vertical scroll)
        if abs(translation.x) <= abs(translation.y) {
            return false
        }
        
        // Also, check if gesture started on a valid cell
        let location = panGesture.location(in: rootView.tableView)
        guard let indexPath = rootView.tableView.indexPathForRow(at: location),
              let _ = rootView.tableView.cellForRow(at: indexPath) as? MessageCellDragable else {
            return false
        }
        
        return true
    }

    /// SwiftUI-hosted controls inside the voice message (play button,
    /// waveform) own their touch through their own recognizers. Without
    /// simultaneous recognition the table's long press is failed the moment
    /// one of them recognizes: the preview never starts and the press-in
    /// feedback is left stuck. Running them together keeps both - the
    /// control's tap and the cell's hold. Pans stay exclusive: scrolling and
    /// waveform scrubbing must keep owning the touch, as before.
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
            /// a fresh set of stable random heights for the coming skeleton rows
            skeletonRowHeights.removeAll()
            rootView.tableView.estimatedRowHeight = 50 /// See FootNote.swift [17]
            /// The skeleton rows are ordinary diffable items now (see
            /// `ConversationDataSourceManager.setSkeletonDisplay`). SkeletonView's
            /// data-source wrapper used to reload the whole table on every
            /// trait-collection pass and re-dequeue reuse-pool cells into
            /// different rows, which made the bars visibly "reset" their sizes.
            dataSourceManager.setSkeletonDisplay(displayed: true)
            /// align the skeleton rows with the top of the visible area
            updateTopContentInsetToAnchorContentAtBottom()
            /// the wrapper used to lock interaction while it owned the table
            rootView.tableView.isScrollEnabled = false
            rootView.tableView.isUserInteractionEnabled = false
        case .terminated:
            rootView.tableView.estimatedRowHeight = UITableView.automaticDimension /// See FootNote.swift [17]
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
