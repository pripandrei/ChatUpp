//
//  MessageLabel.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 8/10/25.
//

import UIKit
import YYText

//MARK: - Message Label
class MessageLabel: YYLabel
{
    enum MessageUpdateType {
        case edited
        case replyRemoved
    }
    
    var messageUpdateType: MessageUpdateType?
    
    // See FootNote.swift - [98]
    
    override func action(for layer: CALayer, forKey event: String) -> CAAction?
    {
        if messageUpdateType == .edited
        {
            if event == "bounds" || event == "position" {
                return NSNull() // See FootNote.swift - [98]
            }
        }
        return super.action(for: layer, forKey: event)
    }
}
