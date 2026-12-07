//
//  ChatRoomInformationViewModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 3/19/25.
//


import SwiftUI

final class ChatRoomInformationViewModel: SwiftUI.ObservableObject
{
    private(set) var chat: Chat
    
    @Published var members: [User] = []
    @Published var membersCount: Int = 0
    
    init(chat: Chat) {
        self.chat = chat
        self.membersCount = chat.participants.count
        self.presentMembers()
    }
    
    var isAuthUserGroupMember: Bool {
        guard !chat.isInvalidated else { return false }
        return RealmDatabase.shared.retrieveSingleObject(ofType: Chat.self, primaryKey: chat.id) != nil
    }
    
    var groupName: String {
        guard !chat.isInvalidated else { return "" }
        return chat.name ?? "Test group name here to see the limit of the line where name is displayed so yes"
    }
    
    @Published private(set) var groupImageData: Data?
    
    lazy var authenticatedUser: User? = {
        guard let key = AuthenticationManager.shared.authenticatedUser?.uid else { return nil }
        return RealmDatabase.shared.retrieveSingleObject(ofType: User.self, primaryKey: key)
    }()
    
    /// Members other than the creator may never have downloaded the group
    /// image, so fall back to storage when it is not cached locally. The
    /// already cached chat-cell thumbnail is shown until the original loads.
    @MainActor
    func loadGroupImage() async
    {
        guard !chat.isInvalidated, let originalPath = chat.thumbnailURL else {
            groupImageData = nil
            return
        }
        
        if let cachedData = CacheManager.shared.retrieveData(from: originalPath) {
            groupImageData = cachedData
            return
        }
        
        if let thumbnailData = CacheManager.shared.retrieveData(from: originalPath.addSuffix("medium")) {
            groupImageData = thumbnailData
        }
        
        let imageData = try? await SupabaseStorageManager.shared.getImage(from: .group(chat.id),
                                                                          imagePath: originalPath)
        guard let imageData else { return }
        
        CacheManager.shared.saveData(imageData, toPath: originalPath)
        groupImageData = imageData
    }
}

//MARK: - Retrieve/fetch users
extension ChatRoomInformationViewModel
{
    private func presentMembers()
    {
        let users = retrieveUsers()
        if users.isEmpty {
            Task { await fetchUsers() }
        } else {
            self.members = users
        }
    }
    
    @MainActor
    func fetchUsers() async
    {
        guard !chat.isInvalidated else { return }
        
        do {
            let newMemberIDs = Array(chat.participants
                .filter { !self.members.map { $0.id }.contains($0.userID) }
                .map { $0.userID }
                .prefix(1)) // 1 - for testing purposes
            guard !newMemberIDs.isEmpty else {return}
            let members = try await FirestoreUserService.shared.fetchUsers(with: newMemberIDs)
            RealmDatabase.shared.add(objects: members)
            self.members.append(contentsOf: members)
        } catch {
            print("Could not fetch users: \(error)")
        }
    }
    
    private func retrieveUsers() -> [User]
    {
        guard !chat.isInvalidated else { return [] }
        
        let membersID = Array(chat.participants.map { $0.userID })
        let filter = NSPredicate(format: "id IN %@", membersID)
        return RealmDatabase.shared.retrieveObjects(ofType: User.self,
                                                    filter: filter)?.toArray() ?? []
    }
    
    func reloadMembers()
    {
        guard !chat.isInvalidated else { return }
        self.membersCount = chat.participants.count
        let users = retrieveUsers()
        if !users.isEmpty {
            self.members = users
        }
    }
}


//MARK: - Leave group

extension ChatRoomInformationViewModel
{
    @MainActor
    func leaveGroup() async throws
    {
        guard !chat.isInvalidated,
              let authUserID = try? AuthenticationManager.shared.getAuthenticatedUser().uid else { return }
        removeRealmParticipant(with: authUserID)
        
        let text = GroupEventMessage.userLeft.eventMessage
        let message = try await createMessage(messageText: text)
        
        /// grab participants that needs to be updated (unseen messages total count increase)
        let otherUserIDs = Array(chat.participants
            .map(\.userID)
            .filter { $0 != authUserID })
        
        try await FirebaseChatService.shared.leaveChatGroup(withID: chat.id,
                                                            leavingParticipantID: authUserID,
                                                            leavingMessage: message,
                                                            participantsToUpdate: otherUserIDs)
    }
    
    private func removeRealmParticipant(with authUserID: String)
    {
        guard !chat.isInvalidated else { return }
        
        RealmDatabase.shared.update(object: chat) { realmChat in
            guard let authParticipantIndex = realmChat.participants.firstIndex(where: { $0.userID == authUserID }) else { return }
            realmChat.participants.remove(at: authParticipantIndex)
        }
    }
    
    @MainActor
    private func createMessage(messageText text: String) async throws -> Message
    {
        guard !chat.isInvalidated else { throw ChatEditError.chatDeleted }
        
        let authUserID = AuthenticationManager.shared.authenticatedUser!.uid
        let seenByValue = chat.isGroup ? [authUserID] : nil
        
        let message = Message(
            id: UUID().uuidString,
            messageBody: text,
            senderId: authUserID,
            timestamp: Date(),
            messageSeen: nil,
            seenBy: seenByValue,
            isEdited: false,
            imagePath: nil,
            imageSize: nil,
            repliedTo: nil,
            type: .title
        )
        
//        try await FirebaseChatService.shared.createMessage(message: message, atChatPath: chat.id)
        
        return message
    }
    
}
