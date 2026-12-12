//
//  ChatRoomMediaProvider.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Provides message media items and downloads image data into the local cache.
final class ChatRoomMediaProvider
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    @MainActor
    func downloadImageData(from message: Message) async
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

    var mediaItems: [MediaItem]
    {
        guard let conversation = self.viewModel.conversation, !conversation.isInvalidated else { return [] }
        
        let messages: [Message] = conversation.realm == nil
            ? self.viewModel.getCurrentMessagesFromCluster()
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

    func retrieveImageDataFromCache(for path: String) -> Data?
    {
        return CacheManager.shared.retrieveData(from: path)
    }
}
