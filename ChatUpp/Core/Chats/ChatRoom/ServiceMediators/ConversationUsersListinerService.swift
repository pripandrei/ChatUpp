//
//  sad.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 4/13/25.
//

import Foundation
import Combine

//MARK: - Users listener

final class ConversationUsersListinerService
{
    private var cancellables = Set<AnyCancellable>()
    
    @Published private(set) var chatUsers: [User] = []
    @Published private(set) var chatParticipants: [ChatParticipant]
    
    init(chatUsers: [ChatParticipant]) {
        self.chatParticipants = chatUsers
    }
    
    func removeSubscribers() {
        cancellables.forEach { $0.cancel() }
    }
    
}
