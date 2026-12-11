
//
//  ConversationViewModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/3/23.
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

class ChatRoomViewModel : SwiftUI.ObservableObject
{
    private(set) var setupConversationTask: Task<Void, Never>?
    private(set) var realmService: ConversationRealmService?
    private(set) var firestoreService: ConversationFirestoreService?
    private(set) var messageListenerService: ConversationMessageListenerService?
    private(set) var remoteMessagePaginator: RemoteMessagePaginator?
    private(set) var datasourceUpdateType = PassthroughSubject<DatasourceRowAnimation, Never>()
    private let messagesSeenStatusUpdater: MessageSeenSyncService = .init()
    private let unseenMessageCounterUpdater: MessageUnseenCounterSyncService = .init()
    private(set) var messageClusterRepository: MessageClusterRepository = .init()
    
    private(set) var conversation        : Chat?
    private(set) var chatID              : String?
    private(set) var isChatDeleted       : Bool = false
    private(set) var participant         : User?
    private(set) var authUser            : AuthenticatedUserData = (try! AuthenticationManager.shared.getAuthenticatedUser())
    private(set) var lastPaginatedMessage: Message?

    /// ascending pagination frontier: the newest message loaded contiguously
    /// by the ascending pagination chains (local and remote). Live listener
    /// arrivals can land ABOVE the frontier while pages are still in flight,
    /// so the next page must anchor at the frontier - anchoring at
    /// `clusters.last` would skip the whole still-unloaded range below the
    /// arrival. `nil` means the chain is complete and pages can anchor at
    /// `clusters.last` again.
    private var localAscendingFrontier: Message?
    private var remoteAscendingFrontier: Message?
    private var cancellables             = Set<AnyCancellable>()
    
    @Published private(set) var unseenMessagesCount: Int
    /// IDs of the messages the "Unread Messages" divider was inserted for.
    /// The divider is removed only once every one of them has been deleted.
    private var unseenTitleMessageIDs: Set<String> = []
    @Published private(set) var schedualedMessagesForRemoval: Set<Message> = []
    @Published private(set) var conversationInitializationStatus: ConversationInitializationStatus?
    
    @MainActor
    @Published var isLocalPaginationActive: Bool = false
    @MainActor
    @Published private var deletedMessageIDs: [String] = []

    var shouldEditMessage: ((String) -> Void)?
    var editeMessageMetatype: (() -> (String, MessageType))?
    var currentlyReplyToMessageID: String?
    
    private var recentMessageItem: MessageItem? {
        return messageClusterRepository.messageClusters.last?.items.last
    }
    
    var conversationExists: Bool {
        return self.conversation != nil
    }
    
    var authParticipantUnreadMessagesCount: Int
    {
        conversation?.participants.first(where: { $0.userID == authUser.uid })?.unseenMessagesCount ?? 0
    }
    
    var isAuthUserGroupMember: Bool
    {
        guard let conversation = conversation,
              conversation.realm != nil,
              let _ = conversation.participants.filter("userID == %@", authUser.uid).first else { return false }
        if conversation.isGroup { return true }
        else { return false }
    }

    var shouldHideJoinGroupOption: Bool
    {
        if conversation?.isGroup == true
        {
            guard conversation?.realm != nil else { return false }
            let isAuthUserChatParticipant = !conversation!.participants.filter("userID == %@", authUser.uid).isEmpty
            return isAuthUserChatParticipant
        } else {
            return true
        }
    }
    
    var shouldAttachListenerToUpcomingMessages: Bool
    {
        /// See FootNote.swift [7]. The counter-based check
        /// (`shouldDisplayLastMessage`) is not sufficient here: the Realm
        /// participant count lags the chats-list sync, so on a cold-start
        /// fast tap it still reads stale-low while hundreds of unseen
        /// messages are not yet in Realm - the listener then attaches
        /// anchored at Realm's newest SAVED message and Firestore's initial
        /// snapshot bulk-delivers everything after it, inserting the whole
        /// unseen backlog at open instead of paginating it. Attach only
        /// when the loaded window's last message IS Realm's newest saved
        /// message: the listener then anchors at the frontier and delivers
        /// only genuinely new arrivals.
        guard let clusterLastID = messageClusterRepository.messageClusters.last?.items.last?.message?.id,
              let realmLastID = conversation?.getLastMessage()?.id
        else { return false }
        return clusterLastID == realmLastID
    }
        
    func getMessageSender(_ senderID: String) -> User?
    {
        return RealmDatabase.shared.retrieveSingleObject(ofType: User.self, primaryKey: senderID)
    }
    
    private lazy var authenticatedUser: User? = {
        guard let key = AuthenticationManager.shared.authenticatedUser?.uid else { return nil }
        return RealmDatabase.shared.retrieveSingleObject(ofType: User.self, primaryKey: key)
    }()
    
    private var isChatFetchedFirstTime: Bool
    {
        return conversation?.conversationMessages.count == 1
    }
    
    private var shouldDisplayLastMessage: Bool
    {
        return authParticipantUnreadMessagesCount <= (realmService?.getUnreadMessagesCountFromRealm() ?? 0)
    }
    
    private var firstMessage: Message? {
        conversation?.getFirstMessage() 
    }
    
    var isLastMessageFromClusterTheMostRecentInChat: Bool
    {
        let clusterRecentMessage = recentMessageItem?.message
        return conversation?.recentMessageID == clusterRecentMessage?.id
    }

    /// The ascending catch-up chain is complete only when the newest cluster
    /// message is the chat's recent message AND no ascending frontier is
    /// still pointing at an unloaded range below it. A live delivery can
    /// land the recent message in `clusters.last` while pages below it are
    /// still missing - `isLastMessageFromClusterTheMostRecentInChat` alone
    /// would then wrongly stop both manual pagination and the badge
    /// fast-forward, leaving the in-between chunk unreachable.
    var isAscendingPaginationComplete: Bool
    {
        isLastMessageFromClusterTheMostRecentInChat
            && localAscendingFrontier == nil
            && remoteAscendingFrontier == nil
    }
    
    var shouldFetchNewMessages: Bool
    {
        guard conversation?.realm != nil else {
            return true
        }
        
        let localMessageCount = conversation?.conversationMessages.count ?? 0
        
        if localMessageCount == 1 {
            return true
        } else if localMessageCount == 0 {
            return false
        }
        
        // Compare local and global/remote unread message counts
        let localUnreadMessageCount = realmService?.getUnreadMessagesCountFromRealm() ?? 0
        return (authParticipantUnreadMessagesCount != localUnreadMessageCount)
//        && localUnreadMessageCount <= 20
    }
    
    private func setupServices(using conversation: Chat)
    {
        self.realmService = ConversationRealmService(conversation: conversation)
        self.firestoreService = ConversationFirestoreService(conversation: conversation)
        self.messageListenerService = ConversationMessageListenerService(conversation: conversation)
        self.remoteMessagePaginator = .init()
    }
    
    private func getPrivateChatMember(from chat: Chat) -> User?
    {
        guard let memberID = chat.participants.first(where: { $0.userID != authUser.uid })?.userID,
              let user = RealmDatabase.shared.retrieveSingleObject(ofType: User.self, primaryKey: memberID) else { return nil }
        return user
    }
    
    /// - Life cycle
    init(conversation: Chat)
    {
        self.conversation = conversation
        self.chatID = conversation.id
        self.unseenMessagesCount = conversation.getParticipant(byID: authUser.uid)?.unseenMessagesCount ?? 0
        self.setupServices(using: conversation)
        if !conversation.isGroup {
            self.participant = getPrivateChatMember(from: conversation)
        }
        
        bindToMessages()
        bindToDeletedMessages()
        initiateConversation()
        ChatRoomSessionManager.activeChatID = conversation.id
 
//        testMessagesCountAndUnseenCount() // test functions
    }
    
    init(participant: User?)
    {
        self.participant = participant
        self.unseenMessagesCount = 0
        /// a fresh conversation has nothing to fetch/initialize: mark it finished
        /// right away, otherwise the chat room view never runs
        /// `finalizeConversationSetup` and the table is never bottom-anchored,
        /// so the first message (sent without ever opening the keyboard) lands
        /// at the top of the table
        conversationInitializationStatus = .finished
    }
    
