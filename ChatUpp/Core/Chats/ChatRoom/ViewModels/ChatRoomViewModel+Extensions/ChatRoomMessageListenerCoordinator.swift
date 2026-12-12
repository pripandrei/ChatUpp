//
//  ChatRoomMessageListenerCoordinator.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Owns message-listener lifecycle and bindings from the listener service.
final class ChatRoomMessageListenerCoordinator
{
    private unowned let viewModel: ChatRoomViewModel
    private var cancellables = Set<AnyCancellable>()

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    private func observeParticipantChanges()
    {
        guard let chat = self.viewModel.conversation else {return}
        guard let participant = chat.getParticipant(byID: self.viewModel.authUser.uid) else {return}
        
        RealmDatabase.shared.observeChanges(for: participant)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                guard let self = self, change.0.name == "unseenMessagesCount" else { return }
                
                self.viewModel.unseenMessagesCount = change.0.newValue as? Int ?? self.viewModel.unseenMessagesCount
            }.store(in: &cancellables)
    }

    /// - listeners
    
    func addListeners()
    {
        guard !self.viewModel.isChatDeleted, self.viewModel.conversation?.realm != nil else {return}
        
        observeParticipantChanges()
         
        guard let startMessage = self.viewModel.messageClusterRepository.messageClusters.last?.items.last?.message
        else {
            self.viewModel.messageListenerService?.addListenerToUpcomingMessages()
            return
        }

        // See FootNote.swift - [7]
        if self.viewModel.shouldAttachListenerToUpcomingMessages
        {
            self.viewModel.messageListenerService?.addListenerToUpcomingMessages()
        }
        
        self.viewModel.messageListenerService?.addListenerToExistingMessages(
            startAtMesssage: startMessage,
            ascending: false,
            limit: self.viewModel.currentTotalMessagesCount
        )
    }

    func removeAllListeners()
    {
        self.viewModel.messageListenerService?.removeAllListeners()
        cancellables.forEach { subscriber in
            subscriber.cancel()
        }
        cancellables.removeAll()
    }

    private func setupMessageListenerOnChatCreation()
    {
        guard let message = self.viewModel.conversation?.getLastMessage(),
              let limit = self.viewModel.conversation?.conversationMessages.count else { return }

        self.viewModel.messageListenerService?.addListenerToExistingMessages(
            startAtMesssage: message,
            ascending: true,
            limit: limit)
    }

    func bindToMessages()
    {
        self.viewModel.messageListenerService?.$updatedMessages
            .debounce(for: .seconds(0.5), // See FootNote.swift - [18]
                      scheduler: DispatchQueue.main)
            .filter { !$0.isEmpty }
            .sink { [weak self] messagesTypes in
                guard let self = self else { return }
                self.viewModel.messageListenerService?.updatedMessages.removeAll()
                Task {
                    guard self.viewModel.conversation?.isInvalidated == false else {return} // See FootNote.swift - [11]
                    await self.viewModel.remoteMessagePaginator?.perform {
                        await self.viewModel.messageChangeHandler.processMessageChanges(messagesTypes)
                    }
                }
            }
            .store(in: &cancellables)
        
        self.viewModel.messageListenerService?.$eventMessage
            .sink { [weak self] eventMessage in
                guard let message = eventMessage else {return}
                self?.viewModel.messageClusterRepository.addMessages([message])
                self?.viewModel.datasourceUpdateType.send(DatasourceRowAnimation.none)
            }.store(in: &cancellables)
    }
}
