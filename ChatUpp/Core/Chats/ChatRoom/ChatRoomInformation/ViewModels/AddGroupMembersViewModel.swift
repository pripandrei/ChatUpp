//
//  AddGroupMembersViewModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/5/25.
//

import Foundation
import SwiftUI

final class AddGroupMembersViewModel: SwiftUI.ObservableObject
{
    private let chat: Chat
    
    @Published var searchText: String = ""
    @Published var selectedUsers: [User] = []
    @Published private(set) var localUsers: [User] = []
    @Published private(set) var usersToShow: [User] = []
    @Published private(set) var isSearching: Bool = false
    private var searchTask: Task<Void, Never>?

    init(chat: Chat)
    {
        self.chat = chat
        presentUsers()
    }

    var disableAddButton: Bool
    {
        return selectedUsers.isEmpty
    }

    var showSelectedUsers: Bool
    {
        return !selectedUsers.isEmpty
    }

    func toggleUserSelection(_ user: User)
    {
        if isUserSelected(user)
        {
            selectedUsers.removeAll { $0.id == user.id }
        } else {
            selectedUsers.append(user)
        }
    }

    func isUserSelected(_ user: User) -> Bool
    {
        return selectedUsers.contains(where: { $0.id == user.id })
    }

    func emptySearchUsers()
    {
        self.isSearching = false
        self.usersToShow = localUsers
    }
}

//MARK: - Retrieve/fetch users
extension AddGroupMembersViewModel
{
    private func presentUsers()
    {
        let users = retrieveUsers()
        if users.isEmpty {
            Task { await fetchUsers() }
        } else {
            self.localUsers = users
            self.usersToShow = users
        }
    }

    @MainActor
    private func fetchUsers() async
    {
        do {
            let users = excludingExistingParticipants(try await FirestoreUserService.shared.fetchUsers())
            self.localUsers = users
            if searchText.isEmpty {
                self.usersToShow = users
            }
        } catch {
            print("Could not fetch users: \(error)")
        }
    }
    
    private func retrieveUsers() -> [User]
    {
        guard !chat.isInvalidated,
              let users = RealmDatabase.shared.retrieveObjects(ofType: User.self) else { return [] }
        return excludingExistingParticipants(Array(users.prefix(50)))
    }
    
    private func excludingExistingParticipants(_ users: [User]) -> [User]
    {
        guard !chat.isInvalidated else { return users }
        let memberIDs = Set(chat.participants.map(\.userID))
        return users.filter { !memberIDs.contains($0.id) }
    }
}

//MARK: - User search
extension AddGroupMembersViewModel
{
    func performSearch(query: String) async
    {
        self.searchTask?.cancel()

        /// keep the previous results visible until the new search concludes,
        /// so the list never flashes "No users found" mid-search
        self.isSearching = true

        self.searchTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled else { return }

            let normalizedText = query.normalizedSerachText()

            guard !normalizedText.isEmpty else
            {
                self.emptySearchUsers()
                return
            }

            /// local matches are shown while they exist; the global search only
            /// kicks in when no locally-saved user matches the query
            let localResults = excludingExistingParticipants(performLocalUsersSearch(from: normalizedText))

            if !localResults.isEmpty
            {
                self.usersToShow = localResults
                self.isSearching = false
                return
            }

            let globalResults = try? await FirestoreSearchService.shared.searchInUsersIndex(withQuery: normalizedText)
            self.usersToShow = excludingExistingParticipants(globalResults ?? [])
            self.isSearching = false
        }
    }
    
    /// Same matching rule as the global search (See Footnote.swift [25]):
    /// every query word must be a prefix of a word in the name or nickname —
    /// "n" or "la" finds "Navier Lago", but "v", "go" or "vie" do not
    @MainActor
    private func performLocalUsersSearch(from query: String) -> [User] {
        guard let users = RealmDatabase.shared.retrieveObjects(ofType: User.self) else { return [] }

        let queryWords = query.lowercased().split(separator: " ")

        let matches = users.filter { user in
            let nameWords = (user.name ?? "").lowercased().split(separator: " ")
            let nicknameWords = (user.nickname ?? "").lowercased().split(separator: " ")

            return queryWords.allSatisfy { queryWord in
                nameWords.contains { $0.hasPrefix(queryWord) } ||
                nicknameWords.contains { $0.hasPrefix(queryWord) }
            }
        }

        return Array(matches.prefix(20))
    }
}

//MARK: - Add users to group
extension AddGroupMembersViewModel
{
    @MainActor
    func addSelectedUsers() async throws
    {
        guard !chat.isInvalidated,
              !selectedUsers.isEmpty,
              let authUserID = try? AuthenticationManager.shared.getAuthenticatedUser().uid else { return }
        
        /// capture before the realm chat gets mutated with the new participants
        let existingUserIDs = Array(chat.participants.map(\.userID))
        let newParticipants = selectedUsers.map { ChatParticipant(userID: $0.id, unseenMessageCount: 1) }
        let message = createEventMessage(addedUsers: selectedUsers, senderID: authUserID)
        
        RealmDatabase.shared.add(objects: selectedUsers)
        RealmDatabase.shared.update(object: chat) { realmChat in
            realmChat.participants.append(objectsIn: newParticipants)
            realmChat.recentMessageID = message.id
            realmChat.recentMessageDate = message.timestamp
            realmChat.messagesCount = (realmChat.messagesCount ?? 0) + 1
        }
        
        try await FirebaseChatService.shared.addParticipants(newParticipants, toChat: chat.id)
        try await FirebaseChatService.shared.createMessage(message: message, atChatPath: chat.id)
        try await FirebaseChatService.shared.updateChatRecentMessage(recentMessageID: message.id,
                                                                     chatID: chat.id,
                                                                     timestamp: message.timestamp)
        
        let otherUserIDs = existingUserIDs.filter { $0 != authUserID }
        try await FirebaseChatService.shared.updateUnreadMessageCount(for: otherUserIDs,
                                                                      inChatWithID: chat.id,
                                                                      increment: true)
        ChatManager.shared.sendNewMessage(message)
    }
    
    private func createEventMessage(addedUsers: [User], senderID: String) -> Message
    {
        let names = addedUsers.map { $0.name ?? "Unknown" }
        var namesText = names.prefix(5).joined(separator: ", ")
        if names.count > 5 {
            namesText += ", ..."
        }
        
        let text = "\(GroupEventMessage.addedUsers.eventMessage) \(namesText)"
        
        return Message(
            id: UUID().uuidString,
            messageBody: text,
            senderId: senderID,
            timestamp: Date(),
            messageSeen: nil,
            seenBy: [senderID],
            isEdited: false,
            imagePath: nil,
            imageSize: nil,
            repliedTo: nil,
            type: .title
        )
    }
}
