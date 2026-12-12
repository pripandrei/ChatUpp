//
//  ChatRoomMessageDeletionHandler.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Owns validation of messages for remote deletion and the debounced deletion binding.
final class ChatRoomMessageDeletionHandler
{
    private unowned let viewModel: ChatRoomViewModel
    private var cancellables = Set<AnyCancellable>()

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    func cancelSubscriptions()
    {
        cancellables.forEach { subscriber in
            subscriber.cancel()
        }
        cancellables.removeAll()
    }

    // See FootNote.swift - [6]
    func bindToDeletedMessages()
    {
        self.viewModel.$deletedMessageIDs
            .debounce(for: 2.0, scheduler: DispatchQueue.main)
            .filter { !$0.isEmpty }
            .sink { [weak self] messageIDs in
                guard let self else {return}
                
                Task { @MainActor in
                    await self.viewModel.isPaginationInactiveStream
                        .first(where: { true })
                    
                    guard let messagesToDelete = RealmDatabase
                        .shared
                        .retrieveObjects(ofType: Message.self,
                                         filter: NSPredicate(format: "id IN %@", messageIDs)) else {return}
                    
                    self.viewModel.messageChangeHandler.handleRemovedMessages(Array(messagesToDelete))
                    self.viewModel.deletedMessageIDs.removeAll()
                }
            }.store(in: &cancellables)
    }

    func validateMessagesForDeletion(_ messages: [Message])
    {
        guard !self.viewModel.isChatDeleted, let chatID = self.viewModel.conversation?.id else {return}
        
        // See FootNote.swift - [29]
        let pendingMessageIDs = RealmDatabase.shared.retrievePendingMessageIdentifiers().map(\.messageID)
        let messageIDs = messages.map { $0.id }.filter { !pendingMessageIDs.contains($0) }
        guard !messageIDs.isEmpty else {return}
        
        Task { @MainActor in
            do {
                let messageIDsForDeletion = try await FirebaseChatService
                    .shared
                    .validateMessagesForDeletion(messageIDs: messageIDs,
                                                 in: chatID)
                guard !messageIDsForDeletion.isEmpty else {return}
                
                self.viewModel.deletedMessageIDs.append(contentsOf: messageIDsForDeletion)
            } catch {
                print("Could not check messages for deletion: \(error)")
            }
        }
    }
}
