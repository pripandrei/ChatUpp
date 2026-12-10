//
//  ChatsManager.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/2/23.
//

import Foundation
import FirebaseFirestore
import Combine


typealias Listener = ListenerRegistration

struct DatabaseChangedObject<T>
{
    let data: T
    let changeType: DocumentChangeType
}

final class FirebaseChatService {

    static let shared = FirebaseChatService()
    
    private init() {}
    
    private let firestoreEncoder: Firestore.Encoder = {
        let encoder = Firestore.Encoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()
    private let firestoreDecoder = Firestore.Decoder()
    
    private let db = Firestore.appDB
    
    private lazy var chatsCollection = db.collection(FirestoreCollection.chats.rawValue)
    
    private func chatDocument(documentPath: String) -> DocumentReference {
        return chatsCollection.document(documentPath)
    }
    
    @MainActor
    func createNewChat(chat: Chat) async throws {
        try chatDocument(documentPath: chat.id).setData(from: chat, merge: false)
    }

    //TODO: - modify function to adjusts current participants map strucutre
    /// - Replace deleted user id in chats
    func replaceUserId(_ id: String, with deletedId: String) async throws {
        let chatsQuery = try await chatsCollection.whereField(FirestoreField.participants.rawValue, arrayContainsAny: [id]).getDocuments()
        
        for document in chatsQuery.documents {
            try await document.reference.updateData([Chat.CodingKeys.participants.rawValue: FieldValue.arrayRemove([id])])
            try await document.reference.updateData([Chat.CodingKeys.participants.rawValue: FieldValue.arrayUnion([deletedId])])
        }
    }
}

//MARK: - fetch chats
extension FirebaseChatService
{
    func fetchChats(containingUserID userID: String) async throws -> [Chat] {
        return try await chatsCollection.whereField(Chat.CodingKeys.participants.rawValue, arrayContainsAny: [userID]).getDocuments(as: Chat.self)
    }
    
    func fetchChat(withID id: String) async throws -> Chat {
        return try await chatDocument(documentPath: id).getDocument(as: Chat.self)
    }
}

//MARK: - update chat
extension FirebaseChatService
{
    @MainActor
    func updateChat(_ chat: Chat) throws
    {
        try chatsCollection.document(chat.id).setData(from: chat, merge: true)
    }
}


//MARK: - remove chat
extension FirebaseChatService 
{
    func removeChat(chatID: String) async throws {
//        try await removeSubcollection(inChatWithID: chatID)
        try await deleteSubcollection(fromChatWithID: chatID)
        try await chatsCollection.document(chatID).delete()
    }
    
    func deleteSubcollection(fromChatWithID chatID: String) async throws
    {
        var batch: WriteBatch
        var documents: [QueryDocumentSnapshot]
        
        repeat {
            documents = try await chatDocument(documentPath: chatID)
                .collection(FirestoreCollection.messages.rawValue)
                .getDocuments()
                .documents
            
            batch = Firestore.appDB.batch()
            
            for document in documents {
                batch.deleteDocument(document.reference)
            }
            
            try await batch.commit()
        } while !documents.isEmpty
    }

}

//MARK: - Create and remove message

extension FirebaseChatService
{
    @MainActor
    func createMessage(message: Message, atChatPath path: String) async throws
    {
        try getMessageDocument(messagePath: message.id,
                               fromChatDocumentPath: path)
        .setData(from: message.self, merge: false)
    }
    
    func removeMessage(messageID: String, conversationID: String) async throws {
        try await getMessageDocument(messagePath: messageID,
                                     fromChatDocumentPath: conversationID).delete()
    }
}

//MARK: - Fetch messages
extension FirebaseChatService
{
    func fetchMessage(messageID: String,
                      from chatID: String) async throws -> Message
    {
        let snapshot = try await getMessageDocument(
            messagePath: messageID,
            fromChatDocumentPath: chatID
        ).getDocument()
        
        if !snapshot.exists {
            throw MessageFetchError.notFound
        }
        
        return try snapshot.data(as: Message.self)
    }
    
    func getMessagesCount(fromChatDocumentPath documentPath: String) async throws -> Int  {
        let countQuery = chatDocument(documentPath: documentPath).collection(FirestoreCollection.messages.rawValue).count
        let count = try await countQuery.getAggregation(source: .server).count
        return count.intValue
    }
    
    func getMessageDocument(messagePath: String,
                            fromChatDocumentPath documentPath: String) -> DocumentReference
    {
        return chatDocument(documentPath: documentPath).collection(FirestoreCollection.messages.rawValue).document(messagePath)
    }
    
    func messageExistsOnServer(messageID: String, chatID: String) async throws -> Bool
    {
        let snapshot = try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatID)
            .getDocument(source: .server)
        return snapshot.exists
    }
    
    func getAllMessages(fromChatDocumentPath documentID: String) async throws -> [Message] {
        let messagesReference = chatDocument(documentPath: documentID).collection(FirestoreCollection.messages.rawValue)
        return try await messagesReference.order(by: Message.CodingKeys.timestamp.rawValue, descending: false).getDocuments(as: Message.self)
    }
    
    func getUnreadMessagesCount(from chatID: String, whereMessageSenderID senderID: String) async throws -> Int {
        let messagesReference = chatDocument(documentPath: chatID).collection(FirestoreCollection.messages.rawValue)
        return try await messagesReference.whereField(Message.CodingKeys.messageSeen.rawValue, isEqualTo: false).whereField(Message.CodingKeys.senderId.rawValue, isEqualTo: senderID).getDocuments().count
    }
    
    func getUnreadMessagesCountTest(from chatID: String, whereMessageSenderID senderID: String) async throws -> Int
    {
        let messagesRef = chatDocument(documentPath: chatID)
            .collection(FirestoreCollection.messages.rawValue)
            .whereField(Message.CodingKeys.messageSeen.rawValue, isEqualTo: false)
            .whereField(Message.CodingKeys.senderId.rawValue, isEqualTo: senderID)

        let snapshot = try await messagesRef.count.getAggregation(source: .server)
        return Int(truncating: snapshot.count)
    }
    
    func getFirstUnseenMessage(fromChatDocumentPath documentID: String,
                               whereSenderIDNotEqualTo senderID: String) async throws -> Message?
    {
        let messagesCollectionReference = chatDocument(documentPath: documentID).collection(FirestoreCollection.messages.rawValue)
        return try await messagesCollectionReference
            .whereField(Message.CodingKeys.messageSeen.rawValue, isEqualTo: false)
            .whereField(Message.CodingKeys.senderId.rawValue, isNotEqualTo: senderID)
            .order(by: Message.CodingKeys.timestamp.rawValue, descending: false)
            .limit(to: 1)
            .getDocuments(as: Message.self)
            .first
    }
    
