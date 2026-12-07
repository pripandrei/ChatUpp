//
//  ReactionViewModel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 9/17/25.
//

import SwiftUI
import Combine

class ReactionViewModel: SwiftUI.ObservableObject
{
    @Published private(set) var currentReactions: [Reaction] = []
    @Published private(set) var reactionsCount: Int = 0
    private var subscribers = Set<AnyCancellable>()
    
    init(reactions: [Reaction])
    {
        let validReactions = reactions.filter { !$0.isInvalidated }
        self.currentReactions = validReactions.compactMap(snapshot(of:))
        self.reactionsCount = countReactions(validReactions)
    }
    
    /// Reactions of messages that were never persisted locally (e.g. a group
    /// the user is not a member of) are unmanaged and cannot be frozen.
    private func snapshot(of reaction: Reaction) -> Reaction?
    {
        guard !reaction.isInvalidated else { return nil }
        return reaction.realm == nil ? reaction : reaction.freeze()
    }
    
    var reactions: [Reaction] {
        return Array(currentReactions.prefix(4))
    }
    
    func retreiveRealmUser(_ userID: String) -> User?
    {
        return RealmDatabase.shared.retrieveSingleObject(ofType: User.self, primaryKey: userID)
    }
    
    func countReactions(_ reactions: [Reaction]) -> Int
    {
        return reactions.reduce(0) { count, reaction in
            guard !reaction.isInvalidated else { return count }
            return count + reaction.userIDs.count
        }
    }
    
    func updateMessage(_ reactions: [Reaction])
    {
        let validReactions = reactions.filter { !$0.isInvalidated }
        self.reactionsCount = countReactions(validReactions)
        
        syncReactions(original: &currentReactions,
                      with: Array(validReactions.prefix(4)))
    }
    
    func syncReactions(
        original: inout [Reaction],
        with incoming: [Reaction]
    ) {
        // Snapshot emojis (value types = safe)
        let incomingEmojis = incoming.map(\.emoji)
        let incomingEmojiSet = Set(incomingEmojis)

        // Remove invalid / missing reactions
        original.removeAll { reaction in
            reaction.isInvalidated || !incomingEmojiSet.contains(reaction.emoji)
        }

        // Snapshot original emojis AFTER removal
        let originalEmojiSet = Set(original.map(\.emoji))

        // Append new reactions
        for reaction in incoming where !reaction.isInvalidated {
            if !originalEmojiSet.contains(reaction.emoji),
               let reactionSnapshot = snapshot(of: reaction) {
                original.append(reactionSnapshot)
            }
        }
    }
}

