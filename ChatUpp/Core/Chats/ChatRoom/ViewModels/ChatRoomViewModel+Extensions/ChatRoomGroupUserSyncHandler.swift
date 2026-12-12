//
//  ChatRoomGroupUserSyncHandler.swift
//  ChatUpp
//

import Foundation
import Combine
import UIKit
import SwiftUI
import RealmSwift

/// Syncs message senders' user records and avatars into the local store.
final class ChatRoomGroupUserSyncHandler
{
    private unowned let viewModel: ChatRoomViewModel

    init(viewModel: ChatRoomViewModel)
    {
        self.viewModel = viewModel
    }

    @MainActor
    func syncGroupUsers(for messages: [Message]) async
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
