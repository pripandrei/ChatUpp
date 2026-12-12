//
//  ChatRoomTableDelegate.swift
//  ChatUpp
//

import UIKit

/// UITableView/UIScrollView delegate for the chat table. Row/header layout
/// lives here; scrolling, paging and seen-status are forwarded to their
/// controllers.
final class ChatRoomTableDelegate: NSObject, UITableViewDelegate, UIScrollViewDelegate
{
    private let rootView: ChatRoomRootView
    private let viewModel: ChatRoomViewModel
    var scrollCoordinator: ChatRoomScrollCoordinator!
    var paginationCoordinator: ChatRoomPaginationCoordinator!
    var seenStatusTracker: ChatRoomSeenStatusTracker!
    var layoutCoordinator: ChatRoomLayoutCoordinator!
    var gestureHandler: ChatRoomGestureHandler!
    weak var presentingViewController: UIViewController?
    var dataSourceManager: ConversationDataSourceManager!

    private var memoizedRowHeights: [String: CGFloat] = [:]
    private var skeletonRowHeights: [Int: CGFloat] = [:]
    lazy private var photoBrowser: SKPhotoBrowserManager = SKPhotoBrowserManager()

    init(rootView: ChatRoomRootView, viewModel: ChatRoomViewModel)
    {
        self.rootView = rootView
        self.viewModel = viewModel
    }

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
              scrollCoordinator.didFinishInitialScrollToUnseenIndexPathIfAny else { return }
        
        if let newestIndexPath = scrollCoordinator.newestIndexPath,
           indexPath == scrollCoordinator.newestIndexPath,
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
            && paginationCoordinator.paginateOldMessagesOnInitialChatOpen
             
            // See FootNote.swift - [54]
            guard paginationCoordinator.didUserScrollSinceOpen else { return }

            if globalIndex >= totalItems - 6 && !viewModel.isAscendingPaginationComplete
            {
                paginationCoordinator.paginateIfNeeded(ascending: true)
                return
            } else if (globalIndex <= 6) || shouldPaginateAnyway
            {
                paginationCoordinator.paginateIfNeeded(ascending: false)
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
            layoutCoordinator.dismissInputBarView()
            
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

    func initiatePhotoBrowserPresentation(from cell: TextImageMessageCell)
    {
        guard let imageView = cell.messageImageView else {return}
        let items = self.viewModel.mediaItems
        guard !items.isEmpty else { return }
        
        let initialIndex = items.firstIndex { $0.imagePath.lastPathComponent == cell.cellViewModel.message?.imagePath }
         
        self.photoBrowser.presentPhotoBrowser(
            on: presentingViewController!,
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

    func scrollViewDidScroll(_ scrollView: UIScrollView)
    {
        // See FootNote.swift - [13]
        if paginationCoordinator.shouldIgnoreUnseenMessagesUpdate
        {
            self.seenStatusTracker.pendingIndexPathForSeenStatusCheck = nil
            return
        }
        
        if scrollCoordinator.isInitialHeightCascadeWindowActive,
           scrollCoordinator.didFinishInitialScrollToUnseenIndexPathIfAny == false,
           !scrollView.isTracking,
           !scrollView.isDragging,
           !scrollView.isDecelerating,
           !scrollCoordinator.isScrollingToNewestMessage
        {
            DispatchQueue.main.async {
                guard self.scrollCoordinator.isInitialHeightCascadeWindowActive,
                      !self.rootView.tableView.isTracking,
                      !self.rootView.tableView.isDragging,
                      !self.rootView.tableView.isDecelerating,
                      !self.scrollCoordinator.isScrollingToNewestMessage
                else { return }
                
                if let initialLandingIndexPath = self.scrollCoordinator.initialLandingIndexPath {
                    self.scrollCoordinator.settleScroll(at: initialLandingIndexPath)
                } else {
                    self.scrollCoordinator.settleScrollAtNewestMessage()
                }
            }
        }

        seenStatusTracker.triggerUpdateUnseenMessagesCheck()

        if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
        {
            scrollCoordinator.isNewestCellFullyVisible ?
            scrollCoordinator.toggleScrollBadgeButtonVisibility(shouldBeHidden: true)
            :
            scrollCoordinator.toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
        else if scrollCoordinator.isNewestCellFullyVisible
        {
            scrollCoordinator.toggleScrollBadgeButtonVisibility(shouldBeHidden: true)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView)
    {
        seenStatusTracker.triggerUpdateUnseenMessagesCheck()

        scrollCoordinator.toggleSectionHeaderVisibility(isScrollActive: false)

        layoutCoordinator.applyPendingStickerToKeyboardRelayoutIfNeeded()
        rootView.releaseRetiredStickerPanelsIfIdle()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool)
    {
        seenStatusTracker.triggerUpdateUnseenMessagesCheck()

        scrollCoordinator.toggleSectionHeaderVisibility(isScrollActive: decelerate)

        guard !decelerate else { return }
        layoutCoordinator.applyPendingStickerToKeyboardRelayoutIfNeeded()
        rootView.releaseRetiredStickerPanelsIfIdle()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // See FootNote.swift - [58]
        gestureHandler.restorePressedCell()

        paginationCoordinator.didUserScrollSinceOpen = true

        scrollCoordinator.isScrollingToNewestMessage = false
        
        scrollCoordinator.toggleSectionHeaderVisibility(isScrollActive: true)
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView)
    {
        seenStatusTracker.triggerUpdateUnseenMessagesCheck()
        
        if !scrollCoordinator.isNewestCellFullyVisible
        {
            scrollCoordinator.toggleScrollBadgeButtonVisibility(shouldBeHidden: false)
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView)
    {
        if scrollCoordinator.isScrollingToNewestMessage
        {
            scrollCoordinator.isScrollingToNewestMessage = false
            scrollCoordinator.settleScrollAtNewestMessage()
        }
        
        seenStatusTracker.triggerUpdateUnseenMessagesCheck()
        
        scrollCoordinator.toggleSectionHeaderVisibility(isScrollActive: false)
    }

    func toggleSkeletonAnimation(_ state: SkeletonAnimationState)
    {
        switch state {
        case .initiated:
            skeletonRowHeights.removeAll()
            rootView.tableView.estimatedRowHeight = 50 // See FootNote.swift - [17]
            dataSourceManager.setSkeletonDisplay(displayed: true)
            scrollCoordinator.updateTopContentInsetToAnchorContentAtBottom()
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