    deinit
    {
//        print(String(describing: Self.self) + " deinit")
    }
    
    private func observeParticipantChanges()
    {
        guard let chat = conversation else {return}
        guard let participant = chat.getParticipant(byID: authUser.uid) else {return}
        
        RealmDatabase.shared.observeChanges(for: participant)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                guard let self = self, change.0.name == "unseenMessagesCount" else { return }
                
                self.unseenMessagesCount = change.0.newValue as? Int ?? self.unseenMessagesCount
            }.store(in: &cancellables)
    }

    /// - listeners
    
    func addListeners()
    {
        guard !isChatDeleted, conversation?.realm != nil else {return}
        
        observeParticipantChanges()
         
        guard let startMessage = messageClusterRepository.messageClusters.last?.items.last?.message
        else {
            // chat is empty, safe to attache to upcoming messages
            messageListenerService?.addListenerToUpcomingMessages()
            return
        }

        // Attach listener to upcoming messages only if all unseen messages
        // (if any) have been fetched locally
        if self.shouldAttachListenerToUpcomingMessages
        {
            messageListenerService?.addListenerToUpcomingMessages()
        }
        
        messageListenerService?.addListenerToExistingMessages(
            startAtMesssage: startMessage,
            ascending: false,
            limit: self.currentTotalMessagesCount
        )
    }
   
    var currentTotalMessagesCount: Int
    {
        let totalMessagesCount = messageClusterRepository.messageClusters.reduce(0) { total, cluster in
            total + cluster.items.filter { $0.message != nil }.count
        }
        return totalMessagesCount
    }
    
    func removeAllListeners()
    {
        messageListenerService?.removeAllListeners()
        cancellables.forEach { subscriber in
            subscriber.cancel()
        }
        cancellables.removeAll()
    }
    
    /// Prepares the view model for its chat being deleted (e.g. the other
    /// participant deleted the conversation): stops all listeners and drops
    /// every live Realm reference before the local data is removed.
    func prepareForChatDeletion()
    {
        isChatDeleted = true
        setupConversationTask?.cancel()
        setupConversationTask = nil
        removeAllListeners()
        realmService = nil
        firestoreService = nil
        messageListenerService = nil
        remoteMessagePaginator = nil
        conversation = nil
        participant = nil
    }
 
    func resetCurrentReplyMessageIfNeeded() {
        if currentlyReplyToMessageID != nil {
            currentlyReplyToMessageID = nil
        }
    }
    
    func resetInitializationStatus() {
        conversationInitializationStatus = nil
    }
    
    @MainActor
    func joinGroup() async throws
    {
        guard let conversation = conversation
        else { return }
        
        let participant = ChatParticipant(userID: authUser.uid, unseenMessageCount: 0)
        conversation.participants.append(participant)
        try await FirebaseChatService.shared.addParticipant(participant: participant,
                                                            toChat: conversation.id)
        RealmDatabase.shared.add(object: conversation)
        
        let text = GroupEventMessage.userJoined.eventMessage
        let newMessage = createNewMessage(ofType: .title, messageText: text)
         
        try await FirebaseChatService.shared.createMessage(message: newMessage,
                                                           atChatPath: conversation.id)
        await firestoreService?.updateRecentMessageFromFirestoreChat(messageID: newMessage.id, timestamp: newMessage.timestamp)
        
        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: conversation)
        await self.unseenMessageCounterUpdater.updateParticipantsUnseenCounterRemote(chat: threadSafeChat)
        
        var messages = getCurrentMessagesFromCluster()

        /// Preview messages deleted remotely in the meantime (e.g. the
        /// "left" title deleted while we were out) must be dropped before
        /// persisting: listeners attached after joining never emit a
        /// removal for documents already gone, so they would linger as
        /// ghosts only this user sees.
        let pendingMessageIDs = RealmDatabase.shared.retrievePendingMessageIdentifiers().map(\.messageID)
        let deletableIDs = messages.map(\.id).filter { !pendingMessageIDs.contains($0) }
        if !deletableIDs.isEmpty,
           let deletedIDs = try? await FirebaseChatService.shared
               .validateMessagesForDeletion(messageIDs: deletableIDs, in: conversation.id),
           !deletedIDs.isEmpty
        {
            let deletedIDSet = Set(deletedIDs)
            messages.removeAll { deletedIDSet.contains($0.id) }

            var clusters = messageClusterRepository.messageClusters
            for index in clusters.indices {
                clusters[index].items.removeAll { item in
                    guard let id = item.message?.id else { return false }
                    return deletedIDSet.contains(id)
                }
            }
            clusters.removeAll { $0.items.isEmpty }
            messageClusterRepository.messageClusters = clusters
        }

        messages.insert(newMessage, at: 0)
        
        realmService?.addMessagesToConversationInRealm(messages)
        
        messageClusterRepository.addMessages([newMessage])
        /// the table only re-applies its snapshot on `datasourceUpdateType`;
        /// without this the join title stays invisible until the next update
        datasourceUpdateType.send(DatasourceRowAnimation.none)

        //Add new chat row
        ChatManager.shared.broadcastJoinedGroupChat(conversation)
        if let unseenMessage = getUnseenMessage(sortedAscending: false)
        {
            await syncMessagesSeenStatus(startFrom: unseenMessage)
        }
        updateChatOpenStatusIfNeeded()
        addListeners()
    }
    
    private func updateChatOpenStatusIfNeeded()
    {
        guard let chat = conversation else {return}
        if chat.isFirstTimeOpened != false
        {
            RealmDatabase.shared.update(object: chat) { dbChat in
                dbChat.isFirstTimeOpened = false
            }
        }
    }
    
    private func getCurrentMessagesFromCluster() -> [Message]
    {
        let messages: [Message] = messageClusterRepository.messageClusters.flatMap { cluster in
            cluster.items.compactMap { item in
                item.message
            }
        }
        return messages
    }
    
    /// - chat components creation
    
    private func createChat() -> Chat?
    {
        guard let participant = self.participant else {return nil}
        
        let chatId = UUID().uuidString
        let participants = [
            ChatParticipant(userID: authUser.uid, unseenMessageCount: 0),
            ChatParticipant(userID: participant.id, unseenMessageCount: 0)
        ]
        let recentMessageID = recentMessageItem?.message?.id
        let messagesCount = messageClusterRepository.messageClusters.last?.items.count
        
        return Chat(
            id: chatId,
            participants: participants,
            recentMessageID: recentMessageID,
            messagesCount: messagesCount,
            isFirstTimeOpened: false
        )
    }

    func setupConversation()
    {
        guard let chat = createChat() else {return}
        
        self.conversation = chat
        self.chatID = chat.id
        
        setupServices(using: chat)
        
        realmService?.addChatToRealm(chat)
        
        let freezedChat = chat.freeze()
        
        self.setupConversationTask = Task(priority: .high) { @MainActor in
            await firestoreService?.addChatToFirestore(freezedChat)
            bindToMessages()
            bindToDeletedMessages()
            addListeners()
        }
        ChatManager.shared.broadcastNewCreatedChat(chat)
        
        ChatRoomSessionManager.activeChatID = chat.id
    }
    
    @MainActor
    func createVoiceMessage(fromURL url: URL, withAudioSamples samples: [Float])
    {
        ensureConversationExists()
        let message = createMessageLocally(
            ofType: .audio,
            text: nil,
            media: .audio(path: url.lastPathComponent, samples: samples)
        )
        syncMessageWithFirestore(message.freeze(), imageRepository: nil)
    }
    
    // Extract samples from audio file to generate waveforms
    func generateWaveform(from url: URL) async -> [Float]
    {
        await Task.detached(priority: .userInitiated)
        {
            return AudioSessionManager.shared.extractSamples(from: url, targetSampleCount: 40)
        }.value
    }
    
    @MainActor
    func createMessageLocally(ofType type: MessageType,
                              text: String?,
                              media: MessageMediaContent?) -> Message
    {
        guard let _ = conversation else { return .init() }
        let message = createNewMessage(ofType: type,
                                       messageText: text,
                                       mediaParameters: media)
        
        realmService?.addMessagesToRealmChat([message])
        
        messageClusterRepository.addMessages([message])
        return message
    }
    
    private func createNewMessage(ofType type: MessageType = .text,
                                  messageText: String? = nil,
                                  mediaParameters: MessageMediaContent? = nil) -> Message
    {
        let isGroupChat = conversation?.isGroup == true
        let authUserID = AuthenticationManager.shared.authenticatedUser!.uid
        let seenByValue = isGroupChat ? [authUserID] : nil
        let messageText = (messageText != nil) ? messageText! : ""
 
        return Message(
            id: UUID().uuidString,
            messageBody: messageText,
            senderId: authUserID,
            timestamp:  Date(),
            messageSeen: isGroupChat ? nil : false,
            seenBy: seenByValue,
            isEdited: false,
            imagePath: mediaParameters?.imagePath,
            imageSize: nil,
            repliedTo: currentlyReplyToMessageID,
            type: type,
            sticker: mediaParameters?.stickerPath,
            voicePath: mediaParameters?.audioPath,
            audioSamples: mediaParameters?.audioSamples
        )
    }
    
    func ensureConversationExists()
    {
        if self.conversation == nil { setupConversation() }
    }
    
    func syncMessageWithFirestore(_ message: Message,
                                  imageRepository: ImageSampleRepository?)
    {
        guard let chat = self.conversation else {return}
        
        guard NetworkMonitor.shared.isReachable else {
            PendingMessageSyncService.shared.enqueue(messageID: message.id, chatID: chat.id)
            return
        }

        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: chat)

        /// The detached task below runs off the caller's thread and across
        /// several awaits during which the live message can be deleted from
        /// Realm - reading message.id/.voicePath/.timestamp there traps with
        /// "Object has been deleted or invalidated" (and a live Realm object
        /// is thread-confined besides). Capture the values it needs up front,
        /// and freeze the object handed to Firestore: callers already pass a
        /// frozen copy, but that must not be part of this function's contract.
        let frozenMessage = message.freeze()
        let messageID = frozenMessage.id
        let messageTimestamp = frozenMessage.timestamp
        let voicePath = frozenMessage.voicePath
        let chatID = chat.id

        Task.detached { [weak self] in

            guard let self else { return }

            await self.setupConversationTask?.value

            if let repo = imageRepository
            {
                await self.saveImagesRemotelly(fromImageRepository: repo, for: messageID)
            }

            if let path = voicePath,
               let voiceMessageURL = CacheManager.shared.getURL(for: path)
            {
                await SupabaseStorageManager.shared.saveVoice(fromURL: voiceMessageURL, to: .message(.audio(messageID)))
            }

            do {
                try await self.firestoreService?.addMessageToFirestoreDataBase(frozenMessage)
            } catch {
                PendingMessageSyncService.shared.enqueue(messageID: messageID, chatID: chatID)
                return
            }

            await self.firestoreService?.updateRecentMessageFromFirestoreChat(messageID: messageID, timestamp: messageTimestamp)
            await self.unseenMessageCounterUpdater.updateParticipantsUnseenCounterRemote(chat: threadSafeChat)
        }
    }

    private func setupMessageListenerOnChatCreation()
    {
        guard let message = conversation?.getLastMessage(),
              let limit = conversation?.conversationMessages.count else { return }

        messageListenerService?.addListenerToExistingMessages(
            startAtMesssage: message,
            ascending: true,
            limit: limit)
    }
 
    /// unseen messages counter update
    ///
    @MainActor
    func updateMessagesUnseenCounter(numberOfUpdatedMessages: Int,
                                     increment: Bool) async
    {
        guard let chat = conversation,
              numberOfUpdatedMessages > 0 else { return }
        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: chat)

        /// 1. local unread decrement (Realm)
        await unseenMessageCounterUpdater.updateLocal(
            chat: threadSafeChat,
            userID: authUser.uid,
            delta: -numberOfUpdatedMessages
        )
        
        // 2. remote unread update
        await unseenMessageCounterUpdater.scheduleRemoteUpdate(
            chatID: chat.id,
            userID: authUser.uid,
            delta: -numberOfUpdatedMessages
        )
    }
    
    /// update unseen messages
    ///
    @MainActor
    @discardableResult
    func syncMessagesSeenStatus(startFrom message: Message) async -> Result<Int, Error> {

        guard let chat = conversation else {
            return .failure(ChatUnwrappingError.chatIsNil)
        }

        let isGroup = chat.isGroup

        let threadSafeChat1 = RealmDatabase.shared.makeThreadSafeObject(object: chat)

        // 2. LOCAL seen update
        let updateResult = await messagesSeenStatusUpdater.updateLocally(
            chat: threadSafeChat1,
            authUserID: authUser.uid,
            isGroup: isGroup,
            timestamp: message.timestamp
        )
        guard updateResult.updated > 0 else {
            return .success(0)
        }

        // 2. REMOTE seen update (Firebase)
        await messagesSeenStatusUpdater.updateRemote(
            startingFrom: message.id,
            chatID: chat.id,
            seenByUser: isGroup ? authUser.uid : nil,
            limit: updateResult.span
        )
        
        return .success(updateResult.updated)
    }
    
    /// Returns the index path of the OLDEST unseen message.
    /// In the ascending layout the "Unread Messages" divider is inserted
    /// in front of it, so the whole unread block stays below the divider.
    func findLastUnseenMessageIndexPath() -> IndexPath?
    {
        for (sectionIndex, messageGroup) in messageClusterRepository.messageClusters.enumerated()
        {
            if let rowIndex = messageGroup.items
                .firstIndex(where: { cellVM in
                    guard cellVM.message?.senderId != authUser.uid else {return false}
                    if conversation?.isGroup == true
                    {
                        guard let message = cellVM.message else {return false}
                        return !message.seenBy.contains(authUser.uid)
                    }
                    return cellVM.message?.messageSeen == false
                })
            {
                return IndexPath(row: rowIndex, section: sectionIndex)
            }
        }
        return nil
    }
    
    func insertUnseenMessagesTitle(at indexPath: IndexPath)
    {
        let conversationCellVM = MessageCellViewModel(isUnseenCell: true)
        messageClusterRepository.messageClusters[indexPath.section].items.insert(conversationCellVM, at: indexPath.row)
        
        /// Track the messages the divider points at, so it can be removed once
        /// ALL of them are deleted. Seen status can't be used for this check:
        /// messages get marked seen while the room is open, yet the divider
        /// stays displayed.
        unseenTitleMessageIDs = Set(
            messageClusterRepository.messageClusters.flatMap(\.items).compactMap { cellVM in
                guard let message = cellVM.message, message.senderId != authUser.uid else { return nil }
                if conversation?.isGroup == true
                {
                    return message.seenBy.contains(authUser.uid) ? nil : message.id
                }
                return message.messageSeen == false ? message.id : nil
            }
        )
    }
    
    /// Removes the "Unread Messages" divider cell once no unseen messages remain.
    private func removeUnseenMessagesTitle()
    {
        unseenTitleMessageIDs.removeAll()
        
        guard let clusterIndex = messageClusterRepository.messageClusters
            .firstIndex(where: { $0.items.contains { $0.displayUnseenMessagesTitle == true } })
        else { return }
        
        let items = messageClusterRepository.messageClusters[clusterIndex].items
        guard let itemIndex = items.firstIndex(where: { $0.displayUnseenMessagesTitle == true }) else { return }
        
        let _ = messageClusterRepository.messageClusters[clusterIndex].items.remove(at: itemIndex)
        
        if messageClusterRepository.messageClusters[clusterIndex].items.isEmpty
        {
            messageClusterRepository.messageClusters.remove(at: clusterIndex)
        }
    }

    
    //TODO: - the whole function should be refactored along with reaction model, for better querying
    @MainActor
    func updateReactionInDataBase(_ reactionEmoji: String, from message: Message)
    {
        RealmDatabase.shared.update(object: message) { realmMessage in
            // Step 1: Check if user already reacted with any emoji
            var didRemove = false

            for reaction in realmMessage.reactions
            {
                if let index = reaction.userIDs.firstIndex(of: authUser.uid)
                {
                    // User already reacted to this message
                    reaction.userIDs.remove(at: index)
                    
                    if reaction.emoji == reactionEmoji
                    {
                        // Same emoji → toggle off (remove)
                        didRemove = true
                    }

                    // Clean up empty reaction
                    if let index = realmMessage.reactions.firstIndex(where: {  $0.userIDs.isEmpty }) {
                        realmMessage.reactions.remove(at: index)
                    }
                    break
                }
            }

            // Step 2: Add new reaction only if we didn't just toggle off the same one
            if !didRemove {
                if let existing = realmMessage.reactions.first(where: { $0.emoji == reactionEmoji }) {
                    existing.userIDs.append(authUser.uid)
                } else {
                    let newReaction = Reaction()
                    newReaction.emoji = reactionEmoji
                    newReaction.userIDs.append(authUser.uid)
                    realmMessage.reactions.append(newReaction)
                }
            }
        }

        // Step 3: Sync to Firebase
        let reactions = message.mapReactionsForEncoding(message.reactions)
        guard let conversation = conversation else { return }
        Task {
            do {
                try await FirebaseChatService.shared.updateMessageReactions(
                    reactions,
                    messageID: message.id,
                    chatID: conversation.id
                )
            } catch {
                print("Could not update reaction in firestore db: \(error)")
            }
        }
    }
    
    /// - save image from message

    func saveImagesLocally(fromImageRepository imageRepository: ImageSampleRepository,
                           for messageID: String) async
    {
        await withTaskGroup(of: Void.self) { group in
            for (key, imageData) in imageRepository.samples {
                let path = imageRepository.imagePath(for: key)
                group.addTask(priority: .utility) {
                    CacheManager.shared.saveData(imageData, toPath: path)
//                    print("Cached image: \(imageData) \(path)")
                }
            }
        }
    }

    func saveImagesRemotelly(fromImageRepository imageRepository: ImageSampleRepository,
                             for messageID: String) async
    {
        await withTaskGroup(of: Void.self) { group in
            for (key, imageData) in imageRepository.samples
            {
                let path = imageRepository.imagePath(for: key)
                group.addTask {
                    do {
                        try await SupabaseStorageManager
                            .shared
                            .saveImage(data: imageData,
                                       to: .message(.image(messageID)),
                                       imagePath: path)
//                        print("Saved Image with path: \(path)")
                    } catch {
                        print("Error in uploading images: \(error)")
                    }
                }
            }
            await group.waitForAll()
        }
    }
    
    // fetch image from message
    
    @MainActor
    private func downloadImageData(from message: Message) async
    {
        guard let path = message.imagePath else { return }
        let smallPath = path.addSuffix("small")
        let paths = [path, smallPath]
        
        let imagesExistLocally = paths.allSatisfy { path in
            return CacheManager.shared.doesFileExist(at: path)
        }
        
        if imagesExistLocally { return }
        
        do
        {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for path in paths
                {
                    group.addTask {
                        let imageData = try await SupabaseStorageManager.shared.getImage(
                            from: .message(.image(message.id)),
                            imagePath: path
                        )
                        CacheManager.shared.saveData(imageData, toPath: path)
                    }
                }
                for try await _ in group {}
            }
        } catch {
            print("Could not fetch message image data: ", error)
        }
    }
}