    func getLastSeenMessage(fromChatDocumentPath documentID: String,
                            forSenderWithID senderID: String) async throws -> Message?
    {
        let messagesCollectionReference = chatDocument(documentPath: documentID)
            .collection(FirestoreCollection.messages.rawValue)
        
        return try await messagesCollectionReference
            .whereField(Message.CodingKeys.seenBy.rawValue, arrayContainsAny: [senderID])
            .order(by: Message.CodingKeys.timestamp.rawValue, descending: true)
            .limit(to: 1)
            .getDocuments(as: Message.self)
            .first
    }
    
    @MainActor
    func getRecentMessage(from chat: Chat) async throws -> Message?
    {
        guard let recentMessageID = chat.recentMessageID, !recentMessageID.isEmpty else {return nil}
        do {
            let message = try await getMessageDocument(messagePath: recentMessageID, fromChatDocumentPath: chat.id).getDocument(as: Message.self)
            return message
        } catch {
            print("chatid: ", chat.id, "recent messageid: ", recentMessageID)
            print("Error fetching recent message: ", error.localizedDescription)
            return nil
        }
    }
    
    func getLatestMessages(fromChatWithID chatID: String, limit: Int) async throws -> [Message]
    {
        let messagesReference = chatDocument(documentPath: chatID).collection(FirestoreCollection.messages.rawValue)
        return try await messagesReference
            .order(by: Message.CodingKeys.timestamp.rawValue, descending: true)
            .limit(to: limit)
            .getDocuments(as: Message.self)
    }
}

//MARK: update chat with batch
extension FirebaseChatService
{ 
    func leaveChatGroup(withID groupID: String,
                        leavingParticipantID: String,
                        leavingMessage: Message,
                        participantsToUpdate participantsIDs: [String]) async throws
    {
        let batch = db.batch()
        
        let chatRef = chatDocument(documentPath: groupID)
        
        /// participant remove
        ///
        let participant = "participants.\(leavingParticipantID)"
        batch.updateData( [participant: FieldValue.delete()] , forDocument: chatRef)
        
        /// add message
        ///
        let messageRef = getMessageDocument(messagePath: leavingMessage.id,
                                            fromChatDocumentPath: groupID)
        do {
            try batch.setData(from: leavingMessage,
                              forDocument: messageRef,
                              encoder: firestoreEncoder)
        } catch {
            print("Error creating message document on leaving group: \(error)")
        }
        
        /// update participants unseen message count
        ///
        var unseenMessageCountData: [String: FieldValue] = [:]
        
        for id in participantsIDs
        {
            let fieldPath = "participants.\(id).\(ChatParticipant.CodingKeys.unseenMessagesCount.rawValue)"
            unseenMessageCountData[fieldPath] = FieldValue.increment(Int64(1))
        }
//        batch.setData(unseenMessageCountData, forDocument: chatRef, merge: true)
        batch.updateData(unseenMessageCountData, forDocument: chatRef)
        
        /// update group recent message id
        ///
        let recentMessageIDData: [String: Any] = [
            Chat.CodingKeys.recentMessageID.rawValue : leavingMessage.id,
            Chat.CodingKeys.recentMessageDate.rawValue : Timestamp(date: leavingMessage.timestamp)
        ]
        batch.updateData(recentMessageIDData, forDocument: chatRef)
        
        try await batch.commit()
    }
}

//MARK: - Update messages

extension FirebaseChatService
{
    func updateMessageText(_ messageText: String,
                           messageID: String,
                           chatID: String,
                           type: MessageType? = nil) async throws
    {
        var data: [String: Any] = [:]
        
        data = [
            Message.CodingKeys.messageBody.rawValue : messageText,
            Message.CodingKeys.isEdited.rawValue : true
        ]
        
        if let type
        {
            data[Message.CodingKeys.type.rawValue] = type.rawValue
        }
        
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatID).updateData(data)
    }
    
    func updateMessageType(_ type: MessageType,
                           messageID: String,
                           chatID: String) async throws
    {
        let data: [String: Any] = [
            Message.CodingKeys.type.rawValue : type.rawValue,
        ]
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatID).updateData(data)
    }
    
    func updateMessageSeenStatusTest(messageID: String , chatID: String) async throws {
        let data: [String: Any] = [
            Message.CodingKeys.messageSeen.rawValue : false
        ]
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatID).updateData(data)
    }

    func updateMessagesSeenStatus(startFromMessageID messageID: String,
                                  seenByUser userID: String? = nil,
                                  chatID: String,
                                  limit: Int
    ) async throws
    {
        guard limit > 0 else { return }
        
        var lastDoc: QueryDocumentSnapshot?
        
        let messageRef = chatDocument(documentPath: chatID)
            .collection(FirestoreCollection.messages.rawValue)
        
        //  Fetch starting message snapshot
        let startSnapshot = try await messageRef.document(messageID).getDocument()
        guard startSnapshot.exists else { return }
        
        while true
        {
            var query = messageRef
                .order(by: "timestamp", descending: true)
            
            
            if let _ = userID
            {
                query = query.limit(to: limit)
            } else {
                query = query.whereField("message_seen", isEqualTo: false)
                    .limit(to: 500)
            }
            
            if let lastDoc = lastDoc {
                query = query.start(afterDocument: lastDoc)
            } else {
                query = query.start(atDocument: startSnapshot)
            }
            
            let snapshot = try await query.getDocuments()
            if snapshot.documents.isEmpty { break }
            
            let batch = db.batch()
            var documentsProcessed = 0
            
            for doc in snapshot.documents
            {
                if let userID = userID      // for group update
                {
                    batch.updateData(
                        ["seen_by": FieldValue.arrayUnion([userID])],
                        forDocument: doc.reference
                    )
                    documentsProcessed += 1
                } else {                    // for private (1on1) chat update
                    batch.updateData(
                        ["message_seen": true],
                        forDocument: doc.reference
                    )
                    documentsProcessed += 1
                }
            }
            
            // Only commit if there are actual updates
            if documentsProcessed > 0 {
                try await batch.commit()
            }
            
            // Don't update pagination if we're stopping early
            if snapshot.documents.count < 500 { break }
            lastDoc = snapshot.documents.last
        }
    }
    
    func updateMessageSeenStatus(messageID: String , chatID: String) async throws
    {
        let data: [String: Any] = [
            Message.CodingKeys.messageSeen.rawValue : true
        ]
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatID).updateData(data)
    }
    
    func updateMessageSeenStatus(by userID: String,
                                 messageID: String,
                                 chatID: String) async throws
    {
        let data: [String: Any] = [
            Message.CodingKeys.seenBy.rawValue: FieldValue.arrayUnion([userID])
        ]
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatID).updateData(data)
    }
    
    func updateChatRecentMessage(recentMessageID: String, chatID: String, timestamp: Date = Date()) async throws {
        let data: [String: Any] = [
            Chat.CodingKeys.recentMessageID.rawValue : recentMessageID,
            Chat.CodingKeys.recentMessageDate.rawValue : Timestamp(date: timestamp)
        ]
        try await chatDocument(documentPath: chatID).updateData(data)
    }
    
    func removeRecentMessage(fromChat chatID: String) async throws
    {
        let data: [String: Any] =
        [
            Chat.CodingKeys.recentMessageID.rawValue: FieldValue.delete(),
            Chat.CodingKeys.recentMessageDate.rawValue: FieldValue.delete()
        ]
        try await chatDocument(documentPath: chatID).updateData(data)
    }

    func updateMessageImagePath(messageID: String, chatDocumentPath: String, path: String) async throws
    {
        let data: [String: Any] = [
            Message.CodingKeys.imagePath.rawValue: path
        ]
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatDocumentPath).updateData(data)
    }

    func updateMessageImageSize(messageID: String,
                                chatDocumentPath: String,
                                imageSize: MessageImageSize) async throws
    {
        let encodedImageSize = try firestoreEncoder.encode(imageSize)
        
        let data: [String: Any] = [
            Message.CodingKeys.imageSize.rawValue: encodedImageSize
        ]
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatDocumentPath).updateData(data)
    }
    
    func updateMessageReactions(_ reactions: [String : [String]],
                                messageID: String,
                                chatID: String) async throws
    {
        let data: [String: Any] = [
            Message.CodingKeys.reactions.rawValue: reactions
        ]
        try await getMessageDocument(messagePath: messageID, fromChatDocumentPath: chatID).updateData(data)
    }
    
    func updateMessageReplyToID(_ messageID: String,
                                chatID: String,
                                replyToID: String? = nil) async throws
    {
        let data: [String: Any] = [
            Message.CodingKeys.repliedTo.rawValue: replyToID ?? FieldValue.delete()
        ]
        try await getMessageDocument(messagePath: messageID,
                                     fromChatDocumentPath: chatID).updateData(data)
    }
}

