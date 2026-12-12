//
//  MessageSeenSyncService.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 1/7/26.
//

import Foundation

actor MessageSeenSyncService
{
    // See FootNote.swift - [65]
    func updateLocally(chat: ThreadSafe<Chat>,
                       authUserID: String,
                       isGroup: Bool,
                       timestamp: Date) -> (updated: Int, span: Int)
    {
        guard let chat = RealmDatabase.shared.resolveThreadSafeObject(threadSafeObject: chat) else
        { return (0, 0) }
        
        var predicate: NSPredicate
        
        if isGroup
        {
            predicate = NSPredicate(format: "NONE seenBy CONTAINS %@ AND timestamp <= %@",
                                    authUserID, timestamp as NSDate)
        } else {
            predicate = NSPredicate(format: "timestamp <= %@ AND messageSeen == false",
                                    timestamp as NSDate)
        }
        
        let messages = chat.conversationMessages
            .filter(predicate)
            .sorted(byKeyPath: "timestamp", ascending: false)
        
        // See FootNote.swift - [66]
        var updatedCount: Int = 0
        var span: Int = 0
        
        RealmDatabase.shared.update
        {
            for (index, message) in messages.enumerated()
            {
                if message.messageSeen == true || message.seenBy.contains(authUserID) { continue }
                
                if isGroup {
                    message.seenBy.append(authUserID)
                } else {
                    message.messageSeen = true
                }
                updatedCount += 1
                span = index + 1
            }
        }
        return (updatedCount, span)
    }
    
    func updateRemote(startingFrom startMessageID: String,
                      chatID: String,
                      seenByUser: String?,
                      limit: Int)
    {
        guard limit > 0 else {return}
        Task
        {
            // See FootNote.swift - [67]
            for attempt in 0..<3
            {
                do {
                    try await FirebaseChatService
                        .shared
                        .updateMessagesSeenStatus(startFromMessageID: startMessageID,
                                                  seenByUser: seenByUser,
                                                  chatID: chatID,
                                                  limit: limit)
                    return
                } catch {
                    guard attempt < 2 else {
                        print("Could not update messages seen status in firebase: ", error)
                        return
                    }
                    try? await Task.sleep(for: .seconds(Double(1 << attempt)))
                }
            }
        }
    }
}
