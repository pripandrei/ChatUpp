//
//  ChatsViewModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 9/26/23.
//

import Foundation
import Combine
import RealmSwift


enum ChatDeletionOption
{
    case forMe
    case forBoth
    case leaveGroup
}

enum ChatModificationType
{
    case added(position: Int)
    case updated(from: Int, to: Int)
    case removed(position: Int)
}

final class ChatsViewModel
{
    private var userTimestampUpdateTimer: Timer?
    
    @Published private(set) var chatModificationType: ChatModificationType?
    @Published private(set) var chatDeletionIsInitiated: Bool = false

    //TODO: - remove listeners
    private var cancellables = Set<AnyCancellable>()
    
    private(set) var cellViewModels = [ChatCellViewModel]()
    private let authUser = try! AuthenticationManager.shared.getAuthenticatedUser()
    
    @Published var initialChatsDoneFetching: Bool = false

    /// initial load: chats are collected and their recent messages fetched
    /// before the list is displayed, so it appears already sorted;
    /// while collecting, the table shows skeleton placeholder rows
    private(set) var isCollectingInitialChats = false
    private var initialSyncPendingChatIDs = Set<String>()
    private var initialSyncSnapshotTimer: Timer?
    private var initialSyncNoChatsTimer: Timer?
    private var initialSyncTimeoutTimer: Timer?
    private var initialSyncCancellables = Set<AnyCancellable>()
    
    init() {
        print(RealmDatabase.realmFilePath ?? "unknown realm file path")
        setupCellViewModels()
        observeChats()
        updateUserTimestamp() // while firestore functions is deactivated
    }
    
//    deinit {
//        print("deinit chats view model")
//    }
    
    func activateOnDisconnect() {
        Task {
            try await RealtimeUserService.shared.setupOnDisconnect()
        }
    }
}


//MARK: - CellViewModel functions

extension ChatsViewModel
{
    /// initial setup on initialization
    private func setupCellViewModels()
    {
        let chats = retrieveChatsFromRealm()

        guard !chats.isEmpty else {
            /// fresh install: nothing cached yet, so wait for the initial
            /// Firestore snapshot before displaying the list
            startInitialSyncCollection()
            return
        }
        self.cellViewModels = chats
            .map { ChatCellViewModel(chat: $0) }
            .sorted
        {
            sortDate(for: $0) > sortDate(for: $1)
        }
    }

    /// date used to order chats in the list: the recent message date,
    /// falling back to the recent message timestamp for chats that
    /// predate the `recent_message_date` field
    private func sortDate(for cellVM: ChatCellViewModel) -> Date
    {
        cellVM.chat.recentMessageDate ?? cellVM.recentMessage?.timestamp ?? .distantPast
    }

    @discardableResult
    private func addCellViewModel(using chat: Chat) -> Int
    {
        let cellVM = ChatCellViewModel(chat: chat)
        let insertionIndex = findInsertionIndex(for: chat)
        self.cellViewModels.insert(cellVM, at: insertionIndex)
        trackInitialSync(chatID: chat.id)
        return insertionIndex
    }

    /// chats with a recent message date are inserted in sorted position;
    /// chats without one (e.g. a chat that has no messages yet) go on top
    private func findInsertionIndex(for chat: Chat) -> Int
    {
        guard let date = chat.recentMessageDate else { return 0 }
        return cellViewModels.firstIndex { ($0.chat.recentMessageDate ?? .distantPast) < date }
            ?? cellViewModels.count
    }

    //MARK: - Initial sync collection