//MARK: - update chat participants

extension FirebaseChatService
{
    func updateUnseenMessagesCountUsingTransaction(for participantsID: [String],
                                                   inChatWithID chatID: String,
                                                   counter: Int,
                                                   shouldIncrement: Bool) async throws
    {
        let chatRef = chatDocument(documentPath: chatID)
        let counter = shouldIncrement ? counter : -counter
        
        let _ = try await db.runTransaction ({ transaction, errorPointer in
            
            do {
                let snapshot = try transaction.getDocument(chatRef)
                
                for id in participantsID
                {
                    /// never create a counter-only participant entry: a
                    /// partial object (missing `user_id` / `is_deleted`)
                    /// breaks the chat list query and the chat decoding
                    guard snapshot.get("participants.\(id).user_id") != nil else { continue }

                    let fieldPath = "participants.\(id).\(ChatParticipant.CodingKeys.unseenMessagesCount.rawValue)"
                    let currentUnseenCount = snapshot.get(fieldPath) as? Int ?? 0
                    
                    let finalCount = max(0, currentUnseenCount + counter)
                    
                    transaction.updateData([fieldPath: finalCount],
                                           forDocument: chatRef)
                }
            } catch let fetchError as NSError {
                errorPointer?.pointee = fetchError
            }
            return nil
        })
    }
    
    func updateUnseenMessagesCount(for participantsID: [String],
                                   inChatWithID chatID: String,
                                   counter: Int,
                                   shouldIncrement: Bool) async throws
    {
        var data: [String: Any] = [:]
        let counter = shouldIncrement ? counter : -counter
        
        for id in participantsID
        {
            let fieldPath = "participants.\(id).\(ChatParticipant.CodingKeys.unseenMessagesCount.rawValue)"
            // Subtract counter from current value atomically
            data[fieldPath] = FieldValue.increment(Int64(counter))
        }
        
        try await chatDocument(documentPath: chatID).updateData(data)
    }
    
    func updateUnreadMessageCount(for participantsID: [String],
                                  inChatWithID chatID: String,
                                  increment: Bool,
                                  counter: Int? = nil) async throws
    {
        guard !participantsID.isEmpty else { return }
        
        let delta = counter ?? 1
        
        try await updateUnseenMessagesCountUsingTransaction(for: participantsID,
                                                            inChatWithID: chatID,
                                                            counter: delta,
                                                            shouldIncrement: increment)
    }
    
    func removeParticipant(participantID: String, inChatWithID chatID: String) async throws
    {
        let isDeletedField = "participants.\(participantID).is_deleted"
//        try await chatsCollection.document(chatID).updateData( [isDeletedField: true] )
        try await chatDocument(documentPath: chatID).updateData( [isDeletedField: true] )
    }
    
    func removeParticipant(participantID: String, fromChatWithID chatID: String) async throws
    {
        let participant = "participants.\(participantID)"
//        try await chatsCollection.document(chatID).updateData( [isDeletedField: true] )
        try await chatDocument(documentPath: chatID).updateData( [participant: FieldValue.delete()])
    }
    
    @MainActor
    func addParticipant(participant: ChatParticipant, toChat chatID: String) async throws
    {
        let newParticipant = [participant.userID : participant]
        try chatDocument(documentPath: chatID).setData(from: ["participants": newParticipant], merge: true)
    }
    
    @MainActor
    func addParticipants(_ participants: [ChatParticipant], toChat chatID: String) async throws
    {
        let newParticipants = Dictionary(uniqueKeysWithValues: participants.map { ($0.userID, $0) })
        try chatDocument(documentPath: chatID).setData(from: ["participants": newParticipants], merge: true)
    }
}


//MARK: - Listeners

extension FirebaseChatService 
{
    
    func singleChatPublisher(for chatID: String) -> AnyPublisher<DatabaseChangedObject<Chat>, Never>
    {
        let subject = PassthroughSubject<DatabaseChangedObject<Chat>, Never>()
        
        let listener = chatsCollection
            .whereField("id", isEqualTo: chatID)
            .addSnapshotListener { snapshot, error in
                guard error == nil else { print(error!); return }
                
                if let change = snapshot?.documentChanges.first
                {
                    if let chat = try? change.document.data(as: Chat.self)
                    {
                        let update = DatabaseChangedObject(data: chat, changeType: change.type)
                        subject.send(update)
                    }
                }
            }
        return subject
            .handleEvents(receiveCancel: { listener.remove() })
            .eraseToAnyPublisher()
    }
    
