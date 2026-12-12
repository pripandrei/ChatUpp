//
//  ChatRoomPaginationCoordinator.swift
//  ChatUpp
//

import UIKit
import Foundation

/// Owns paging through older/newer messages (local then remote) and the
/// catch-up pass that loads everything up to the most recent message.
final class ChatRoomPaginationCoordinator
{
    private let rootView: ChatRoomRootView
    private let viewModel: ChatRoomViewModel
    var dataSourceManager: ConversationDataSourceManager!
    var scrollCoordinator: ChatRoomScrollCoordinator!

    var isNetworkPaginationRunning: Bool = false
    var isLocalPaginationRunning: Bool = false
    var isCatchingUpWithRecentMessage: Bool = false
    var didUserScrollSinceOpen: Bool = false
    var paginateOldMessagesOnInitialChatOpen: Bool = true
    var shouldIgnoreUnseenMessagesUpdate: Bool = false

    init(rootView: ChatRoomRootView, viewModel: ChatRoomViewModel)
    {
        self.rootView = rootView
        self.viewModel = viewModel
    }

    @objc func scrollToBottomBtnWasTapped()
    {
        catchUpAndScrollToNewestMessage()
    }

    func paginateIfNeeded(ascending: Bool)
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
                   !isCatchingUpWithRecentMessage, scrollCoordinator.isNewestIndexPathVisible()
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
                    await performRemotePagination(ascending: ascending)
                }
            }
        }
    }

    func applyPaginationChanges(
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
        
        self.scrollCoordinator.updateTopContentInsetToAnchorContentAtBottom()
        
        self.shouldIgnoreUnseenMessagesUpdate = false
        completion?()
    }

    func performRemotePagination(ascending: Bool) async -> Bool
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
                        
                        self.scrollCoordinator.updateTopContentInsetToAnchorContentAtBottom()
                        
                        CATransaction.commit()
                        self.isNetworkPaginationRunning = false

                        // See FootNote.swift - [56]
                        if direction == .ascending,
                           !self.viewModel.isAscendingPaginationComplete,
                           !self.isCatchingUpWithRecentMessage,
                           self.scrollCoordinator.isNewestIndexPathVisible()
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

    func catchUpAndScrollToNewestMessage()
    {
        guard scrollCoordinator.didFinishInitialScrollToUnseenIndexPathIfAny else
        {
            scrollCoordinator.scrollToNewestMessage(animated: true)
            return
        }

        guard !isCatchingUpWithRecentMessage,
              !viewModel.isAscendingPaginationComplete
        else {
            scrollCoordinator.scrollToNewestMessage(animated: true)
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
                let didPaginate = await self.performRemotePagination(ascending: true)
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

            self.scrollCoordinator.scrollToNewestMessage(animated: true, flightDuration: 0.5)
        }
    }
}
