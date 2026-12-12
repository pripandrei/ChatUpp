//
//  ChatRoomGroupJoinHandler.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Owns joining a group chat as a participant.
final class ChatRoomGroupJoinHandler
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    @MainActor
    func joinGroup() async throws
    {
        guard let conversation = self.viewModel.conversation
        else { return }
        
        let participant = ChatParticipant(userID: self.viewModel.authUser.uid, unseenMessageCount: 0)
        conversation.participants.append(participant)
        try await FirebaseChatService.shared.addParticipant(participant: participant,
                                                            toChat: conversation.id)
        RealmDatabase.shared.add(object: conversation)
        
        let text = GroupEventMessage.userJoined.eventMessage
        let newMessage = self.viewModel.outgoingMessageHandler.createNewMessage(ofType: .title, messageText: text)
         
        try await FirebaseChatService.shared.createMessage(message: newMessage,
                                                           atChatPath: conversation.id)
        await self.viewModel.firestoreService?.updateRecentMessageFromFirestoreChat(messageID: newMessage.id, timestamp: newMessage.timestamp)
        
        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: conversation)
        await self.viewModel.unseenMessageCounterUpdater.updateParticipantsUnseenCounterRemote(chat: threadSafeChat)
        
        var messages = self.viewModel.getCurrentMessagesFromCluster()

        // See FootNote.swift - [73]
        let pendingMessageIDs = RealmDatabase.shared.retrievePendingMessageIdentifiers().map(\.messageID)
        let deletableIDs = messages.map(\.id).filter { !pendingMessageIDs.contains($0) }
        if !deletableIDs.isEmpty,
           let deletedIDs = try? await FirebaseChatService.shared
               .validateMessagesForDeletion(messageIDs: deletableIDs, in: conversation.id),
           !deletedIDs.isEmpty
        {
            let deletedIDSet = Set(deletedIDs)
            messages.removeAll { deletedIDSet.contains($0.id) }

            var clusters = self.viewModel.messageClusterRepository.messageClusters
            for index in clusters.indices {
                clusters[index].items.removeAll { item in
                    guard let id = item.message?.id else { return false }
                    return deletedIDSet.contains(id)
                }
            }
            clusters.removeAll { $0.items.isEmpty }
            self.viewModel.messageClusterRepository.messageClusters = clusters
        }

        messages.insert(newMessage, at: 0)
        
        self.viewModel.realmService?.addMessagesToConversationInRealm(messages)
        
        self.viewModel.messageClusterRepository.addMessages([newMessage])
        self.viewModel.datasourceUpdateType.send(DatasourceRowAnimation.none)

        ChatManager.shared.broadcastJoinedGroupChat(conversation)
        if let unseenMessage = self.viewModel.conversationInitializer.getUnseenMessage(sortedAscending: false)
        {
            await self.viewModel.unseenMessageHandler.syncMessagesSeenStatus(startFrom: unseenMessage)
        }
        updateChatOpenStatusIfNeeded()
        self.viewModel.messageListenerCoordinator.addListeners()
    }

    func updateChatOpenStatusIfNeeded()
    {
        guard let chat = self.viewModel.conversation else {return}
        if chat.isFirstTimeOpened != false
        {
            RealmDatabase.shared.update(object: chat) { dbChat in
                dbChat.isFirstTimeOpened = false
            }
        }
    }
}
