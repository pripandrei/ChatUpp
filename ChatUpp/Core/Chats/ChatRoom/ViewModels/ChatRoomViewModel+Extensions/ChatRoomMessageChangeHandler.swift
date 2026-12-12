//
//  ChatRoomMessageChangeHandler.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Processes remote message changes (added/removed/modified) and fetches their metadata.
final class ChatRoomMessageChangeHandler
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    func processMessageChanges(_ messagesTypes: [DatabaseChangedObject<Message>]) async
    {
        guard !self.viewModel.isChatDeleted else { return }
        
        let groupedMessages = Dictionary(grouping: messagesTypes) { $0.changeType }
        
        let removedMessages = Set(groupedMessages[.removed]?.map(\.data) ?? [])
        let modifiedMessages = Set(groupedMessages[.modified]?.map(\.data) ?? [])
        let addedMessages = Set(groupedMessages[.added]?.map(\.data) ?? [])
        
        // See FootNote.swift - [80]
        let pairedIDs = Set(addedMessages.map(\.id))
            .union(modifiedMessages.map(\.id))
        let effectiveRemovedMessages = Set(removedMessages.filter { !pairedIDs.contains($0.id) })
        let removedIDs = Set(effectiveRemovedMessages.map(\.id))
        let filteredModified = modifiedMessages.filter { !removedIDs.contains($0.id) }
        let filteredAdded = addedMessages.filter { !removedIDs.contains($0.id) }

        await fetchMessagesMetadata(filteredAdded)

        await self.viewModel.isPaginationInactiveStream.first(where: { true })

        await self.handleRemovedMessages(Array(effectiveRemovedMessages))
        await self.handleAddedMessages(Array(filteredAdded))
        await self.handleModifiedMessage(Array(filteredModified))
    }

    @MainActor
    func handleAddedMessages(_ messages: [Message], withInsertion insert: Bool = false) async
    {
        guard !self.viewModel.isChatDeleted, !messages.isEmpty else {return}
        
        let sortedMessages = messages.sorted(by: { $0.timestamp < $1.timestamp } )
        var newMessages = [Message]()
        var updatedMessages = [Message]()
        
        for remoteMessage in sortedMessages
        {
            guard let dbMessage = RealmDatabase.shared.retrieveSingleObject(
                ofType: Message.self,
                primaryKey: remoteMessage.id
            ) else {
                newMessages.append(remoteMessage)
                continue
            }
           
            // See FootNote.swift - [12]
            let dbMessageMarkedAsSeen = dbMessage.messageSeen ?? dbMessage.seenBy.contains(self.viewModel.authUser.uid)
            let remoteMessageMarkedAsSeen = remoteMessage.messageSeen ?? remoteMessage.seenBy.contains(self.viewModel.authUser.uid)

            if dbMessageMarkedAsSeen && !remoteMessageMarkedAsSeen
            {
                let updatedMessage = (self.viewModel.conversation?.isGroup ?? false) ?
                remoteMessage.updateSeenBy(self.viewModel.authUser.uid) : remoteMessage.updateSeenStatus(seenStatus: true)

                updatedMessages.append(updatedMessage)
            } else {
                updatedMessages.append(remoteMessage)
            }
        }
        
        RealmDatabase.shared.add(objects: updatedMessages)

        self.viewModel.realmService?.addMessagesToRealmChat(newMessages)

        if insert
        {
            self.viewModel.messageClusterRepository.insertMessagesInOrder(newMessages)
        } else {
            self.viewModel.messageClusterRepository.addMessages(newMessages)
        }
        
        if newMessages.count == 1 {
            self.viewModel.datasourceUpdateType.send(DatasourceRowAnimation.none)
        } else if newMessages.count > 1 {
            self.viewModel.datasourceUpdateType.send(insert ? DatasourceRowAnimation.top : DatasourceRowAnimation.bottom)
        }
    }

    @MainActor
    func handleRemovedMessages(_ messages: [Message])
    {
        guard !self.viewModel.isChatDeleted, !messages.isEmpty else { return }

        var didRemoveMostRecentMessage = false

        for message in messages
        {
            let day = message.timestamp.formatToYearMonthDay()
            guard let clusterIndex = self.viewModel.messageClusterRepository.messageClusters.firstIndex(where: { $0.date == day }) else {continue}
            
            guard let cellVMIndex = self.viewModel.messageClusterRepository.messageClusters[clusterIndex].items.firstIndex(where: { $0.message?.id == message.id } ) else {continue}
            
            let wasMostRecentMessage = clusterIndex == self.viewModel.messageClusterRepository.messageClusters.count - 1 &&
                cellVMIndex == self.viewModel.messageClusterRepository.messageClusters[clusterIndex].items.count - 1
            
            let _ = self.viewModel.messageClusterRepository.messageClusters[clusterIndex].items.remove(at: cellVMIndex)
            
            if self.viewModel.messageClusterRepository.messageClusters[clusterIndex].items.isEmpty {
                self.viewModel.messageClusterRepository.messageClusters.remove(at: clusterIndex)
            }
            
            if wasMostRecentMessage
            {
                didRemoveMostRecentMessage = true

                // See FootNote.swift - [81]
                if self.viewModel.conversation?.isGroup == true,
                   let lastClusterIndex = self.viewModel.messageClusterRepository.messageClusters.indices.last,
                   let lastItemIndex = self.viewModel.messageClusterRepository.messageClusters[lastClusterIndex].items.indices.last
                {
                    self.viewModel.messageClusterRepository.messageClusters[lastClusterIndex].items[lastItemIndex].toggleVisibilityOfSenderAvatar(true)
                }
            }
            
            if self.viewModel.messageClusterRepository.messageClusters.isEmpty
            {
                Task { @MainActor in
                    guard let chatID = self.viewModel.conversation?.id else { return }
                    do {
                       try await FirebaseChatService.shared.removeRecentMessage(fromChat: chatID)
                    } catch {
                        print("could not delete last message: ", error)
                    }
                }
            }
        }
        
        // See FootNote.swift - [82]
        if didRemoveMostRecentMessage,
           let recentMessage = self.viewModel.recentMessageItem?.message
        {
            let recentMessageID = recentMessage.id
            let recentMessageTimestamp = recentMessage.timestamp
            Task {
                await self.viewModel.firestoreService?.updateRecentMessageFromFirestoreChat(messageID: recentMessageID,
                                                                              timestamp: recentMessageTimestamp)
            }
        }

        if !self.viewModel.unseenMessageHandler.unseenTitleMessageIDs.isEmpty
        {
            self.viewModel.unseenMessageHandler.unseenTitleMessageIDs.subtract(messages.map(\.id))
            
            if self.viewModel.unseenMessageHandler.unseenTitleMessageIDs.isEmpty
            {
                self.viewModel.unseenMessageHandler.removeUnseenMessagesTitle()
            }
        }
        
        self.viewModel.realmService?.removeMessagesFromRealm(messages: messages)
        self.viewModel.datasourceUpdateType.send(.fade)
    }

    @MainActor
    func handleModifiedMessage(_ messages: [Message])
    {
        guard !self.viewModel.isChatDeleted, !messages.isEmpty else {return}
        
        RealmDatabase.shared.add(objects: messages)
    }

    @MainActor
    func fetchMessagesMetadata(_ messages: Set<Message>) async
    {
        guard !self.viewModel.isChatDeleted else { return }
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
            tasks.append { await self.viewModel.mediaProvider.downloadImageData(from: message) }
        }
        
        if message.voicePath != nil,
           !CacheManager.shared.doesFileExist(at: message.voicePath!)
        {
            tasks.append { await self.downloadVoiceMessageData(from: message) }
        }
        
        if self.viewModel.conversation?.isGroup == true {
            tasks.append { await self.viewModel.groupUserSyncHandler.syncGroupUsers(for: [message]) }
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
        guard let chatID = self.viewModel.conversation?.id else { return }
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
        
        let referencedMessage = realmRefMessage == nil ? try await self.viewModel.conversationFetcher.fetchMessage(withID: refMessageID) : realmRefMessage!
        
        if let path = referencedMessage.imagePath
        {
            let imageExists = CacheManager.shared.doesFileExist(at: path.addSuffix("small"))
            imageExists ? () : await self.viewModel.mediaProvider.downloadImageData(from: referencedMessage)
        }
        
        await self.viewModel.groupUserSyncHandler.syncGroupUsers(for: [referencedMessage])
        
        nonisolated(unsafe) let unsafeReferencedMessage = referencedMessage
        if realmRefMessage == nil
        {
            ReferencedMessageStore.shared.store(referencedMessage)
            await MainActor.run {
                self.viewModel.realmService?.addMessagesToConversationInRealm([unsafeReferencedMessage])
            }
        }
    }

    @MainActor
    func indexPath(of message: Message) -> IndexPath?
    {
        guard let date = message.timestamp.formatToYearMonthDay() else { return nil }
        
        for (groupIndex, group) in self.viewModel.messageClusterRepository.messageClusters.enumerated() where group.date == date
        {
            if let messageIndex = group.items.firstIndex(where: { $0.message?.id == message.id })
            {
                return IndexPath(row: messageIndex, section: groupIndex)
            }
        }
        return nil
    }
}