//MARK: - Conversation initialization

extension ChatRoomViewModel
{
    private func initiateConversation()
    {
        if shouldFetchNewMessages
        {
            conversationInitializationStatus = .inProgress
            Task {
                while NetworkMonitor.shared.isReachable == false
                {
                    try await Task.sleep(for: .seconds(7))
                }
                await initializeConversationData()
            }
        }
        else { initializeWithLocalData() }
    }
    
    /// A stale remote unseen counter (e.g. a failed/raced remote decrement)
    /// keeps claiming unseen messages that no longer exist unseen anywhere.
    /// That mismatch makes `shouldFetchNewMessages` true and
    /// `shouldDisplayLastMessage` false for a chat whose local data is already
    /// complete: the room then takes the remote initialization path on every
    /// open, local pagination stays disabled (every page comes from the
    /// network) and the chat's recent message is dropped from the initial
    /// load, only re-appearing after the user scrolls up and back down.
    /// When the counter claims more unseen messages than the local db has,
    /// verify against the remote db first: if no unseen message exists there,
    /// the counter is stale and gets reset to the real local unseen count
    /// (locally and remotely).
    /// Group chats are skipped: their unseen state lives in `seenBy` and has
    /// no single remote "any unseen message?" check.
    @MainActor
    private func reconcileUnseenCounterIfNeeded() async
    {
        guard let conversation = conversation,
              conversation.realm != nil,
              !conversation.isGroup else { return }
        
        let remoteUnseenCount = authParticipantUnreadMessagesCount
        guard remoteUnseenCount > 0 else { return }
        
        let localUnseenCount = realmService?.getUnreadMessagesCountFromRealm() ?? 0
        guard localUnseenCount < remoteUnseenCount,
              let firestoreService else { return }
        
        do {
            let remoteUnseenMessage = try await firestoreService.getFirstUnseenMessageFromFirestore(from: conversation.id)
            guard remoteUnseenMessage == nil else { return }
        } catch {
            return
        }
        
        let delta = localUnseenCount - remoteUnseenCount
        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: conversation)
        
