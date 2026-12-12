//
//  ChatRoomConversationFetcher.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Fetches messages from Firestore according to the determined fetch strategy.
final class ChatRoomConversationFetcher
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    @MainActor
    func fetchMessage(withID messageID: String) async throws -> Message
    {
        guard let chatID = self.viewModel.conversation?.id else {
            throw ChatUnwrappingError.chatIsNil
        }
        let message = try await FirebaseChatService.shared.fetchMessage(
            messageID: messageID,
            from: chatID
        )
        return message
    }

    @MainActor
    func fetchConversationMessages(using strategy: MessageFetchStrategy? = nil) async throws -> [Message]
    {
        guard let conversation = self.viewModel.conversation else { return [] }

        let fetchStrategy = (strategy == nil) ? try await determineFetchStrategy() : strategy
        
        switch fetchStrategy
        {
        case .ascending(let startAtMessage, let included):
            return try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage?.id,
                inclusive: included,
                fetchDirection: .ascending
            )
        case .descending(let startAtMessage, let included):
            let messages = try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage?.id,
                inclusive: included,
                fetchDirection: .descending
            )
            return Array(messages.reversed())
        case .hybrit(let startAtMessage):
            let descendingMessages = try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage.id,
                inclusive: false,
                fetchDirection: .descending
            )
            let ascendingMessages = try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage.id,
                inclusive: true,
                fetchDirection: .ascending
            )
            return Array(descendingMessages.reversed()) + ascendingMessages
        default: return []
        }
    }

    @MainActor
    private func determineFetchStrategy() async throws -> MessageFetchStrategy
    {
        guard let conversation = self.viewModel.conversation else { return .none }
        
        if conversation.isGroup && !self.viewModel.isAuthUserGroupMember
        {
            if let recentMessage = try await FirebaseChatService.shared.getRecentMessage(from: conversation) {
                return .descending(startAtMessage: recentMessage, included: true)
            }
        }
        
        if conversation.isGroup
        {
            if let lastSeenMessage = try await self.viewModel.firestoreService?.getLastSeenMessageFromFirestore(from: conversation.id)
            {
                return (conversation.isFirstTimeOpened != false) ?
                    .hybrit(startAtMessage: lastSeenMessage) :
                    .ascending(startAtMessage: lastSeenMessage, included: true)
            }
        }

        if let firstUnseenMessage = try await self.viewModel.firestoreService?.getFirstUnseenMessageFromFirestore(from: conversation.id)
        {
            return (conversation.isFirstTimeOpened != false) ?
                .hybrit(startAtMessage: firstUnseenMessage) :
                .ascending(startAtMessage: firstUnseenMessage, included: true)
        }
        
        if let lastSeenMessage = conversation.getLastMessage()
        {
            return .descending(startAtMessage: lastSeenMessage, included: true)
        }

        return .none
    }
}
