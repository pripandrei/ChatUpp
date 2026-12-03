//
//  PendingMessageSyncService.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/3/25.
//

import Foundation
import Combine
import RealmSwift

/// See FootNote.swift [27]
final class PendingMessageSyncService
{
    static let shared = PendingMessageSyncService()
    
    private var isSyncing = false
    private let unseenMessageCounterUpdater = MessageUnseenCounterSyncService()
    private var cancellables = Set<AnyCancellable>()
    
    private init()
    {
        NetworkMonitor.shared.$isReachable
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .filter { $0 }
            .sink { [weak self] _ in self?.syncPendingMessages() }
            .store(in: &cancellables)
    }
    
    func enqueue(messageID: String, chatID: String)
    {
        RealmDatabase.shared.addPendingMessage(messageID: messageID, chatID: chatID)
    }
    
    private func syncPendingMessages()
    {
        guard !isSyncing,
              AuthenticationManager.shared.authenticatedUser != nil
        else { return }
        isSyncing = true
        
        Task.detached(priority: .utility) { [weak self] in
            await self?.drainQueue()
            await MainActor.run { [weak self] in
                self?.isSyncing = false
            }
        }
    }
}

//MARK: - sync pipeline
private extension PendingMessageSyncService
{
    private func drainQueue() async
    {
        let queuedRecords = RealmDatabase.shared.retrievePendingMessageIdentifiers()
        
        for record in queuedRecords
        {
            guard let message = RealmDatabase.shared
                .retrieveSingleObjectFromNewRalmInstance(ofType: Message.self,
                                                         primaryKey: record.messageID)?.freeze()
            else {
                RealmDatabase.shared.deletePendingMessage(withID: record.messageID)
                continue
            }
            
            do {
                try await send(message, chatID: record.chatID)
                RealmDatabase.shared.deletePendingMessage(withID: record.messageID)
            } catch {
                return
            }
        }
    }
    
    private func send(_ message: Message, chatID: String) async throws
    {
        let isDelivered = try await FirebaseChatService.shared.messageExistsOnServer(messageID: message.id,
                                                                                     chatID: chatID)
        if !isDelivered
        {
            await uploadMedia(for: message)
            try await FirebaseChatService.shared.createMessage(message: message, atChatPath: chatID)
            await updateUnseenCountersForChatParticipants(chatID: chatID)
        }
        
        try await FirebaseChatService.shared.updateChatRecentMessage(recentMessageID: message.id,
                                                                     chatID: chatID,
                                                                     timestamp: message.timestamp)
    }
    
    private func uploadMedia(for message: Message) async
    {
        await withTaskGroup(of: Void.self) { group in
            if let imagePath = message.imagePath
            {
                for path in Self.imageVariants(of: imagePath)
                {
                    guard let imageData = CacheManager.shared.retrieveData(from: path) else { continue }
                    
                    group.addTask {
                        do {
                            try await SupabaseStorageManager.shared.saveImage(data: imageData,
                                                                              to: .message(.image(message.id)),
                                                                              imagePath: path)
                        } catch {
                            print("Error uploading media image: \(error)")
                        }
                    }
                }
            }
            
            if let voicePath = message.voicePath,
               let voiceURL = CacheManager.shared.getURL(for: voicePath)
            {
                group.addTask {
                    await SupabaseStorageManager.shared.saveVoice(fromURL: voiceURL,
                                                                  to: .message(.audio(message.id)))
                }
            }
        }
    }
    
    /// See FootNote.swift [28]
    private static func imageVariants(of originalPath: String) -> [String]
    {
        guard let dotIndex = originalPath.lastIndex(of: ".") else { return [originalPath] }
        
        let baseName = String(originalPath[..<dotIndex])
        let fileExtension = String(originalPath[originalPath.index(after: dotIndex)...])
        
        return [originalPath,
                "\(baseName)_\(ImageSample.SizeKey.small.rawValue).\(fileExtension)",
                "\(baseName)_\(ImageSample.SizeKey.medium.rawValue).\(fileExtension)"]
    }
    
    private func updateUnseenCountersForChatParticipants(chatID: String) async
    {
        guard let chat = RealmDatabase.shared.retrieveSingleObjectFromNewRalmInstance(ofType: Chat.self,
                                                                                      primaryKey: chatID)
        else { return }
        
        let threadSafeChat = RealmDatabase.shared.makeThreadSafeObject(object: chat)
        await unseenMessageCounterUpdater.updateParticipantsUnseenCounterRemote(chat: threadSafeChat)
    }
}