        await unseenMessageCounterUpdater.updateLocal(chat: threadSafeChat,
                                                      userID: authUser.uid,
                                                      delta: delta)
        await unseenMessageCounterUpdater.scheduleRemoteUpdate(chatID: conversation.id,
                                                               userID: authUser.uid,
                                                               delta: delta)
        
        unseenMessagesCount = localUnseenCount
    }
    
    @MainActor
    private func initializeConversationData() async
    {
        await reconcileUnseenCounterIfNeeded()
        
        /// the reconciliation may clear a stale unseen counter, which turns
        /// the remote initialization off for chats whose local data is
        /// already complete
        if shouldFetchNewMessages
        {
            await initializeWithRemoteData()
        }
        else
        {
            initializeWithLocalData()
        }
    }
    
    @MainActor
    private func initializeWithRemoteData() async
    {
        guard !isChatDeleted else { return }
        do {
            let messages = try await fetchConversationMessages()
            
            await self.fetchMessagesMetadata(Set(messages))
            
            if conversation?.isGroup == true
            {
                await syncGroupUsers(for: messages)
                
                if !isAuthUserGroupMember
                {
                    initializeWithMessages(messages)
                    return
                }
            }
            realmService?.addMessagesToConversationInRealm(messages)
            initializeWithLocalData()
        } catch {
            print("Error while initiating conversation: - \(error)")
        }
    }
    
    private func initializeWithLocalData()
    {
        guard !isChatDeleted else { return }
        defer { conversationInitializationStatus = .finished }
        
        var messages = prepareMessagesForConversationInitialization()
        guard !messages.isEmpty else {return}
        
        if !shouldDisplayLastMessage {
            messages.removeLast()
        }
        messageClusterRepository.addMessages(messages)
        /// Seed both ascending frontiers at the newest contiguously loaded
        /// message (end of the initial ascending slice). The gapped fetch
        /// below appends the newest chunk at the bottom; without seeding,
        /// later pages anchor at `clusters.last` (= recent) and the
        /// unloaded middle chunk becomes unreachable this session.
        if let lastInitialMessage = messages.last,
           lastInitialMessage.id != conversation?.recentMessageID
        {
            localAscendingFrontier = lastInitialMessage
            remoteAscendingFrontier = lastInitialMessage
        }
        validateMessagesForDeletion(messages)
        updateChatOpenStatusIfNeeded()
        
        /// Capture the anchor id before the Task: Realm messages are
        /// thread-confined and the unstructured Task runs off-main.
        let gapAnchorID = messages.last?.id ?? ""
        Task {
            let gapMessages = gapAnchorID.isEmpty ? []
                : await messageListenerService?.fetchGappedMessages(startingAfter: gapAnchorID) ?? []
            if !gapMessages.isEmpty {
                /// gapped messages continue the loaded slice upward from
                /// its last message - they land directly below it
                await handleAddedMessages(gapMessages)
            }
            await MainActor.run {
                addListeners()
            }
        }
    }
    
    private func prepareMessagesForConversationInitialization() -> [Message]
    {
        guard let conversation = conversation else { return [] }
        if let message = getUnseenMessage(sortedAscending: true)
        {
            let messagesAscending = conversation.getMessages(
                startingFrom: message.id,
                isMessageIncluded: true,
                ascending: true)
            
            let messagesDescending = conversation.getMessages(
                startingFrom: message.id,
                isMessageIncluded: false,
                ascending: false).reversed() /// older than unseen, converted to ascending
            return Array(messagesDescending + messagesAscending)
        } else {
            let limit = ObjectsPaginationLimit.localMessages * 2
            /// newest `limit` messages, returned ascending (oldest -> newest)
            let messages = conversation.getMessagesResults(ascending: false).prefix(limit).reversed()
            return Array(messages)
        }
    }
    
    @MainActor
    func paginateAdditionalLocalMessages(ascending: Bool) async -> Bool
    {
        guard !isChatDeleted else { return false }
        guard conversation?.realm != nil else {return false} // if group chat that we are not member of is opened
        guard !shouldFetchNewMessages else {return false}
        var paginatedMessages = prepareAdditionalMessagesForConversation(ascending: ascending)
        let recentMessageIsPresent = paginatedMessages.contains(where: { $0.id == conversation?.recentMessageID })
        
        if recentMessageIsPresent
        {
            if paginatedMessages.count > 1 && shouldFetchNewMessages
            {
                paginatedMessages = paginatedMessages.dropLast() // drop recent message. See FootNote.swift [8]
            }
            else if shouldFetchNewMessages
            {
                return false
            }
        }

        if ascending,
           let lastMessage = paginatedMessages.last,
           lastMessage.id == conversation?.recentMessageID,
           !paginatedMessages.isEmpty
        {
            /// Chain-completion claim: this page says the frontier now reaches
            /// the chat's recent message, which clears both frontiers below.
            /// The page came from the local list, though, and the list can
            /// contain a gap (a later chunk saved while the middle was never
            /// fetched): `getMessages` then returns the first messages AFTER
            /// the gap, the frontier jumps it, and the missing chunk becomes
            /// unreachable - in this session and on reopen. Verify the WHOLE
            /// page against the remote successors of the anchor before
            /// trusting the claim (head-only verification passes when the
            /// page tail jumps the gap); on mismatch refuse the page so
            /// remote pagination fills the gap from the frontier instead.
            let anchorMessage = localAscendingFrontier
                ?? messageClusterRepository.messageClusters.last?.items.last?.message
            if let anchorMessage,
               anchorMessage.id != lastMessage.id,
               let chatID = conversation?.id
            {
                let remotePage = try? await FirebaseChatService.shared.fetchMessagesFromChat(
                    chatID: chatID,
                    startingFrom: anchorMessage.id,
                    inclusive: false,
                    fetchDirection: .ascending,
                    limit: paginatedMessages.count)
                if remotePage?.map(\.id) != paginatedMessages.map(\.id) {
                    return false
                }
            }
        }
        
        if !paginatedMessages.isEmpty
        {
            messageClusterRepository.addMessages(paginatedMessages)
            /// `paginatedMessages` is ascending, so anchor the follow-up listener
            /// at the far end of the page in the fetch direction.
            self.lastPaginatedMessage = ascending ? paginatedMessages.last : paginatedMessages.first

            if ascending
            {
                /// advance both ascending frontiers to the page's newest
                /// message (the remote chain re-anchors at the contiguous
                /// frontier too, so it never refetches past the local chain)
                localAscendingFrontier = paginatedMessages.last
                remoteAscendingFrontier = paginatedMessages.last

                if paginatedMessages.last?.id == conversation?.recentMessageID
                {
                    /// caught up with the chat's recent message: both chains
                    /// are contiguous again, future pages anchor at
                    /// `clusters.last` again
                    localAscendingFrontier = nil
                    remoteAscendingFrontier = nil
                }
            }
            self.validateMessagesForDeletion(paginatedMessages)
            return true
        }
        return false
    }
    
    private func prepareAdditionalMessagesForConversation(ascending: Bool) -> [Message]
    {
        guard let conversation = conversation else { return [] }
        
        if ascending
        {
            /// catch-up / newer messages: anchor at the ascending frontier
            /// (the newest contiguously loaded message) - a live arrival in
            /// `clusters.last` must not make the chain skip the still
            /// unloaded range below it
            guard let startMessage = localAscendingFrontier
                ?? messageClusterRepository.messageClusters.last?.items.last?.message
            else {return [] }
            
            let messages = conversation.getMessages(startingFrom: startMessage.id,
                                                    isMessageIncluded: false,
                                                    ascending: true)
            return messages /// already ascending
        }
        
        /// older messages: anchor at the oldest loaded message, fetch downwards.
        /// The first item can be the "Unseen Messages" divider cell (it holds
        /// no message), so anchor at the first real message instead - otherwise
        /// local pagination would bail out and hand over to remote pagination
        /// even though the local db still has older messages.
        let oldestLoadedItems = messageClusterRepository.messageClusters.first?.items ?? []
        guard let startMessage = oldestLoadedItems.compactMap({ $0.message }).first
        else {return [] }

        let messages = conversation.getMessages(startingFrom: startMessage.id,
                                                isMessageIncluded: false,
                                                ascending: false)
        return Array(messages.reversed()) /// converted to ascending
    }
    
    private func getUnseenMessage(sortedAscending: Bool) -> Message?
    {
        guard let conversation = conversation else { return nil }
        
        let filter = conversation.isGroup ?
        NSPredicate(format: "NONE seenBy CONTAINS %@ AND senderId != %@", authUser.uid, authUser.uid)
        :
        NSPredicate(format: "messageSeen == false AND senderId != %@", authUser.uid )
        
        let unseenMessage = conversation.conversationMessages
            .filter(filter)
            .sorted(byKeyPath: Message.CodingKeys.timestamp.rawValue, ascending: sortedAscending)
            .first
        
        return unseenMessage
    }
    
    private func initializeWithMessages(_ messages: [Message])
    {
        if !messages.isEmpty
        {
            /// `messages` are already ascending (oldest -> newest)
            messageClusterRepository.addMessages(messages)
        }
        conversationInitializationStatus = .finished
    }
    
    // MARK: - Messages check for deletion
    
    /// See FootNote.swift [6]
    ///
    private func bindToDeletedMessages()
    {
        $deletedMessageIDs
            .debounce(for: 2.0, scheduler: DispatchQueue.main)
            .filter { !$0.isEmpty }
            .sink { [weak self] messageIDs in
                guard let self else {return}
                
                Task { @MainActor in
                    await self.isPaginationInactiveStream
                        .first(where: { true })
                    
                    guard let messagesToDelete = RealmDatabase
                        .shared
                        .retrieveObjects(ofType: Message.self,
                                         filter: NSPredicate(format: "id IN %@", messageIDs)) else {return}
                    
                    self.handleRemovedMessages(Array(messagesToDelete))
                    self.deletedMessageIDs.removeAll()
                }
            }.store(in: &cancellables)
    }
    
    private func validateMessagesForDeletion(_ messages: [Message])
    {
        guard !isChatDeleted, let chatID = conversation?.id else {return}
        
        /// messages queued for delivery are intentionally missing from remote db,
        /// so they must not be treated as remotely deleted. See FootNote.swift [29]
        let pendingMessageIDs = RealmDatabase.shared.retrievePendingMessageIdentifiers().map(\.messageID)
        let messageIDs = messages.map { $0.id }.filter { !pendingMessageIDs.contains($0) }
        guard !messageIDs.isEmpty else {return}
        
        Task { @MainActor in
            do {
                let messageIDsForDeletion = try await FirebaseChatService
                    .shared
                    .validateMessagesForDeletion(messageIDs: messageIDs,
                                                 in: chatID)
                guard !messageIDsForDeletion.isEmpty else {return}
                
                self.deletedMessageIDs.append(contentsOf: messageIDsForDeletion)
            } catch {
                print("Could not check messages for deletion: \(error)")
            }
        }
    }
    
    private var isPaginationInactiveStream: AsyncStream<Void>
    {
        return AsyncStream { continuation in
            let cancelable = $isLocalPaginationActive
                .filter { !$0 }
                .sink { _ in
                    continuation.yield()
                    continuation.finish()
                }
            
            continuation.onTermination = { _ in
                cancelable.cancel()
            }
        }
    }
    
    // MARK: - Group users data fetch
    @MainActor
    private func syncGroupUsers(for messages: [Message]) async
    {
        do {
            let senderIDs = Set(messages.map(\.senderId))
           
            let missingUserIDs = findMissingUserIDs(senderIDs)
            
            if !missingUserIDs.isEmpty
            {
                let users = try await FirestoreUserService.shared.fetchUsers(with: missingUserIDs)
                RealmDatabase.shared.add(objects: users)
            }
            
            let srotedUsersForImageFetch = self.getUsersWithMissingLocalAvatars(senderIDs)
            
            await fetchAvatars(for: srotedUsersForImageFetch)
        } catch {
            print("Error in synchronizing users from messages: ", error)
        }
    }
    
    @MainActor
    private func getUsersWithMissingLocalAvatars(_ usersIDs: Set<String>) -> [User]
    {
        return getRealmUsers(with: usersIDs)
            .compactMap { user -> User? in
                guard let path = user.photoUrl else { return nil }
                if !CacheManager.shared.doesFileExist(at: path) {
                    return user
                }
                return nil
            }
    }

    @MainActor
    private func findMissingUserIDs(_ ids: Set<String>) -> [String]
    {
        let existingUsersIDs = getRealmUsers(with: ids).map(\.id)
        
        return Array(ids.subtracting(existingUsersIDs))
    }
    
    private func getRealmUsers(with userIDs: Set<String>) -> [User] {
        let filter = NSPredicate(format: "id IN %@", Array(userIDs))
        return RealmDatabase.shared.retrieveObjects(ofType: User.self, filter: filter)?.toArray() ?? []
    }
    
    @MainActor
    private func fetchAvatars(for users: [User]) async
    {
        await withTaskGroup(of: Void.self) { group in
            for user in users
            {
                let userID = user.id
                guard let avatarURL = user.photoUrl else { continue }
                
                group.addTask {
                    do {
                        let smallPath = avatarURL.addSuffix("small")
                        let paths = [avatarURL, smallPath]
                        for path in paths {
                            let imageData = try await SupabaseStorageManager.shared.getImage(
                                from: .user(userID),
                                imagePath: path)
                            CacheManager.shared.saveData(imageData, toPath: path)
                        }
                    } catch {
                        print("Error fetching avatar image data for user: \(userID); Error: \(error)")
                    }
                }
            }
            await group.waitForAll()
        }
    }
}

