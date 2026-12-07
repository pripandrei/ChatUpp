//
//  MessageSeenSyncService.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 1/7/26.
//

import Foundation


actor MessageSeenSyncService
{
    /// Returns `(updated, span)`: the number of messages marked as seen, and
    /// the total count of messages scanned from the trigger message down to
    /// the last marked one (already-seen messages in between are included).
    /// The span - not the updated count - is what the remote update must
    /// cover: the group-chat remote query has no "unseen" filter, so limiting
    /// it to the updated count alone would skip messages whenever some
    /// newer messages were already seen (leaving unseen "holes" behind).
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
        
        /// no early break on the first already-seen message: a previously
        /// created "hole" (older unseen message below newer seen ones) would
        /// stop the scan and those messages would stay unseen forever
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
            /// the local db is already marked as seen at this point, so a
            /// failed remote write would never be retried by any future
            /// local sync (they all report "nothing to update") - retry a
            /// few times before giving up, same as the unseen counter does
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

