
import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Composition root for the chat room view model. Feature behaviour lives
/// in the collaborators in `ChatRoomViewModel+Extensions/`; this class owns
/// the shared state (conversation, services, published properties) and
/// forwards the public API.
class ChatRoomViewModel : SwiftUI.ObservableObject
{
    var setupConversationTask: Task<Void, Never>?
    private(set) var realmService: ConversationRealmService?
    private(set) var firestoreService: ConversationFirestoreService?
    private(set) var messageListenerService: ConversationMessageListenerService?
    private(set) var remoteMessagePaginator: RemoteMessagePaginator?
    private(set) var datasourceUpdateType = PassthroughSubject<DatasourceRowAnimation, Never>()
    let messagesSeenStatusUpdater: MessageSeenSyncService = .init()
    let unseenMessageCounterUpdater: MessageUnseenCounterSyncService = .init()
    private(set) var messageClusterRepository: MessageClusterRepository = .init()

    var conversation        : Chat?
    var chatID              : String?
    private(set) var isChatDeleted       : Bool = false
    private(set) var participant         : User?
    private(set) var authUser            : AuthenticatedUserData = (try! AuthenticationManager.shared.getAuthenticatedUser())
    var lastPaginatedMessage: Message?

    // See FootNote.swift - [70]
    var localAscendingFrontier: Message?
    var remoteAscendingFrontier: Message?

    @Published var unseenMessagesCount: Int
    @Published private(set) var schedualedMessagesForRemoval: Set<Message> = []
    @Published var conversationInitializationStatus: ConversationInitializationStatus?

    @MainActor
    @Published var isLocalPaginationActive: Bool = false
    @MainActor
    @Published var deletedMessageIDs: [String] = []

    var shouldEditMessage: ((String) -> Void)?
    var editeMessageMetatype: (() -> (String, MessageType))?
    var currentlyReplyToMessageID: String?

    var conversationInitializer: ChatRoomConversationInitializer!
    var messageListenerCoordinator: ChatRoomMessageListenerCoordinator!
    var messageDeletionHandler: ChatRoomMessageDeletionHandler!
    var messageChangeHandler: ChatRoomMessageChangeHandler!
    var conversationFetcher: ChatRoomConversationFetcher!
    var paginationHandler: ChatRoomPaginationHandler!
    var outgoingMessageHandler: ChatRoomOutgoingMessageHandler!
    var unseenMessageHandler: ChatRoomUnseenMessageHandler!
    var groupUserSyncHandler: ChatRoomGroupUserSyncHandler!
    var groupJoinHandler: ChatRoomGroupJoinHandler!
    var reactionHandler: ChatRoomReactionHandler!
    var mediaProvider: ChatRoomMediaProvider!

    var recentMessageItem: MessageItem? {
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
        // See FootNote.swift - [7]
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

    var shouldDisplayLastMessage: Bool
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

    // See FootNote.swift - [71]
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

        let localUnreadMessageCount = realmService?.getUnreadMessagesCountFromRealm() ?? 0
        return (authParticipantUnreadMessagesCount != localUnreadMessageCount)
    }

    var currentTotalMessagesCount: Int
    {
        let totalMessagesCount = messageClusterRepository.messageClusters.reduce(0) { total, cluster in
            total + cluster.items.filter { $0.message != nil }.count
        }
        return totalMessagesCount
    }

    func setupServices(using conversation: Chat)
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