    func chatsPublisher(containingParticipantUserID participantUserID: String) -> AnyPublisher<DatabaseChangedObject<Chat>, Never>
    {
        let subject = PassthroughSubject<DatabaseChangedObject<Chat>, Never>()
        
        let listener = chatsCollection
            .whereField("participants.\(participantUserID).is_deleted", isEqualTo: false)
            .addSnapshotListener { snapshot, error in
                guard error == nil else { print(error!); return }
                
                snapshot?.documentChanges.forEach { change in

                    do {
                        let chat = try change.document.data(as: Chat.self)
                        let update = DatabaseChangedObject(data: chat, changeType: change.type)
                        subject.send(update)
                    } catch {
                        print("could not decode chat: \(error)")
                    }
                }
            }
        return subject
            .handleEvents(receiveCancel: { listener.remove() })
            .eraseToAnyPublisher()
    }
    
    // messages listners
    func addListenerForUpcomingMessages(inChat chatID: String,
                                        startingAfterMessage messageID: String,
                                        messageTimestamp timestamp: Date,
                                        onNewMessageReceived:  @escaping (DatabaseChangedObject<Message>) -> Void) async throws -> Listener
    {
        let document = try await chatsCollection.document(chatID)
            .collection(FirestoreCollection.messages.rawValue)
            .document(messageID)
            .getDocument()
        
        var query: Query = chatDocument(documentPath: chatID)
            .collection(FirestoreCollection.messages.rawValue)
            .order(by: Message.CodingKeys.timestamp.rawValue, descending: false)
            /// tie-breaker: a timestamp-only cursor would skip every message
            /// sharing the cursor message's timestamp as a block
            .order(by: FieldPath.documentID(), descending: false)

        query = document.exists
            ? query.start(after: [timestamp, document.documentID])
            /// the cursor document no longer exists remotely: fall back to its
            /// timestamp alone (the whole same-timestamp group is delivered)
            : query.start(after: [timestamp])
        
        return query
//            .order(by: Message.CodingKeys.timestamp.rawValue, descending: false)
//            .start(afterDocument: document)
            .addSnapshotListener { snapshot, error in
                guard error == nil else { print(error!.localizedDescription); return }
                guard let documents = snapshot?.documentChanges else { print("No Message Documents to listen"); return }
                
                for document in documents {
                    guard let message = try? document.document.data(as: Message.self) else { continue }
                    onNewMessageReceived(DatabaseChangedObject(data: message, changeType: document.type))
                }
                
            }
    }
    
    func addListenerForExistingMessagesTest(inChat chatID: String,
                                            startAtMessageWithID messageID: String,
                                            messageTimestamp timestamp: Date,
                                            ascending: Bool,
                                            limit: Int) async throws -> AnyPublisher<[DatabaseChangedObject<Message>], Never>
    {
        let subject = PassthroughSubject<[DatabaseChangedObject<Message>], Never>()
        
        let document = try await chatsCollection.document(chatID)
            .collection(FirestoreCollection.messages.rawValue)
            .document(messageID)
            .getDocument()
        
        var query: Query = chatDocument(documentPath: chatID)
            .collection(FirestoreCollection.messages.rawValue)
            .order(by: Message.CodingKeys.timestamp.rawValue,
                   descending: !ascending)
        
        query = document.exists ? query.start(atDocument: document) : query.start(after: [timestamp])
        
        var initialMessageIDs: Set<String>?
        
        let listener = query
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error { print(error.localizedDescription); return }
                guard let documents = snapshot?.documentChanges else
                {
                    print("No Message Documents to listen"); return
                }
                
                var DBChangeObjects: [DatabaseChangedObject<Message>] = []
                print("[DBG-JUMP] existingSnap start=\(messageID) asc=\(ascending) limit=\(limit) docs=\(snapshot?.documents.count ?? -1) added=\(documents.filter { $0.type == .added }.count) removed=\(documents.filter { $0.type == .removed }.count) modified=\(documents.filter { $0.type == .modified }.count)")

                if initialMessageIDs == nil
                {
                    initialMessageIDs = Set(snapshot?.documents.compactMap { $0.documentID } ?? [])
                }
                
                for document in documents
                {
                    guard let message = try? document.document.data(as: Message.self) else { continue }
                    
                    let condition = document.type == .removed || initialMessageIDs?.contains(message.id) == true
                    
                    if condition
                    {
                        let object = DatabaseChangedObject(data: message,
                                                           changeType: document.type)
                        DBChangeObjects.append(object)
                        
                        if document.type == .removed
                        {
                            initialMessageIDs?.remove(document.document.documentID)
                        }
                    }
                }
                
                if !DBChangeObjects.isEmpty {
                    subject.send(DBChangeObjects)
                }
            }
        
        return subject
            .handleEvents(receiveCancel: {
                listener.remove()
            })
            .eraseToAnyPublisher()
    }
}

//MARK: - Pagination fetch

extension FirebaseChatService 
{
    func fetchMessagesFromChat(chatID: String,
                               startingFrom messageID: String?,
                               inclusive: Bool,
                               fetchDirection: MessagesFetchDirection,
                               limit: Int = ObjectsPaginationLimit.remoteMessages) async throws -> [Message]
    {
        var query: Query = chatDocument(documentPath: chatID).collection(FirestoreCollection.messages.rawValue)

        if fetchDirection == .ascending {
            query = query.order(by: Message.CodingKeys.timestamp.rawValue, descending: false) // ascending order
        }
        else if fetchDirection == .descending {
            query = query.order(by: Message.CodingKeys.timestamp.rawValue, descending: true) // descending order
        }
        /// tie-breaker: document cursors position at the order-by FIELD
        /// VALUES, so a timestamp-only cursor included/excluded EVERY document
        /// sharing the anchor's timestamp as a block - messages sent in a
        /// rapid burst were silently dropped by pagination. Ordering by
        /// `__name__` makes the cursor exact per document.
        query = query.order(by: FieldPath.documentID(), descending: fetchDirection == .descending)

        // if message is nil, it means that DB has only unseen messages
        // and we should just fetch them starting from first one
        if let messageID = messageID
        {
            let document = try await chatDocument(documentPath: chatID)
                .collection(FirestoreCollection.messages.rawValue)
                .document(messageID)
                .getDocument()

            if document.exists {
                /// inclusive cursors use the timestamp value alone, so the
                /// whole same-timestamp group around the anchor is fetched;
                /// exclusive cursors use the (timestamp, documentID) pair to
                /// position exactly after/before the anchor document
                let timestamp = (document.data()?[Message.CodingKeys.timestamp.rawValue] as? Timestamp)
                    ?? Timestamp(date: Date())
                query = inclusive
                    ? query.start(at: [timestamp])
                    : query.start(after: [timestamp, document.documentID])
            } else {
                return []
            }
        }
        
        let messages = try await query.limit(to: limit)
            .getDocuments(as: Message.self)
        return messages.sorted(by: { $0.timestamp < $1.timestamp })
    }
    