//MARK: - Message listener bindings
extension ChatRoomViewModel
{
    private func bindToMessages()
    {
        messageListenerService?.$updatedMessages
            .debounce(for: .seconds(0.5), /// See FootNote.swift [18]
                      scheduler: DispatchQueue.main)
            .filter { !$0.isEmpty }
            .sink { [weak self] messagesTypes in
                guard let self = self else { return }
                self.messageListenerService?.updatedMessages.removeAll()
                Task {
                    guard self.conversation?.isInvalidated == false else {return} // See FootNote.swift [11]
                    await self.remoteMessagePaginator?.perform {
                        await self.processMessageChanges(messagesTypes)
                    }
                }
            }
            .store(in: &cancellables)
        
        messageListenerService?.$eventMessage
            .sink { [weak self] eventMessage in
                guard let message = eventMessage else {return}
                self?.messageClusterRepository.addMessages([message])
                self?.datasourceUpdateType.send(DatasourceRowAnimation.none)
            }.store(in: &cancellables)
    }
}

//MARK: - Messages update handlers
extension ChatRoomViewModel
{
    private func processMessageChanges(_ messagesTypes: [DatabaseChangedObject<Message>]) async
    {
        guard !isChatDeleted else { return }
        
        // Group messages by change type
        let groupedMessages = Dictionary(grouping: messagesTypes) { $0.changeType }
        
        let removedMessages = Set(groupedMessages[.removed]?.map(\.data) ?? [])
        let modifiedMessages = Set(groupedMessages[.modified]?.map(\.data) ?? [])
        let addedMessages = Set(groupedMessages[.added]?.map(\.data) ?? [])
        
        // Filter out messages that are also being removed
        /// A document reported removed AND added in the same batch only
        /// moved position inside a limit-window listener (Firestore emits
        /// removed+added pairs for moves) - it was not deleted. Handling
        /// the removed side alone deleted live messages from the clusters
        /// (and Realm), and the removal apply reset the scroll offset.
        let pairedIDs = Set(addedMessages.map(\.id))
            .union(modifiedMessages.map(\.id))
        let effectiveRemovedMessages = Set(removedMessages.filter { !pairedIDs.contains($0.id) })
        let removedIDs = Set(effectiveRemovedMessages.map(\.id))
        let filteredModified = modifiedMessages.filter { !removedIDs.contains($0.id) }
        let filteredAdded = addedMessages.filter { !removedIDs.contains($0.id) }

        await fetchMessagesMetadata(filteredAdded)

        // wait for message pagination to finish if any
        await isPaginationInactiveStream.first(where: { true })

        await self.handleRemovedMessages(Array(effectiveRemovedMessages))
        await self.handleAddedMessages(Array(filteredAdded))
        await self.handleModifiedMessage(Array(filteredModified))
    }

