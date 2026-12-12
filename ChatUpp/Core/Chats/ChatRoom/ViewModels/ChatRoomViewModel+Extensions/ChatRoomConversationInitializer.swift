//
//  ChatRoomConversationInitializer.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Owns conversation creation and the initial local/remote data load.
final class ChatRoomConversationInitializer
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    /// - chat components creation
    
    private func createChat() -> Chat?
    {
        guard let participant = self.viewModel.participant else {return nil}
        
        let chatId = UUID().uuidString
        let participants = [
            ChatParticipant(userID: self.viewModel.authUser.uid, unseenMessageCount: 0),
            ChatParticipant(userID: participant.id, unseenMessageCount: 0)
        ]
        let recentMessageID = self.viewModel.recentMessageItem?.message?.id
        let messagesCount = self.viewModel.messageClusterRepository.messageClusters.last?.items.count
        
        return Chat(
            id: chatId,
            participants: participants,
            recentMessageID: recentMessageID,
            messagesCount: messagesCount,
            isFirstTimeOpened: false
        )
    }

    func setupConversation()
    {
        guard let chat = createChat() else {return}
        
        self.viewModel.conversation = chat
        self.viewModel.chatID = chat.id
        
        self.viewModel.setupServices(using: chat)
        
        self.viewModel.realmService?.addChatToRealm(chat)
        
        let freezedChat = chat.freeze()
        
        self.viewModel.setupConversationTask = Task(priority: .high) { @MainActor in
            await self.viewModel.firestoreService?.addChatToFirestore(freezedChat)
            self.viewModel.messageListenerCoordinator.bindToMessages()
            self.viewModel.messageDeletionHandler.bindToDeletedMessages()
            self.viewModel.messageListenerCoordinator.addListeners()
        }
        ChatManager.shared.broadcastNewCreatedChat(chat)
        
        ChatRoomSessionManager.activeChatID = chat.id
    }

    func initiateConversation()
    {
        if self.viewModel.shouldFetchNewMessages
        {
            self.viewModel.conversationInitializationStatus = .inProgress
            Task {
                while NetworkMonitor.shared.isReachable == false
                {
                    try await Task.sleep(for: .seconds(7))
                }
                await initializeConversationData()
            }
        }
        else { initializeWithLocalData() }
    }

    // See FootNote.swift - [76]
    @MainActor
    private func reconcileUnseenCounterIfNeeded() async
    {
        guard let conversation = self.viewModel.conversation,
              conversation.realm != nil,
              !conversation.isGroup else { return }
        
        let remoteUnseenCount = self.viewModel.authParticipantUnreadMessagesCount
        guard remoteUnseenCount > 0 else { return }
        
        let localUnseenCount = self.viewModel.realmService?.getUnreadMessagesCountFromRealm() ?? 0
        guard localUnseenCount < remoteUnseenCount,
              let firestoreService = self.viewModel.firestoreService else { return }
        
        do {
            let remoteUnseenMessage = try await firestoreService.getFirstUnseenMessageFromFirestore(from: conversation.id)
            guard remoteUnseenMessage == nil else { return }
        } catch {
            return
        }
        
        let delta = localUnseenCount - remoteUnseenCount
        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: conversation)
        
        await self.viewModel.unseenMessageCounterUpdater.updateLocal(chat: threadSafeChat,
                                                      userID: self.viewModel.authUser.uid,
                                                      delta: delta)
        await self.viewModel.unseenMessageCounterUpdater.scheduleRemoteUpdate(chatID: conversation.id,
                                                               userID: self.viewModel.authUser.uid,
                                                               delta: delta)
        
        self.viewModel.unseenMessagesCount = localUnseenCount
    }

    @MainActor
    private func initializeConversationData() async
    {
        await reconcileUnseenCounterIfNeeded()
        
        if self.viewModel.shouldFetchNewMessages
        {
            await initializeWithRemoteData()
        }
        else
        {
            initializeWithLocalData()
        }
    }

    @MainActor
    private func initializeWithRemoteData() async
    {
        guard !self.viewModel.isChatDeleted else { return }
        do {
            let messages = try await self.viewModel.conversationFetcher.fetchConversationMessages()
            
            await self.viewModel.messageChangeHandler.fetchMessagesMetadata(Set(messages))
            
            if self.viewModel.conversation?.isGroup == true
            {
                await self.viewModel.groupUserSyncHandler.syncGroupUsers(for: messages)
                
                if !self.viewModel.isAuthUserGroupMember
                {
                    initializeWithMessages(messages)
                    return
                }
            }
            self.viewModel.realmService?.addMessagesToConversationInRealm(messages)
            initializeWithLocalData()
        } catch {
            print("Error while initiating conversation: - \(error)")
        }
    }

    private func initializeWithLocalData()
    {
        guard !self.viewModel.isChatDeleted else { return }
        defer { self.viewModel.conversationInitializationStatus = .finished }
        
        var messages = prepareMessagesForConversationInitialization()
        guard !messages.isEmpty else {return}
        
        if !self.viewModel.shouldDisplayLastMessage {
            messages.removeLast()
        }
        self.viewModel.messageClusterRepository.addMessages(messages)
        // See FootNote.swift - [77]
        if let lastInitialMessage = messages.last,
           lastInitialMessage.id != self.viewModel.conversation?.recentMessageID
        {
            self.viewModel.localAscendingFrontier = lastInitialMessage
            self.viewModel.remoteAscendingFrontier = lastInitialMessage
        }
        self.viewModel.messageDeletionHandler.validateMessagesForDeletion(messages)
        self.viewModel.groupJoinHandler.updateChatOpenStatusIfNeeded()
        
        let gapAnchorID = messages.last?.id ?? ""
        Task {
            let gapMessages = gapAnchorID.isEmpty ? []
                : await self.viewModel.messageListenerService?.fetchGappedMessages(startingAfter: gapAnchorID) ?? []
            if !gapMessages.isEmpty {
                await self.viewModel.messageChangeHandler.handleAddedMessages(gapMessages)
            }
            await MainActor.run {
                self.viewModel.messageListenerCoordinator.addListeners()
            }
        }
    }

    private func prepareMessagesForConversationInitialization() -> [Message]
    {
        guard let conversation = self.viewModel.conversation else { return [] }
        if let message = getUnseenMessage(sortedAscending: true)
        {
            let messagesAscending = conversation.getMessages(
                startingFrom: message.id,
                isMessageIncluded: true,
                ascending: true)
            
            let messagesDescending = conversation.getMessages(
                startingFrom: message.id,
                isMessageIncluded: false,
                ascending: false).reversed()
            return Array(messagesDescending + messagesAscending)
        } else {
            let limit = ObjectsPaginationLimit.localMessages * 2
            let messages = conversation.getMessagesResults(ascending: false).prefix(limit).reversed()
            return Array(messages)
        }
    }

    func getUnseenMessage(sortedAscending: Bool) -> Message?
    {
        guard let conversation = self.viewModel.conversation else { return nil }
        
        let filter = conversation.isGroup ?
        NSPredicate(format: "NONE seenBy CONTAINS %@ AND senderId != %@", self.viewModel.authUser.uid, self.viewModel.authUser.uid)
        :
        NSPredicate(format: "messageSeen == false AND senderId != %@", self.viewModel.authUser.uid )
        
        let unseenMessage = conversation.conversationMessages
            .filter(filter)
            .sorted(byKeyPath: Message.CodingKeys.timestamp.rawValue, ascending: sortedAscending)
            .first
        
        return unseenMessage
    }

    private func initializeWithMessages(_ messages: [Message])
    {
        if !messages.isEmpty
        {
            self.viewModel.messageClusterRepository.addMessages(messages)
        }
        self.viewModel.conversationInitializationStatus = .finished
    }
}
