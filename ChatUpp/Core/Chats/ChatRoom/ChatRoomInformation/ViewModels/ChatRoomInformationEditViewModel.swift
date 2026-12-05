//
//  ChatRoomIformationEditViewModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 3/24/25.
//
import SwiftUI


final class ChatRoomInformationEditViewModel: SwiftUI.ObservableObject
{
    private let conversation: Chat
    @Published private(set) var imageSampleRepository: ImageSampleRepository?
    
    @Published var groupTitle: String = ""
    @Published var groupDescription: String = "English study group for beginners"
    
    var isGroupCreator: Bool
    {
        guard !conversation.isInvalidated,
              conversation.isGroup,
              let authUserID = AuthenticationManager.shared.authenticatedUser?.uid
        else { return false }
        
        if conversation.admins.contains(authUserID) { return true }
        
        /// Groups created before the creator was stored in `admins` can
        /// still be recognised by the "created a new group" event sender.
        let creationMessage = conversation.getFirstMessage()
        return creationMessage?.type == .title && creationMessage?.senderId == authUserID
    }
    
    init (conversation: Chat) {
        self.conversation = conversation
        self.groupTitle = conversation.isInvalidated ? "" : (conversation.name ?? "Uknown")
    }
    
    lazy var authenticatedUser: User? = {
        guard let key = AuthenticationManager.shared.authenticatedUser?.uid else { return nil }
        return RealmDatabase.shared.retrieveSingleObject(ofType: User.self, primaryKey: key)
    }()

    func retrieveImageData() -> Data?
    {
        guard !conversation.isInvalidated else { return nil }
        
        if let chatImageURL = conversation.thumbnailURL {
            let url = chatImageURL
            return CacheManager.shared.retrieveData(from: url)
        }
        return nil
    }
    
    @MainActor
    private func createMessage(text: String) async throws -> Message
    {
        guard !conversation.isInvalidated else { throw ChatEditError.chatDeleted }
        
        let isGroupChat = conversation.isGroup
        let authUserID = AuthenticationManager.shared.authenticatedUser!.uid
        let seenByValue = isGroupChat ? [authUserID] : nil
        
        return Message(
            id: UUID().uuidString,
            messageBody: text,
            senderId: authUserID,
            timestamp: Date(),
            messageSeen: isGroupChat ? nil : false,
            seenBy: seenByValue,
            isEdited: false,
            imagePath: nil,
            imageSize: nil,
            repliedTo: nil,
            type: .title
        )
    }
}

//MARK: - Save edited data
extension ChatRoomInformationEditViewModel
{
    @MainActor
    func saveEditedData() async throws -> DataUpdate
    {
        guard !conversation.isInvalidated else { return .unchanged }
        
        try await processImageSamples()
        
        guard !conversation.isInvalidated else { return .unchanged }
        
        var anyUpdatesMade = false
        
        if conversation.name != groupTitle
        {
            try await handleGroupChange(
                changeDescription: "changed group name to '\(groupTitle)'"
            )
            anyUpdatesMade = true
        }
        
        let newAvatarPath = imageSampleRepository?.imagePath(for: .original)
        if newAvatarPath != nil {
            try await handleGroupChange(
                changeDescription: "changed group avatar"
            )
            anyUpdatesMade = true
        }
        
        if anyUpdatesMade
        {
            updateRealmConversation(newAvatarPath: newAvatarPath)
            try FirebaseChatService.shared.updateChat(conversation)
            return .changed
        }
        return .unchanged
    }

    @MainActor
    private func handleGroupChange(changeDescription: String) async throws
    {
        guard !conversation.isInvalidated else { throw ChatEditError.chatDeleted }
        
        let message = try await createMessage(text: changeDescription)
        try await addMessageToDatabase(message)
        try await updateUnseenMessageCounterRemote()
        
        guard !conversation.isInvalidated else { throw ChatEditError.chatDeleted }
        
        try await FirebaseChatService.shared.updateChatRecentMessage(
            recentMessageID: message.id,
            chatID: conversation.id,
            timestamp: message.timestamp
        )
        ChatManager.shared.sendNewMessage(message)
    }

    @MainActor
    private func addMessageToDatabase(_ message: Message) async throws
    {
        guard !conversation.isInvalidated else { throw ChatEditError.chatDeleted }
        
        RealmDatabase.shared.update(object: conversation) { realmChat in
            realmChat.conversationMessages.append(message)
        }
        try await FirebaseChatService.shared.createMessage(
            message: message,
            atChatPath: conversation.id
        )
    }

    @MainActor
    private func updateRealmConversation(newAvatarPath: String?)
    {
        guard !conversation.isInvalidated else { return }
        
        RealmDatabase.shared.update(object: conversation) { realmChat in
            realmChat.name = groupTitle
            if let newAvatarPath
            {
                realmChat.thumbnailURL = newAvatarPath
            }
        }
    }

    @MainActor
    private func updateUnseenMessageCounterRemote() async throws
    {
        guard !conversation.isInvalidated else { throw ChatEditError.chatDeleted }
        
        let currentUserID = AuthenticationManager.shared.authenticatedUser!.uid
        let otherUserIDs = Array(conversation.participants
            .map(\.userID)
            .filter { $0 != currentUserID })

        try await FirebaseChatService.shared.updateUnreadMessageCount(
            for: otherUserIDs,
            inChatWithID: conversation.id,
            increment: true
        )
    }
}

//MARK: - Delete group
extension ChatRoomInformationEditViewModel
{
    @MainActor
    func deleteGroup() async throws
    {
        guard !conversation.isInvalidated else { return }
        
        let chatID = conversation.id
        try await FirebaseChatService.shared.removeChat(chatID: chatID)
        ChatManager.shared.broadcastDeletedChat(chatID)
    }
}

//MARK: - Image update
extension ChatRoomInformationEditViewModel: ImageRepositoryRepresentable
{
    func updateImageRepository(repository: ImageSampleRepository) {
        self.imageSampleRepository = repository
    }
    
    private func processImageSamples() async throws
    {
        guard let sampleRepository = imageSampleRepository else { return }
        
        for (key, imageData) in sampleRepository.samples {
            let path = sampleRepository.imagePath(for: key)
            try await saveImage(imageData, path: path)
        }
    }
    
    @MainActor
    private func saveImage(_ imageData: Data, path: String) async throws
    {
        try await SupabaseStorageManager.shared.saveImage(data: imageData, to: .group(conversation.id), imagePath: path)
        CacheManager.shared.saveData(imageData, toPath: path)
    }
}

extension ChatRoomInformationEditViewModel
{
    enum DataUpdate
    {
        case changed
        case unchanged
    }
}

enum ChatEditError: Error
{
    case chatDeleted
}
