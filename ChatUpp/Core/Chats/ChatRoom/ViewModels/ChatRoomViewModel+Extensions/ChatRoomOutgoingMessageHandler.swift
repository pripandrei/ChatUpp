//
//  ChatRoomOutgoingMessageHandler.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Creates outgoing messages locally and syncs them (including media) with Firestore.
final class ChatRoomOutgoingMessageHandler
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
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
        guard let _ = self.viewModel.conversation else { return .init() }
        let message = createNewMessage(ofType: type,
                                       messageText: text,
                                       mediaParameters: media)
        
        self.viewModel.realmService?.addMessagesToRealmChat([message])
        
        self.viewModel.messageClusterRepository.addMessages([message])
        return message
    }

    func createNewMessage(ofType type: MessageType = .text,
                                  messageText: String? = nil,
                                  mediaParameters: MessageMediaContent? = nil) -> Message
    {
        let isGroupChat = self.viewModel.conversation?.isGroup == true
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
            repliedTo: self.viewModel.currentlyReplyToMessageID,
            type: type,
            sticker: mediaParameters?.stickerPath,
            voicePath: mediaParameters?.audioPath,
            audioSamples: mediaParameters?.audioSamples
        )
    }

    func ensureConversationExists()
    {
        if self.viewModel.conversation == nil { self.viewModel.conversationInitializer.setupConversation() }
    }

    func syncMessageWithFirestore(_ message: Message,
                                  imageRepository: ImageSampleRepository?)
    {
        guard let chat = self.viewModel.conversation else {return}
        
        guard NetworkMonitor.shared.isReachable else {
            PendingMessageSyncService.shared.enqueue(messageID: message.id, chatID: chat.id)
            return
        }

        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: chat)

        // See FootNote.swift - [74]
        let frozenMessage = message.freeze()
        let messageID = frozenMessage.id
        let messageTimestamp = frozenMessage.timestamp
        let voicePath = frozenMessage.voicePath
        let chatID = chat.id

        Task.detached { [weak self] in

            guard let self else { return }

            await self.viewModel.setupConversationTask?.value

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
                try await self.viewModel.firestoreService?.addMessageToFirestoreDataBase(frozenMessage)
            } catch {
                PendingMessageSyncService.shared.enqueue(messageID: messageID, chatID: chatID)
                return
            }

            await self.viewModel.firestoreService?.updateRecentMessageFromFirestoreChat(messageID: messageID, timestamp: messageTimestamp)
            await self.viewModel.unseenMessageCounterUpdater.updateParticipantsUnseenCounterRemote(chat: threadSafeChat)
        }
    }

    func saveImagesLocally(fromImageRepository imageRepository: ImageSampleRepository,
                           for messageID: String) async
    {
        await withTaskGroup(of: Void.self) { group in
            for (key, imageData) in imageRepository.samples {
                let path = imageRepository.imagePath(for: key)
                group.addTask(priority: .utility) {
                    CacheManager.shared.saveData(imageData, toPath: path)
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
                    } catch {
                        print("Error in uploading images: \(error)")
                    }
                }
            }
            await group.waitForAll()
        }
    }
}
