//
//  ConversationViewModel+Extensions.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 1/16/25.
//

import Foundation

protocol MessageClusterRepositoryProtocol: AnyObject, ChatRoomDataSourceProviding
{
    func addMessages(_ messages: [Message])
    func insertMessagesInOrder(_ messages: [Message])
}

final class MessageClusterRepository: MessageClusterRepositoryProtocol
{
    @Published var messageClusters: [MessageCluster] = []
    
    func addMessages(_ messages: [Message])
    {
        insertMessagesInOrder(messages)
    }
    
    func insertMessagesInOrder(_ messages: [Message])
    {
        guard !messages.isEmpty else { return }
        
        var tempClusters = self.messageClusters
        var dateToClusterIndex: [Date: Int] = Dictionary(
            uniqueKeysWithValues: tempClusters.enumerated().map { ($0.element.date, $0.offset) }
        )
        // See FootNote.swift - [68]
        var existingMessageIDs = Set(
            tempClusters.flatMap { $0.items }.compactMap { $0.message?.id }
        )
        
        for message in messages {
            guard let date = message.timestamp.formatToYearMonthDay() else { continue }
            guard !existingMessageIDs.contains(message.id) else { continue }
            existingMessageIDs.insert(message.id)
            let newItem = MessageItem(message: message)
            
            let clusterIndex: Int
            if let existingIndex = dateToClusterIndex[date] {
                clusterIndex = existingIndex
            } else {
                let newCluster = MessageCluster(date: date, items: [])
                
                let insertionIndex = tempClusters.firstIndex { $0.date > date } ?? tempClusters.count
                tempClusters.insert(newCluster, at: insertionIndex)
                
                for i in insertionIndex..<tempClusters.count {
                    dateToClusterIndex[tempClusters[i].date] = i
                }
                
                clusterIndex = insertionIndex
            }
            
            let insertionIndex = tempClusters[clusterIndex].items.firstIndex {
                guard let existingTimestamp = $0.message?.timestamp else { return false }
                return existingTimestamp > message.timestamp
            } ?? tempClusters[clusterIndex].items.count
            
            tempClusters[clusterIndex].items.insert(newItem, at: insertionIndex)
        }
        
        self.messageClusters = tempClusters
    }
}