    /// Use this variable before updating realm with new message
    var isMostRecentMessagePaginated: Bool
    {
        conversation?.getLastMessage()?.id == messageClusterRepository.messageClusters.last?.items.last?.message?.id ? true : false
    }
    
    var isChatRecentMessagePaginated: Bool
    {
        guard let dataSourceRecentMessage = messageClusterRepository.messageClusters.last?.items.last?.message else
        {
            return true
        }
        return dataSourceRecentMessage.id == conversation?.recentMessageID ?
        true : false
    }
}

// MARK: - Message listener helper functions

extension ChatRoomViewModel
{
    @MainActor
    private func handleAddedMessages(_ messages: [Message], withInsertion insert: Bool = false) async
    {
        guard !isChatDeleted, !messages.isEmpty else {return}
        
        let sortedMessages = messages.sorted(by: { $0.timestamp < $1.timestamp } )
        var newMessages = [Message]()
        var updatedMessages = [Message]()
        
        for remoteMessage in sortedMessages
        {
            guard let dbMessage = RealmDatabase.shared.retrieveSingleObject(
                ofType: Message.self,
                primaryKey: remoteMessage.id
            ) else {
                // Message does not exist locally, treat as new
                newMessages.append(remoteMessage)
                continue
            }
           
            /// See FootNote.swift [12]
            ///
            let dbMessageMarkedAsSeen = dbMessage.messageSeen ?? dbMessage.seenBy.contains(authUser.uid)
            let remoteMessageMarkedAsSeen = remoteMessage.messageSeen ?? remoteMessage.seenBy.contains(authUser.uid)

            if dbMessageMarkedAsSeen && !remoteMessageMarkedAsSeen
            {
                let updatedMessage = (conversation?.isGroup ?? false) ?
                remoteMessage.updateSeenBy(authUser.uid) : remoteMessage.updateSeenStatus(seenStatus: true)

                updatedMessages.append(updatedMessage)
            } else {
                // Use remote version as-is
                updatedMessages.append(remoteMessage)
            }
        }
        
        RealmDatabase.shared.add(objects: updatedMessages)

        realmService?.addMessagesToRealmChat(newMessages)

        if insert
        {
            /// gapped (older) messages land at the top of the list
            messageClusterRepository.insertMessagesInOrder(newMessages)
        } else {
            /// newly received messages land at the bottom of the list
            messageClusterRepository.addMessages(newMessages)
        }
        
        if newMessages.count == 1 {
            datasourceUpdateType.send(DatasourceRowAnimation.none)
        } else if newMessages.count > 1 {
            datasourceUpdateType.send(insert ? DatasourceRowAnimation.top : DatasourceRowAnimation.bottom)
        }
    }
    