    /// fresh install: the list is kept hidden (skeleton shown) until every
    /// collected chat has its recent message loaded, then sorted and shown
    private func startInitialSyncCollection()
    {
        guard !isCollectingInitialChats else { return }
        isCollectingInitialChats = true

        /// if no chats arrive at all (empty account / offline), stop waiting
        initialSyncNoChatsTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false)
        { [weak self] _ in
            self?.finishInitialSync()
        }
    }

    private func trackInitialSync(chatID: String)
    {
        guard isCollectingInitialChats else { return }
        initialSyncNoChatsTimer?.invalidate()
        initialSyncPendingChatIDs.insert(chatID)
        resetInitialSyncSnapshotTimer()
    }

    /// the Firestore listener delivers the whole initial snapshot in one
    /// burst, so a short debounce after the last added chat marks its end
    private func resetInitialSyncSnapshotTimer()
    {
        initialSyncSnapshotTimer?.invalidate()
        initialSyncSnapshotTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false)
        { [weak self] _ in
            self?.waitForRecentMessages()
        }
    }

    private func waitForRecentMessages()
    {
        guard isCollectingInitialChats, !initialSyncPendingChatIDs.isEmpty else { return }

        for chatID in initialSyncPendingChatIDs {
            guard let cellVM = cellViewModels.first(where: { $0.chat.id == chatID }) else {
                initialSyncPendingChatIDs.remove(chatID)
                continue
            }
            if cellVM.chat.isInvalidated
                || cellVM.chat.recentMessageID == nil
                || cellVM.recentMessage != nil
            {
                initialSyncPendingChatIDs.remove(chatID)
            } else {
                observeInitialRecentMessage(of: cellVM)
            }
        }

        guard !initialSyncPendingChatIDs.isEmpty else {
            finishInitialSync()
            return
        }

        /// safety net: never wait forever on a failed recent message fetch
        initialSyncTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false)
        { [weak self] _ in
            self?.finishInitialSync()
        }
    }

    private func observeInitialRecentMessage(of cellVM: ChatCellViewModel)
    {
        cellVM.$recentMessage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                guard message != nil else { return }
                self?.initialSyncPendingChatIDs.remove(cellVM.chat.id)
                if self?.initialSyncPendingChatIDs.isEmpty == true {
                    self?.finishInitialSync()
                }
            }
            .store(in: &initialSyncCancellables)
    }

    private func finishInitialSync()
    {
        guard isCollectingInitialChats else { return }
        isCollectingInitialChats = false

        initialSyncSnapshotTimer?.invalidate()
        initialSyncNoChatsTimer?.invalidate()
        initialSyncTimeoutTimer?.invalidate()
        initialSyncCancellables.removeAll()
        initialSyncPendingChatIDs.removeAll()

        cellViewModels.sort { sortDate(for: $0) > sortDate(for: $1) }
        initialChatsDoneFetching = true
    }
}

//MARK: - CellViewModel functions

extension ChatsViewModel
{
    private func removeCellViewModel(containing chatID: String) {
        cellViewModels.removeAll(where: {$0.chat.id == chatID})
    }
    
    private func removeCellViewModel(at position: Int) {
        cellViewModels.remove(at: position)
    }
    
    private func findCellViewModel(containing chat: Chat) -> ChatCellViewModel? {
        return cellViewModels.first(where: {$0.chat.id == chat.id})
    }
    
    private func findIndex(of element: ChatCellViewModel) -> Int? {
        return cellViewModels.firstIndex(of: element)
    }
    
    private func updateUserTimestamp()
    {
        self.userTimestampUpdateTimer?.invalidate()
        
        self.userTimestampUpdateTimer = Timer.scheduledTimer(
            withTimeInterval: 60,
            repeats: true)
        { [weak self] _ in
            guard let self else {return}
            Task {
                do {
                    try await FirestoreUserService.shared.updateUser(
                        with: self.authUser.uid,
                        timestamp: Date()
                    )
                } catch {
                    print("Error while updating user timestamp: \(error)")
                }
            }
        }
    }
    
    func stopUserUpdateTimer()
    {
        userTimestampUpdateTimer?.invalidate()
        userTimestampUpdateTimer = nil
    }
}

//MARK: - Realm functions

extension ChatsViewModel 
{
    private func retrieveChatsFromRealm() -> [Chat] {
        let filter = NSPredicate(format: "ANY \(Chat.CodingKeys.participants.rawValue).userID == %@", authUser.uid)
        return RealmDatabase.shared.retrieveObjects(ofType: Chat.self, filter: filter)?.toArray() ?? []
    }
    
    private func retrieveChatFromRealm(_ chat: Chat) -> Chat? {
        return RealmDatabase.shared.retrieveSingleObject(ofType: Chat.self, primaryKey: chat.id)
    }
    
    private func addChatToRealm(_ chat: Chat) {
        RealmDatabase.shared.add(object: chat)
    }
    
    private func deleteRealmChat(_ chat: Chat) {
        guard !chat.isInvalidated else { return }
        
        let messages = Array(chat.conversationMessages)
        let chatID = chat.id
        
        guard ChatRoomSessionManager.activeChatID == chatID else {
            deleteChatData(chat: chat, messages: messages)
            return
        }
        
        /// The room is open: close it first and remove the local data only
        /// after the pop animation has finished, so the outgoing room never
        /// reads invalidated Realm objects while it is still on screen.
        ChatRoomSessionManager.notifyChatDeletion(chatID: chatID)
        executeAfter(seconds: 0.5) { [weak self] in
            self?.deleteChatData(chat: chat, messages: messages)
        }
    }
    
