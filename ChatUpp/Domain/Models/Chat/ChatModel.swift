//
//  ChatModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/3/23.
//

import Foundation
import RealmSwift


class ChatParticipant: EmbeddedObject, Codable
{
    @Persisted(indexed: true) var userID: String
    @Persisted var isDeleted: Bool
    @Persisted var unseenMessagesCount: Int
    
    enum CodingKeys: String, CodingKey 
    {
        case userID = "user_id"
        case isDeleted = "is_deleted"
        case unseenMessagesCount = "unseen_messages_count"
    }
    
    convenience init(userID: String, unseenMessageCount: Int, isDeleted: Bool = false)
    {
        self.init()

        self.userID = userID
        self.isDeleted = isDeleted
        self.unseenMessagesCount = max(0, unseenMessageCount)
    }
    
    convenience required init(from decoder: Decoder) throws
    {
        self.init()
        
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.userID = try container.decode(String.self, forKey: .userID)
        self.isDeleted = try container.decode(Bool.self, forKey: .isDeleted)
        self.unseenMessagesCount = max(0, try container.decode(Int.self, forKey: .unseenMessagesCount))
    }
    
    func encode(to encoder: Encoder) throws 
    {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(self.userID, forKey: .userID)
        try container.encode(self.isDeleted, forKey: .isDeleted)
        try container.encode(self.unseenMessagesCount, forKey: .unseenMessagesCount)
    }
}


class Chat: Object, Codable
{
    @Persisted(primaryKey: true) var id: String
    @Persisted var recentMessageID: String?
    @Persisted var recentMessageDate: Date?
    @Persisted var messagesCount: Int?
    @Persisted var participants: List<ChatParticipant>
    @Persisted var dateCreated: Date?
    
    @Persisted var name: String?
    @Persisted var thumbnailURL: String?
    @Persisted var admins: List<String>
    @Persisted var isPrivate: Bool = false
    
    /// Fields that are ment only for local database:
    @Persisted var isFirstTimeOpened: Bool?
    @Persisted var conversationMessages: List<Message>
    
    enum CodingKeys: String, CodingKey {
        case id = "id"
        case participants = "participants"
        case recentMessageID = "recent_message"
        case recentMessageDate = "recent_message_date"
        case messagesCount = "messages_count"
        case name = "name"
        case thumbnailURL = "thumbnail_url"
        case admins = "admins"
        case dateCreated = "date_created"
        case isPrivate = "is_private"
    }
    
    required convenience init(from decoder: Decoder) throws
    {
        self.init()
        
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.recentMessageID = try container.decodeIfPresent(String.self, forKey: .recentMessageID)
        self.recentMessageDate = try container.decodeIfPresent(Date.self, forKey: .recentMessageDate)
        self.messagesCount = try container.decodeIfPresent(Int.self, forKey: .messagesCount)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.thumbnailURL = try container.decodeIfPresent(String.self, forKey: .thumbnailURL)
        self.dateCreated = try container.decodeIfPresent(Date.self, forKey: .dateCreated)
        self.isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        
        if let admins = try container.decodeIfPresent([String].self, forKey: .admins) {
            self.admins.append(objectsIn: admins)
        }
        
        /// the participants map on the backend may contain null entries (a
        /// partially written or manually altered document) - decoding those
        /// strictly throws and one malformed entry then hides the whole chat
        /// from the list, so tolerate nulls and skip them
        let participants = try container.decodeIfPresent([String: ChatParticipant?].self,
                                                         forKey: .participants) ?? [:]
        for participant in participants.values.compactMap({ $0 }) {
            self.participants.append(participant)
        }
    }
    
    func encode(to encoder: Encoder) throws
    {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.id, forKey: .id)
        try container.encode(self.participants, forKey: .participants)
        try container.encodeIfPresent(self.recentMessageID, forKey: .recentMessageID)
        try container.encodeIfPresent(self.recentMessageDate, forKey: .recentMessageDate)
        try container.encodeIfPresent(self.messagesCount, forKey: .messagesCount)
        try container.encodeIfPresent(self.name, forKey: .name)
        try container.encodeIfPresent(self.thumbnailURL, forKey: .thumbnailURL)
        try container.encodeIfPresent(self.dateCreated, forKey: .dateCreated)
        try container.encode(self.isPrivate, forKey: .isPrivate)
        