    @MainActor
    private func handleRemovedMessages(_ messages: [Message])
    {
        guard !isChatDeleted, !messages.isEmpty else { return }

        var didRemoveMostRecentMessage = false

        for message in messages
        {
            let day = message.timestamp.formatToYearMonthDay()
            guard let clusterIndex = messageClusterRepository.messageClusters.firstIndex(where: { $0.date == day }) else {continue}
            
            guard let cellVMIndex = messageClusterRepository.messageClusters[clusterIndex].items.firstIndex(where: { $0.message?.id == message.id } ) else {continue}
            
            /// the newest message lives in the last cluster's last item
            let wasMostRecentMessage = clusterIndex == messageClusterRepository.messageClusters.count - 1 &&
                cellVMIndex == messageClusterRepository.messageClusters[clusterIndex].items.count - 1
            
            let _ = messageClusterRepository.messageClusters[clusterIndex].items.remove(at: cellVMIndex)
            
            if messageClusterRepository.messageClusters[clusterIndex].items.isEmpty {
                messageClusterRepository.messageClusters.remove(at: clusterIndex)
            }
            
            if wasMostRecentMessage
            {
                didRemoveMostRecentMessage = true

                /// Sender avatars are rendered only in group chats (see
                /// MessageLayoutManager). In a private chat the surviving
                /// newest cell must not be force-shown an avatar: the private
                /// layout has no avatar size, so the stray avatar image ends
                /// up rendered over the newest message.
                if conversation?.isGroup == true,
                   let lastClusterIndex = messageClusterRepository.messageClusters.indices.last,
                   let lastItemIndex = messageClusterRepository.messageClusters[lastClusterIndex].items.indices.last
                {
                    messageClusterRepository.messageClusters[lastClusterIndex].items[lastItemIndex].toggleVisibilityOfSenderAvatar(true)
                }
            }
            
            if messageClusterRepository.messageClusters.isEmpty
            {
                Task { @MainActor in
                    guard let chatID = self.conversation?.id else { return }
                    do {
                       try await FirebaseChatService.shared.removeRecentMessage(fromChat: chatID)
                    } catch {
                        print("could not delete last message: ", error)
                    }
                }
            }
        }
        
        /// Deferred until the whole batch is removed: an intermediate newest
        /// message may itself be deleted later in this batch, and the Realm
        /// removal below invalidates it before an in-loop Task would run.
        /// Capture the final survivor's id/timestamp as values - never hand
        /// the live Realm object to the async update.
        if didRemoveMostRecentMessage,
           let recentMessage = recentMessageItem?.message
        {
            let recentMessageID = recentMessage.id
            let recentMessageTimestamp = recentMessage.timestamp
            Task {
                await firestoreService?.updateRecentMessageFromFirestoreChat(messageID: recentMessageID,
                                                                              timestamp: recentMessageTimestamp)
            }
        }

        /// If the deleted messages were the last unseen ones the divider was
        /// inserted for, drop the "Unread Messages" divider (it is removed
        /// with the same `.fade` update as the deleted cells).
        if !unseenTitleMessageIDs.isEmpty
        {
            unseenTitleMessageIDs.subtract(messages.map(\.id))
            
            if unseenTitleMessageIDs.isEmpty
            {
                removeUnseenMessagesTitle()
            }
        }
        
        realmService?.removeMessagesFromRealm(messages: messages)
        self.datasourceUpdateType.send(.fade)
    }
    
    @MainActor
    func handleModifiedMessage(_ messages: [Message])
    {
        guard !isChatDeleted, !messages.isEmpty else {return}
        
        /// Message update is handled from within cell
        RealmDatabase.shared.add(objects: messages)
    }
    
    @MainActor
    private func fetchMessagesMetadata(_ messages: Set<Message>) async
    {
        guard !isChatDeleted else { return }
        await withTaskGroup(of: Void.self) { group in
            for message in messages {
                metadataTasks(for: message).forEach { task in
                    group.addTask { await task() }
                }
            }
        }
    }

    private func metadataTasks(for message: Message) -> [() async -> Void]
    {
        var tasks: [() async -> Void] = []
        
        if message.imagePath != nil {
            tasks.append { await self.downloadImageData(from: message) }
        }
        
        if message.voicePath != nil,
           !CacheManager.shared.doesFileExist(at: message.voicePath!)
        {
            tasks.append { await self.downloadVoiceMessageData(from: message) }
        }
        
        if conversation?.isGroup == true {
            tasks.append { await self.syncGroupUsers(for: [message]) }
        }
        
        if let messageToReplyID = message.repliedTo
        {
            tasks.append {
                do {
                    try await self.fetchReferencedMessageData(messageToReplyID)
                } catch MessageFetchError.notFound {
                    await self.updateMessageReplyToID(message.id)
                } catch {
                    print("Error fetching referenced message: \(error)")
                }
            }
        }
        return tasks
    }
    
    @MainActor
    private func downloadVoiceMessageData(from message: Message) async
    {
        do {
            let voiceData = try await SupabaseStorageManager.shared.getVoiceData(
                from: .message(.audio(message.id)),
                voicePath: message.voicePath!)
            CacheManager.shared.saveData(voiceData, toPath: message.voicePath!)
        } catch {
            print("Could not get voice data for message \(message.id): \(error)")
        }
    }
    
    @MainActor
    private func updateMessageReplyToID(_ messageID: String) async
    {
        guard let chatID = conversation?.id else { return }
        do {
            try await FirebaseChatService.shared.updateMessageReplyToID(
                messageID,
                chatID: chatID)
        } catch {
            print("Error while updating MessageReplyToID \(error)")
        }
    }
    
    private func fetchReferencedMessageData(_ refMessageID: String) async throws
    {
        let realmRefMessage = RealmDatabase.shared.retrieveSingleObjectFromNewRalmInstance(
            ofType: Message.self,
            primaryKey: refMessageID
        )?.freeze()
        
        let referencedMessage = realmRefMessage == nil ? try await fetchMessage(withID: refMessageID) : realmRefMessage!
        
        if let path = referencedMessage.imagePath
        {
            let imageExists = CacheManager.shared.doesFileExist(at: path.addSuffix("small"))
            imageExists ? () : await self.downloadImageData(from: referencedMessage)
        }
        
        await syncGroupUsers(for: [referencedMessage])
        
        nonisolated(unsafe) let unsafeReferencedMessage = referencedMessage
        if realmRefMessage == nil
        {
            /// A group opened before joining has no Realm-backed
            /// conversation, so the save below no-ops there; keep the
            /// fetched message in memory for the reply views instead.
            ReferencedMessageStore.shared.store(referencedMessage)
            await MainActor.run {
                self.realmService?.addMessagesToConversationInRealm([unsafeReferencedMessage])
            }
        }
//        await MainActor.run {
//            realmRefMessage == nil ?  self.realmService?.addMessagesToConversationInRealm([referencedMessage]) : ()
//        }
    }

    @MainActor
    func indexPath(of message: Message) -> IndexPath?
    {
        guard let date = message.timestamp.formatToYearMonthDay() else { return nil }
        
        for (groupIndex, group) in messageClusterRepository.messageClusters.enumerated() where group.date == date
        {
            if let messageIndex = group.items.firstIndex(where: { $0.message?.id == message.id })
            {
                return IndexPath(row: messageIndex, section: groupIndex)
            }
        }
        return nil
    }
}

// MARK: - messages fetch

extension ChatRoomViewModel
{
    @MainActor
    private func fetchMessage(withID messageID: String) async throws -> Message
    {
        guard let chatID = conversation?.id else {
            throw ChatUnwrappingError.chatIsNil
        }
        let message = try await FirebaseChatService.shared.fetchMessage(
            messageID: messageID,
            from: chatID
        )
        return message
    }
    