    func fetchMessagesFromChat(chatID: String,
                               startingFrom messageID: String?,
                               endingWith endMessageID: String?,
                               inclusive: Bool,
                               fetchDirection: MessagesFetchDirection,
                               limit: Int = ObjectsPaginationLimit.remoteMessages) async throws -> [Message]
    {
        var query: Query = chatDocument(documentPath: chatID).collection(FirestoreCollection.messages.rawValue)

        if fetchDirection == .ascending {
            query = query.order(by: Message.CodingKeys.timestamp.rawValue, descending: false)
        }
        else if fetchDirection == .descending {
            query = query.order(by: Message.CodingKeys.timestamp.rawValue, descending: true)
        }
        /// tie-breaker: document cursors position at the order-by FIELD
        /// VALUES, so a timestamp-only cursor included/excluded EVERY document
        /// sharing the anchor's timestamp as a block - messages sent in a
        /// rapid burst were silently dropped by pagination. Ordering by
        /// `__name__` makes the cursor exact per document.
        query = query.order(by: FieldPath.documentID(), descending: fetchDirection == .descending)

        // Handle starting message
        if let messageID = messageID
        {
            let document = try await chatDocument(documentPath: chatID)
                .collection(FirestoreCollection.messages.rawValue)
                .document(messageID)
                .getDocument()

            if document.exists {
                /// inclusive cursors use the timestamp value alone (the whole
                /// same-timestamp group around the anchor is fetched);
                /// exclusive cursors use the (timestamp, documentID) pair to
                /// position exactly after the anchor document
                let timestamp = (document.data()?[Message.CodingKeys.timestamp.rawValue] as? Timestamp)
                    ?? Timestamp(date: Date())
                query = inclusive
                    ? query.start(at: [timestamp])
                    : query.start(after: [timestamp, document.documentID])
            } else {
                return []
            }
        }

        // Handle ending message
        if let endMessageID = endMessageID
        {
            let endDocument = try await chatDocument(documentPath: chatID)
                .collection(FirestoreCollection.messages.rawValue)
                .document(endMessageID)
                .getDocument()

            if endDocument.exists {
                let endTimestamp = (endDocument.data()?[Message.CodingKeys.timestamp.rawValue] as? Timestamp)
                    ?? Timestamp(date: Date())
                /// an exclusive end may still pull in the boundary message's
                /// same-timestamp neighbours - callers deduplicate on add
                query = inclusive
                    ? query.end(at: [endTimestamp])
                    : query.end(before: [endTimestamp, endDocument.documentID])
            } else {
                return []
            }
        }
        
        /// The limit must be applied: this overload backs the open-time
        /// gapped-messages fetch, whose range (between the loaded slice's
        /// last message and Realm's newest) can span almost the whole
        /// unseen backlog when the newest saved message is the chats-list
        /// recent message and the slice merely stopped at the bounded init
        /// page. Unbounded, that range bulk-inserts the entire backlog
        /// on open instead of paginating it.
        let messages = try await query
            .limit(to: limit)
            .getDocuments(as: Message.self)
        return messages.sorted(by: { $0.timestamp < $1.timestamp })
    }
}

// MARK: - Deleted messages check
extension FirebaseChatService
{
    func validateMessagesForDeletion(messageIDs: [String],
                                     in chatID: String) async throws -> [String]
    {
        // Check in batches (Firestore has 10 item limit for 'in' queries)
        let batches = messageIDs.chunked(into: 10)
        var messageIDsToDelete: [String] = []
        
        for batch in batches
        {
            let snapshot = try await chatDocument(documentPath: chatID)
                .collection(FirestoreCollection.messages.rawValue)
                .whereField(FieldPath.documentID(), in: batch)
                .getDocuments()
            
            let documents = snapshot.documents
            
            let remoteMessageIDs = Set(documents.map { $0.documentID })
            let localMessageIDs = Set(batch)
            
            // These messages were deleted
            let deletedIDs = localMessageIDs.subtracting(remoteMessageIDs)
            
            deletedIDs.forEach { messageIDsToDelete.append($0) }
        }
        
        return messageIDsToDelete
    }
}

//MARK: Testing functions
extension FirebaseChatService
{
    // Main entry point
    func updateMissingAudioSamples(forChatIDs chatIDs: [String]) async {
        for chatID in chatIDs {
            await processChat(chatID: chatID)
        }
    }
    
    /// Process a single chat by iterating its messages subcollection
    private func processChat(chatID: String) async
    {
        let messagesRef = db.collection("chats")
            .document(chatID)
            .collection("messages")
        
        do {
            let snapshot = try await messagesRef.getDocuments()
            
            for doc in snapshot.documents {
                do {
                    let message = try doc.data(as: Message.self)
                    try await processMessageIfNeeded(message, documentRef: doc.reference)
                } catch {
                    print("❌ Failed to decode/process message \(doc.documentID): \(error)")
                }
            }
            
        } catch {
            print("❌ Failed to fetch messages for chat \(chatID): \(error)")
        }
    }
    
    /// Process a single message: extract samples only if needed
    private func processMessageIfNeeded(_ message: Message,
                                        documentRef: DocumentReference) async throws {
        
        guard message.type == .audio else { return }
        
        let samples = message.audioSamples
//        let needsSamples = samples.isEmpty
//        
//        guard needsSamples else { return }
//        
        guard let voicePath = message.voicePath else {
            print("⚠️ Message \(message.id) has type audio but no voice_path.")
            return
        }
        
        // Convert Firebase storage URL → local URL if needed
        // If your extractSamples() accepts remote URL directly, remove this
        
        guard let url = CacheManager.shared.getURL(for: voicePath) else {
            print("❌ Invalid voice_path URL: \(voicePath)")
            return
        }
        
        print("🎤 Extracting samples for message \(message.id)...")
        
        let extracted = await Task.detached(priority: .background)
        {
            return AudioSessionManager.shared.extractSamples(from: url, targetSampleCount: 40)
        }.value
//        let extracted = try await extractSamples(from: url, targetSampleCount: 40)
        
        try await documentRef.updateData([
            "audio_samples": extracted
        ])
        
        print("✅ Updated audio_samples for message \(message.id)")
    }
    
    func addEmptyReactionsToAllMessagesBatched() async throws
    {
        let chatsRef = chatsCollection
        
        var currentBatch = db.batch()
        var writeCount = 0
        var batches: [WriteBatch] = []
        
        let chatsSnapshot = try await chatsRef.getDocuments()
        
        for chatDoc in chatsSnapshot.documents
        {
            // Messages
            let messagesRef = chatDoc.reference.collection("messages")
            let messagesSnapshot = try await messagesRef.getDocuments()
            
            for messageDoc in messagesSnapshot.documents
            {
                currentBatch.updateData(["reactions": [String: [String]]()], forDocument: messageDoc.reference)
                writeCount += 1
                
                if writeCount >= 500
                {
                    batches.append(currentBatch)
                    currentBatch = self.db.batch()
                    writeCount = 0
                }
            }
        }

        if writeCount > 0 {
            batches.append(currentBatch)
        }
        
        // Commit all batches sequentially
        for batch in batches {
            try await batch.commit()
        }
    }
    // update messages seenBy field with authUserID