    private func deleteChatData(chat: Chat, messages: [Message])
    {
        guard !chat.isInvalidated else { return }
        RealmDatabase.shared.delete(objects: messages.filter { !$0.isInvalidated })
        RealmDatabase.shared.delete(objects: [chat])
    }
    
    private func updateRealmChat(_ realmChat: Chat, with firestoreChat: Chat)
    {
        RealmDatabase.shared.update(object: realmChat) { realmDB in
            
            if realmDB.recentMessageID != firestoreChat.recentMessageID { realmDB.recentMessageID = firestoreChat.recentMessageID }
            if realmDB.recentMessageDate != firestoreChat.recentMessageDate { realmDB.recentMessageDate = firestoreChat.recentMessageDate }
            if realmDB.name != firestoreChat.name { realmDB.name = firestoreChat.name }
            if realmDB.thumbnailURL != firestoreChat.thumbnailURL { realmDB.thumbnailURL = firestoreChat.thumbnailURL }
            
            realmDB.admins = firestoreChat.admins
            
            let incomingParticipants = firestoreChat.participants
            let incomingIDs = Set(incomingParticipants.map { $0.userID })
            
            //  Update / Insert participants
            for incoming in firestoreChat.participants {
                if let existing = realmDB.participants.first(where: { $0.userID == incoming.userID }) {
                    existing.isDeleted = incoming.isDeleted
                    existing.unseenMessagesCount = max(0, incoming.unseenMessagesCount)
                } else {
                    realmDB.participants.append(incoming)
                }
            }
            
            // Remove missing
            for index in realmDB.participants.indices.reversed() {
                if !incomingIDs.contains(realmDB.participants[index].userID) {
                    realmDB.participants.remove(at: index)
                }
            }
        }
    }
}

//MARK: - Listeners

extension ChatsViewModel
{
    private func observeChats()
    {
        FirebaseChatService.shared.chatsPublisher(containingParticipantUserID: authUser.uid)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] update in
                self?.handleChatUpdate(update)
            }.store(in: &cancellables)
        
        ChatManager.shared.$newCreatedChat
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chat in
                guard let chat = chat else { return }
                executeAfter(seconds: 0.3) { [weak self] in
                    guard let self else { return }
                    let position = self.addCellViewModel(using: chat)
                    if !self.isCollectingInitialChats {
                        self.chatModificationType = .added(position: position)
                    }
                }
            }.store(in: &cancellables)

        ChatManager.shared.$joinedGroupChat
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chat in
                guard let chat = chat else { return }
                executeAfter(seconds: 0.7) { [weak self] in
                    guard let self else { return }
                    let position = self.addCellViewModel(using: chat)
                    if !self.isCollectingInitialChats {
                        self.chatModificationType = .added(position: position)
                    }
                }
            }.store(in: &cancellables)
        
        ChatManager.shared.$deletedChatID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chatID in
                guard let chatID,
                      let chat = RealmDatabase.shared.retrieveSingleObject(ofType: Chat.self,
                                                                         primaryKey: chatID)
                else { return }
                self?.handleRemovedChat(chat)
            }.store(in: &cancellables)
    }
}

//MARK: - Chat updates

extension ChatsViewModel {
    
    private func handleChatUpdate(_ update: DatabaseChangedObject<Chat>)
    {
        switch update.changeType
        {
            case .added: handleAddedChat(update.data)
            case .modified: handleModifiedChat(update.data)
            case .removed: handleRemovedChat(update.data)
        }
    }
    
    @objc private func handleAddedChat(_ chat: Chat)
    {
        if let existingChat = retrieveChatFromRealm(chat) {
            updateRealmChat(existingChat, with: chat)
        } else {
            addChatToRealm(chat)
            let position = addCellViewModel(using: chat)
            if !isCollectingInitialChats {
                self.chatModificationType = .added(position: position)
            }
        }
    }
    
    private func handleModifiedChat(_ chat: Chat)
    {
        guard let realmChat = retrieveChatFromRealm(chat) else {return}
        updateRealmChat(realmChat, with: chat)

        guard let cellVM = findCellViewModel(containing: chat),
              let viewModelIndex = findIndex(of: cellVM) else { return }

        /// reposition the chat according to its recent message date;
        /// chats without one keep their current position
        guard let date = chat.recentMessageDate else { return }

        let others = cellViewModels.filter { $0 !== cellVM }
        let destinationIndex = others.firstIndex { ($0.chat.recentMessageDate ?? .distantPast) < date }
            ?? others.count

        guard destinationIndex != viewModelIndex else { return }

        cellViewModels.move(element: cellVM, toIndex: destinationIndex)
        if !isCollectingInitialChats {
            chatModificationType = .updated(from: viewModelIndex, to: destinationIndex)
        }
    }
    