    @MainActor
    func fetchConversationMessages(using strategy: MessageFetchStrategy? = nil) async throws -> [Message]
    {
        guard let conversation = conversation else { return [] }

        let fetchStrategy = (strategy == nil) ? try await determineFetchStrategy() : strategy
        
        switch fetchStrategy
        {
        case .ascending(let startAtMessage, let included):
            /// already ascending
            return try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage?.id,
                inclusive: included,
                fetchDirection: .ascending
            )
        case .descending(let startAtMessage, let included):
            /// Firestore returns newest -> oldest; reverse so callers get ascending
            let messages = try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage?.id,
                inclusive: included,
                fetchDirection: .descending
            )
            return Array(messages.reversed())
        case .hybrit(let startAtMessage):
            /// older-than-anchor (descending) + anchor-and-newer (ascending) => ascending
            let descendingMessages = try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage.id,
                inclusive: false,
                fetchDirection: .descending
            )
            let ascendingMessages = try await FirebaseChatService.shared.fetchMessagesFromChat(
                chatID: conversation.id,
                startingFrom: startAtMessage.id,
                inclusive: true,
                fetchDirection: .ascending
            )
            return Array(descendingMessages.reversed()) + ascendingMessages
        default: return []
        }
    }
    
    private func getStrategyForAdditionalMessagesFetch(direction: PaginationDirection) -> MessageFetchStrategy?
    {
        let startMessage: Message?
        
        if direction == .ascending {
            /// newer/catch-up: anchor at the ascending frontier (the newest
            /// contiguously loaded message). A live arrival in `clusters.last`
            /// must not make the remote chain skip the still-unloaded range
            /// below it - mirror of the local chain's anchor in
            /// `prepareAdditionalMessagesForConversation`
            startMessage = remoteAscendingFrontier ?? recentMessageItem?.message
        } else {
            /// older: anchor at the oldest loaded message.
            /// It can be UnseenMessagesTitle, so take the first real message instead.
            guard let items = messageClusterRepository.messageClusters.first?.items else { return nil }
                  
            if let firstItem = items.first, firstItem.displayUnseenMessagesTitle == true
            {
                startMessage = items.dropFirst().first?.message
            } else {
                startMessage = items.first?.message
            }
        }
        
        switch direction {
        case .ascending: return .ascending(startAtMessage: startMessage, included: false)
        case .descending: return .descending(startAtMessage: startMessage, included: false)
        }
    }
    
    @MainActor
    private func determineFetchStrategy() async throws -> MessageFetchStrategy
    {
        guard let conversation = conversation else { return .none }
        
        if conversation.isGroup && !isAuthUserGroupMember
        {
            if let recentMessage = try await FirebaseChatService.shared.getRecentMessage(from: conversation) {
                return .descending(startAtMessage: recentMessage, included: true)
            }
        }
        
        if conversation.isGroup
        {
            if let lastSeenMessage = try await firestoreService?.getLastSeenMessageFromFirestore(from: conversation.id)
            {
                return (conversation.isFirstTimeOpened != false) ?
                    .hybrit(startAtMessage: lastSeenMessage) :
                    .ascending(startAtMessage: lastSeenMessage, included: true)
            }
        }

        if let firstUnseenMessage = try await firestoreService?.getFirstUnseenMessageFromFirestore(from: conversation.id)
        {
            return (conversation.isFirstTimeOpened != false) ?
                .hybrit(startAtMessage: firstUnseenMessage) :
                .ascending(startAtMessage: firstUnseenMessage, included: true)
        }
        
        if let lastSeenMessage = conversation.getLastMessage()
        {
            return .descending(startAtMessage: lastSeenMessage, included: true)
        }

        return .none // would trigger only if isChatFetchedFirstTime and chat is empty
    }
}

extension Array
{
    func insertionIndex(where predicate: (Element) -> Bool) -> Int
    {
        var low = 0
        var high = count

        while low < high
        {
            let mid = (low + high) / 2
            if predicate(self[mid]) {
                low = mid + 1
            } else {
                high = mid
            }
        }

        return low
    }
}

// MARK: - messageCluster functions
extension ChatRoomViewModel
{
    @MainActor
    func paginateRemoteMessages(direction: PaginationDirection) async throws -> MessagesPaginationResult
    {
        guard let strategy = getStrategyForAdditionalMessagesFetch(direction: direction) else {return .noMoreMessagesToPaginate}
        
        let newMessages = try await fetchConversationMessages(using: strategy)
        guard !newMessages.isEmpty else
        {
            /// nothing newer exists remotely: the ascending chain is complete
            /// (both frontiers - the local one never points past the remote)
            if direction == .ascending {
                remoteAscendingFrontier = nil
                localAscendingFrontier = nil
            }
            return .noMoreMessagesToPaginate
        }

        if direction == .ascending
        {
            /// advance the remote ascending frontier to the page's newest
            /// message; live listener arrivals above it are delivered by the
            /// upcoming listener, not by pagination
            remoteAscendingFrontier = newMessages.last
            localAscendingFrontier = newMessages.last
            if newMessages.last?.id == conversation?.recentMessageID
            {
                remoteAscendingFrontier = nil
                localAscendingFrontier = nil
            }
        }
        
        await fetchMessagesMetadata(Set(newMessages))
        await isPaginationInactiveStream.first(where: { true })
        
        if conversation?.realm != nil
        { 
            /// `newMessages` is ascending (oldest of the page first); attach the
            /// live listener from the oldest of the page, ascending, covering the page.
            let startMessage = newMessages.first!
            realmService?.addMessagesToConversationInRealm(newMessages)
            messageListenerService?.addListenerToExistingMessages(
                startAtMesssage: startMessage,
                ascending: true,
                limit: newMessages.count)
            
            if newMessages.last?.id == conversation?.recentMessageID
            {
                messageListenerService?.addListenerToUpcomingMessages()
            }
        }
        
        messageClusterRepository.addMessages(newMessages)
        return .didPaginate
    }
    
    enum MessagesPaginationResult {
        case didPaginate
        case noMoreMessagesToPaginate
    }
}

extension ChatRoomViewModel
{
    var mediaItems: [MediaItem]
    {
        guard let conversation = conversation, !conversation.isInvalidated else { return [] }
        
        /// A group opened by a non-member has no Realm-backed conversation:
        /// its messages are never persisted and live only in the loaded clusters.
        let messages: [Message] = conversation.realm == nil
            ? getCurrentMessagesFromCluster()
            : Array(conversation.conversationMessages)
        
        return messages
            .filter { !$0.isInvalidated && $0.imagePath != nil }
            .sorted(by: { $0.timestamp < $1.timestamp })
            .compactMap { message in
                guard let imagePath = message.imagePath,
                      let url = CacheManager.shared.getURL(for: imagePath) else { return nil }
                return MediaItem(
                    imagePath: url,
                    imageText: message.messageBody)
            }
    }
}


extension ChatRoomViewModel
{
    func retrieveImageDataFromCache(for path: String) -> Data?
    {
        return CacheManager.shared.retrieveData(from: path)
    }
}

// MARK: - Test
extension ChatRoomViewModel
{
    private func testMessagesCountAndUnseenCount()
    {
        Task { @MainActor in
            let localMessageCount = conversation?.getMessagesResults().count
            
            let remoteMessagesCount = try await FirebaseChatService.shared.getAllMessages(fromChatDocumentPath: conversation!.id).count
            
            print("local messages count", localMessageCount ?? 0)
            print("remote messages count", remoteMessagesCount)
            
        }
        
        Task { @MainActor in
            let authUserID = AuthenticationManager.shared.authenticatedUser?.uid ?? ""
            guard let senderID = conversation?.participants
                .first(where: { $0.userID != authUserID })?.userID else {return}
            let unreadCount = try await FirebaseChatService.shared.getUnreadMessagesCountTest(
                from: conversation!.id,
                whereMessageSenderID: senderID
            )
        
            let localUnseenCount = realmService?.getUnreadMessagesCountFromRealm()
            print("Remote Unseen messages count: ",unreadCount)
            print("Local Unseen messages count: ",localUnseenCount ?? 0)
        }
    }
}
