//
//  ChatRoomSeenStatusTracker.swift
//  ChatUpp
//

import UIKit
import Foundation
import Combine

/// Marks visible messages as read and keeps the unseen counter in sync.
final class ChatRoomSeenStatusTracker
{
    private let rootView: ChatRoomRootView
    private let viewModel: ChatRoomViewModel
    var scrollCoordinator: ChatRoomScrollCoordinator!
    var paginationCoordinator: ChatRoomPaginationCoordinator!

    var pendingIndexPathForSeenStatusCheck: IndexPath?
    let unseenMessagesCheckTrigger = PassthroughSubject<Void, Never>()

    init(rootView: ChatRoomRootView, viewModel: ChatRoomViewModel)
    {
        self.rootView = rootView
        self.viewModel = viewModel
    }

    func isNewer(_ lhs: IndexPath, than rhs: IndexPath) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section > rhs.section
        }
        return lhs.row > rhs.row
    }

    static var counter = 0

    func updateMessageSeenStatusIfNeeded(_ messageIndexPath: IndexPath)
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

    func checkIfMessageWasSeen(at indexPath: IndexPath) -> Bool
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

    func triggerUpdateUnseenMessagesCheck()
    {
        unseenMessagesCheckTrigger.send(())
    }

    func updateSeenStatusForVisibleMessages()
    {
        guard !paginationCoordinator.shouldIgnoreUnseenMessagesUpdate else { return }
        
        if viewModel.shouldHideJoinGroupOption
        {
            if let index = scrollCoordinator.findNewestVisibleIndexPath()
            {
                updateMessageSeenStatusIfNeeded(index)
            }
        }
    }
}