        let encodedAdmins = Array(self.admins)
        try container.encode(encodedAdmins, forKey: .admins)
        
        var dictParticipants: [String:ChatParticipant] = [:]
        for participant in participants {
            dictParticipants[participant.userID] = participant
        }
        try container.encode(dictParticipants, forKey: .participants)
    }
    
    convenience init(id: String,
                     participants: [ChatParticipant],
                     recentMessageID: String?,
                     recentMessageDate: Date? = nil,
                     messagesCount: Int? = 0,
                     isFirstTimeOpened: Bool? = false,
                     dateCreated: Date? = nil,
                     name: String? = nil,
                     thumbnailURL: String? = nil,
                     admins: [String]? = nil,
                     isPrivate: Bool = false)
    {
        self.init()
        
        self.id = id
        self.participants.append(objectsIn: participants)
        self.recentMessageID = recentMessageID
        self.recentMessageDate = recentMessageDate
        self.messagesCount = messagesCount
        self.isFirstTimeOpened = isFirstTimeOpened
        self.dateCreated = dateCreated
        self.name = name
        self.thumbnailURL = thumbnailURL
        
        if let admins = admins {
            self.admins.append(objectsIn: admins)
        }
        self.isPrivate = isPrivate
    }
    
    var isGroup: Bool {
        return name != nil
    }
    
    func getMessages() -> [Message] {
        guard self.realm != nil else { return [] }
        return Array(conversationMessages.sorted(byKeyPath: Message.CodingKeys.timestamp.rawValue, ascending: true))
    }
    
    func getMessagesResults(ascending: Bool = true) -> Results<Message>
    {
        return conversationMessages.sorted(
            byKeyPath: Message.CodingKeys.timestamp.rawValue,
            ascending: ascending)
    }
    
    func getLastMessage() -> Message? {
        guard self.realm != nil else {return nil}
        return conversationMessages.sorted(byKeyPath: Message.CodingKeys.timestamp.rawValue,
                                           ascending: false).first
    }
    
    func getFirstMessage() -> Message? {
        guard self.realm != nil else { return nil }
        return conversationMessages.sorted(byKeyPath: Message.CodingKeys.timestamp.rawValue, ascending: true).first
    }
    
    func getParticipant(byID ID: String) -> ChatParticipant? {
        return participants.first(where: { $0.userID == ID })
    }
    
    func getMessages(startingFrom messageID: String,
                     isMessageIncluded: Bool,
                     ascending: Bool,
                     limit: Int = ObjectsPaginationLimit.localMessages) -> [Message]
    {
        let sortedMessages = getMessagesResults(ascending: ascending)
        
        guard let startIndex = sortedMessages.firstIndex(where: { $0.id == messageID }) else {
            return []
        }
        
        let actualStartIndex = isMessageIncluded
            ? startIndex
            : sortedMessages.index(after: startIndex)
        
        guard actualStartIndex < sortedMessages.count else {
            return []
        }
        
        return Array(sortedMessages[actualStartIndex...].prefix(limit))
    }
    
    
    // MARK: - Test functions
    
//    var title: String
//    {
//        if let name = name { return name }
//        
//        if let authUser = try? AuthenticationManager.shared.getAuthenticatedUser(),
//           let participant = participants.first(where: { $0.userID != authUser.uid }),
//           let user = RealmDataBase.shared.retrieveSingleObject(ofType: User.self, primaryKey: participant.userID)
//        {
//            return user.name ?? "Unknown"
//        }
//        return "Unknown"
//    }
//    
    
//    var members: [User] {
//        let participantsID = Array( participants.map { $0.userID } )
//        let filter = NSPredicate(format: "id IN %@", argumentArray: participantsID)
//        let users = RealmDataBase.shared.retrieveObjects(ofType: User.self, filter: filter)?.toArray()
//        return users ?? []
//    }
}
