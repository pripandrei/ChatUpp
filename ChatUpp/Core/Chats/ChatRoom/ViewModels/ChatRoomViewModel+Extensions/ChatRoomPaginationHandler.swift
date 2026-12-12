//
//  ChatRoomPaginationHandler.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Owns local and remote message pagination.
final class ChatRoomPaginationHandler
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    @MainActor
    func paginateAdditionalLocalMessages(ascending: Bool) async -> Bool
    {
        guard !self.viewModel.isChatDeleted else { return false }
        guard self.viewModel.conversation?.realm != nil else {return false}
        guard !self.viewModel.shouldFetchNewMessages else {return false}
        var paginatedMessages = prepareAdditionalMessagesForConversation(ascending: ascending)
        let recentMessageIsPresent = paginatedMessages.contains(where: { $0.id == self.viewModel.conversation?.recentMessageID })
        
        if recentMessageIsPresent
        {
            if paginatedMessages.count > 1 && self.viewModel.shouldFetchNewMessages
            {
                paginatedMessages = paginatedMessages.dropLast() // See FootNote.swift - [8]
            }
            else if self.viewModel.shouldFetchNewMessages
            {
                return false
            }
        }

        if ascending,
           let lastMessage = paginatedMessages.last,
           lastMessage.id == self.viewModel.conversation?.recentMessageID,
           !paginatedMessages.isEmpty
        {
            // See FootNote.swift - [78]
            let anchorMessage = self.viewModel.localAscendingFrontier
                ?? self.viewModel.messageClusterRepository.messageClusters.last?.items.last?.message
            if let anchorMessage,
               anchorMessage.id != lastMessage.id,
               let chatID = self.viewModel.conversation?.id
            {
                let remotePage = try? await FirebaseChatService.shared.fetchMessagesFromChat(
                    chatID: chatID,
                    startingFrom: anchorMessage.id,
                    inclusive: false,
                    fetchDirection: .ascending,
                    limit: paginatedMessages.count)
                if remotePage?.map(\.id) != paginatedMessages.map(\.id) {
                    return false
                }
            }
        }
        
        if !paginatedMessages.isEmpty
        {
            self.viewModel.messageClusterRepository.addMessages(paginatedMessages)
            self.viewModel.lastPaginatedMessage = ascending ? paginatedMessages.last : paginatedMessages.first

            if ascending
            {
                self.viewModel.localAscendingFrontier = paginatedMessages.last
                self.viewModel.remoteAscendingFrontier = paginatedMessages.last

                if paginatedMessages.last?.id == self.viewModel.conversation?.recentMessageID
                {
                    self.viewModel.localAscendingFrontier = nil
                    self.viewModel.remoteAscendingFrontier = nil
                }
            }
            self.viewModel.messageDeletionHandler.validateMessagesForDeletion(paginatedMessages)
            return true
        }
        return false
    }

    private func prepareAdditionalMessagesForConversation(ascending: Bool) -> [Message]
    {
        guard let conversation = self.viewModel.conversation else { return [] }
        
        if ascending
        {
            guard let startMessage = self.viewModel.localAscendingFrontier
                ?? self.viewModel.messageClusterRepository.messageClusters.last?.items.last?.message
            else {return [] }
            
            let messages = conversation.getMessages(startingFrom: startMessage.id,
                                                    isMessageIncluded: false,
                                                    ascending: true)
            return messages
        }
        
        // See FootNote.swift - [79]
        let oldestLoadedItems = self.viewModel.messageClusterRepository.messageClusters.first?.items ?? []
        guard let startMessage = oldestLoadedItems.compactMap({ $0.message }).first
        else {return [] }

        let messages = conversation.getMessages(startingFrom: startMessage.id,
                                                isMessageIncluded: false,
                                                ascending: false)
        return Array(messages.reversed())
    }

    private func getStrategyForAdditionalMessagesFetch(direction: PaginationDirection) -> MessageFetchStrategy?
    {
        let startMessage: Message?
        
        if direction == .ascending {
            startMessage = self.viewModel.remoteAscendingFrontier ?? self.viewModel.recentMessageItem?.message
        } else {
            guard let items = self.viewModel.messageClusterRepository.messageClusters.first?.items else { return nil }
                  
            if let firstItem = items.first, firstItem.displayUnseenMessagesTitle == true
            {
                startMessage = items.dropFirst().first?.message
            } else {
                startMessage = items.first?.message
            }
        }
        
        switch direction {
        case .ascending: return .ascending(startAtMessage: startMessage, included: false)
        case .descending: return .descending(startAtMessage: startMessage, included: false)
        }
    }

    @MainActor
    func paginateRemoteMessages(direction: PaginationDirection) async throws -> ChatRoomViewModel.MessagesPaginationResult
    {
        guard let strategy = getStrategyForAdditionalMessagesFetch(direction: direction) else {return .noMoreMessagesToPaginate}
        
        let newMessages = try await self.viewModel.conversationFetcher.fetchConversationMessages(using: strategy)
        guard !newMessages.isEmpty else
        {
            if direction == .ascending {
                self.viewModel.remoteAscendingFrontier = nil
                self.viewModel.localAscendingFrontier = nil
            }
            return .noMoreMessagesToPaginate
        }

        if direction == .ascending
        {
            self.viewModel.remoteAscendingFrontier = newMessages.last
            self.viewModel.localAscendingFrontier = newMessages.last
            if newMessages.last?.id == self.viewModel.conversation?.recentMessageID
            {
                self.viewModel.remoteAscendingFrontier = nil
                self.viewModel.localAscendingFrontier = nil
            }
        }
        
        await self.viewModel.messageChangeHandler.fetchMessagesMetadata(Set(newMessages))
        await self.viewModel.isPaginationInactiveStream.first(where: { true })
        
        if self.viewModel.conversation?.realm != nil
        { 
            let startMessage = newMessages.first!
            self.viewModel.realmService?.addMessagesToConversationInRealm(newMessages)
            self.viewModel.messageListenerService?.addListenerToExistingMessages(
                startAtMesssage: startMessage,
                ascending: true,
                limit: newMessages.count)
            
            if newMessages.last?.id == self.viewModel.conversation?.recentMessageID
            {
                self.viewModel.messageListenerService?.addListenerToUpcomingMessages()
            }
        }
        
        self.viewModel.messageClusterRepository.addMessages(newMessages)
        return .didPaginate
    }
}
