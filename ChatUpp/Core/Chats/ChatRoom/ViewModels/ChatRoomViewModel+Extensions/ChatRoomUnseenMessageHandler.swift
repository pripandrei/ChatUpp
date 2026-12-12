//
//  ChatRoomUnseenMessageHandler.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Owns unseen-message counting/seen-status sync and the unseen-messages title row.
final class ChatRoomUnseenMessageHandler
{
    private unowned let viewModel: ChatRoomViewModel
    var unseenTitleMessageIDs: Set<String> = []

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    @MainActor
    func updateMessagesUnseenCounter(numberOfUpdatedMessages: Int,
                                     increment: Bool) async
    {
        guard let chat = self.viewModel.conversation,
              numberOfUpdatedMessages > 0 else { return }
        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: chat)

        await self.viewModel.unseenMessageCounterUpdater.updateLocal(
            chat: threadSafeChat,
            userID: self.viewModel.authUser.uid,
            delta: -numberOfUpdatedMessages
        )
        
        await self.viewModel.unseenMessageCounterUpdater.scheduleRemoteUpdate(
            chatID: chat.id,
            userID: self.viewModel.authUser.uid,
            delta: -numberOfUpdatedMessages
        )
    }

    @MainActor
    @discardableResult
    func syncMessagesSeenStatus(startFrom message: Message) async -> Result<Int, Error> {

        guard let chat = self.viewModel.conversation else {
            return .failure(ChatUnwrappingError.chatIsNil)
        }

        let isGroup = chat.isGroup

        let threadSafeChat1 = RealmDatabase.shared.makeThreadSafeObject(object: chat)

        let updateResult = await self.viewModel.messagesSeenStatusUpdater.updateLocally(
            chat: threadSafeChat1,
            authUserID: self.viewModel.authUser.uid,
            isGroup: isGroup,
            timestamp: message.timestamp
        )
        guard updateResult.updated > 0 else {
            return .success(0)
        }

        await self.viewModel.messagesSeenStatusUpdater.updateRemote(
            startingFrom: message.id,
            chatID: chat.id,
            seenByUser: isGroup ? self.viewModel.authUser.uid : nil,
            limit: updateResult.span
        )
        
        return .success(updateResult.updated)
    }

    func findLastUnseenMessageIndexPath() -> IndexPath?
    {
        for (sectionIndex, messageGroup) in self.viewModel.messageClusterRepository.messageClusters.enumerated()
        {
            if let rowIndex = messageGroup.items
                .firstIndex(where: { cellVM in
                    guard cellVM.message?.senderId != self.viewModel.authUser.uid else {return false}
                    if self.viewModel.conversation?.isGroup == true
                    {
                        guard let message = cellVM.message else {return false}
                        return !message.seenBy.contains(self.viewModel.authUser.uid)
                    }
                    return cellVM.message?.messageSeen == false
                })
            {
                return IndexPath(row: rowIndex, section: sectionIndex)
            }
        }
        return nil
    }

    func insertUnseenMessagesTitle(at indexPath: IndexPath)
    {
        let conversationCellVM = MessageCellViewModel(isUnseenCell: true)
        self.viewModel.messageClusterRepository.messageClusters[indexPath.section].items.insert(conversationCellVM, at: indexPath.row)
        
        // See FootNote.swift - [75]
        unseenTitleMessageIDs = Set(
            self.viewModel.messageClusterRepository.messageClusters.flatMap(\.items).compactMap { cellVM in
                guard let message = cellVM.message, message.senderId != self.viewModel.authUser.uid else { return nil }
                if self.viewModel.conversation?.isGroup == true
                {
                    return message.seenBy.contains(self.viewModel.authUser.uid) ? nil : message.id
                }
                return message.messageSeen == false ? message.id : nil
            }
        )
    }

    func removeUnseenMessagesTitle()
    {
        unseenTitleMessageIDs.removeAll()
        
        guard let clusterIndex = self.viewModel.messageClusterRepository.messageClusters
            .firstIndex(where: { $0.items.contains { $0.displayUnseenMessagesTitle == true } })
        else { return }
        
        let items = self.viewModel.messageClusterRepository.messageClusters[clusterIndex].items
        guard let itemIndex = items.firstIndex(where: { $0.displayUnseenMessagesTitle == true }) else { return }
        
        let _ = self.viewModel.messageClusterRepository.messageClusters[clusterIndex].items.remove(at: itemIndex)
        
        if self.viewModel.messageClusterRepository.messageClusters[clusterIndex].items.isEmpty
        {
            self.viewModel.messageClusterRepository.messageClusters.remove(at: clusterIndex)
        }
    }
}