        makeComponents()
        messageListenerCoordinator.bindToMessages()
        messageDeletionHandler.bindToDeletedMessages()
        conversationInitializer.initiateConversation()
        ChatRoomSessionManager.activeChatID = conversation.id

    }

    init(participant: User?)
    {
        self.participant = participant
        self.unseenMessagesCount = 0
        makeComponents()
        // See FootNote.swift - [72]
        conversationInitializationStatus = .finished
    }

    deinit
    {
    }

    private func makeComponents()
    {
        conversationInitializer = ChatRoomConversationInitializer(viewModel: self)
        messageListenerCoordinator = ChatRoomMessageListenerCoordinator(viewModel: self)
        messageDeletionHandler = ChatRoomMessageDeletionHandler(viewModel: self)
        messageChangeHandler = ChatRoomMessageChangeHandler(viewModel: self)
        conversationFetcher = ChatRoomConversationFetcher(viewModel: self)
        paginationHandler = ChatRoomPaginationHandler(viewModel: self)
        outgoingMessageHandler = ChatRoomOutgoingMessageHandler(viewModel: self)
        unseenMessageHandler = ChatRoomUnseenMessageHandler(viewModel: self)
        groupUserSyncHandler = ChatRoomGroupUserSyncHandler(viewModel: self)
        groupJoinHandler = ChatRoomGroupJoinHandler(viewModel: self)
        reactionHandler = ChatRoomReactionHandler(viewModel: self)
        mediaProvider = ChatRoomMediaProvider(viewModel: self)
    }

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

    func getCurrentMessagesFromCluster() -> [Message]
    {
        let messages: [Message] = messageClusterRepository.messageClusters.flatMap { cluster in
            cluster.items.compactMap { item in
                item.message
            }
        }
        return messages
    }

    var isPaginationInactiveStream: AsyncStream<Void>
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

    enum MessagesPaginationResult {
        case didPaginate
        case noMoreMessagesToPaginate
    }

    // MARK: - Forwarded component API

    func addListeners()
    {
        messageListenerCoordinator.addListeners()
    }

    func removeAllListeners()
    {
        messageListenerCoordinator.removeAllListeners()
        messageDeletionHandler.cancelSubscriptions()
    }

    @MainActor
    func joinGroup() async throws
    {
        try await groupJoinHandler.joinGroup()
    }

    func setupConversation()
    {
        conversationInitializer.setupConversation()
    }

    @MainActor
    func createVoiceMessage(fromURL url: URL, withAudioSamples samples: [Float])
    {
        outgoingMessageHandler.createVoiceMessage(fromURL: url, withAudioSamples: samples)
    }

    func generateWaveform(from url: URL) async -> [Float]
    {
        await outgoingMessageHandler.generateWaveform(from: url)
    }

    @MainActor
    func createMessageLocally(ofType type: MessageType,
                              text: String?,
                              media: MessageMediaContent?) -> Message
    {
        outgoingMessageHandler.createMessageLocally(ofType: type, text: text, media: media)
    }

    func ensureConversationExists()
    {
        outgoingMessageHandler.ensureConversationExists()
    }

    func syncMessageWithFirestore(_ message: Message,
                                  imageRepository: ImageSampleRepository?)
    {
        outgoingMessageHandler.syncMessageWithFirestore(message, imageRepository: imageRepository)
    }

    @MainActor
    func updateMessagesUnseenCounter(numberOfUpdatedMessages: Int,
                                     increment: Bool) async
    {
        await unseenMessageHandler.updateMessagesUnseenCounter(numberOfUpdatedMessages: numberOfUpdatedMessages,
                                                               increment: increment)
    }

    @MainActor
    @discardableResult
    func syncMessagesSeenStatus(startFrom message: Message) async -> Result<Int, Error> {
        await unseenMessageHandler.syncMessagesSeenStatus(startFrom: message)
    }

    func findLastUnseenMessageIndexPath() -> IndexPath?
    {
        unseenMessageHandler.findLastUnseenMessageIndexPath()
    }

    func insertUnseenMessagesTitle(at indexPath: IndexPath)
    {
        unseenMessageHandler.insertUnseenMessagesTitle(at: indexPath)
    }

    @MainActor
    func updateReactionInDataBase(_ reactionEmoji: String, from message: Message)
    {
        reactionHandler.updateReactionInDataBase(reactionEmoji, from: message)
    }

    func saveImagesLocally(fromImageRepository imageRepository: ImageSampleRepository,
                           for messageID: String) async
    {
        await outgoingMessageHandler.saveImagesLocally(fromImageRepository: imageRepository, for: messageID)
    }

    func saveImagesRemotelly(fromImageRepository imageRepository: ImageSampleRepository,
                             for messageID: String) async
    {
        await outgoingMessageHandler.saveImagesRemotelly(fromImageRepository: imageRepository, for: messageID)
    }

    @MainActor
    func paginateAdditionalLocalMessages(ascending: Bool) async -> Bool
    {
        await paginationHandler.paginateAdditionalLocalMessages(ascending: ascending)
    }

    @MainActor
    func fetchConversationMessages(using strategy: MessageFetchStrategy? = nil) async throws -> [Message]
    {
        try await conversationFetcher.fetchConversationMessages(using: strategy)
    }

    @MainActor
    func handleModifiedMessage(_ messages: [Message])
    {
        messageChangeHandler.handleModifiedMessage(messages)
    }

    @MainActor
    func indexPath(of message: Message) -> IndexPath?
    {
        messageChangeHandler.indexPath(of: message)
    }

    @MainActor
    func paginateRemoteMessages(direction: PaginationDirection) async throws -> MessagesPaginationResult
    {
        try await paginationHandler.paginateRemoteMessages(direction: direction)
    }

    var mediaItems: [MediaItem]
    {
        mediaProvider.mediaItems
    }

    func retrieveImageDataFromCache(for path: String) -> Data?
    {
        mediaProvider.retrieveImageDataFromCache(for: path)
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