    private func handleRemovedChat(_ chat: Chat)
       {
           guard let chat = retrieveChatFromRealm(chat) else {return}
           
           if let cellVM = findCellViewModel(containing: chat),
              let viewModelIndex = findIndex(of: cellVM)
           {
               if let unreadMessagesCount = cellVM.unreadMessageCount,
                  unreadMessagesCount > 0
               {
                   ChatManager.shared.decrementUnseenMessageCount(by: unreadMessagesCount)
               }
               
               cellVM.invalidateSelf()
               self.cellViewModels.remove(at: viewModelIndex)
               if !isCollectingInitialChats {
                   self.chatModificationType = .removed(position: viewModelIndex)
               }
           }
           
           self.deleteRealmChat(chat)
       }
}

//MARK: - Chats deletion

extension ChatsViewModel
{
    func initiateChatDeletion(for deletionOption: ChatDeletionOption,
                              at indexPath: IndexPath)
    {
        let cellVM = cellViewModels[indexPath.row]
        let chat = cellVM.chat
        
        if let unreadMessagesCount = cellVM.unreadMessageCount,
           unreadMessagesCount > 0
        {
            ChatManager.shared.decrementUnseenMessageCount(by: unreadMessagesCount)
        }
        
        cellVM.removeObservers()
        
        switch deletionOption {
        case .forMe: deleteChatForCurrentUser(chat)
        case .forBoth: deleteChatForBothUsers(chat)
        case .leaveGroup: leaveTheGroup(chat)
        }
        deleteRealmChat(chat)
        removeCellViewModel(at: indexPath.row)
    }
    
    private func deleteChatForCurrentUser(_ chat: Chat) {
        
        let chatID = chat.id
        
        Task {
            do {
                try await FirebaseChatService.shared.removeParticipant(
                    participantID: authUser.uid,
                    inChatWithID: chatID
                )
            } catch {
                print("Error removing participant: ", error.localizedDescription)
            }
        }
    }
    
    private func deleteChatForBothUsers(_ chat: Chat) {
        
        let chatID = chat.id

        Task {
            do {
                try await FirebaseChatService.shared.removeChat(chatID: chatID)
            } catch {
                print("Error removing chat: ", error.localizedDescription)
            }
        }
    }
    
    private func leaveTheGroup(_ chat: Chat)
    {
//        let chatID = chat.id
        let chat = chat.freeze()
 
        Task {
            do {
                try await FirebaseChatService.shared.removeParticipant(
                    participantID: authUser.uid,
                    fromChatWithID: chat.id
                )
                let text = GroupEventMessage.userLeft.eventMessage
                let message = try await createMessage(messageText: text, for: chat.id)
                
                try await FirebaseChatService.shared.createMessage(
                    message: message,
                    atChatPath: chat.id
                )
                try await updateUnseenMessageCounterRemote(for: chat)
                try await FirebaseChatService.shared.updateChatRecentMessage(
                    recentMessageID: message.id,
                    chatID: chat.id,
                    timestamp: message.timestamp
                )
            } catch {
                print("Error removing participant: ", error.localizedDescription)
            }
        }
    }
    
    @MainActor
    private func updateUnseenMessageCounterRemote(for chat: Chat) async throws
    {
        let currentUserID = AuthenticationManager.shared.authenticatedUser!.uid
        let otherUserIDs = Array(chat.participants
            .map(\.userID)
            .filter { $0 != currentUserID })

        try await FirebaseChatService.shared.updateUnreadMessageCount(
            for: otherUserIDs,
            inChatWithID: chat.id,
            increment: true
        )
    }
    
    @MainActor
    private func createMessage(messageText text: String,
                               for chatID: String) async throws -> Message
    {
        let authUserID = AuthenticationManager.shared.authenticatedUser!.uid
        let message = Message(
            id: UUID().uuidString,
            messageBody: text,
            senderId: authUserID,
            timestamp: Date(),
            messageSeen: nil,
            seenBy: nil,
            isEdited: false,
            imagePath: nil,
            imageSize: nil,
            repliedTo: nil,
            type: .title
        )
        
        try await FirebaseChatService.shared.createMessage(
            message: message,
            atChatPath: chatID
        )
        
        return message
    }
}
