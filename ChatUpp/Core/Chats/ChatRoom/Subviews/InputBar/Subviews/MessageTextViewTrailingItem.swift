//
//  MessageTextViewTrailingItem.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 9/17/25.
//

import UIKit

/// Icon state for the text view's trailing (sticker / keyboard) button,
/// owned by ChatRoomRootView. Plain UIKit button - no SwiftUI hosting view
/// in the input bar's layout path, and no tap disable timer: quick
/// re-taps switch immediately (the panel/keyboard animations are
/// interruptible via beginFromCurrentState).
class TrailingItemState
{
    var item: MessageTextViewTrailingItem = .stickerItem
}

enum MessageTextViewTrailingItem
{
    case stickerItem
    case keyboardItem
}
