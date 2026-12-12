//
//  Untitled.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 4/13/25.
//

import Foundation
import Combine

//MARK: conversation message listener
final class ConversationMessageListenerService
{
    private let conversation: Chat?
    private var listeners: [Listener] = []
    
    private var cancellables: Set<AnyCancellable> = []

    deinit {
    }
    
    @Published var updatedMessages: [DatabaseChangedObject<Message>] = []
    @Published var eventMessage: Message?
    @Published var gappedMessages: [Message] = []
    
    init(conversation: Chat?) {
        self.conversation = conversation
        if conversation?.isGroup == true
        {
            addListenerToChatGroupEventMessage()
        }
    }
    
    func removeAllListeners()
    {
        listeners.forEach { $0.remove() }
        listeners.removeAll()
        cancellables.forEach { subscriber in
            subscriber.cancel()
        }
        cancellables.removeAll()
    }

    func addListenerToUpcomingMessages()
    {
        guard let conversationID = conversation?.id else { return }
        let startMessage = conversation?.getLastMessage() 
        let messageID = startMessage?.id ?? "fake_ID" // See FootNote.swift - [83]
        let messageTimestamp = startMessage?.timestamp ?? Date()
 
        Task { [weak self] in
            guard let self else { return }
            
            do {
                let listener = try await FirebaseChatService.shared.addListenerForUpcomingMessages(
                    inChat: conversationID,
                    startingAfterMessage: messageID,
                    messageTimestamp: messageTimestamp) { [weak self] messageUpdate in
                        guard let self = self else {return}
                        self.updatedMessages.append(messageUpdate)
                    }
                self.listeners.append(listener)
            }
            catch {
                print(" Failed to attach listener to upcoming messages: ", error)
            }
        }
    }
    
    func addListenerToExistingMessages(startAtMesssage message: Message,
                                           ascending: Bool,
                                           limit: Int = ObjectsPaginationLimit.remoteMessages)
    {
        guard let conversationID = conversation?.id, limit > 0 else { return }
        let messageID = message.id
        let messageTimestamp = message.timestamp
        
        Task { @MainActor [weak self] in
            guard let self else { return }

            try await FirebaseChatService.shared
                .addListenerForExistingMessagesTest(
                    inChat: conversationID,
                    startAtMessageWithID: messageID,
                    messageTimestamp: messageTimestamp,
                    ascending: ascending,
                    limit: limit
                ) 
                .sink { [weak self] messagesUpdate in
                    guard let self else { return }
                    self.updatedMessages.append(contentsOf: messagesUpdate)
                }.store(in: &self.cancellables)
        }
    }
    
    func addListenerToChatGroupEventMessage()
    {
        ChatManager.shared.newCreatedMessageSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                self?.eventMessage = message
            }.store(in: &cancellables)
    }
    
    // See FootNote.swift - [69]
    @MainActor
    func fetchGappedMessages(startingAfter anchorID: String) async -> [Message]
    {
        guard let chatID = conversation?.id,
              let endMessageID = conversation?.getLastMessage()?.id,
              anchorID != endMessageID
        else { return [] }
        
        do {
            let messages = try await FirebaseChatService.shared.fetchMessagesFromChat(chatID: chatID,
                                                                                      startingFrom: anchorID,
                                                                                      endingWith: endMessageID,
                                                                                      inclusive: false,
                                                                                      fetchDirection: .ascending)
            return messages
        } catch {
            print("Could not fetch messages gaps ",error)
        }
        return []
    }
}
