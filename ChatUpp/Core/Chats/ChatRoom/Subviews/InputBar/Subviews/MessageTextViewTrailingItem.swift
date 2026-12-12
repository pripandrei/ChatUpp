//
//  MessageTextViewTrailingItem.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 9/17/25.
//

import UIKit

class TrailingItemState
{
    var item: MessageTextViewTrailingItem = .stickerItem
}

enum MessageTextViewTrailingItem
{
    case stickerItem
    case keyboardItem
}
