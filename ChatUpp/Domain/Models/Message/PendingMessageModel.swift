//
//  PendingMessageModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/3/25.
//

import Foundation
import RealmSwift

final class PendingMessage: Object
{
    @Persisted(primaryKey: true) var messageID: String
    @Persisted(indexed: true) var chatID: String
    @Persisted var queuedAt: Date
    
    convenience init(messageID: String, chatID: String, queuedAt: Date)
    {
        self.init()
        self.messageID = messageID
        self.chatID = chatID
        self.queuedAt = queuedAt
    }
}