    func markAllGroupMessagesAsSeen(by userID: String) async throws
    {
        let chatsRef = chatsCollection
        
        // 1. Query group chats (those with "name" field)
        let groupChatsSnapshot = try await chatsRef.whereField("name", isGreaterThan: "").getDocuments()
        
        var currentBatch = db.batch()
        var writeCount = 0
        var batches: [WriteBatch] = []
        
        for chatDoc in groupChatsSnapshot.documents
        {
            //Chat participants
            let chat = try chatDoc.data(as: Chat.self)
            let participantsID: [String] = chat.participants.map { $0.userID }
            
            // Messages
            let messagesRef = chatDoc.reference.collection("messages")
            let messagesSnapshot = try await messagesRef.getDocuments()
            
            for messageDoc in messagesSnapshot.documents
            {
                let seenBy = messageDoc.get("seen_by") as? [String] ?? []
//                let seenStatus = messageDoc.get("message_seen") as? Bool ?? nil
//                let senderID = messageDoc.get("sent_by") as? String ?? ""
                
//                currentBatch.updateData(["message_seen": FieldValue.delete()], forDocument: messageDoc.reference)
                for participantID in participantsID {
                    // Only add to batch if user hasn't already seen it
                    if !seenBy.contains(participantID) {
                        currentBatch.updateData(["seen_by": FieldValue.arrayUnion([participantID])], forDocument: messageDoc.reference)
                        //                currentBatch.updateData(["seen_by": FieldValue.arrayRemove([userID])], forDocument: messageDoc.reference)
                        writeCount += 1
                        
                        if writeCount >= 500 {
                            batches.append(currentBatch)
                            currentBatch = db.batch()
                            writeCount = 0
                        }
                    }
                }
            }
        }
        
        // Append the last batch if it has any writes
        if writeCount > 0 {
            batches.append(currentBatch)
        }
        
        // Commit all batches sequentially
        for batch in batches {
            try await batch.commit()
        }
    }
    
    func observeUserChats(userId: String) async -> AnyPublisher<[Chat], Never>
    {
        let subject = PassthroughSubject<[Chat], Never>()
        
        let listener = db.collectionGroup("participants_info")
            .whereField("user_id", isEqualTo: "DESg2qjjJPP20KQDWfKpJJnozv53")
            .addSnapshotListener { snapshot, error in
                guard let snapshot = snapshot else {
                    print("Error fetching chats: \(error?.localizedDescription ?? "")")
                    return
                }
                
                // Process chat documents
                Task {
                    var chats: [Chat] = []
                    for participantDoc in snapshot.documentChanges {
//                        participantDoc.document.reference
                        if let chatRef = participantDoc.document.reference.parent.parent {
                            do {
                                let chatDoc = try await chatRef.getDocument()
                                if let chat = try? chatDoc.data(as: Chat.self) {
                                    chats.append(chat)
                                }
                            } catch {
                                print("Error fetching chat: \(error)")
                            }
                        }
                    }
                    subject.send(chats)
                }
            }
        return subject
            .handleEvents(receiveCancel: { listener.remove() })
            .eraseToAnyPublisher()
    }
    func fetchChatsForUser(userId: String) async throws -> [Chat]
    {
        
        let userID = "DESg2qjjJPP20KQDWfKpJJnozv53"
        // This gets all 'participants' subcollections across all chat documents
        let participantsRef = db.collectionGroup("participants_info")
            .whereField("user_id", isEqualTo: userID)
        
        let snapshot = try await participantsRef.getDocuments()
        
        // Get parent documents (chats)
        var chats: [Chat] = []
        for participantDoc in snapshot.documents {
            // Get the reference to the parent chat document
            let chatRef = participantDoc.reference.parent.parent
            if let chatRef = chatRef {
                let chatDoc = try await chatRef.getDocument()
                if let chat = try? chatDoc.data(as: Chat.self) {
                    chats.append(chat)
                }
            }
        }
        
        return chats
    }
    
    static func cleanFirestoreCache() async throws {
        do {
            try await Firestore.appDB.clearPersistence()
            print("Firestore cache successfully cleared")
        } catch {
            print("Error clearing Firestore cache: \(error.localizedDescription)")
        }
    }
    
    //MARK: - DELETE MESSAGES BY TIMESTAMP
    func testDeleteLastDocuments(documentPath: String) {
        chatDocument(documentPath: documentPath).collection(FirestoreCollection.messages.rawValue).order(by: Message.CodingKeys.timestamp.rawValue, descending: true)
            .limit(to: 1) // Limit the query to retrieve the last 10 documents
            .getDocuments { (querySnapshot, error) in
                if let error = error {
                    print("Error fetching documents: \(error)")
                } else {
                    // Iterate through the documents and delete them
                    for document in querySnapshot!.documents {
                        document.reference.delete { error in
                            if error == nil {
                                print("Document \(document.documentID) successfully deleted")
                            }
                        }
                    }
                }
            }
    }
    
    /// For testing purposes only
    func updateAllMessagesFields() {
        
        // Query the "Chats" collection
        chatsCollection.getDocuments { (querySnapshot, error) in
            if let error = error {
                print("Error getting documents: \(error)")
            } else {
                guard let querySnapshot = querySnapshot else { return }
                
                for document in querySnapshot.documents {
                    let chatID = document.documentID
                    
                    // Reference to the "Messages" subcollection within the current chat
                    let messagesCollectionRef = self.chatsCollection.document(chatID).collection("messages")
                    
                    // Update the "is_edited" field for each document in the "Messages" subcollection
                    messagesCollectionRef.getDocuments { (messageQuerySnapshot, error) in
                        if let error = error {
                            print("Error getting documents: \(error)")
                        } else {
                            guard let messageQuerySnapshot = messageQuerySnapshot else { return }
                            
                            for messageDocument in messageQuerySnapshot.documents {
                                let messageID = messageDocument.documentID
                                
                                // Update the "is_edited" field for each message document
                                let messageDocRef = messagesCollectionRef.document(messageID)
                                messageDocRef.updateData(["is_edited": false]) { error in
                                    if let error = error {
                                        print("Error updating document: \(error)")
                                    } else {
                                        print("Document \(messageID) updated successfully")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    
    func testUpdateEditedFiled() {
        let data: [String: Any] = [
            Message.CodingKeys.isEdited.rawValue : false
        ]
        chatDocument(documentPath: "06067529-2DA4-48E0-9D8A-03305FF1AC8C").collection(FirestoreCollection.messages.rawValue).getDocuments { (querySnapshot, error) in
            if let error = error {
                print("Error fetching documents: \(error)")
            } else {
                // Iterate through the documents and delete them
                for document in querySnapshot!.documents {
                    document.reference.updateData(data)
                }
            }
        }
    }
    
    /// One-off migration: populates `recent_message_date` on existing chat
    /// documents from their latest message, so the chat list can be sorted
    /// by recent message date. Chats without messages are skipped.
    func backfillRecentMessageDates() async throws
    {
        let chatsSnapshot = try await chatsCollection.getDocuments()
        var updatedCount = 0

        for chatDoc in chatsSnapshot.documents {
            let latestMessage = try await chatDoc.reference
                .collection(FirestoreCollection.messages.rawValue)
                .order(by: Message.CodingKeys.timestamp.rawValue, descending: true)
                .limit(to: 1)
                .getDocuments()
                .documents.first

            guard let timestamp = latestMessage?.get(Message.CodingKeys.timestamp.rawValue) as? Timestamp else {
                continue
            }

            try await chatDoc.reference.updateData([
                Chat.CodingKeys.recentMessageDate.rawValue: timestamp
            ])
            updatedCount += 1
        }

        print("Backfilled recent_message_date on \(updatedCount) chats")
    }

    func migrateParticipantsField()
    {
        chatsCollection.getDocuments { snapshot, error in
            if let error = error {
                print("Error fetching chat documents: \(error)")
                return
            }
            
            guard let documents = snapshot?.documents else { return }
            
            let batch = self.db.batch()
            
            for document in documents {
                let chatId = document.documentID
                print(chatId)
//                if chatId == "543CFF01-4AA8-47FB-9965-9D1B0F75D460" {
                    // Fetch current participants array
                    if let oldParticipants = document.data()["participants"] as? [String: [String: Any]] {
                        // Prepare the new participants map
                        var newParticipantsMap: [String: [String: Any]] = [:]
                        
                        for participant in oldParticipants.values {
                            guard let userID = participant["user_id"] as? String else {
                                print("could not create participant")
                                continue
                            }
//                            values["user_id"]
                            newParticipantsMap[userID] = [
                                "user_id": userID,
                                "unseen_messages_count": 0,
                                "is_deleted": false
                            ]
                        }
                        
                        // Update chat document with new schema
                        let chatRef = self.chatsCollection.document(chatId)
                        
                        batch.updateData([
                            "participants": newParticipantsMap,
                            "participants_user_ids": FieldValue.delete() // Remove the field
                        ], forDocument: chatRef)
                    } else {
                        print("No participants array found for chat \(chatId)")
                    }
                    
//                    self.updateMessageSeenStatusToTrue(fromChatWithID: chatId)
//                }
            }
            
            // Commit the batch updates
            batch.commit { error in
                if let error = error {
                    print("Error updating chats: \(error)")
                } else {
                    print("Successfully updated chats")
                }
            }
        }
    }

    
    func updateMessageSeenStatusToTrue(fromChatWithID chatID: String) {
        let messagesCollection = self.chatsCollection.document(chatID).collection(FirestoreCollection.messages.rawValue)

        messagesCollection
            .whereField("message_seen", isEqualTo: true)
//            .whereField("sent_by", isNotEqualTo: "mEUBd6kqDIUgxkDT7oiSNplhtZx1")
            .getDocuments { snapshot, error in
            if let error = error {
                print("Error fetching messages: \(error)")
                return
            }
            
            guard let documents = snapshot?.documents else {
                print("No messages found.")
                return
            }
            
            let batch = self.db.batch()
            
            for document in documents {
                let documentRef = messagesCollection.document(document.documentID)
                batch.updateData(["message_seen": false], forDocument: documentRef)
            }
            
            // Commit the batch
            batch.commit { error in
                if let error = error {
                    print("Error updating messages: \(error)")
                } else {
                    print("Successfully updated all unseen messages to seen.")
                }
            }
        }
    }
    

    func testUpdateMessageTypesForAllChatsWithBatch() {
//        let chatsRef = db.collection("chats")

        chatsCollection.getDocuments { (chatSnapshot, error) in
            guard let chatDocuments = chatSnapshot?.documents, error == nil else {
                print("Error fetching chats: \(error?.localizedDescription ?? "Unknown error")")
                return
            }
            

            for chatDoc in chatDocuments {
//                if chatDoc.documentID == "Bu0khNtELdP02lJoHQzs" {
                    print("entered update of chat \(chatDoc.documentID)")
                    let messagesRef = self.chatsCollection.document(chatDoc.documentID).collection("messages")
                    
                    messagesRef.getDocuments { (messageSnapshot, error) in
                        guard let messageDocuments = messageSnapshot?.documents, error == nil else {
                            print("Error fetching messages for chat \(chatDoc.documentID): \(error?.localizedDescription ?? "Unknown error")")
                            return
                        }
                        
                        var batch = self.db.batch()
                        var operationsCount = 0
                        
                        for messageDoc in messageDocuments {
                            let data = messageDoc.data()
                            let messageBody = data["message_body"] as? String ?? ""
                            let imagePath = data["image_path"] as? String ?? ""
                            let currentType = data["type"] as? String
                            
                            var newType: String? = nil
                            
                            if messageBody.isEmpty && !imagePath.isEmpty {
                                newType = "image"
                            } else if !messageBody.isEmpty && imagePath.isEmpty {
                                newType = "text"
                            } else if !messageBody.isEmpty && !imagePath.isEmpty {
                                newType = "image/text"
                            }
                            
                            // Skip if both messageBody and imagePath are empty
                            guard let typeToUpdate = newType else { continue }
                            
                            // Skip if the type is already correct
                            if currentType == typeToUpdate { continue }
                            
                            batch.updateData(["type": typeToUpdate], forDocument: messageDoc.reference)
                            operationsCount += 1
                            
                            // Commit batch every 500 operations (Firestore limit)
                            if operationsCount == 500 {
                                batch.commit { error in
                                    if let error = error {
                                        print("Batch commit error: \(error.localizedDescription)")
                                    } else {
                                        print("Committed batch of 500 updates.")
                                    }
                                }
                                batch = self.db.batch()
                                operationsCount = 0
                            }
                        }
                        
                        // Commit remaining operations
                        if operationsCount > 0 {
                            batch.commit { error in
                                if let error = error {
                                    print("Final batch commit error: \(error.localizedDescription)")
                                } else {
                                    print("Committed final batch of \(operationsCount) updates.")
                                }
                            }
                        }
                    }
//                }
            }
        }
    }
    

    func updateMessageTypes()
    {
        chatsCollection.getDocuments { (chatsSnapshot, error) in
            if let error = error {
                print("❌ Error fetching chats: \(error)")
                return
            }
            
            guard let chatDocs = chatsSnapshot?.documents else { return }
            
            for chatDoc in chatDocs
            {
//                if chatDoc.documentID == "04D1507B-5AFE-482C-93E9-0A97A0B54B13" {
//                    print("found chat!")
                    let messagesRef = self.chatsCollection.document(chatDoc.documentID).collection("messages")
                    
                    messagesRef.getDocuments { (messagesSnapshot, error) in
                        if let error = error {
                            print("❌ Error fetching messages for chat \(chatDoc.documentID): \(error)")
                            return
                        }
                        
                        guard let messageDocs = messagesSnapshot?.documents else { return }
                        
                        for messageDoc in messageDocs {
                            var data = messageDoc.data()
                            
                            // 🔹 Skip if "type" already exists
                            if data["type"] != nil {
                                print(data["type"])
                                continue
                            }
                            
                            let messageBody = data["message_body"] as? String ?? ""
                            let imagePath = data["image_path"] as? String
                            let sticker = data["sticker"] as? String
                            
                            var newType: String?
                            
                            // 🔹 Determine type only if needed
                            if let sticker = sticker, !sticker.isEmpty {
                                newType = "sticker"
                            } else if !messageBody.isEmpty && imagePath == nil {
                                newType = "text"
                            } else if !messageBody.isEmpty && imagePath != nil {
                                newType = "image/text"
                            } else if messageBody.isEmpty && imagePath != nil {
                                newType = "image"
                            }
                            
                            // 🔹 Update only if we found a valid new type
                            if let newType = newType {
                                messagesRef.document(messageDoc.documentID).updateData(["type": newType]) { err in
                                    if let err = err {
                                        print("⚠️ Failed to update message \(messageDoc.documentID): \(err)")
                                    } else {
                                        print("✅ Updated message \(messageDoc.documentID) with type '\(newType)'")
                                    }
                                }
                            }
                        }
                    }
//                }
//                break
            }
        }
    }
    
    
    func removeSeenByFromPrivateChats() async throws {
        print("Starting removal of seen_by field from private chats...")
        
        let chatsRef = db.collection("chats")
        
        // Get all chats first
        let allChatsSnapshot = try await chatsRef.getDocuments()
        
        var privateChatCount = 0
        var totalMessagesProcessed = 0
        
        for chatDoc in allChatsSnapshot.documents {
            let chatData = chatDoc.data()
            
            // Check if this is a private chat (does NOT have "name" field)
            if chatData["name"] != nil {
                continue // Skip group chats
            }
            
            let chatID = chatDoc.documentID
            privateChatCount += 1
            print("Processing private chat: \(chatID)")
            
            let messagesRef = chatsRef.document(chatID).collection("messages")
            
            // Query messages that have seen_by field
            let messagesQuery = messagesRef.whereField("seen_by", isNotEqualTo: NSNull())
            let messagesSnapshot = try await messagesQuery.getDocuments()
            
            print("  Found \(messagesSnapshot.documents.count) messages with seen_by in chat \(chatID)")
            
            // Process in batches of 500 (Firestore batch limit)
            let batchSize = 500
            var currentBatch = db.batch()
            var batchCount = 0
            
            for messageDoc in messagesSnapshot.documents {
                // Remove the seen_by field
//                guard messageDoc.data()["seen_by"] is [String] else {return}
                
                currentBatch.updateData(
                    ["seen_by": FieldValue.delete()],
                    forDocument: messageDoc.reference
                )
                
                batchCount += 1
                totalMessagesProcessed += 1
                
                // Commit batch if we hit the limit
                if batchCount >= batchSize {
                    try await currentBatch.commit()
                    print("  Committed batch of \(batchCount) messages")
                    currentBatch = db.batch()
                    batchCount = 0
                }
            }
            
            // Commit any remaining updates in the batch
            if batchCount > 0 {
                try await currentBatch.commit()
                print("  Committed final batch of \(batchCount) messages")
            }
            
            print("Completed private chat: \(chatID)")
        }
        
        print("Cleanup complete! Processed \(totalMessagesProcessed) messages across \(privateChatCount) private chats")
    }
    
    func migrateSeenByMapToArray() async throws
    {
        print("Starting migration of seen_by maps to arrays...")

        let chatsRef = db.collection("chats")

        // Only group chats (same logic you used before)
        let chatsQuery = chatsRef.whereField("name", isNotEqualTo: "")
        let chatsSnapshot = try await chatsQuery.getDocuments()

        print("Found \(chatsSnapshot.documents.count) group chats to process")

        var totalMessagesProcessed = 0

        for chatDoc in chatsSnapshot.documents {
            let chatID = chatDoc.documentID
            print("Processing chat: \(chatID)")

            let messagesRef = chatsRef.document(chatID).collection("messages")
            let messagesSnapshot = try await messagesRef.getDocuments()

            print("  Found \(messagesSnapshot.documents.count) messages")

            let batchSize = 500
            var currentBatch = db.batch()
            var batchCount = 0

            for messageDoc in messagesSnapshot.documents {

                let data = messageDoc.data()

                // We only care about maps
                guard let seenByMap = data["seen_by"] as? [String: Bool] else {
                    continue
                }

                // Convert map → array (only true values)
                let seenByArray = seenByMap
                    .filter { $0.value == true }
                    .map { $0.key }

                // Optional: skip if already array-shaped (extra safety)
                if data["seen_by"] is [String] {
                    continue
                }

                currentBatch.updateData(
                    ["seen_by": seenByArray],
                    forDocument: messageDoc.reference
                )

                batchCount += 1
                totalMessagesProcessed += 1

                if batchCount >= batchSize {
                    try await currentBatch.commit()
                    print("  Committed batch of \(batchCount) messages")
                    currentBatch = db.batch()
                    batchCount = 0
                }
            }

            if batchCount > 0 {
                try await currentBatch.commit()
                print("  Committed final batch of \(batchCount) messages")
            }

            print("Completed chat: \(chatID)")
        }

        print("Migration complete! Processed \(totalMessagesProcessed) messages across \(chatsSnapshot.documents.count) chats")
    }
}

enum MessageFetchError: Error
{
    case notFound
}

enum ChatUnwrappingError: Error
{
    case chatIsNil
}

extension DocumentChangeType: @retroactive CustomStringConvertible
{
    public var description: String
    {
        switch self {
        case .added:
            return "added"
        case .modified:
            return "modified"
        case .removed:
            return "removed"
        @unknown default:
            return "unknown"
        }
    }
}
